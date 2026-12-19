import FlowQuotaCore
import SwiftUI

struct ClashSourceRow: View {
    let source: MihomoProxySource
    let usage: Int64?
    var totalInterfaceBytes: Int64? = nil
    let status: MihomoProxyStatus
    var compact = false
    @State private var showsDetails = false

    private var share: Double {
        guard let usage, let total = totalInterfaceBytes, total > 0 else { return 0 }
        return Double(usage) / Double(total)
    }

    private var isDomainOrIP: Bool { source.target != nil }

    private var symbol: String {
        if source.id == ClashUsageBreakdown.unknownID { return "questionmark.circle" }
        if isDomainOrIP { return "globe" }
        return "app"
    }

    private var subtitle: String {
        let up = UsageFormatter.bytes(usage == nil ? nil : source.uploadedBytes)
        let down = UsageFormatter.bytes(usage == nil ? nil : source.downloadedBytes)
        if isDomainOrIP {
            return "↑ \(up)  ·  ↓ \(down)  ·  目标域名"
        }
        return "↑ \(up)  ·  ↓ \(down)"
    }

    var body: some View {
        Button { showsDetails = true } label: {
            TrafficSourceRowContent(
                name: source.displayName,
                appKey: source.appIdentity?.key,
                symbol: symbol,
                status: subtitle,
                usage: UsageFormatter.bytes(usage),
                share: share,
                barTint: isDomainOrIP ? .teal : .accentColor,
                tag: compact ? nil : "Clash",
                compact: compact
            )
        }
        .buttonStyle(FlowQuotaRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(source.displayName)，\(UsageFormatter.bytes(usage))，\(subtitle)")
        .help("\(source.displayName)\n\(subtitle)")
        .accessibilityHint("查看 Clash 来源详情")
        .popover(isPresented: $showsDetails) {
            VStack(alignment: .leading, spacing: 10) {
                Text(source.displayName).font(.headline)
                if let app = source.appIdentity?.name { Text("来源应用：\(app)") }
                if let target = source.target {
                    Text("\(target.label)：\(target.value)")
                    Text(target.attributionNotice).foregroundStyle(.secondary)
                }
                Text("上传：\(UsageFormatter.bytes(usage == nil ? nil : source.uploadedBytes))")
                Text("下载：\(UsageFormatter.bytes(usage == nil ? nil : source.downloadedBytes))")
                Text("经 Clash/Mihomo 处理的流量（包含其 DIRECT 规则）。每日提醒按内核整体或对应应用设置。")
                    .foregroundStyle(.secondary)
            }
            .font(.caption).textSelection(.enabled).padding(16).frame(width: 320)
        }
        .onDisappear { showsDetails = false }
    }
}
