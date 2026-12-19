import Foundation
import FlowQuotaCore

/// Display evidence only. Uses existing path/target rules without DNS or ledger writes.
public struct LiveConnectionEvidence: Sendable {
    public let row: LiveConnection
    public let application: AppIdentity?
    public let target: ClashDestination?

    public init(row: LiveConnection) {
        self.row = row
        if let path = row.processPath, path.hasPrefix("/"),
           !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            // Resolve symlinks and outermost .app consistently with ProcessIdentityResolver.
            let resolved = ProcessIdentityResolver.identity(executable: url)
            let identity: AppIdentity
            if url.pathExtension == "app",
               resolved.key == ("app:" + url.path).precomposedStringWithCanonicalMapping,
               !row.processName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                identity = AppIdentity(key: resolved.key,
                    name: DisplayTextBounds.truncateUTF8(row.processName, maximumUTF8Bytes: 200))
            } else {
                identity = resolved
            }
            application = SystemProcessClassification(identity: identity).category == .application ? identity : nil
        } else {
            application = nil
        }
        let metadata = MihomoConnectionMetadata(host: row.host, sniffHost: row.sniffHost,
            process: nil, processPath: nil, uid: nil, destinationIP: Self.address(row.destination),
            destinationPort: nil, network: row.network)
        target = MihomoDestinationResolver().destination(metadata)
    }

    private static func validPort(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
            && UInt16(value).map { $0 > 0 } == true
    }

    private static func address(_ destination: String?) -> String? {
        guard let destination else { return nil }
        // Only the structured Clash field is decoded. Raw nettop labels are
        // deliberately left untouched until their platform format is verified.
        if destination.hasPrefix("["), let end = destination.firstIndex(of: "]") {
            let suffix = destination[destination.index(after: end)...]
            guard suffix.isEmpty || (suffix.hasPrefix(":") && validPort(String(suffix.dropFirst()))) else { return nil }
            return String(destination[destination.index(after: destination.startIndex)..<end])
        }
        if destination.filter({ $0 == ":" }).count == 1, let colon = destination.lastIndex(of: ":") {
            guard validPort(String(destination[destination.index(after: colon)...])) else { return nil }
            return String(destination[..<colon])
        }
        return destination
    }
}
