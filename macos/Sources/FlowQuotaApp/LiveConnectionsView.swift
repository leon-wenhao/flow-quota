import FlowQuotaCore
import SwiftUI

/// Live in-memory snapshot of currently active connections. Automatically reads on open,
/// supports optional in-window 2s refresh, and clears all metadata immediately on close.
struct LiveConnectionsView: View {
    let state: AppState
    @Bindable var model: LiveConnectionsModel
    @State private var selectedSource: LiveConnectionBatch.Source = .nettop
    @State private var searchText = ""
    @Environment(\.dismiss) private var dismiss

    init(state: AppState, model: LiveConnectionsModel = LiveConnectionsModel()) {
        self.state = state
        self.model = model
    }

    private var availableSources: [LiveConnectionBatch.Source] {
        let sources = model.snapshot?.batches.map(\.source) ?? [.nettop, .clash]
        return sources.isEmpty ? [.nettop, .clash] : sources
    }

    private var activeBatch: LiveConnectionBatch? {
        model.snapshot?.batches.first(where: { $0.source == selectedSource })
    }

    private var canReadLiveConnections: Bool {
        state.connected && state.snapshotIsCurrent
            && state.snapshot?.monitoring == .collecting
            && state.snapshot?.network.trafficCategory == state.selectedTrafficCategory
            && !state.busy
    }

    private func sourceTitle(_ source: LiveConnectionBatch.Source) -> String {
        source == .nettop ? "直连进程" : "Clash 代理"
    }

