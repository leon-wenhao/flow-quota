import SwiftUI

struct UsageDetailsView: View {
    let state: AppState
    @Environment(\.openLiveConnections) private var openConnections

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text("流量诊断").flowQuotaPageTitle()
                Spacer()
                if state.connected {
                    Button("实时连接", systemImage: "point.3.connected.trianglepath.dotted") {
                        openConnections?()
                    }
                    .settingsAction()
                    .disabled(openConnections == nil)
                    .help("查看当前正在联网的进程与域名")
                }
            }
            if !state.connected {
                FlowQuotaEmptyState.disconnected(state: state)
            } else {
                if !state.snapshotIsCurrent {
                    Label("数据已过期，请点击右上角刷新按钮同步最新数据。", systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(.orange)
                }
                if MonitoringPresentation(state: state).showsFailureReason, let message = state.snapshot?.message {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
                if let failure = state.categorySnapshot?.applicationError {
                    Text(failure).font(.caption).foregroundStyle(.orange)
                }
                DailyTrafficOverview(state: state)
            }
        }
    }
}
