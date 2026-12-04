/// Presentation of an existing process identity, without assigning component names or purposes.
public struct SystemProcessClassification: Equatable, Sendable {
    public enum Category: String, Sendable {
        case sharedProxy
        case application
        case unconfirmed
    }

    /// Original platform-resolved identity; display names never change ledger or rule keys.
    public let identity: AppIdentity
    public var displayName: String { identity.name }
    public let detail: String
    public let category: Category

    /// Uses the bundle/executable name already supplied by the platform layer.
    /// The explicit Clash integration is retained for source splitting, not for renaming processes.
    public init(identity: AppIdentity) {
        self.identity = identity
        if ClashUsageBreakdown.isProxy(identity) {
            category = .sharedProxy
            detail = "Clash 内核原始用量及整体提醒身份。日常列表将其拆分为已识别来源与其他未识别，保留总量，父项不再次加入；物理接口与进程计数仍可能存在时间或协议差异。"
        } else if identity.key.hasPrefix("app:/"), identity.key.hasSuffix(".app") {
            category = .application
            detail = "按应用自身名称展示；连接用途未确认。"
        } else {
            category = .unconfirmed
            detail = "按进程自身名称展示；组件职责、来源应用及连接用途未确认，可能包含共享服务的代传流量。"
        }
    }
}
