import FlowQuotaCore
import SwiftUI
import UserNotifications

struct OverviewView: View {
    let state: AppState
    let openPreferences: (PreferencesNavigation.Page) -> Void
    var openApplication: ((ApplicationSnapshot) -> Void)? = nil
    @State private var showsNetworkPopover = false
    private var monitoring: MonitoringPresentation { MonitoringPresentation(state: state) }

    private var notificationTitle: String {
        guard state.notifications.available else { return "通知不可用" }
        switch state.notifications.status {
        case .authorized: return state.notifications.alerts == .disabled ? "通知已关闭" : "通知已开启"
        case .denied: return "通知已拒绝"
        case .notDetermined: return "通知未授权"
        case .provisional: return "临时通知"
        case nil: return "通知待读取"
        @unknown default: return "通知未知"
        }
    }

    private var warning: String? {
        state.overviewWarning
    }

    private var warningTargetPage: PreferencesNavigation.Page {
        if monitoring.showsFailureReason
            || state.categorySnapshot?.applicationError != nil
            || state.clashSourceFailure != nil {
            return .details
        }
        return .reminders
    }

    private var uploadBytes: Int64? {
        state.totalUsage.flatMap { _ in state.categoryInterfaceUsage?.uploadedBytes }
    }

    private var downloadBytes: Int64? {
        state.totalUsage.flatMap { _ in state.categoryInterfaceUsage?.downloadedBytes }
    }

    private var isActiveCategory: Bool {
        state.connected && state.snapshotIsCurrent
            && state.snapshot?.network.trafficCategory == state.selectedTrafficCategory
            && state.snapshot?.monitoring == .collecting
    }

    private var statusBadgeText: String {
        if !state.connected { return monitoring.title }
        guard state.snapshotIsCurrent else { return "数据已过期" }
        if state.snapshot?.monitoring == .paused { return "监控已暂停" }
        if monitoring.isStarting { return "正在启动监控…" }
        if isActiveCategory { return "\(state.networkName) · 计量中" }
        return "当前为\(state.networkName)"
    }

    private var statusDotColor: Color {
        if state.connected && !state.snapshotIsCurrent { return .orange }
        if monitoring.showsFailureReason { return .orange }
        if monitoring.isStarting { return .accentColor }
        if isActiveCategory { return .green }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !state.connected {
                disconnectedCard
            } else {
                connectedCard
            }

            if state.connected, let warning {
                Button { openPreferences(warningTargetPage) } label: {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(warning).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(warning)
            }
        }
        .onDisappear { showsNetworkPopover = false }
    }

    private var isConnecting: Bool {
        state.busy || state.manualRefreshing || (state.connectionError == nil && state.refreshing)
    }

    private var disconnectedCard: some View {
        VStack(spacing: 14) {
            if isConnecting {
                ProgressView()
                    .controlSize(.regular)
                Text(state.busy ? "正在启动监控服务…" : "正在连接监控服务…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                ZStack {
                    Circle()
                        .fill(FlowQuotaTheme.accent.opacity(0.12))
                        .frame(width: 52, height: 52)
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(FlowQuotaTheme.accent)
                }
                VStack(spacing: 4) {
                    Text("后台监控未启动")
                        .font(.subheadline.weight(.semibold))
                    Text("启动后即可实时统计手机热点与各应用流量")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button("启动监控服务", systemImage: "play.fill") {
                    state.enableAgent()
                }
                .settingsAction(prominent: true)
                .disabled(state.busy || state.quitRequested)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 176)
        .padding(20)
        .flowQuotaGlassInsetWell(cornerRadius: 16)
    }

    private var connectedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    if state.showsHotspotControl { showsNetworkPopover = true }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 7, height: 7)
                        Text(statusBadgeText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isActiveCategory ? .primary : .secondary)
                            .lineLimit(1)
                        if state.showsHotspotControl {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .flowQuotaGlassPill(tint: statusDotColor.opacity(0.16), interactive: state.showsHotspotControl)
                }
                .buttonStyle(.plain)
                .help(state.showsHotspotControl ? "点击切换手动热点标记" : (state.snapshotIsCurrent ? "当前连接自动归类为\(state.networkName)" : "服务数据已过期，请刷新"))
                .popover(isPresented: $showsNetworkPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Label("标记当前连接为热点", systemImage: "personalhotspot")
                                .font(.subheadline.weight(.medium))
                            Toggle("手动热点", isOn: Binding(
                                get: { state.hotspotMarked },
                                set: { state.setHotspotOverride($0) }
                            ))
                            .labelsHidden().toggleStyle(FlowQuotaToggleStyle()).fixedSize()
                            .disabled(!state.canConfigureNetwork)
                        }
                        if !state.networkUnavailableReason.isEmpty {
                            Text(state.networkUnavailableReason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                }
                Spacer(minLength: 8)
                SamplingControl(state: state)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(UsageFormatter.bytes(state.totalUsage))
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel("今日接口上传与下载总量：\(UsageFormatter.bytes(state.totalUsage))")
                HStack(spacing: 14) {
                    Label(UsageFormatter.bytes(uploadBytes), systemImage: "arrow.up")
                        .foregroundStyle(.secondary)
                    Label(UsageFormatter.bytes(downloadBytes), systemImage: "arrow.down")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.weight(.medium))
                .monospacedDigit()
            }
            .padding(.horizontal, 2)
            .help(state.interfaceMenuHelp)

            FlowQuotaGlassDivider()

            TopUsageListView(state: state) { application in
                if let openApplication { openApplication(application) }
                else { openPreferences(.applications) }
            }
            .padding(.horizontal, 2)

            statusPillsRow
        }
    }

    @ViewBuilder
    private var statusPillsRow: some View {
        let pills = HStack(spacing: 8) {
            Button {
                openPreferences(.general)
            } label: {
                Label(notificationTitle, systemImage: "bell")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(state.notifications.needsAttention ? .orange : Color.primary.opacity(0.75))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .contentShape(Capsule())
                    .flowQuotaGlassPill()
            }
            .buttonStyle(.plain)
            .help("前往通用设置管理本地通知")

            Button { openPreferences(.history) } label: {
                let alertCount = state.categorySnapshot?.trafficAlertTotalCount ?? state.categoryEvents.count
                Label(state.connected && state.snapshotIsCurrent && state.categorySnapshot?.trafficAlertError == nil
                      ? "预警 · \(alertCount)" : "预警未知",
                      systemImage: "clock.arrow.circlepath")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .contentShape(Capsule())
                    .flowQuotaGlassPill()
            }
            .buttonStyle(.plain)
            .help("查看当天预警记录")
        }
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) { pills }
        } else {
            pills
        }
    }
}