    private func filteredAndSorted(_ groups: [LiveConnectionGroup], source: LiveConnectionBatch.Source) -> [LiveConnectionGroup] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = keyword.isEmpty ? groups : groups.filter { group in
            group.title.localizedCaseInsensitiveContains(keyword)
                || group.rows.contains { row in
                    row.processName.localizedCaseInsensitiveContains(keyword)
                        || (row.host?.localizedCaseInsensitiveContains(keyword) ?? false)
                        || (row.sniffHost?.localizedCaseInsensitiveContains(keyword) ?? false)
                        || (row.destination?.localizedCaseInsensitiveContains(keyword) ?? false)
                }
        }
        return matching.sorted { lhs, rhs in
            let leftDelta = model.delta(for: source, groupID: lhs.id)
            let rightDelta = model.delta(for: source, groupID: rhs.id)
            if leftDelta != rightDelta { return leftDelta > rightDelta }
            return LiveConnectionGroup.precedes(lhs, rhs)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("实时联网进程").font(.title3.weight(.semibold))
                if let snapshot = model.snapshot {
                    Text(snapshot.capturedAt.formatted(date: .omitted, time: .standard))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("实时刷新").font(.caption).foregroundStyle(.secondary)
                    Toggle("实时刷新", isOn: $model.autoRefresh)
                        .labelsHidden()
                        .toggleStyle(FlowQuotaToggleStyle())
                        .disabled(!canReadLiveConnections)
                }
                Button { model.read(state: state, preserveExisting: model.snapshot != nil) } label: {
                    ZStack {
                        if model.reading { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .frame(width: 18, height: 18)
                }
                .buttonStyle(FlowQuotaIconButtonStyle())
                .disabled(model.reading || state.busy)
                .help("立即刷新当前连接")
                Button("完成") {
                    model.clear(state: state)
                    dismiss()
                }
                .settingsAction()
            }

            HStack(spacing: 10) {
                FlowQuotaSegmentedControl(
                    options: availableSources,
                    selection: $selectedSource,
                    title: sourceTitle,
                    accessibilityLabel: "连接来源"
                )
                .frame(width: 220)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("搜索应用、域名或 IP", text: $searchText)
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
                .frame(width: 190, height: 28)
                .background(FlowQuotaTheme.inputFill.opacity(0.82), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(FlowQuotaTheme.border, lineWidth: 0.8)
                )
            }

            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let batch = activeBatch {
                        if let error = batch.error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(.vertical, 12)
                        } else if let grouping = model.groups[batch.source] {
                            let primary = filteredAndSorted(grouping.primary, source: batch.source)
                            let system = filteredAndSorted(grouping.system, source: batch.source)
                            if batch.truncated {
                                Text("连接数较多，仅显示累计最高的 \(LiveConnectionBatch.maximumRows) 条，分组与总计不完整。")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .padding(.bottom, 6)
                            }
                            if primary.isEmpty && system.isEmpty {
                                ContentUnavailableView {
                                    Label(searchText.isEmpty ? "当前没有活跃连接" : "无匹配结果",
                                          systemImage: searchText.isEmpty ? "network.slash" : "magnifyingglass")
                                } description: {
                                    Text(searchText.isEmpty ? "开启「实时刷新」可在有连接产生时立即捕获。" : "换个关键词试试。")
                                }
                                .padding(.top, 40)
                            } else {
                                ForEach(primary) { group in
                                    LiveConnectionGroupView(
                                        group: group,
                                        recentDelta: model.delta(for: batch.source, groupID: group.id)
                                    )
                                    Divider().opacity(0.5)
                                }
                                if !system.isEmpty {
                                    let systemRows = system.flatMap(\.rows)
                                    LiveConnectionDisclosure(
                                        title: "系统进程与其他",
                                        symbol: "gearshape",
                                        subtitle: "\(system.count) 组 · \(systemRows.count) 条连接",
                                        totals: LiveConnectionTotals(rows: systemRows)
                                    ) {
                                        ForEach(system) { group in
                                            LiveConnectionGroupView(
                                                group: group,
                                                recentDelta: model.delta(for: batch.source, groupID: group.id)
                                            )
                                            Divider().opacity(0.5)
                                        }
                                    }
                                }
                            }
                        }
                    } else if model.reading {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("正在读取当前活跃连接…").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    } else {
                        ContentUnavailableView {
                            Label("暂无连接数据", systemImage: "point.3.connected.trianglepath.dotted")
                        } description: {
                            Text("点击右上角刷新按钮读取当前活跃连接。")
                        }
                        .padding(.top, 50)
                    }
                }
            }
            .transaction { $0.animation = nil }
        }
        .padding(20)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 440, idealHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .appAppearance()
        .onAppear {
            if !availableSources.contains(selectedSource), let first = availableSources.first {
                selectedSource = first
            }
            if model.snapshot == nil && !model.reading {
                model.read(state: state)
            }
        }
        .onChange(of: availableSources) { _, sources in
            if !sources.contains(selectedSource), let first = sources.first {
                selectedSource = first
            }
        }
        .task(id: model.autoRefresh) {
            guard model.autoRefresh else { return }
            while !Task.isCancelled && model.autoRefresh {
                await model.waitForCurrentRead()
                guard !Task.isCancelled && model.autoRefresh else { break }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled && model.autoRefresh else { break }
                await model.readAndWait(state: state, preserveExisting: true)
            }
        }
        .onDisappear { model.clear(state: state) }
        .onChange(of: state.selectedTrafficCategory) { old, new in if old != new { invalidate() } }
        .onChange(of: state.snapshot?.networkGeneration) { old, new in if old != nil, old != new { invalidate() } }
        .onChange(of: state.snapshot?.network) { old, new in if old != nil, old != new { invalidate() } }
        .onChange(of: state.snapshot?.monitoring) { old, new in if old != nil, new != .collecting { invalidate() } }
        .onChange(of: state.snapshotIsCurrent) { _, valid in if !valid { invalidate() } }
        .onChange(of: state.connected) { _, connected in if !connected { invalidate() } }
        .onChange(of: state.snapshot.map { try? LocalDay.key(for: $0.generatedAt, in: .current) }) { old, new in
            if old != nil, old != new { invalidate() }
        }
    }

    private func invalidate() { model.clear(state: state) }
}
