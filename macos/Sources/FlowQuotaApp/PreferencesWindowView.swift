import SwiftUI

struct PreferencesWindowView: View {
    let state: AppState
    let navigation: PreferencesNavigation
    @State private var connectionsModel = LiveConnectionsModel()
    @AppStorage("hasReadLocalSetup") private var hasReadLocalSetup = false

    var body: some View {
        HStack(spacing: 0) {
            PreferencesSidebar(navigation: navigation, version: state.updater.currentVersion)
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transaction { $0.animation = nil }
                Divider()
                ServiceFeedback(state: state).padding(.horizontal, 20).padding(.vertical, 8)
            }
        }
        .frame(minWidth: 820, minHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .appAppearance()
        .environment(\.openLiveConnections, { navigation.showsLiveConnections = true })
        .sheet(isPresented: Binding(get: { navigation.showsLiveConnections },
                                    set: { navigation.showsLiveConnections = $0 }),
               onDismiss: { connectionsModel.clear(state: state) }) {
            LiveConnectionsView(state: state, model: connectionsModel)
        }
        .onChange(of: navigation.showsLiveConnections) { _, shown in
            if !shown { connectionsModel.clear(state: state) }
        }
        .disclosureGroupStyle(FullRowDisclosureStyle())
        .onChange(of: state.selectedTrafficCategory) { _, newCategory in
            if navigation.applicationCategory != newCategory {
                navigation.application = nil
                navigation.applicationCategory = nil
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            if navigation.page != .general && navigation.page != .help && navigation.page != .about {
                TrafficCategorySelection(state: state)
                    .frame(maxWidth: .infinity)
            } else {
                Text(navigation.page.title).font(.headline)
            }
            Spacer(minLength: 0)
            Button { state.refreshOnce() } label: {
                ZStack {
                    if state.manualRefreshing { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .frame(width: 20, height: 20)
            }
            .buttonStyle(FlowQuotaIconButtonStyle()).disabled(state.busy || state.manualRefreshing)
            .accessibilityLabel("刷新服务状态").help("刷新服务状态")
        }
        .padding(.horizontal, 22).frame(height: 58)
    }

    @ViewBuilder private var content: some View {
        if navigation.page == .applications && navigation.application == nil {
            ApplicationListView(state: state) {
                navigation.application = $0
                navigation.applicationCategory = state.selectedTrafficCategory
            }
                .id(state.selectedTrafficCategory).padding(20)
        } else {
            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        pageContent
                    }
                    .frame(maxWidth: 1040, alignment: .leading)
                    .padding(20).frame(maxWidth: .infinity, alignment: .top)
                }
                .environment(\.chartTooltipViewport, viewport.frame(in: .global))
                .id(navigation.page)
            }
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch navigation.page {
        case .applications:
            if let application = navigation.application {
                Button("返回应用列表", systemImage: "chevron.left") { navigation.application = nil }
                    .flowQuotaTextAction()
                QuotaEditor(application: application, state: state) { navigation.application = nil }
                    .id("\(state.selectedTrafficCategory.rawValue):\(application.id)")
            }
        case .charts: UsageDashboardView(state: state).id(state.selectedTrafficCategory)
        case .details:
            UsageDetailsView(state: state)
            if state.connected {
                TrafficMeasurementDetailsView(state: state) { app in
                    navigation.select(.applications)
                    navigation.application = app
                    navigation.applicationCategory = state.selectedTrafficCategory
                }
                DisclosureGroup("采集状态与网络说明") {
                    VStack(alignment: .leading, spacing: 10) {
                        MonitoringBanner(state: state)
                        Text(state.networkDetail).font(.caption).foregroundStyle(.secondary)
                        if let proxy = state.categoryMihomoProxy { MihomoProxyCard(proxy: proxy) }
                    }
                }
                .disclosureGroupStyle(FullRowDisclosureStyle(card: true))
            }
        case .reminders: ReminderSettingsView(state: state).id(state.selectedTrafficCategory)
        case .history: TrafficAlertHistoryView(state: state, highlightedAlertID: navigation.highlightedAlertID).id(state.selectedTrafficCategory)
        case .general: SettingsView(state: state)
        case .about: AboutView(state: state)
        case .help:
            SetupView(
                state: state,
                continueToOverview: {
                    hasReadLocalSetup = true
                    navigation.select(.applications)
                },
                openGeneral: {
                    navigation.select(.general)
                }
            )
        }
    }
}
