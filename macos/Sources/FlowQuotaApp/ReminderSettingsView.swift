import SwiftUI

struct ReminderSettingsView: View {
    let state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("预警设置").flowQuotaPageTitle()
            if state.notifications.needsAttention {
                notificationNoticeBanner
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
        .task { await state.notifications.refresh() }
    }

    private var notificationNoticeBanner: some View {
        NotificationPermissionView(permission: state.notifications)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
            )
    }
}
