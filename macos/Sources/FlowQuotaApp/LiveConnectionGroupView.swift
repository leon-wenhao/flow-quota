import FlowQuotaCore
import SwiftUI

/// Reuses the full-row button style so whitespace toggles expansion too.
struct LiveConnectionDisclosure<Content: View>: View {
    let title: String
    var appKey: String? = nil
    var symbol: String? = nil
    let subtitle: String
    let totals: LiveConnectionTotals
    var recentDelta: Int64 = 0
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                expanded.toggle()
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 10)
                        .accessibilityHidden(true)
                    if let symbol {
                        ApplicationSourceMark(name: title, appKey: appKey, symbol: symbol, size: 26)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if recentDelta > 0 {
                                HStack(spacing: 4) {
                                    Circle().fill(Color.green).frame(width: 6, height: 6)
                                    Text("+\(UsageFormatter.bytes(recentDelta))")
                                        .font(.system(size: 10, weight: .semibold))
                                        .monospacedDigit()
                                }
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.12), in: Capsule())
                            }
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(totals.total.map { UsageFormatter.bytes($0) } ?? "—")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(totals.total == nil ? Color.orange : Color.primary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(FlowQuotaRowButtonStyle())
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityHint("展开或收起连接明细")
            if expanded {
                content()
                    .padding(.leading, 26)
                    .padding(.trailing, 8)
                    .padding(.bottom, 6)
            }
        }
    }
}

struct LiveConnectionGroupView: View {
    let group: LiveConnectionGroup
    var recentDelta: Int64 = 0

    private var symbol: String {
        switch group.kind {
        case .application: return "app"
        case .target: return "globe"
        case .system: return "gearshape"
        }
    }

    var body: some View {
        LiveConnectionDisclosure(
            title: group.title,
            appKey: group.kind == .application ? group.id : nil,
            symbol: symbol,
            subtitle: subtitle,
            totals: group.totals,
            recentDelta: recentDelta
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if group.kind == .application && !(group.targets.count == 1 && group.targets[0].id == "target:unknown") {
                    ForEach(group.targets) { target in
                        LiveConnectionDisclosure(
                            title: target.title,
                            symbol: "globe",
                            subtitle: "\(target.rows.count) 条连接",
                            totals: target.totals
                        ) {
                            rawConnections(target.rows)
                        }
                    }
                } else {
                    rawConnections(group.rows)
                }
            }
        }
    }

    private var subtitle: String {
        let up = group.totals.uploaded.map { UsageFormatter.bytes($0) } ?? "—"
        let down = group.totals.downloaded.map { UsageFormatter.bytes($0) } ?? "—"
        return "\(group.rows.count) 条连接  ·  ↑ \(up)  ↓ \(down)"
    }

    private func rawConnections(_ rows: [LiveConnection]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(row.processName).fontWeight(.medium)
                        if let pid = row.pid { Text("PID \(pid)") }
                        if let network = row.network { Text(network.uppercased()) }
                        Spacer()
                        Text("↑ \(UsageFormatter.bytes(row.uploadedBytes))  ↓ \(UsageFormatter.bytes(row.downloadedBytes))")
                            .monospacedDigit()
                    }
                    if let destination = row.destination { Text(destination).monospaced() }
                    if let host = row.host, !host.isEmpty { Text("域名：\(host)") }
                    if let sniffHost = row.sniffHost, !sniffHost.isEmpty, sniffHost != row.host {
                        Text("嗅探：\(sniffHost)")
                    }
                    if let path = row.processPath { Text(path).font(.caption2).foregroundStyle(.tertiary) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                if row.id != rows.last?.id { Divider().opacity(0.5) }
            }
        }
    }
}
