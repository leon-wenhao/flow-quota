import SwiftUI

struct SetupView: View {
    let state: AppState
    let continueToOverview: () -> Void
    var openGeneral: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            introBanner
            stepList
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
            VStack(alignment: .leading, spacing: 3) {
                Text("快速上手")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("监控手机热点流量去向，超额前及时提醒。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .flowQuotaCard(padding: 16)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepCard(
                number: "1",
                tint: .orange,
                title: "自动区分热点与常规网络",
                detail: "自动分开统计热点与常规 Wi‑Fi，菜单栏顶部可手动切换。"
            )

            stepCard(
                number: "2",
                tint: .teal,
                title: "开启流量监控",
                detail: "开启后实时统计本机及各应用流量（支持 Clash Verge 代理拆分）。"
            ) {
                MonitoringBanner(state: state)
            }

            stepCard(
                number: "3",
                tint: .blue,
                title: "开启提醒通知",
                detail: "达到阈值时系统弹窗提醒，仅提醒不强行断网。"
            ) {
                NotificationPermissionView(permission: state.notifications)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(FlowQuotaTheme.border, lineWidth: 0.8)
                    )
            }

            stepCard(
                number: "4",
                tint: .indigo,
                title: "按需开启开机启动",
                detail: "在「通用设置」中可配置开机自启。",
                actionTitle: openGeneral == nil ? nil : "前往通用设置",
                action: openGeneral
            )
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            Label("纯本机统计，不上传任何数据", systemImage: "lock.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("开始使用", systemImage: "arrow.right") { continueToOverview() }
                .settingsAction(prominent: true)
        }
        .padding(.top, 4)
    }

    private func stepCard(
        number: String,
        tint: Color,
        title: String,
        detail: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        stepCardLayout(
            number: number,
            tint: tint,
            title: title,
            detail: detail,
            actionTitle: actionTitle,
            action: action,
            body: { EmptyView() }
        )
    }

    private func stepCard<Body: View>(
        number: String,
        tint: Color,
        title: String,
        detail: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        @ViewBuilder body: () -> Body
    ) -> some View {
        stepCardLayout(
            number: number,
            tint: tint,
            title: title,
            detail: detail,
            actionTitle: actionTitle,
            action: action,
            body: body
        )
    }

    private func stepCardLayout<Body: View>(
        number: String,
        tint: Color,
        title: String,
        detail: String,
        actionTitle: String?,
        action: (() -> Void)?,
        @ViewBuilder body: () -> Body
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Text(number)
                    .font(.footnote.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.13), in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        if let actionTitle, let action {
                            Button(actionTitle, action: action)
                                .flowQuotaTextAction(emphasized: true)
                                .controlSize(.small)
                        }
                    }
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if Body.self != EmptyView.self {
                body()
                    .padding(.leading, 34)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .flowQuotaCard(padding: 14)
    }
}
