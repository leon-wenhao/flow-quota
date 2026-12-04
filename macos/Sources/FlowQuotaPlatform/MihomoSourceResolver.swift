import Foundation
import FlowQuotaCore

/// Uses caller-path evidence first, then a validated actual destination. Neither
/// a process basename nor a target is treated as proof of the original caller.
struct MihomoSourceResolver: Sendable {
    func source(for connection: MihomoAPIConnection) -> MihomoProxySource {
        let resolved = identity(path: connection.metadata.processPath)
        let isProxy = resolved.map { SystemProcessClassification(identity: $0).category == .sharedProxy } == true
        let app = isProxy ? nil : resolved
        let target = app == nil
            ? MihomoDestinationResolver().destination(connection.metadata).map(MihomoDestinationResolver.collapsed)
            : nil
        let name = app?.name ?? target?.value ?? "来源应用未确认"
        let key = app.map { "application:" + $0.key } ?? target?.sourceID ?? "unknown:source"
        return MihomoProxySource(id: key, displayName: name + "（Clash）",
            connectionCount: 0, uploadedBytes: 0, downloadedBytes: 0,
            appIdentity: app, viaClash: true)
    }

    private func identity(path: String?) -> AppIdentity? {
        guard let path, path.hasPrefix("/"), path.utf8.count <= 4_096,
              !path.hasSuffix("/"), !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        // Reject directory-like metadata before Foundation standardizes symlink
        // paths: /tmp/.. may become /private rather than the filesystem root.
        guard let last = path.split(separator: "/", omittingEmptySubsequences: false).last,
              last != ".", last != ".." else { return nil }
        let executable = URL(fileURLWithPath: path).standardizedFileURL
        guard executable.path != "/" else { return nil }
        // Reuse app/helper grouping without PID guesses or basename identities.
        return ProcessIdentityResolver.identity(executable: executable)
    }

}
