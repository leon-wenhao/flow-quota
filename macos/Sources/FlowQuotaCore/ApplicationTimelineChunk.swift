import Foundation

/// Each XPC reply remains below 1 MiB including base64 and enum metadata. One
/// service transfer owns a frozen, bounded encoding; new queries replace it.
public struct ApplicationTimelineChunk: Codable, Sendable {
    public static let maximumChunkBytes = 524_288
    public static let maximumTransferBytes = 33_554_432
    public let id: UUID
    public let offset: Int
    public let totalBytes: Int
    public let data: Data

    public init(id: UUID, offset: Int, totalBytes: Int, data: Data) {
        self.id = id; self.offset = offset; self.totalBytes = totalBytes; self.data = data
    }

    public func validate(expectedID: UUID, expectedOffset: Int, expectedTotal: Int) throws {
        guard id == expectedID, offset == expectedOffset, totalBytes == expectedTotal,
              (1...Self.maximumTransferBytes).contains(totalBytes), offset >= 0, offset < totalBytes,
              data.count == min(Self.maximumChunkBytes, totalBytes - offset) else {
            throw ApplicationTimelineTransferError.invalid
        }
    }
}

public enum ApplicationTimelineTransferError: Error { case invalid }
