import Foundation
import FlowQuotaCore

/// Interface totals have their own source and validity. Application attribution can
/// overlap (for example with a proxy), so it must never fill a missing interface total.
extension AppState {
    var interfaceUsageAvailable: Bool { totalUsage != nil }

    /// A fresh service snapshot may contain a durable daily total while sampling is
    /// paused or no interface is available. Keep that value, with explicit context.
    var interfaceUsageIsPreserved: Bool {
        guard interfaceUsageAvailable, let snapshot else { return false }
        // Application sampler failure does not stop independent interface sampling.
        return snapshot.monitoring == .paused || snapshot.network.trafficCategory != selectedTrafficCategory
            || !interfaceSampleIsCurrent
    }

    var interfaceUsageReason: String {
        guard connected else { return "后台服务未连接" }
        guard snapshotIsCurrent else { return "数据已过期，请刷新" }
        guard let usage = categoryInterfaceUsage else { return "今天暂无流量记录" }
        guard usage.day == Self.localDay() else { return "流量记录日期与今天不符" }
        guard usage.totalBytes != nil else { return "流量数据异常" }
        if snapshot?.monitoring == .paused { return "监控已暂停，保留今日用量" }
        if interfaceUsageIsPreserved { return "当前未连接此网络，保留今日用量" }
        return "正在实时统计"
    }

    var interfaceServiceMessage: String {
        guard let message = categorySnapshot?.interfaceMessage ?? (selectedTrafficCategory == .metered ? snapshot?.interfaceMessage : nil),
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "等待网络流量统计就绪"
        }
        return message
    }

    var interfaceSampleTimeText: String {
        guard let date = categoryInterfaceSampledAt else { return "最近更新：暂无" }
        return "最近更新：\(date.formatted(date: .omitted, time: .standard))"
    }

    var menuBarUsageText: String { UsageFormatter.compactBytes(totalUsage) }

    var menuBarUsageAccessibilityLabel: String {
        "Flow Quota，今日\(selectedTrafficCategory.title)用量：\(UsageFormatter.bytes(totalUsage))。\(interfaceUsageReason)"
    }

    var interfaceMenuHelp: String {
        var lines = [
            "Flow Quota · \(selectedTrafficCategory.title)：\(UsageFormatter.bytes(totalUsage))",
            interfaceUsageReason
        ]
        if connected && snapshotIsCurrent
            && (interfaceUsageIsPreserved || !interfaceUsageAvailable || snapshot?.monitoring != .collecting) {
            let service = interfaceServiceMessage
            if !service.isEmpty && service != interfaceUsageReason {
                lines.append(service)
            }
        }
        return lines.joined(separator: "\n")
    }

    private var interfaceSampleIsCurrent: Bool {
        guard let sampledAt = categoryInterfaceSampledAt,
              let day = try? LocalDay.key(for: sampledAt, in: .current),
              day == Self.localDay() else { return false }
        return (-5...8).contains(Date().timeIntervalSince(sampledAt))
    }
}
