import SwiftUI

struct SetupView: View {
    let state: AppState
    let continueToOverview: () -> Void
    var openGeneral: (() -> Void)? = nil

    private var monitoring: MonitoringPresentation { MonitoringPresentation(state: state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            introBanner
            checklistCard
            footer
        }
    }

    private var introBanner: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "personalhotspot")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(FlowQuotaTheme.accent)
                .frame(width: 44, height: 44)
                .background(
                    FlowQuotaTheme.accent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 8) {
                Text("快速上手")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    featurePill("热点 / 常规分算", symbol: "wifi", tint: .orange)
                    featurePill("Clash 代理拆分", symbol: "point.3.connected.trianglepath.dotted", tint: .teal)
                    featurePill("仅提醒不断网", symbol: "bell.badge", tint: .blue)
                }
            }
            Spacer(minLength: 0)
        }
        .flowQuotaCard(padding: 16)
    }

    private func featurePill(_ title: String, symbol: String, tint: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.11), in: Capsule())
    }

    private var checklistCard: some View {
        SettingsSection(title: "就绪检查", cardPadding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    iconBadge(systemName: "waveform.path", tint: monitoring.statusColor)
                    Text("流量监控")
                        .font(.subheadline.weight(.medium))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(monitoring.statusColor)
                            .frame(width: 7, height: 7)
                        Text(monitoring.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(monitoring.statusColor.opacity(0.1), in: Capsule())
                    Spacer(minLength: 8)
                    SamplingControl(state: state)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider().padding(.leading, 52)

                HStack(spacing: 12) {
                    iconBadge(systemName: "bell.badge", tint: .blue)
                    NotificationPermissionView(permission: state.notifications)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if let openGeneral {
                    Divider().padding(.leading, 52)

                    HStack(spacing: 12) {
                        iconBadge(systemName: "power", tint: .indigo)
                        Text("开机启动")
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 8)
                        Button("前往通用设置", action: openGeneral)
                            .flowQuotaTextAction(emphasized: true)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func iconBadge(systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 26, height: 26)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            Label("纯本机统计", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("开始使用", systemImage: "arrow.right") { continueToOverview() }
                .settingsAction(prominent: true)
        }
        .padding(.top, 4)
    }
}
