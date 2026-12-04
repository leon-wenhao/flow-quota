import Foundation

/// A display target, never evidence of the caller application or a quota identity.
/// Encoded in the existing source ID so daily rows and frozen alerts recover the
/// same meaning after restart without another column or mutable lookup table.
public struct ClashDestination: Sendable, Equatable {
    public enum Kind: String, Sendable { case domain, ip }
    public let kind: Kind
    public let value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }

    public init?(sourceID: String) {
        for kind in [Kind.domain, .ip] {
            let prefix = "target:\(kind.rawValue):"
            guard sourceID.hasPrefix(prefix) else { continue }
            let value = String(sourceID.dropFirst(prefix.count))
            guard !value.isEmpty, value.utf8.count <= 253,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
            self.init(kind: kind, value: value)
            return
        }
        return nil
    }

    public var sourceID: String { "target:\(kind.rawValue):\(value)" }
    public var label: String { kind == .domain ? "目标域名" : "目标 IP" }
    public var attributionNotice: String { "访问目标，来源应用未确认" }
}
