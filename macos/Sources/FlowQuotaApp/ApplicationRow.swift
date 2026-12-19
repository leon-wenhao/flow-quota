import FlowQuotaCore
import SwiftUI

struct ApplicationRow: View {
    let application: ApplicationSnapshot
    let details: ApplicationUsageDetails
    var totalInterfaceBytes: Int64? = nil
    var thresholdUsage: Int64? = nil
    var compact = false
    let edit: () -> Void

    private var source: SystemProcessClassification { SystemProcessClassification(identity: application.identity) }

    private var share: Double {
        guard let bytes = details.totalBytes, let total = totalInterfaceBytes, total > 0 else { return 0 }
        return Double(bytes) / Double(total)
    }

    private var barTint: Color {
        guard details.totalBytes != nil, let rule = application.rule, let limit = rule.limitBytes else { return .accentColor }
        let ruleUsage = thresholdUsage ?? application.usage.totalBytes
        if ruleUsage >= limit { return .red }
        if Double(ruleUsage) / Double(limit) >= Double(rule.warningPercent) / 100 { return .orange }
        return .accentColor
    }

    private var tag: String? {
        if details.totalBytes != nil, let rule = application.rule, let limit = rule.limitBytes {
            let ruleUsage = thresholdUsage ?? application.usage.totalBytes
            if ruleUsage >= limit { return "已超额" }
            if Double(ruleUsage) / Double(limit) >= Double(rule.warningPercent) / 100 { return "接近阈值" }
        }
        if details.isClashOnly { return "Clash" }
        if details.hasSplit { return "含 Clash" }
        return nil
    }

    private var status: String {
        guard details.totalBytes != nil else { return "用量未知" }
        var parts = [
            "↑ \(UsageFormatter.bytes(details.uploadedBytes))",
            "↓ \(UsageFormatter.bytes(details.downloadedBytes))"
        ]
        if details.hasSplit {
            parts.append("Clash \(UsageFormatter.bytes(details.clashBytes))")
        }
        if let limit = application.rule?.limitBytes {
            parts.append("阈值 \(UsageFormatter.bytes(limit))")
        }
        return parts.joined(separator: "  ·  ")
    }

    private var symbol: String {
        guard details.totalBytes != nil, let rule = application.rule, let limit = rule.limitBytes else { return "app" }
        let ruleUsage = thresholdUsage ?? application.usage.totalBytes
        if ruleUsage >= limit { return "exclamationmark.octagon" }
        if Double(ruleUsage) / Double(limit) >= Double(rule.warningPercent) / 100 { return "exclamationmark.triangle" }
        return "app"
    }

    var body: some View {
        Button(action: edit) {
            TrafficSourceRowContent(
                name: source.displayName,
                appKey: application.identity.key,
                symbol: symbol,
                status: status,
                usage: UsageFormatter.bytes(details.totalBytes),
                share: share,
                barTint: barTint,
                tag: compact ? nil : tag,
                compact: compact
            )
        }
        .buttonStyle(FlowQuotaRowButtonStyle())
        .help("\(source.displayName)\n\(status)")
        .accessibilityElement(children: .combine)
        .accessibilityHint("查看应用详情并编辑每日提醒阈值")
    }
}
