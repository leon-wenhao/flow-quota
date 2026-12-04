import Foundation
import FlowQuotaCore

extension MihomoAPIResponse {
    /// Raw controller metadata only; no site allowlist or DNS inference is applied.
    public func liveConnectionBatch() throws -> LiveConnectionBatch {
        var rows: [LiveConnection] = []
        for (index, connection) in connections.enumerated() {
            let metadata = connection.metadata
            let path = metadata.processPath.flatMap { $0.isEmpty ? nil : $0 }
            let process = metadata.process.flatMap { $0.isEmpty ? nil : $0 }
                ?? path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "进程未提供"
            let ip = metadata.destinationIP.flatMap { $0.isEmpty ? nil : $0 }
            let destination = ip.map { address in
                let host = address.contains(":") ? "[\(address)]" : address
                return metadata.destinationPort.map { "\(host):\($0)" } ?? host
            }
            let row = LiveConnection(id: "clash:\(index)", processName: process, processPath: path,
                destination: destination, host: metadata.host.flatMap { $0.isEmpty ? nil : $0 },
                sniffHost: metadata.sniffHost.flatMap { $0.isEmpty ? nil : $0 }, network: metadata.network,
                uploadedBytes: connection.upload, downloadedBytes: connection.download)
            try row.validate()
            rows.append(row)
        }
        rows.sort { $0.totalBytes == $1.totalBytes ? $0.id < $1.id : $0.totalBytes > $1.totalBytes }
        let batch = LiveConnectionBatch(source: .clash, rows: Array(rows.prefix(LiveConnectionBatch.maximumRows)),
                                        truncated: rows.count > LiveConnectionBatch.maximumRows)
        try batch.validate()
        return batch
    }
}
