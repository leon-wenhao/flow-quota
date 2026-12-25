import FlowQuotaCore
import SwiftUI

struct TrafficAlertHistoryView: View {
    let state: AppState
    var highlightedAlertID: String? = nil
    @State private var showAll = false
    @State private var loaded: [TrafficAlertEvent] = []
    @State private var loading = false
    @State private var loadedDay: String?
    @State private var showsStatus = false

    private var events: [TrafficAlertEvent] {
        guard showAll else { return Array(state.categoryEvents.prefix(10)) }
        let currentDay = AppState.localDay()
        var merged = Dictionary(uniqueKeysWithValues: (loadedDay == currentDay ? loaded : []).map { ($0.id, $0) })
        for event in state.categoryEvents { merged[event.id] = event }
        return merged.values.sorted {
            $0.occurredAt == $1.occurredAt ? $0.id > $1.id : $0.occurredAt > $1.occurredAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !state.connected || !state.snapshotIsCurrent {
                unavailableState
            } else {
                if let warning = state.trafficAlertWarning {
                    Label { Text(warning).textSelection(.enabled) } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                TrafficAlertHistoryTable(events: events, loadDetails: { try await state.loadTrafficAlertDetails($0) },
                    unavailableReason: state.categorySnapshot?.trafficAlertError,
                    highlightedAlertID: highlightedAlertID)
            }
        }
        .onAppear { ensureHighlightedAlertVisible() }
        .onChange(of: highlightedAlertID) { _, _ in ensureHighlightedAlertVisible() }
    }

    private func ensureHighlightedAlertVisible() {
        guard let highlightedAlertID, !highlightedAlertID.isEmpty,
              state.connected, state.snapshotIsCurrent,
              !showAll, !events.contains(where: { $0.id == highlightedAlertID }) else { return }
        loadAll()
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("预警记录").flowQuotaPageTitle()
            Spacer()
            Button { showsStatus = true } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(FlowQuotaIconButtonStyle())
            .accessibilityLabel("预警状态与说明")
            .help("预警状态与说明")
            .popover(isPresented: $showsStatus) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("预警状态").font(.headline)
                        Text(state.connected && state.snapshotIsCurrent ? state.categoryAlertMessage
                             : "服务未连接或快照过期，当前预警状态无法确认。")
                            .font(.caption).textSelection(.enabled)
                        Text("这里显示当前预警运行状态；下方表格保存今天已触发的记录。点击整条记录可查看完整来源和流量诊断。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(16).frame(width: 320, alignment: .leading)
                }
            if showAll {
                Button("收起记录") { showAll = false }
                    .settingsAction()
            }
            Button {
                loadAll()
            } label: {
                HStack(spacing: 5) {
                    if loading {
                        ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                    } else {
                        Image(systemName: showAll ? "arrow.clockwise" : "list.bullet")
                    }
                    Text(showAll ? "刷新记录" : "查看全部")
                }
            }
            .settingsAction()
            .disabled(loading || !state.connected || !state.snapshotIsCurrent)
            .accessibilityLabel(showAll ? "刷新当天全部记录" : "加载当天全部记录")
        }
    }

    @ViewBuilder private var unavailableState: some View {
        if !state.connected {
            FlowQuotaEmptyState.disconnected(state: state)
        } else {
            FlowQuotaEmptyState(
                symbol: "clock.arrow.circlepath",
                tint: .secondary,
                title: "数据已过期",
                description: "点击右上角刷新按钮后查看当天预警记录。"
            )
        }
    }

    private func loadAll() {
        guard !loading else { return }
        let category = state.selectedTrafficCategory
        loading = true
        Task { @MainActor in
            defer { loading = false }
            do {
                let result = try await state.loadTodayTrafficAlerts()
                guard state.selectedTrafficCategory == category else { return }
                loaded = result
                loadedDay = AppState.localDay()
                showAll = true
            } catch is CancellationError {
                // Switching category or closing the view cancels the fetch quietly.
            } catch {
                guard state.selectedTrafficCategory == category else { return }
                state.reportError("无法读取当天记录：\(error.localizedDescription)")
            }
        }
    }
}
