import FlowQuotaCore
import SwiftUI

/// Compact diagnostics surface: directional diff chips, collapsible minute counts,
/// and raw process list.
struct TrafficMeasurementDetailsView: View {
    let state: AppState
    let edit: (ApplicationSnapshot) -> Void

    var body: some View {
        SettingsSection(title: "进程原始流量") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("物理接口与进程核对")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()

                    ForEach(UsageDirection.allCases) { direction in
                        TrafficMeasurementStatus(
                            title: direction.rawValue,
                            total: state.totalUsage.flatMap { _ in state.categoryInterfaceUsage }.map {
                                direction.bytes(upload: $0.uploadedBytes, download: $0.downloadedBytes)
                            },
                            processes: state.usageAvailable ? UsageFormatter.total(state.applications.map {
                                direction.bytes(upload: $0.usage.uploadedBytes, download: $0.usage.downloadedBytes)
                            }) : nil
                        )
                    }
                }

                if let error = state.trafficBreakdownError {
                    Text("核对异常：\(error)").font(.caption).foregroundStyle(.orange)
                }
                if let failure = state.clashSourceFailure {
                    Text(failure).font(.caption).foregroundStyle(.orange)
                }

                LazyVStack(spacing: 0) {
                    ForEach(state.applications) { app in
                        let known = state.knownUsage(app)
                        let details = ApplicationUsageDetails(
                            totalBytes: known,
                            uploadedBytes: app.usage.uploadedBytes,
                            downloadedBytes: app.usage.downloadedBytes,
                            directBytes: known ?? 0,
                            clashBytes: 0
                        )
                        ApplicationRow(
                            application: app,
                            details: details,
                            totalInterfaceBytes: state.totalUsage,
                            thresholdUsage: known
                        ) { edit(app) }
                        if app.id != state.applications.last?.id {
                            Divider().opacity(0.6)
                        }
                    }
                }

                if let reasons = state.categorySnapshot?.reconciledTraffic?.diagnostics {
                    DisclosureGroup("分钟核对明细") {
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent("含系统/短连接余量", value: "\(reasons.remainderMinutes) 分钟")
                            LabeledContent("冲突回退", value: "\(reasons.conflictedMinutes) 分钟")
                            LabeledContent("仅进程记录", value: "\(reasons.sourceOnlyMinutes) 分钟")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if let observations = state.categorySnapshot?.clashSourceObservations, !observations.isEmpty {
                    DisclosureGroup("Clash 原始来源计数 (\(observations.count))") {
                        LazyVStack(spacing: 4) {
                            ForEach(observations) { source in
                                HStack {
                                    Text(source.name).lineLimit(1)
                                    Spacer()
                                    Text(UsageFormatter.bytes(UsageFormatter.total([source.uploadedBytes, source.downloadedBytes]))).monospacedDigit()
                                }
                                .font(.caption)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}
