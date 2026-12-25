import Foundation
import FlowQuotaCore
import ServiceManagement

/// UI access to the agent. Rule ACK is the only signal that a save succeeded.
@MainActor public final class AgentClient: AgentServiceClient {
    public init() {}

    public func enableAgent() async throws {
        try await registerAgent(startMonitoring: true)
    }

    func registerAgent(startMonitoring: Bool, replacingRegistration: Bool = false) async throws {
        // Validate the embedded helper before changing any system registration.
        _ = try helperRequirement()
        let service = SMAppService.agent(plistName: AgentEndpoint.launchAgentPlist)
        let recovery = AgentConnectionRecovery(
            status: { service.status },
            refreshApplication: { try await ApplicationRegistration.refresh() },
            register: { try service.register() },
            unregister: { try await service.unregister() },
            verifyConnection: { try await self.verifyAgentReady() },
            startMonitoring: { try await self.requireAcknowledgement(.startMonitoring, timeout: 10) },
            allowsReplacement: canReplaceReminderAgent)
        try await recovery.connect(startMonitoring: startMonitoring, replacingRegistration: replacingRegistration)
    }

    var canReplaceReminderAgent: Bool {
        let extensionFolder = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions")
        return Bundle.main.object(forInfoDictionaryKey: "FlowQuotaDevelopmentBuild") as? Bool == true
            && !FileManager.default.fileExists(atPath: extensionFolder.path)
    }

    /// Explicit repair for retained ad-hoc helpers after a rebuild. Never used once
    /// a traffic extension is embedded; stopping a real engine needs its own ACK.
    public func repairDevelopmentAgent() async throws {
        try await repairDevelopmentAgent(startMonitoring: true)
    }

    /// Development diagnostics may repair registration without starting either sampler.
    /// The helper must also be launched with FLOW_QUOTA_VERIFY_PAUSED=1 for a cold start.
    public func repairDevelopmentAgent(startMonitoring: Bool) async throws {
        guard canReplaceReminderAgent else {
            throw PlatformError.unavailable("该构建不能使用开发服务修复；请先通过正式流程停止保护。")
        }
        guard startMonitoring || ProcessInfo.processInfo.environment["FLOW_QUOTA_VERIFY_PAUSED"] == "1" else {
            throw PlatformError.unavailable("暂停修复前须设置专用启动环境，避免冷启动时启动采集。")
        }
        try await registerAgent(startMonitoring: startMonitoring, replacingRegistration: true)
    }

    public func acknowledgeNotification(_ key: QuotaNotificationKey) async throws {
        try await requireAcknowledgement(.acknowledgeNotification(key))
    }

    public func fetchTrafficAlertDetails(id: String, day: String, category: TrafficCategory) async throws -> TrafficAlertEvent {
        guard case .trafficAlertDetails(let event) = try await send(.trafficAlertDetails(category: category, day: day, id: id)),
              event.id == id, event.day == day, event.category == category else { throw PlatformError.malformedReply }
        try event.validate()
        return event
    }

    public func fetchSnapshot() async throws -> AgentSnapshot {
        try await fetchSnapshot(timeout: 5)
    }

    func fetchSnapshot(timeout: TimeInterval) async throws -> AgentSnapshot {
        guard case .snapshot(let state) = try await send(.snapshot, timeout: timeout) else {
            throw PlatformError.malformedReply
        }
        return state
    }

    /// Cold boots and fresh LaunchAgent registrations can take more than one
    /// short XPC timeout while launchd spawns the helper and SQLite finishes
    /// cross-day retention maintenance before resuming the XPC listener.
    private func verifyAgentReady(attempts: Int = 3, connectionAttempts: Int = 6,
                                  timeout: TimeInterval = 8,
                                  retryDelay: Duration = .seconds(1)) async throws {
        try await Self.retryStartupProbe(attempts: attempts, connectionAttempts: connectionAttempts,
                                         retryDelay: retryDelay) {
            _ = try await self.fetchSnapshot(timeout: timeout)
        }
    }

    static func retryStartupProbe(attempts: Int = 3, connectionAttempts: Int? = nil,
                                  retryDelay: Duration = .seconds(1),
                                  probe: () async throws -> Void) async throws {
        let timeoutLimit = max(1, attempts)
        let connectionLimit = max(timeoutLimit, connectionAttempts ?? timeoutLimit)
        var timeoutFailures = 0
        var totalFailures = 0
        while true {
            try Task.checkCancellation()
            do {
                try await probe()
                return
            } catch let error as PlatformError where isTransientStartupFailure(error) {
                totalFailures += 1
                if case .timeout = error {
                    timeoutFailures += 1
                    guard timeoutFailures < timeoutLimit else { throw error }
                }
                guard totalFailures < connectionLimit else { throw error }
                try await Task.sleep(for: retryDelay)
            }
        }
    }

    private static func isTransientStartupFailure(_ error: PlatformError) -> Bool {
        switch error {
        case .timeout, .connectionFailed: return true
        case .unavailable, .malformedReply: return false
        }
    }

