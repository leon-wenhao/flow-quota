import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let state: AppState
    @AppStorage("showMenuBarUsage") private var showMenuBarUsage = true
    @AppStorage(UsageRefreshPreference.key) private var usageRefreshSeconds = UsageRefreshPreference.defaultSeconds
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginBusy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MonitoringBanner(state: state)
            SettingsSection(title: "显示与刷新") {
                VStack(alignment: .leading, spacing: 12) {
                    AppearanceSettingsView()
                    Divider()
                    HStack {
                        Text("菜单栏显示用量").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        Toggle("菜单栏显示用量", isOn: $showMenuBarUsage)
                            .labelsHidden().toggleStyle(FlowQuotaToggleStyle()).fixedSize()
                    }
                    .padding(.vertical, 3)
                    .help("关闭后菜单栏仅显示图标")
                    Divider()
                    usageRefreshSetting
                }
            }
            SettingsSection(title: "系统与通知") {
                VStack(alignment: .leading, spacing: 12) {
                    loginItem
                    Divider()
                    NotificationPermissionView(permission: state.notifications, compactLabel: true)
                }
            }
            networkClassification
            UpdateSettingsView(state: state)
            serviceTools
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private var displayedRefreshSeconds: Int {
        UsageRefreshPreference.allowedSeconds.contains(usageRefreshSeconds)
            ? usageRefreshSeconds : UsageRefreshPreference.defaultSeconds
    }

    private var usageRefreshSetting: some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowQuotaStepper(title: "用量刷新间隔", suffix: "秒", value: Binding(
                get: { displayedRefreshSeconds },
                set: { usageRefreshSeconds = $0 }
            ), range: UsageRefreshPreference.allowedSeconds.first!...UsageRefreshPreference.allowedSeconds.last!,
            layout: .inline)
            .accessibilityLabel("用量刷新间隔")
        }
    }

    private var loginItem: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("开机启动")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle("开机启动", isOn: Binding(
                    get: { loginStatus == .enabled },
                    set: { changeLoginStatus(enabled: $0) }
                ))
                .labelsHidden().toggleStyle(FlowQuotaToggleStyle()).fixedSize()
            }
            .padding(.vertical, 3)
            .disabled(!canChangeLoginStatus)
            if loginStatus == .requiresApproval || loginStatus == .notFound {
                Label(loginStatus == .requiresApproval ? "等待系统批准" : "系统未找到应用", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
                Button("前往设置") { SMAppService.openSystemSettingsLoginItems() }
                    .settingsAction()
            }
            if !isAppBundle {
                Text("请运行完整 app 以配置开机启动。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var networkClassification: some View {
        DisclosureGroup("当前网络标记") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text("当前网络")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Label(state.networkName, systemImage: "network")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .help(state.networkDetail)
                }
                if state.showsHotspotControl {
                    Divider()
                    HStack(spacing: 12) {
                        Text("手动标记为热点")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Toggle("手动标记为热点", isOn: Binding(
                            get: { state.hotspotMarked },
                            set: { state.setHotspotOverride($0) }
                        ))
                        .labelsHidden().toggleStyle(FlowQuotaToggleStyle()).fixedSize()
                        .disabled(!state.canConfigureNetwork)
                        .help(state.networkDetail)
                    }
                    if !state.networkUnavailableReason.isEmpty {
                        Text(state.networkUnavailableReason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .disclosureGroupStyle(FullRowDisclosureStyle(card: true))
    }

    private var serviceTools: some View {
        DisclosureGroup("服务与诊断") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text("后台服务状态")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("刷新服务状态", systemImage: "arrow.clockwise") {
                        state.refreshOnce()
                        loginStatus = SMAppService.mainApp.status
                    }
                    .settingsAction()
                    .disabled(state.busy || state.manualRefreshing)
                }
                Divider()
                HStack(spacing: 12) {
                    Text("登录项与后台权限")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("系统登录项设置", systemImage: "arrow.up.forward.app") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .settingsAction()
                }
                if Bundle.main.object(forInfoDictionaryKey: "FlowQuotaDevelopmentBuild") as? Bool == true {
                    Divider()
                    HStack(spacing: 12) {
                        Text("开发服务注册")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("修复开发服务", systemImage: "wrench.and.screwdriver") { state.repairDevelopmentAgent() }
                            .settingsAction()
                            .disabled(state.busy)
                    }
                }
            }
        }
        .disclosureGroupStyle(FullRowDisclosureStyle(card: true))
    }

    private var isAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    private var canChangeLoginStatus: Bool {
        isAppBundle && !loginBusy && (loginStatus == .enabled || loginStatus == .notRegistered)
    }

    private func changeLoginStatus(enabled: Bool) {
        guard canChangeLoginStatus, enabled != (loginStatus == .enabled) else { return }
        loginBusy = true
        state.clearMessages()
        Task { @MainActor in
            defer { loginBusy = false; loginStatus = SMAppService.mainApp.status }
            do {
                // The switch reflects system confirmation, never a locally saved promise.
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch { state.reportError("无法更改开机启动：\(error.localizedDescription)") }
        }
    }
}
