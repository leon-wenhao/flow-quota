import Foundation
import FlowQuotaCore

/// Reads one fixed-column CSV sample. Connection labels stay raw: their endpoint
/// spelling is not a stable API for inferring domains or originating applications.
struct NettopConnectionParser {
    static let maximumOutputBytes = 512 * 1024
    static let maximumInputRows = 4096

    static func parse(_ data: Data, capturedAt: Date, deadline: UInt64? = nil,
                      resolve: (Int32, Date) -> AppIdentity? = { pid, date in
                          ProcessIdentityResolver().resolve(ProcessCounter(pid: pid,
                              uploadedBytes: 0, downloadedBytes: 0), capturedAt: date)?.identity
                      }) throws -> LiveConnectionBatch {
        guard data.count <= maximumOutputBytes, let text = String(data: data, encoding: .utf8) else {
            throw LiveConnectionError.invalid
        }
        var headerSeen = false
        var parent: (pid: Int32, name: String, path: String?)?
        var rows: [LiveConnection] = []
        var lineCount = 0
        for raw in text.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            if let deadline, SamplingClock.nowNanoseconds >= deadline {
                throw PlatformError.unavailable("解析 nettop 连接明细超时。")
            }
            let line = String(raw)
            lineCount += 1
            guard lineCount <= maximumInputRows else { throw LiveConnectionError.invalid }
            if line == ",bytes_in,bytes_out," {
                guard !headerSeen else { throw LiveConnectionError.invalid }
                headerSeen = true
                continue
            }
            guard headerSeen else { throw unsupported() }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 4, fields.last == "" else { throw unsupported() }
            let downField = fields[fields.count - 3]
            let upField = fields[fields.count - 2]
            // macOS nettop emits empty bytes_in/bytes_out (e.g. `tcp6 ...<->*.*,,,`) for idle listening sockets.
            if downField.isEmpty && upField.isEmpty { continue }
            guard let down = Int64(downField), down >= 0,
                  let up = Int64(upField), up >= 0,
                  !up.addingReportingOverflow(down).overflow else { throw unsupported() }
            let label = fields.dropLast(3).joined(separator: ",").trimmingCharacters(in: .whitespaces)
            let protocolName = label.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            if ["tcp", "tcp4", "tcp6", "udp", "udp4", "udp6"].contains(protocolName) {
                guard let parent, LiveConnection.valid(label, maximum: 256) else { throw unsupported() }
                let parsedDestination = parseRemoteDestination(from: label, proto: protocolName)
                let row = LiveConnection(id: "nettop:\(rows.count)", processName: parent.name,
                    pid: parent.pid, processPath: parent.path, connection: label,
                    destination: parsedDestination, network: protocolName,
                    uploadedBytes: up, downloadedBytes: down)
                try row.validate()
                rows.append(row)
            } else {
                guard let dot = label.lastIndex(of: "."), let pid = Int32(label[label.index(after: dot)...]), pid > 0 else {
                    throw unsupported()
                }
                let name = String(label[..<dot])
                guard LiveConnection.valid(name, maximum: 256) else { throw LiveConnectionError.invalid }
                let identity = resolve(pid, capturedAt)
                let path = identity.map { String($0.key.dropFirst($0.key.hasPrefix("app:") ? 4 : 5)) }
                parent = (pid, identity?.name ?? name, path)
            }
        }
        guard headerSeen else { throw unsupported() }
        let ordered = rows.sorted { $0.totalBytes == $1.totalBytes ? $0.id < $1.id : $0.totalBytes > $1.totalBytes }
        let result = LiveConnectionBatch(source: .nettop, rows: Array(ordered.prefix(LiveConnectionBatch.maximumRows)),
                                         truncated: ordered.count > LiveConnectionBatch.maximumRows)
        try result.validate()
        return result
    }

    private static func unsupported() -> PlatformError {
        .unavailable("nettop 连接输出格式无法识别；未将缺失明细显示为零。当前系统格式仍需验证。")
    }

    /// Extracts validated remote IP:port from macOS nettop connection labels such as:
    /// `tcp4 172.20.10.2:61496<->124.239.14.170:443` or
    /// `tcp6 2409:8a1e:...cfb.49189<->2409:8c3c:...::11.443`.
    private static func parseRemoteDestination(from label: String, proto: String) -> String? {
        guard let arrow = label.range(of: "<->") else { return nil }
        let remote = String(label[arrow.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !remote.isEmpty, remote != "*:*", remote != "*.*" else { return nil }
        if proto.hasSuffix("6") {
            // IPv6 in nettop uses `.port` at the end, e.g. `2409:8c3c::11.443` or `fe80::1%en0.51029`.
            guard let dot = remote.lastIndex(of: ".") else { return nil }
            let port = String(remote[remote.index(after: dot)...])
            var host = String(remote[..<dot])
            if let pct = host.firstIndex(of: "%") { host = String(host[..<pct]) }
            guard !host.isEmpty, host != "*", UInt16(port).map({ $0 > 0 }) == true else { return nil }
            return "[\(host)]:\(port)"
        } else {
            // IPv4 in nettop uses `:port`, e.g. `124.239.14.170:443`.
            guard let colon = remote.lastIndex(of: ":") else { return nil }
            let host = String(remote[..<colon])
            let port = String(remote[remote.index(after: colon)...])
            guard !host.isEmpty, host != "*", UInt16(port).map({ $0 > 0 }) == true else { return nil }
            return "\(host):\(port)"
        }
    }
}
