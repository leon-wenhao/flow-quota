import SwiftUI

struct AboutView: View {
    let state: AppState
    private var updater: AppUpdater { state.updater }

    private static let giteeTint = Color(red: 0.78, green: 0.11, blue: 0.14)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            heroCard
            projectLinksSection
            distributionSection
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    FlowQuotaAppIcon().frame(width: 68, height: 68)
                    identity
                    Spacer(minLength: 12)
                    checkUpdateButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 14) {
                        FlowQuotaAppIcon().frame(width: 60, height: 60)
                        identity
                    }
                    checkUpdateButton
                }
            }

            Divider()

            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    Text(updater.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let date = updater.lastCheck {
                    Text("上次检查：\(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }

            if showsUpdateAttention {
                updateAttentionCallout
            }
        }
        .flowQuotaCard(padding: 18)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                Text("Flow Quota")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(updater.currentVersion)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(FlowQuotaTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(FlowQuotaTheme.accent.opacity(0.12), in: Capsule())
                Text("macOS 提醒版")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.055), in: Capsule())
            }
            Text("看清 Mac 的流量去向，在用量达到阈值时及时提醒。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var checkUpdateButton: some View {
        Button {
            updater.check()
        } label: {
            HStack(spacing: 6) {
                if updater.checking {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                Text("检查更新")
            }
        }
        .settingsAction(prominent: true)
        .disabled(!updater.canCheck || state.busy)
    }

    private var statusDotColor: Color {
        if updater.errorMessage != nil || updater.needsRecovery { return .red }
        if updater.hasPendingInstall { return .orange }
        if updater.availableVersion != nil { return FlowQuotaTheme.accent }
        return Color.secondary.opacity(0.45)
    }

    private var showsUpdateAttention: Bool {
        updater.errorMessage != nil
            || (updater.hasPendingInstall && !updater.installing)
            || (updater.needsRecovery && !updater.installing)
    }

    private var updateAttentionCallout: some View {
        let tint: Color = (updater.errorMessage != nil || updater.needsRecovery) ? .red : .orange
        return VStack(alignment: .leading, spacing: 10) {
            if let error = updater.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(tint)
                        .padding(.top, 1)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            HStack(spacing: 8) {
                if updater.hasPendingInstall && !updater.installing {
                    Button("重试安装") { updater.prepareInstallation() }
                        .settingsAction()
                        .disabled(state.busy)
                }
                if updater.needsRecovery && !updater.installing {
                    Button("恢复更新前的采集状态") {
                        Task { await updater.recover(allowStale: true) }
                    }
                    .settingsAction()
                    .disabled(state.busy)

                    Button("保持暂停并清除恢复标记") {
                        Task { await updater.recover(discard: true) }
                    }
                    .settingsAction()
                    .disabled(state.busy)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.2), lineWidth: 0.8)
        )
    }

    private var projectLinksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("项目与反馈")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                projectLink("GitHub", subtitle: "源码与项目主页",
                            url: "https://github.com/leon-wenhao/flow-quota",
                            badgeFill: Color.primary.opacity(0.08)) {
                    GitHubMark()
                        .fill(Color.primary)
                        .frame(width: 20, height: 20)
                }
                projectLink("Gitee", subtitle: "国内源码镜像",
                            url: "https://gitee.com/Leon-wh/flow-quota",
                            badgeFill: Self.giteeTint.opacity(0.12)) {
                    GiteeMark()
                        .fill(Self.giteeTint, style: FillStyle(eoFill: true))
                        .frame(width: 20, height: 20)
                }
                projectLink("反馈问题", subtitle: "报告问题与提出建议",
                            url: "https://github.com/leon-wenhao/flow-quota/issues",
                            badgeFill: Color.blue.opacity(0.12)) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.blue)
                }
                projectLink("版本发布", subtitle: "安装包与更新说明",
                            url: "https://github.com/leon-wenhao/flow-quota/releases",
                            badgeFill: Color.teal.opacity(0.12)) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.teal)
                }
            }
        }
    }

    private func projectLink<Icon: View>(
        _ title: String,
        subtitle: String,
        url: String,
        badgeFill: Color,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        // Destinations are fixed public project URLs, never service- or user-supplied input.
        Link(destination: URL(string: url)!) {
            HStack(spacing: 12) {
                icon()
                    .frame(width: 34, height: 34)
                    .background(badgeFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(FlowQuotaTheme.cardFill, in: RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous)
                    .strokeBorder(FlowQuotaTheme.border, lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous))
        }
        .buttonStyle(FlowQuotaRowButtonStyle())
        .help(url)
    }

    private var distributionSection: some View {
        SettingsSection(title: "开源与分发", cardPadding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                infoRow(symbol: "curlybraces", tint: .purple, title: "MIT 开源许可",
                        detail: "开放源码，遵循 MIT 许可证协议。")
                Divider().padding(.leading, 50)
                infoRow(symbol: "checkmark.shield", tint: .orange, title: "签名与分发说明",
                        detail: "当前为 ad-hoc 签名，未经 Apple 公证。")
                Divider().padding(.leading, 50)
                infoRow(symbol: "lock.shield", tint: .teal, title: "本地数据留存",
                        detail: "统计数据保存在本机，仅保留当天；规则与偏好持续保留。")
            }
        }
    }

    private func infoRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
