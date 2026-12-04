import FlowQuotaCore
import SwiftUI

/// The reconciled source can remain valid while its independent rule/ledger read
/// fails. Preserve that source without inventing a raw ledger or editable rule.
struct ApplicationEvidenceRow: View {
    let source: ReconciledTrafficSource
    var totalInterfaceBytes: Int64? = nil
    var compact = false

    private var share: Double {
        guard let bytes = source.totalBytes, let total = totalInterfaceBytes, total > 0 else { return 0 }
        return Double(bytes) / Double(total)
    }

    var body: some View {
        TrafficSourceRowContent(
            name: source.name,
            appKey: source.appKey,
            symbol: "app",
            status: "↑ \(UsageFormatter.bytes(source.uploadedBytes))  ·  ↓ \(UsageFormatter.bytes(source.downloadedBytes))",
            usage: UsageFormatter.bytes(source.totalBytes),
            share: share,
            barTint: .accentColor,
            compact: compact
        )
        .help("\(source.name)\n\(source.appKey ?? source.id)\n应用记录读取恢复后可打开提醒配置。")
        .accessibilityElement(children: .combine)
    }
}
