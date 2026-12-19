import FlowQuotaCore
import Foundation

extension AppState {
    var networkName: String {
        guard connected else { return "网络未连接" }
        guard snapshotIsCurrent else { return "状态已过期" }
        switch snapshot?.network {
        case .expensive: return "手机热点"
        case .hotspot: return "手机热点（手动）"
        case .ordinary: return "常规网络"
        case .unknown, nil: return "网络未连接"
        }
    }

    var interfaceSummary: String {
        guard connected else { return "后台服务未连接" }
        guard snapshotIsCurrent else { return "数据已过期，请刷新" }
        guard interfaceUsageAvailable else {
            return snapshot?.monitoring == .paused ? "监控已暂停" : "暂无流量记录"
        }
        if snapshot?.monitoring == .paused { return "监控已暂停" }
        return interfaceUsageIsPreserved ? "当前未在统计此网络" : "正在实时统计"
    }

    /// Shared by the overview and history: routine state belongs in diagnostics,
    /// while configuration, sampling, storage and capacity failures stay visible.
    var trafficAlertWarning: String? {
        guard connected, snapshotIsCurrent, let message = snapshot?.trafficAlertMessage else { return nil }
        return TrafficAlertDiagnostics.warning(issues: snapshot?.trafficAlertDiagnostics, legacyMessage: message)
    }

    /// Combines monitoring, alert, application-query, and Clash-source errors
    /// so no single failure silently shadows another in the menu bar overview.
    var overviewWarning: String? {
        guard connected, snapshotIsCurrent else { return nil }
        var issues: [String] = []
        let monitoring = MonitoringPresentation(state: self)
        if monitoring.showsFailureReason, let message = snapshot?.message, !message.isEmpty {
            issues.append(message)
        }
        if let alertWarning = trafficAlertWarning, !alertWarning.isEmpty, !issues.contains(alertWarning) {
            issues.append(alertWarning)
        }
        if let appError = categorySnapshot?.applicationError, !appError.isEmpty, !issues.contains(appError) {
            issues.append(appError)
        }
        if let clashError = clashSourceFailure, !clashError.isEmpty, !issues.contains(clashError) {
            issues.append(clashError)
        }
        return issues.isEmpty ? nil : issues.joined(separator: "；")
    }
}
