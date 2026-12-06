import SwiftUI

/// Unified native empty/disconnected state card with a soft tinted icon badge
/// and optional primary action, avoiding bare system placeholders.
struct FlowQuotaEmptyState: View {
    let symbol: String
    var tint: Color = FlowQuotaTheme.accent
    let title: String
    let description: String
    var loading = false
    var actionTitle: String? = nil
    var actionSymbol: String? = nil
    var actionProminent = true
    var actionDisabled = false
    var inCard = true
    var minHeight: CGFloat = 210
    var action: (() -> Void)? = nil

    var body: some View {
        let content = VStack(spacing: 14) {
            if loading {
                ProgressView()
                    .controlSize(.regular)
            } else {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.12))
                        .frame(width: 48, height: 48)
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            VStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            if let actionTitle, let action {
                if let actionSymbol {
                    Button(actionTitle, systemImage: actionSymbol, action: action)
                        .settingsAction(prominent: actionProminent)
                        .disabled(actionDisabled)
                } else {
                    Button(actionTitle, action: action)
                        .settingsAction(prominent: actionProminent)
                        .disabled(actionDisabled)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .padding(24)

        if inCard {
            content.flowQuotaCard(padding: 0)
        } else {
            content
        }
    }

    @MainActor static func disconnected(state: AppState, inCard: Bool = true, minHeight: CGFloat = 210) -> FlowQuotaEmptyState {
        let connecting = state.busy || state.manualRefreshing || (state.connectionError == nil && state.refreshing)
        if connecting {
            return FlowQuotaEmptyState(
                symbol: "antenna.radiowaves.left.and.right",
                title: state.busy ? "正在启动监控服务…" : "正在连接监控服务…",
                description: "正在同步本机网络状态与今日流量统计。",
                loading: true,
                inCard: inCard,
                minHeight: minHeight
            )
        }
        return FlowQuotaEmptyState(
            symbol: "antenna.radiowaves.left.and.right",
            tint: FlowQuotaTheme.accent,
            title: "后台监控未启动",
            description: "启动监控服务后，即可实时统计手机热点与各应用流量。",
            actionTitle: "启动监控服务",
            actionSymbol: "play.fill",
            actionProminent: true,
            actionDisabled: state.busy || state.quitRequested,
            inCard: inCard,
            minHeight: minHeight,
            action: { state.enableAgent() }
        )
    }
}
