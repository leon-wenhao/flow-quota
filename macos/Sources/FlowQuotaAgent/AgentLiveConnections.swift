import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

extension AgentRuntime {
    /// No store access, no background refresh and no retained connection cache.
    func liveConnections(id: UUID, category: TrafficCategory) async throws -> LiveConnectionSnapshot {
        let requestTime = SamplingClock.nowNanoseconds
        cancelledLiveConnectionIDs = cancelledLiveConnectionIDs.filter {
            requestTime >= $0.value && requestTime - $0.value < 10_000_000_000
        }
        guard cancelledLiveConnectionIDs[id] == nil else { throw CancellationError() }
        let start = Date()
        let day = try LocalDay.key(for: start, in: .current)
        let path = observeNetwork()
        guard monitoring == .collecting, path.state.trafficCategory == category else {
            throw PlatformError.unavailable("仅能在采集中读取当前连接所属类别；历史类别没有实时连接明细。")
        }
        let now = SamplingClock.nowNanoseconds
        guard liveConnectionTask == nil else { throw PlatformError.unavailable("已有连接查询正在进行，请稍后重试。") }
        if let previous = lastLiveConnectionRead, now >= previous, now - previous < 2_000_000_000 {
            throw PlatformError.unavailable("连接读取至少间隔两秒，请稍后重试。")
        }
        let generation = samplingGeneration
        let nettop = readLiveNettop
        let clash = readLiveClash
        let task = Task {
            async let first = Self.connectionBatch(source: .nettop, read: nettop)
            async let second = Self.connectionBatch(source: .clash, read: clash)
            return await [first, second]
        }
        liveConnectionTask = task
        liveConnectionID = id
        lastLiveConnectionRead = now
        defer {
            if liveConnectionID == id {
                liveConnectionTask = nil
                liveConnectionID = nil
            }
        }
        let batches = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !task.isCancelled, !Task.isCancelled else {
            if lastLiveConnectionRead == now { lastLiveConnectionRead = nil }
            throw CancellationError()
        }
        let end = Date()
        let current = observeNetwork()
        guard generation == samplingGeneration, monitoring == .collecting,
              current.generation == path.generation, current.state.trafficCategory == category,
              try LocalDay.key(for: end, in: .current) == day else {
            throw PlatformError.unavailable("采集状态、网络或日期已变化，连接结果已丢弃，请重新读取。")
        }
        let snapshot = LiveConnectionSnapshot(capturedAt: end, day: day, category: category,
            networkGeneration: path.generation, batches: batches)
        try snapshot.validate()
        return snapshot
    }

    func cancelLiveConnections(id: UUID) {
        // Cancellation may arrive before the original XPC handler is scheduled.
        // Retain only a bounded, short-lived UUID tombstone, never connection data.
        if cancelledLiveConnectionIDs.count >= 16,
           let oldest = cancelledLiveConnectionIDs.min(by: { $0.value < $1.value })?.key {
            cancelledLiveConnectionIDs.removeValue(forKey: oldest)
        }
        cancelledLiveConnectionIDs[id] = SamplingClock.nowNanoseconds
        if liveConnectionID == id { liveConnectionTask?.cancel() }
    }

    private static func connectionBatch(source: LiveConnectionBatch.Source,
                                        read: @Sendable () async throws -> LiveConnectionBatch) async -> LiveConnectionBatch {
        do {
            let batch = try await read()
            try Task.checkCancellation()
            guard batch.source == source else { throw LiveConnectionError.invalid }
            try batch.validate()
            return batch
        } catch {
            let message = error.localizedDescription
            return LiveConnectionBatch(source: source, error: LiveConnection.valid(message, maximum: 1024)
                                       ? message : "连接读取失败或返回数据无效。")
        }
    }
}
