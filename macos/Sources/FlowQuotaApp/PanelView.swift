import AppKit
import FlowQuotaCore
import SwiftUI

/// The menu bar is a quick glance surface; detailed workflows use the native window.
struct PanelView: View {
    let state: AppState
    let openPreferences: (PreferencesNavigation.Page) -> Void
    var openApplication: ((ApplicationSnapshot) -> Void)? = nil
    @AppStorage("hasReadLocalSetup") private var hasReadLocalSetup = false
    @AppStorage("hasShownInstallationGuide") private var hasShownInstallationGuide = false
    @State private var showInstallationGuide = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FlowQuotaAppIcon().frame(width: 28, height: 28)
                Text("Flow Quota").font(.headline)
                Spacer()
                headerActions
            }
            .padding(16)
            if state.connected {
                TrafficCategorySelection(state: state, glassStyle: true)
                    .padding(.horizontal, 16).padding(.bottom, 12)
            }
            OverviewView(state: state, openPreferences: openPreferences, openApplication: openApplication)
                .padding(.horizontal, 16).padding(.bottom, 12)
            FlowQuotaGlassDivider()
            let feedback = ServiceFeedbackPresentation(state: state)
            VStack(spacing: 6) {
                if state.updater.availableVersion != nil {
                    Button { openPreferences(.about) } label: {
                        Label("有新版本，查看更新", systemImage: "arrow.down.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .settingsAction(prominent: true)
                }
                if feedback.working || (state.connected ? feedback.hasError : state.errorMessage != nil) {
                    ServiceFeedback(state: state)
                }
                HStack(spacing: 10) {
                    if state.connected {
                        Button { openPreferences(.applications) } label: {
                            Label("应用用量", systemImage: "square.grid.2x2")
                        }
                        .flowQuotaTextAction().controlSize(.small)
                        Button { openPreferences(.charts) } label: {
                            Label("用量图表", systemImage: "chart.pie")
                        }
                        .flowQuotaTextAction().controlSize(.small)
                    }
                    Spacer()
                    Button(state.connected ? "退出并停止监控" : "退出") { state.requestQuit() }
                        .flowQuotaTextAction().controlSize(.small).foregroundStyle(.secondary)
                        .fixedSize().disabled(state.busy)
                }
                .frame(height: 22)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .frame(width: 360)
        .flowQuotaGlassPopoverSurface()
        .onAppear {
            guard !hasShownInstallationGuide, !InstallationLocation.isInApplications else { return }
            hasShownInstallationGuide = true
            showInstallationGuide = true
        }
        .alert("请先完成 Flow Quota 安装", isPresented: $showInstallationGuide) {
            Button("打开 Applications 文件夹") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
            }
            Button("知道了", role: .cancel) {}
        } message: {
            Text("请将 Flow Quota.app 拖到 Applications 文件夹后再打开。若被系统拦截，请到系统设置 → 隐私与安全性中选择“仍要打开”。")
        }
    }

    @ViewBuilder
    private var headerActions: some View {
        let buttons = HStack(spacing: 8) {
            if state.connected {
                Button { state.refreshOnce() } label: {
                    ZStack {
                        if state.manualRefreshing { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .frame(width: 20, height: 20)
                }
                .buttonStyle(FlowQuotaGlassIconButtonStyle()).disabled(state.busy || state.manualRefreshing)
                .accessibilityLabel("刷新服务状态").help("刷新服务状态")
            }
            Button { openPreferences(.general) } label: { Image(systemName: "gearshape") }
                .buttonStyle(FlowQuotaGlassIconButtonStyle(emphasized: true)).accessibilityLabel("偏好设置").help("偏好设置")
        }
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) { buttons }
        } else {
            buttons
        }
    }
}
