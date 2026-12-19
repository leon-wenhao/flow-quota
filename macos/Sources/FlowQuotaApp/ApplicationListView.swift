import FlowQuotaCore
import SwiftUI

struct ApplicationListView: View {
    let state: AppState
    let edit: (ApplicationSnapshot) -> Void
    @State private var order = ApplicationListOrder()
    @State private var searchText = ""
    @State private var showsDiagnosticPopover = false
    @Environment(\.openLiveConnections) private var openConnections

    private var diagnosticMessages: [String] {
        [
            state.categorySnapshot?.applicationError,
            state.trafficBreakdownError.map { "来源核对失败：\($0)" },
            state.clashSourceFailure
        ].compactMap { $0 }
    }

    private func filteredItems(from allItems: [ApplicationUsageItem]) -> [ApplicationUsageItem] {
        let ordered = order.ordered(allItems)
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return ordered }
        return ordered.filter { item in
            switch item {
            case .application(let app, _):
                return SystemProcessClassification(identity: app.identity).displayName.localizedCaseInsensitiveContains(keyword)
                    || app.identity.key.localizedCaseInsensitiveContains(keyword)
            case .applicationEvidence(let source):
                return source.name.localizedCaseInsensitiveContains(keyword)
            case .clash(let source, _):
                return source.displayName.localizedCaseInsensitiveContains(keyword)
            case .unidentified(let source):
                return source.name.localizedCaseInsensitiveContains(keyword)
            }
        }
    }

    var body: some View {
        let allItems = state.applicationUsageItems
        let visibleItems = filteredItems(from: allItems)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("应用用量").flowQuotaPageTitle()
                Text("\(allItems.count)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                if !diagnosticMessages.isEmpty {
                    Button { showsDiagnosticPopover = true } label: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .help("查看采集或来源提示")
                    .popover(isPresented: $showsDiagnosticPopover) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("采集与来源提示").font(.headline)
                            ForEach(diagnosticMessages, id: \.self) { message in
                                Text(message).font(.caption).foregroundStyle(.secondary)
                            }
                            if let notice = state.trafficBreakdownNotice {
                                Text(notice).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(14)
                        .frame(width: 320, alignment: .leading)
                    }
                }
                Spacer()
                if state.connected {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("搜索应用或域名", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.caption)
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(width: 170, height: 26)
                    .background(FlowQuotaTheme.inputFill.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(FlowQuotaTheme.border, lineWidth: 0.8)
                    )
                    Button("实时连接", systemImage: "point.3.connected.trianglepath.dotted") {
                        openConnections?()
                    }
                    .flowQuotaTextAction().font(.caption).foregroundStyle(.secondary)
                    .disabled(openConnections == nil)
                    .help("查看当前正在联网的进程与域名")
                    Button("按用量排序", systemImage: "arrow.down") { order.sortByUsage(allItems) }
                        .flowQuotaTextAction().font(.caption).foregroundStyle(.secondary)
                        .help("按当前用量重新排序；后台刷新保留应用位置")
                }
            }
            .padding(.bottom, 12)
            if !state.connected {
                FlowQuotaEmptyState.disconnected(state: state, minHeight: 260)
                Spacer(minLength: 0)
            } else {
                DailyTrafficOverview(state: state)
                if visibleItems.isEmpty {
                    emptyState
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visibleItems) { item in
                                switch item {
                                case .application(let application, let details):
                                    ApplicationRow(
                                        application: application,
                                        details: details,
                                        totalInterfaceBytes: state.totalUsage,
                                        thresholdUsage: state.knownUsage(application)
                                    ) { edit(application) }
                                case .applicationEvidence(let source):
                                    ApplicationEvidenceRow(source: source, totalInterfaceBytes: state.totalUsage)
                                case .clash(let source, let usage):
                                    ClashSourceRow(
                                        source: source,
                                        usage: usage,
                                        totalInterfaceBytes: state.totalUsage,
                                        status: state.categoryMihomoProxy?.status ?? .unavailable
                                    )
                                case .unidentified(let source):
                                    UnidentifiedTrafficRow(source: source, totalInterfaceBytes: state.totalUsage)
                                }
                                Divider().opacity(0.6)
                            }
                        }
                    }
                    .accessibilityLabel("应用用量列表")
                }
            }
        }
        .onAppear { order.reconcile(allItems) }
        .onChange(of: allItems.map(\.id)) { _, _ in order.reconcile(allItems) }
        // Polling updates values without implicit row movement or transition animations.
        .transaction { $0.animation = nil }
    }

    @ViewBuilder private var emptyState: some View {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !state.snapshotIsCurrent {
            FlowQuotaEmptyState(
                symbol: "clock.arrow.circlepath",
                tint: .orange,
                title: "数据已过期",
                description: "服务快照已过期，点击刷新以同步最新流量数据。",
                actionTitle: "刷新状态",
                actionSymbol: "arrow.clockwise",
                actionDisabled: state.busy || state.manualRefreshing
            ) { state.refreshOnce() }
        } else if !keyword.isEmpty {
            FlowQuotaEmptyState(
                symbol: "magnifyingglass",
                tint: .secondary,
                title: "未找到匹配项",
                description: "没有包含「\(keyword)」的应用或域名。",
                actionTitle: "清空搜索",
                actionProminent: false
            ) { searchText = "" }
        } else if state.snapshot?.monitoring == .paused {
            FlowQuotaEmptyState(
                symbol: "pause.circle",
                tint: .orange,
                title: "流量监控已暂停",
                description: "恢复监控后，将实时统计各应用与目标域名的流量消耗。",
                actionTitle: "恢复监控",
                actionSymbol: "play.fill",
                actionDisabled: !state.canChangeSampling
            ) { state.setSamplingEnabled(true) }
        } else {
            FlowQuotaEmptyState(
                symbol: "chart.bar.xaxis",
                tint: FlowQuotaTheme.accent,
                title: "暂无应用流量",
                description: "产生网络流量后，各应用与域名的实时消耗会自动显示在这里。"
            )
        }
    }
}
