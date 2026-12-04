import FlowQuotaCore
import SwiftUI

struct UnidentifiedTrafficRow: View {
    let source: ReconciledTrafficSource
    var totalInterfaceBytes: Int64? = nil
    @Environment(\.openLiveConnections) private var openConnections
    var compact = false
    @State private var showsDetails = false

    private var share: Double {
        guard let bytes = source.totalBytes, let total = totalInterfaceBytes, total > 0 else { return 0 }
        return Double(bytes) / Double(total)
    }

    private var subtitle: String {
        "↑ \(UsageFormatter.bytes(source.uploadedBytes))  ·  ↓ \(UsageFormatter.bytes(source.downloadedBytes))"
    }

    var body: some View {
        Button { showsDetails = true } label: {
            TrafficSourceRowContent(
                name: source.name,
                symbol: "questionmark.circle",
                status: subtitle,
                usage: UsageFormatter.bytes(source.totalBytes),
                share: share,
                barTint: .secondary,
                compact: compact
            )
        }
        .buttonStyle(FlowQuotaRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("查看未识别流量的说明与实时联网进程")
        .popover(isPresented: $showsDetails) {
            VStack(alignment: .leading, spacing: 10) {
                Text(source.name).font(.headline)
                Text("上传：\(UsageFormatter.bytes(source.uploadedBytes))")
                Text("下载：\(UsageFormatter.bytes(source.downloadedBytes))")
                Button("排查当前谁在联网", systemImage: "network") {
                    showsDetails = false
                    openConnections?()
                }
                .settingsAction().disabled(openConnections == nil)
                Text("系统后台服务、短连接或暂未对应到具体应用的流量。点击上方按钮可抓一次当下正在联网的进程与域名。")
                    .foregroundStyle(.secondary)
            }
            .font(.caption).textSelection(.enabled).padding(16).frame(width: 320)
        }
        .onDisappear { showsDetails = false }
    }
}
