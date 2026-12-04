import Foundation
import Testing
@testable import FlowQuotaCore

@Test(arguments: [false, true])
func compactTimelineRoundTripsAllSourcesWithinBoundedChunks(longFields: Bool) throws {
    let start = Date(timeIntervalSince1970: 1_794_000_000)
    let query = ApplicationTimelineQuery(day: "2026-11-07", category: .metered,
        start: start, end: start.addingTimeInterval(86_400))
    let sourceCount = longFields ? 256 : 128
    let rows = (0..<sourceCount).flatMap { source in
        (0..<48).map { bucket in
            ApplicationUsageBucket(appKey: nil, name: String(repeating: "N", count: longFields ? 500 : 12) + String(source),
                startMilliseconds: Int64(start.timeIntervalSince1970 * 1000) + Int64(bucket) * 1_800_000,
                uploadedBytes: 1, downloadedBytes: 2, sampleCount: 1,
                clashSourceID: "source:" + String(source) + String(repeating: "\"", count: longFields ? 8170 : 30))
        }
    }
    let timeline = ApplicationUsageTimeline(query: query, bucketMinutes: 30, buckets: rows, sourcesResolved: true)
    let data = try JSONEncoder().encode(timeline)
    #expect(data.count <= ApplicationTimelineChunk.maximumTransferBytes)
    if !longFields { #expect(data.count < AgentEndpoint.maximumMessageBytes) }
    #expect(try JSONDecoder().decode(ApplicationUsageTimeline.self, from: data) == timeline)
    let id = UUID()
    for offset in stride(from: 0, to: data.count, by: ApplicationTimelineChunk.maximumChunkBytes) {
        let end = min(data.count, offset + ApplicationTimelineChunk.maximumChunkBytes)
        let chunk = ApplicationTimelineChunk(id: id, offset: offset, totalBytes: data.count, data: data.subdata(in: offset..<end))
        try chunk.validate(expectedID: id, expectedOffset: offset, expectedTotal: data.count)
        let reply = try JSONEncoder().encode(AgentReply.applicationTimelineChunk(chunk))
        #expect(reply.count <= AgentEndpoint.maximumMessageBytes)
    }
    print("Timeline fixture longFields=\(longFields): \(sourceCount) sources × 48 buckets, \(data.count) encoded bytes")
}

@Test func invalidChunkCannotChangeIdentityOffsetOrCapacity() {
    let id = UUID()
    let chunk = ApplicationTimelineChunk(id: id, offset: 0, totalBytes: 3, data: Data([1, 2, 3]))
    #expect(throws: (any Error).self) { try chunk.validate(expectedID: UUID(), expectedOffset: 0, expectedTotal: 3) }
    #expect(throws: (any Error).self) { try chunk.validate(expectedID: id, expectedOffset: 1, expectedTotal: 3) }
    #expect(throws: (any Error).self) { try chunk.validate(expectedID: id, expectedOffset: 0, expectedTotal: 4) }
}
