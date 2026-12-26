import Foundation

/// Ephemeral connection evidence only. Never encode into ledgers, logs or preferences.
public struct LiveConnection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let processName: String
    public let pid: Int32?
    public let processPath: String?
    public let connection: String?
    public let destination: String?
    public let host: String?
    public let sniffHost: String?
    public let network: String?
    public let uploadedBytes: Int64
    public let downloadedBytes: Int64

    public var totalBytes: Int64 {
        let (sum, overflow) = uploadedBytes.addingReportingOverflow(downloadedBytes)
        if overflow { return uploadedBytes < 0 ? .min : .max }
        return sum
    }

    public init(id: String, processName: String, pid: Int32? = nil, processPath: String? = nil,
                connection: String? = nil, destination: String? = nil, host: String? = nil,
                sniffHost: String? = nil, network: String? = nil, uploadedBytes: Int64, downloadedBytes: Int64) {
        self.id = id
        self.processName = processName
        self.pid = pid
        self.processPath = processPath
        self.connection = connection
        self.destination = destination
        self.host = host
        self.sniffHost = sniffHost
        self.network = network
        self.uploadedBytes = uploadedBytes
        self.downloadedBytes = downloadedBytes
    }

    public func validate() throws {
        guard Self.valid(id, maximum: 64), Self.valid(processName, maximum: 256),
              pid.map({ $0 > 0 }) ?? true,
              Self.optionalValid(processPath, maximum: 512), Self.optionalValid(connection, maximum: 256),
              Self.optionalValid(destination, maximum: 128), Self.optionalValid(host, maximum: 253),
              Self.optionalValid(sniffHost, maximum: 253), Self.optionalValid(network, maximum: 16), uploadedBytes >= 0, downloadedBytes >= 0,
              !uploadedBytes.addingReportingOverflow(downloadedBytes).overflow else { throw LiveConnectionError.invalid }
    }

    fileprivate static func optionalValid(_ value: String?, maximum: Int) -> Bool {
        value.map { valid($0, maximum: maximum) } ?? true
    }

    public static func valid(_ value: String, maximum: Int) -> Bool {
        !value.isEmpty && value.utf8.count <= maximum && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

public struct LiveConnectionBatch: Codable, Sendable, Equatable, Identifiable {
    public enum Source: String, Codable, Sendable { case nettop, clash }
    public static let maximumRows = 128
    public let source: Source
    public let rows: [LiveConnection]
    public let truncated: Bool
    public let error: String?
    public var id: Source { source }

    public init(source: Source, rows: [LiveConnection] = [], truncated: Bool = false, error: String? = nil) {
        self.source = source
        self.rows = rows
        self.truncated = truncated
        self.error = error
    }

    public func validate() throws {
        guard rows.count <= Self.maximumRows, Set(rows.map(\.id)).count == rows.count,
              LiveConnection.optionalValid(error, maximum: 1024) else { throw LiveConnectionError.invalid }
        for row in rows { try row.validate() }
    }
}

public struct LiveConnectionSnapshot: Codable, Sendable, Equatable {
    public let capturedAt: Date
    public let day: String
    public let category: TrafficCategory
    public let networkGeneration: UInt64
    public let batches: [LiveConnectionBatch]

    public init(capturedAt: Date, day: String, category: TrafficCategory,
                networkGeneration: UInt64, batches: [LiveConnectionBatch]) {
        self.capturedAt = capturedAt
        self.day = day
        self.category = category
        self.networkGeneration = networkGeneration
        self.batches = batches
    }

    public func validate() throws {
        guard capturedAt.timeIntervalSince1970.isFinite, batches.count == 2,
              Set(batches.map(\.source)).count == 2 else { throw LiveConnectionError.invalid }
        for batch in batches { try batch.validate() }
        guard try JSONEncoder().encode(AgentReply.liveConnections(self)).count <= AgentEndpoint.maximumMessageBytes else {
            throw LiveConnectionError.invalid
        }
    }
}

public enum LiveConnectionError: Error, LocalizedError {
    case invalid
    public var errorDescription: String? { "连接明细格式无效或超过容量限制。" }
}
