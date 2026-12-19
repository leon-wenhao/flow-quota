import Foundation
import FlowQuotaCore
import FlowQuotaPlatform
import Observation

/// Owned only by the open diagnostic surface. Closing it cancels refresh and clears sensitive metadata.
@MainActor @Observable
final class LiveConnectionsModel {
    private(set) var snapshot: LiveConnectionSnapshot?
    private(set) var groups: [LiveConnectionBatch.Source: LiveConnectionGrouping] = [:]
    private(set) var recentDeltas: [LiveConnectionBatch.Source: [String: Int64]] = [:]
    private(set) var reading = false
    private(set) var error: String?
    var autoRefresh = false
    @ObservationIgnored private var requestID: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var previousGroupTotals: [LiveConnectionBatch.Source: [String: Int64]] = [:]

    func delta(for source: LiveConnectionBatch.Source, groupID: String) -> Int64 {
        recentDeltas[source]?[groupID] ?? 0
    }

    func read(state: AppState, preserveExisting: Bool = false) {
        guard !reading else { return }
        if !preserveExisting {
            clearDataOnly(state: state)
        }
        guard state.connected, state.snapshotIsCurrent,
              state.snapshot?.monitoring == .collecting,
              state.snapshot?.network.trafficCategory == state.selectedTrafficCategory else {
            clear(state: state)
            error = "请在监控开启且处于当前所选网络时查看实时连接。"
            return
        }
        let id = UUID()
        let client = state.client
        let category = state.selectedTrafficCategory
        let networkGeneration = state.snapshot?.networkGeneration
        requestID = id
        reading = true
        error = nil
        task = Task { [weak self] in
            do {
                let result = try await client.fetchLiveConnections(id: id, category: category)
                try Task.checkCancellation()
                guard self?.requestID == id else { return }
                guard state.connected, state.snapshotIsCurrent, state.snapshot?.monitoring == .collecting,
                      state.selectedTrafficCategory == category,
                      state.snapshot?.network.trafficCategory == category,
                      state.snapshot?.networkGeneration == networkGeneration,
                      networkGeneration == nil || result.networkGeneration == networkGeneration,
                      result.category == category, result.day == AppState.localDay(),
                      (-1...5).contains(Date().timeIntervalSince(result.capturedAt)) else {
                    self?.requestID = nil
                    self?.clear(state: state)
                    self?.error = "网络、日期或监控状态已变化，请重新读取。"
                    return
                }
                try result.validate()
                let nextGroups = Dictionary(uniqueKeysWithValues: result.batches.map { ($0.source, LiveConnectionGrouping(batch: $0)) })
                self?.updateDeltas(nextGroups: nextGroups)
                self?.groups = nextGroups
                self?.snapshot = result
            } catch is CancellationError {
                // The closing surface owns cancellation and clearing.
            } catch {
                if self?.requestID == id { self?.error = error.localizedDescription }
            }
            if self?.requestID == id {
                self?.reading = false
                self?.requestID = nil
                self?.task = nil
            }
        }
    }

    func waitForCurrentRead() async {
        await task?.value
    }

    func readAndWait(state: AppState, preserveExisting: Bool = false) async {
        read(state: state, preserveExisting: preserveExisting)
        await task?.value
    }

    func clear(state: AppState) {
        autoRefresh = false
        clearDataOnly(state: state)
    }

    private func clearDataOnly(state: AppState) {
        let client = state.client
        task?.cancel()
        task = nil
        if let id = requestID {
            Task {
                do { try await client.cancelLiveConnections(id: id) }
                catch { state.reportError("取消连接读取失败：\(error.localizedDescription)") }
            }
        }
        requestID = nil
        snapshot = nil
        groups = [:]
        recentDeltas = [:]
        previousGroupTotals = [:]
        reading = false
        error = nil
    }

    private func updateDeltas(nextGroups: [LiveConnectionBatch.Source: LiveConnectionGrouping]) {
        var nextDeltas: [LiveConnectionBatch.Source: [String: Int64]] = [:]
        var nextTotals: [LiveConnectionBatch.Source: [String: Int64]] = [:]
        for (source, grouping) in nextGroups {
            let previous = previousGroupTotals[source] ?? [:]
            var sourceDeltas: [String: Int64] = [:]
            var sourceTotals: [String: Int64] = [:]
            for group in grouping.primary + grouping.system {
                guard let total = group.totals.total else { continue }
                sourceTotals[group.id] = total
                if let old = previous[group.id], total > old {
                    sourceDeltas[group.id] = total - old
                }
            }
            nextDeltas[source] = sourceDeltas
            nextTotals[source] = sourceTotals
        }
        recentDeltas = nextDeltas
        previousGroupTotals = nextTotals
    }
}
