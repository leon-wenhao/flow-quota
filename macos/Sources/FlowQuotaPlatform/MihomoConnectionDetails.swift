import Foundation
import FlowQuotaCore

extension MihomoAPIResponse {
    /// Raw controller metadata only; no site allowlist or DNS inference is applied.
    public func liveConnectionBatch() throws -> LiveConnectionBatch {
        var rows: [LiveConnection] = []
        var skippedOversized = false
        for (index, connection) in connections.enumerated() {
            let metadata = connection.metadata
            let rawPath = metadata.processPath.flatMap { $0.isEmpty ? nil : $0 }
            let path = rawPath.flatMap { $0.utf8.count <= 512 ? $0 : nil }
            let rawProcess = metadata.process.flatMap { $0.isEmpty ? nil : $0 }
                ?? rawPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "进程未提供"
            let truncatedProcess = DisplayTextBounds.truncateUTF8(rawProcess, maximumUTF8Bytes: 256)
            let process = truncatedProcess.isEmpty ? "进程未提供" : truncatedProcess
            let ip = metadata.destinationIP.flatMap { $0.isEmpty ? nil : $0 }
            let port = metadata.destinationPort?.trimmingCharacters(in: .whitespacesAndNewlines)
            let destination = ip.map { address in
                let host = address.contains(":") ? "[\(address)]" : address
                if let port, !port.isEmpty { return "\(host):\(port)" }
                return host
            }
            let host = metadata.host.flatMap { $0.isEmpty ? nil : $0 }
            let sniffHost = metadata.sniffHost.flatMap { $0.isEmpty ? nil : $0 }
            let network = metadata.network.flatMap { $0.isEmpty ? nil : $0 }
            let fields = [process, path, destination, host, sniffHost, network].compactMap { $0 }
            // Control characters indicate malformed/adversarial payloads and still fail closed.
            if fields.contains(where: { $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }) {
                throw LiveConnectionError.invalid
            }
            let row = LiveConnection(id: "clash:\(index)", processName: process, processPath: path,
                destination: destination, host: host, sniffHost: sniffHost, network: network,
                uploadedBytes: connection.upload, downloadedBytes: connection.download)
            if (try? row.validate()) != nil {
                rows.append(row)
            } else {
                skippedOversized = true
            }
        }
        rows.sort { $0.totalBytes == $1.totalBytes ? $0.id < $1.id : $0.totalBytes > $1.totalBytes }
        let batch = LiveConnectionBatch(source: .clash, rows: Array(rows.prefix(LiveConnectionBatch.maximumRows)),
                                        truncated: skippedOversized || rows.count > LiveConnectionBatch.maximumRows)
        try batch.validate()
        return batch
    }
}
