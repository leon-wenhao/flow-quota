import FlowQuotaCore
import SwiftUI

/// Compact Top-5 ranking for the menu bar popover with native icons and mini share bars.
struct TopUsageListView: View {
    let state: AppState
    let openApplication: (ApplicationSnapshot) -> Void

    private var items: [ApplicationUsageItem] { state.topUsageItems }
    private var emptyMessage: String {
        guard state.connected, state.snapshotIsCurrent else { return "等待服务更新…" }
        return "暂无用量记录"
    }

    private var sourceIssues: [String] {
        guard state.connected, state.snapshotIsCurrent else { return [] }
        return [
            state.categorySnapshot?.applicationError,
            state.trafficBreakdownError.map { "来源核对异常：\($0)" },
            state.clashSourceFailure
        ].compactMap { $0 }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("用量排行").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !sourceIssues.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .help(sourceIssues.joined(separator: "\n") + "\n详情见流量诊断")
                }
            }
            if items.isEmpty {
                Text(emptyMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .center)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        switch item {
                        case .application(let application, let details):
                            ApplicationRow(
                                application: application,
                                details: details,
                                totalInterfaceBytes: state.totalUsage,
                                thresholdUsage: state.knownUsage(application),
                                compact: true
                            ) {
                                openApplication(application)
                            }
                        case .applicationEvidence(let source):
                            ApplicationEvidenceRow(source: source, totalInterfaceBytes: state.totalUsage, compact: true)
                        case .clash(let source, let bytes):
                            ClashSourceRow(
                                source: source,
                                usage: bytes,
                                totalInterfaceBytes: state.totalUsage,
                                status: state.categoryMihomoProxy?.status ?? .unavailable,
                                compact: true
                            )
                        case .unidentified(let source):
                            UnidentifiedTrafficRow(source: source, totalInterfaceBytes: state.totalUsage, compact: true)
                        }
                        if index < items.count - 1 {
                            Divider().opacity(0.45)
                        }
                    }
                }
            }
        }
        .transaction { $0.animation = nil }
    }
}
