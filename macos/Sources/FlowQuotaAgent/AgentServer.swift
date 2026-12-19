import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

/// NSXPC invokes this delegate on its own queue; shared mutable state lives in
/// AgentRuntime's actor and all per-connection setup is synchronous.
final class AgentServer: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let runtime: AgentRuntime
    private let expectedClient: String

    init(runtime: AgentRuntime, appExecutable: URL) throws {
        self.runtime = runtime
        self.expectedClient = try PeerRequirement.string(forExecutable: appExecutable)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid() else { return false }
        connection.setCodeSigningRequirement(expectedClient)
        connection.exportedInterface = NSXPCInterface(with: AgentXPCProtocol.self)
        let handler = AgentHandler(runtime: runtime)
        connection.exportedObject = handler
        connection.invalidationHandler = { handler.invalidate() }
        connection.interruptionHandler = { handler.invalidate() }
        connection.resume()
        return true
    }
}

private final class AgentHandler: NSObject, AgentXPCProtocol, @unchecked Sendable {
    private let runtime: AgentRuntime
    private let lock = NSLock()
    private var invalidated = false
    private var tasks: [UUID: Task<Void, Never>] = [:]

    init(runtime: AgentRuntime) { self.runtime = runtime }

    func invalidate() {
        let running: [Task<Void, Never>] = lock.withLock {
            invalidated = true
            let active = Array(tasks.values)
            tasks.removeAll()
            return active
        }
        for task in running { task.cancel() }
    }

    func perform(_ request: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {
        guard request.count <= AgentEndpoint.maximumMessageBytes else {
            reply(nil, "请求超过本地协议大小限制。")
            return
        }
        let id = UUID()
        let runtime = runtime
        let task = Task { [weak self] in
            defer { self?.removeTask(id) }
            do {
                try Task.checkCancellation()
                let command = try JSONDecoder().decode(AgentRequest.self, from: request)
                let result = try await runtime.handle(command)
                try Task.checkCancellation()
                let payload = try JSONEncoder().encode(result)
                guard payload.count <= AgentEndpoint.maximumMessageBytes else {
                    throw PlatformError.unavailable("应用列表超过协议容量，不能显示完整用量。")
                }
                reply(payload, nil)
            } catch is CancellationError {
                reply(nil, "连接已取消。")
            } catch {
                reply(nil, error.localizedDescription)
            }
        }
        let shouldCancel: Bool = lock.withLock {
            if invalidated { return true }
            tasks[id] = task
            return false
        }
        if shouldCancel { task.cancel() }
    }

    private func removeTask(_ id: UUID) {
        lock.withLock { _ = tasks.removeValue(forKey: id) }
    }
}