    public func fetchApplicationTimeline(_ query: ApplicationTimelineQuery) async throws -> ApplicationUsageTimeline {
        guard case .applicationTimelineChunk(let first) = try await send(.beginApplicationTimeline(query)) else {
            throw PlatformError.malformedReply
        }
        try first.validate(expectedID: first.id, expectedOffset: 0, expectedTotal: first.totalBytes)
        var data = first.data
        while data.count < first.totalBytes {
            try Task.checkCancellation()
            guard case .applicationTimelineChunk(let next) = try await send(.applicationTimelineChunk(id: first.id, offset: data.count)) else {
                throw PlatformError.malformedReply
            }
            try next.validate(expectedID: first.id, expectedOffset: data.count, expectedTotal: first.totalBytes)
            data.append(next.data)
        }
        let payload = data
        let timeline = try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(ApplicationUsageTimeline.self, from: payload)
        }.value
        try Task.checkCancellation()
        guard timeline.query == query else { throw PlatformError.malformedReply }
        return timeline
    }

    public func saveRule(appKey: String, rule: QuotaRule) async throws {
        try await requireAcknowledgement(.saveRule(appKey: appKey, rule: rule))
    }

    public func saveRule(appKey: String, rule: QuotaRule, category: TrafficCategory) async throws {
        try await requireAcknowledgement(.saveCategoryRule(category: category, appKey: appKey, rule: rule))
    }

    public func saveTrafficAlertPolicy(_ policy: TrafficAlertPolicy, category: TrafficCategory) async throws {
        try await requireAcknowledgement(.saveCategoryTrafficAlertPolicy(category: category, policy: policy))
    }

    public func fetchTrafficAlertHistory(day: String, offset: Int, category: TrafficCategory) async throws -> [TrafficAlertEvent] {
        guard case .trafficAlertHistory(let events) = try await send(.categoryTrafficAlertHistory(category: category, day: day, offset: offset)) else {
            throw PlatformError.malformedReply
        }
        return events
    }

    public func fetchLiveConnections(id: UUID, category: TrafficCategory) async throws -> LiveConnectionSnapshot {
        guard case .liveConnections(let snapshot) = try await send(.liveConnections(id: id, category: category)) else {
            throw PlatformError.malformedReply
        }
        try snapshot.validate()
        return snapshot
    }

    public func cancelLiveConnections(id: UUID) async throws {
        try await requireAcknowledgement(.cancelLiveConnections(id: id))
    }

    public func setHotspotOverride(_ marked: Bool) async throws {
        try await requireAcknowledgement(.setHotspotOverride(marked))
    }

    public func fetchTrafficAlertHistory(day: String, offset: Int) async throws -> [TrafficAlertEvent] {
        guard case .trafficAlertHistory(let events) = try await send(.trafficAlertHistory(day: day, offset: offset)) else {
            throw PlatformError.malformedReply
        }
        return events
    }

    public func saveTrafficAlertPolicy(_ policy: TrafficAlertPolicy) async throws {
        try await requireAcknowledgement(.saveTrafficAlertPolicy(policy))
    }

    public func acknowledgeTrafficAlert(id: String) async throws {
        try await requireAcknowledgement(.acknowledgeTrafficAlert(id: id))
    }

    public func stopProtection() async throws {
        try await requireAcknowledgement(.stopProtection)
    }

    func requireAcknowledgement(_ request: AgentRequest, timeout: TimeInterval = 5) async throws {
        guard case .acknowledged = try await send(request, timeout: timeout) else {
            throw PlatformError.malformedReply
        }
    }

    private func helperRequirement() throws -> String {
        try PeerRequirement.string(forExecutable: helperExecutable())
    }

    private func helperExecutable() throws -> URL {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else {
            throw PlatformError.unavailable("请运行构建脚本生成的 Flow Quota.app；命令行二进制不包含后台服务。")
        }
        return appURL.appendingPathComponent("Contents/MacOS/FlowQuotaAgent")
    }

    private func send(_ request: AgentRequest, timeout: TimeInterval = 5) async throws -> AgentReply {
        let helper = try helperExecutable()
        // Security validation reads the executable from disk. Keep it off the UI
        // actor so a slow disk cannot freeze the quit progress window or polling UI.
        let requirement = try await Task.detached(priority: .userInitiated) {
            try PeerRequirement.string(forExecutable: helper)
        }.value
        let payload = try JSONEncoder().encode(request)
        guard payload.count <= AgentEndpoint.maximumMessageBytes else {
            throw PlatformError.unavailable("请求超过本地协议大小限制。")
        }
        let connection = NSXPCConnection(machServiceName: AgentEndpoint.machService)
        connection.remoteObjectInterface = NSXPCInterface(with: AgentXPCProtocol.self)
        connection.setCodeSigningRequirement(requirement)

        try Task.checkCancellation()
        let completion = XPCCompletion(connection: connection)
        connection.interruptionHandler = { completion.failConnection("本地服务连接已中断。") }
        connection.invalidationHandler = { completion.failConnection("本地服务不可用，请先启用本地服务。") }
        connection.resume()
        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard completion.install(continuation) else { return }
                let remote = connection.remoteObjectProxyWithErrorHandler { @Sendable error in
                    completion.failConnection(error.localizedDescription)
                }
                guard let proxy = remote as? any AgentXPCProtocol else {
                    completion.fail("无法连接本地服务接口。")
                    return
                }
                completion.startTimeout(seconds: timeout)
                proxy.perform(payload) { response, error in
                    if let error { completion.fail(error) }
                    else if let response, response.count <= AgentEndpoint.maximumMessageBytes {
                        completion.succeed(response)
                    } else { completion.fail("本地服务响应无效或过大。") }
                }
            }
        } onCancel: {
            completion.cancel()
        }
        return try JSONDecoder().decode(AgentReply.self, from: data)
    }
}
