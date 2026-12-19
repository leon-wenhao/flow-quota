import FlowQuotaCore
import SwiftUI

/// Shared application-sampler presentation; independent interface status is shown separately.
@MainActor struct MonitoringPresentation {
    let state: AppState

    /// Whether the monitoring service has completed its first valid sample,
    /// independent of whether the currently viewed traffic category has usage today.
    private var serviceSampled: Bool {
        guard state.connected, state.snapshotIsCurrent, let snapshot = state.snapshot else { return false }
        if snapshot.sampledAt != nil { return true }
        if let activeCategory = snapshot.network.trafficCategory {
            return snapshot.usage(for: activeCategory)?.sampledAt != nil
        }
        return false
    }

    var isStarting: Bool {
        guard state.connected, state.snapshotIsCurrent else { return false }
        if state.snapshot?.monitoring == .collecting && !serviceSampled { return true }
        return state.samplingEnabled == true
            && state.snapshot?.monitoring == .unavailable
            && (state.snapshot?.message.hasPrefix("采集正在启动") == true)
    }

    var title: String {
        guard state.connected else { return "后台服务未连接" }
        guard state.snapshotIsCurrent else { return "数据已过期" }
        if isStarting { return "正在启动监控…" }
        switch state.snapshot?.monitoring {
        case .unavailable: return "监控未就绪"
        case .collecting: return "正在监控流量"
        case .paused: return "监控已暂停"
        case .failed: return "监控异常"
        case nil: return "状态未知"
        }
    }

    var collecting: Bool {
        state.connected && state.snapshotIsCurrent && state.snapshot?.monitoring == .collecting
    }
    var failed: Bool {
        state.connected && state.snapshotIsCurrent && state.snapshot?.monitoring == .failed
    }
    var showsFailureReason: Bool {
        state.connected && state.snapshotIsCurrent && !isStarting
            && (state.snapshot?.monitoring == .failed || state.snapshot?.monitoring == .unavailable)
    }
    var statusColor: Color {
        if failed { return .red }
        if isStarting { return .accentColor }
        return collecting && serviceSampled ? .green : .orange
    }
    var symbol: String {
        if failed { return "exclamationmark.triangle.fill" }
        if isStarting { return "hourglass" }
        if collecting { return "waveform.path" }
        if state.connected && state.snapshotIsCurrent && state.snapshot?.monitoring == .paused {
            return "pause.circle.fill"
        }
        return "exclamationmark.circle.fill"
    }
    var summary: String {
        guard state.connected else { return "启用本地服务后开始采集。" }
        guard state.snapshotIsCurrent else { return "当前状态未知，请刷新服务状态。" }
        switch state.snapshot?.monitoring {
        case .paused: return "保留已观测用量；暂停期间的应用流量未知。"
        case .collecting:
            return serviceSampled ? "达到阈值时提醒，不阻断连接。" : "首次有效采样前，用量显示为未知。"
        case .failed, .unavailable, nil: return "应用用量暂不可用；接口状态请查看总量面板。"
        }
    }

}
