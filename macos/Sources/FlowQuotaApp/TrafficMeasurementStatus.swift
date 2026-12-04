import FlowQuotaCore
import SwiftUI

/// Compact, scannable discrepancy indicator with full explanation on hover.
struct TrafficMeasurementStatus: View {
    let title: String
    let total: Int64?
    let processes: Int64?

    private var comparison: TrafficMeasurementComparison {
        TrafficMeasurementComparison(total: total, sources: processes)
    }

    private var valueText: String {
        switch comparison {
        case .unavailable: return "—"
        case .equal: return "已对齐"
        case .unexplained(let bytes): return "未归属 \(UsageFormatter.bytes(bytes))"
        case .overlapping(let bytes): return "重叠 +\(UsageFormatter.bytes(bytes))"
        }
    }

    private var tint: Color {
        switch comparison {
        case .equal, .unavailable: return .secondary
        case .unexplained, .overlapping: return .orange
        }
    }

    private var helpText: String {
        switch comparison {
        case .unavailable: return "暂无足够的接口或进程数据进行对比。"
        case .equal: return "总流量与各进程统计之和一致。"
        case .unexplained(let bytes): return "有 \(UsageFormatter.bytes(bytes)) 未能对应到具体应用（如系统后台、短连接或协议开销），已包含在总流量中。"
        case .overlapping(let bytes): return "进程统计合计比总流量多 \(UsageFormatter.bytes(bytes))（多为代理转发重复计数），不会重复计入总流量。"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(valueText)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.08), in: Capsule())
        .help(helpText)
    }
}
