import SwiftUI

struct ReminderSettingsView: View {
    let state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("预警设置").flowQuotaPageTitle()
            SettingsSection(title: "系统通知") {
                NotificationPermissionView(permission: state.notifications)
            }
            if let policy = state.categoryPolicy {
                TrafficAlertSettingsView(state: state, policy: policy)
            } else if !state.connected {
                FlowQuotaEmptyState.disconnected(state: state)
            } else {
                FlowQuotaEmptyState(
                    symbol: "bell.badge",
                    tint: .secondary,
                    title: "预警配置尚未就绪",
                    description: "请点击右上角刷新按钮同步当前预警配置。"
                )
            }
            if let warning = state.trafficAlertWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
        }
    }
}
