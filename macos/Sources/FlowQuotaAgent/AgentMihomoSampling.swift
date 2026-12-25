import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

extension AgentRuntime {
    func startMihomoSampling(generation: UInt64) {
        mihomoAccumulator.resetBaseline()
        mihomoProxy = MihomoProxySnapshot(status: .unavailable, message: "正在连接 Mihomo API；首帧只建立基线。")
        let controller = mihomoController
        mihomoTask = Task { [weak self] in
            while !Task.isCancelled {
                // Capture the path before I/O as well: a response spanning a path
                // change must not allocate its interval to the new network category.
                let requestScope = await self?.mihomoScope()
                do {
                    let task = Task.detached(priority: .utility) {
                        try controller.readConnections()
                    }
                    let response = try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: {
                        task.cancel()
                    }
                    try Task.checkCancellation()
                    await self?.ingestMihomo(response, generation: generation, requestScope: requestScope)
                } catch is CancellationError {
                    return
                } catch {
                    await self?.mihomoSamplingFailed(error, generation: generation)
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    func ingestMihomo(_ response: MihomoAPIResponse, generation: UInt64,
                      capturedAt: Date = Date(), requestScope: String? = nil) async {
        guard generation == samplingGeneration else { return }
        do {
            let path = observeNetwork()
            let day = try LocalDay.key(for: capturedAt, in: .current)
            let scope = try mihomoScope(path: path, at: capturedAt)
            guard requestScope == nil || requestScope == scope else {
                mihomoAccumulator.resetBaseline()
                return
            }
            if path.state.trafficCategory != nil {
                try await pruneIfNeeded(day: day)
                let postPruneNow = Date()
                guard generation == samplingGeneration,
                      try LocalDay.key(for: postPruneNow, in: .current) == day,
                      try mihomoScope(path: observeNetwork(), at: postPruneNow) == scope else {
                    mihomoAccumulator.resetBaseline()
                    clashAlertWindow.reset()
                    return
                }
            }
            var next = mihomoAccumulator
            let uptime = samplingTime()
            var snapshot = try next.consume(response, scope: scope, capturedAt: capturedAt,
                category: path.state.trafficCategory, uptime: uptime)
            if let category = path.state.trafficCategory {
                let outcome = try await store.recordClashSources(next.sourceIncrements, at: capturedAt, category: category)
                invalidateClashCaches(category)
                if outcome.hasCapacityLimit {
                    let note = outcome.rowLimitReached
                        ? "当日 Clash 来源分钟记录已达容量上限，溢出新记录已跳过。"
                        : "当日 Clash 来源已达容量上限，已跳过 \(outcome.droppedSources) 项溢出新来源。"
                    clashCapacityNotices[category] = note
                }
            }
            // Storage may suspend this actor; recheck against current wall clock & path before committing.
            guard generation == samplingGeneration else { return }
            let postWriteNow = Date()
            let postWriteDay = try LocalDay.key(for: postWriteNow, in: .current)
            let scopeUnchanged = try postWriteDay == day
                && mihomoScope(path: observeNetwork(), at: postWriteNow) == scope
            mihomoAccumulator = next
            let capacityNote = path.state.trafficCategory.flatMap { clashCapacityNotices[$0] }
            if let capacityNote {
                let nextMessage = snapshot.message.contains(capacityNote)
                    ? snapshot.message : (snapshot.message + " " + capacityNote)
                snapshot = MihomoProxySnapshot(status: snapshot.status,
                    activeConnectionCount: snapshot.activeConnectionCount,
                    uploadedBytes: snapshot.uploadedBytes, downloadedBytes: snapshot.downloadedBytes,
                    sources: snapshot.sources, sampledAt: snapshot.sampledAt,
                    message: nextMessage, day: snapshot.day, category: snapshot.category,
                    capacityLimited: true)
            }
            guard scopeUnchanged else {
                // Keep committed bucket subtotals in sync with SQLite while invalidating
                // continuity so the next frame on the new path/day starts a fresh baseline.
                mihomoAccumulator.resetBaseline()
                clashAlertWindow.reset()
                if postWriteDay == day {
                    mihomoProxy = snapshot
                }
                return
            }
            mihomoProxy = snapshot
            // Alert window / policy faults are isolated and never reset the Mihomo sampling baseline.
            if let category = path.state.trafficCategory {
                do {
                    let policy = try await store.trafficAlertPolicy(category: category)
                    let currentPath = observeNetwork()
                    guard generation == samplingGeneration,
                          currentPath.generation == path.generation,
                          currentPath.state.trafficCategory == category,
                          try LocalDay.key(for: Date(), in: .current) == day else {
                        clashAlertWindow.reset()
                        return
                    }
                    try clashAlertWindow.consume(next.sourceIncrements, start: next.sourceIntervalStart, end: uptime,
                        scope: "\(category.rawValue):\(day):\(path.generation):\(policy.version)",
                        windowSeconds: policy.windowSeconds)
                    let limitNote = clashAlertWindow.sourceLimitReached
                        ? "短时预警 Clash 来源已达 128 项上限，超出部分已折叠为其他未识别。" : nil
                    clashAlertAttributionMessage = [limitNote, capacityNote].compactMap { $0 }.joined(separator: " ")
                } catch {
                    clashAlertWindow.reset()
                    clashAlertAttributionMessage = "预警 Clash 来源窗口暂不可用：\(error.localizedDescription)"
                }
            }
        } catch {
            mihomoSamplingFailed(error, generation: generation)
        }
    }

    func mihomoSamplingFailed(_ error: any Error, generation: UInt64) {
        guard generation == samplingGeneration else { return }
        // Recovery starts at a new baseline; bytes across an outage are unknown.
        mihomoAccumulator.resetBaseline()
        clashAlertWindow.reset()
        let previous = mihomoProxy
        mihomoProxy = MihomoProxySnapshot(status: previous.sampledAt == nil ? .unavailable : .stale,
            activeConnectionCount: previous.activeConnectionCount,
            uploadedBytes: previous.uploadedBytes, downloadedBytes: previous.downloadedBytes,
            sources: previous.sources, sampledAt: previous.sampledAt,
            message: "Clash 来源识别暂不可用；已观测明细保留，恢复时重建基线。\(error.localizedDescription)",
            day: previous.day, category: previous.category, capacityLimited: previous.capacityLimited)
    }

    func pauseMihomoSampling() {
        mihomoAccumulator.resetBaseline()
        clashAlertWindow.reset()
        let previous = mihomoProxy
        mihomoProxy = MihomoProxySnapshot(status: .paused,
            uploadedBytes: previous.uploadedBytes, downloadedBytes: previous.downloadedBytes,
            sources: previous.sources, sampledAt: previous.sampledAt,
            message: "Flow Quota 已暂停来源采集；这不代表 Clash 已暂停。",
            day: previous.day, category: previous.category, capacityLimited: previous.capacityLimited)
    }

    private func mihomoScope() -> String? {
        try? mihomoScope(path: observeNetwork(), at: Date())
    }

    private func mihomoScope(path: NetworkObservation, at date: Date) throws -> String {
        "\(try LocalDay.key(for: date, in: .current)):\(path.generation):\(path.state.rawValue)"
    }
}
