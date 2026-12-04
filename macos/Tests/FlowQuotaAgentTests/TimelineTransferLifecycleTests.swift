import Foundation
import FlowQuotaCore
import FlowQuotaPlatform
import Testing
@testable import FlowQuotaAgent

private extension AgentRuntime {
    func installTransfer(_ data: Data, expires: UInt64) throws -> UUID {
        let id = UUID()
        timelineTransfer = TimelineTransfer(id: id, day: try LocalDay.key(for: Date(), in: .current), expires: expires, data: data)
        return id
    }
    func hasTimelineTransfer() -> Bool { timelineTransfer != nil }
}

@Test func timelineChunksFreezeEvidenceAndReleaseAfterLastPage() async throws {
    try await withRegressionRuntime { runtime, _, _, _, _ in
        let data = Data(repeating: 97, count: ApplicationTimelineChunk.maximumChunkBytes + 100)
        let id = try await runtime.installTransfer(data, expires: SamplingClock.nowNanoseconds + 30_000_000_000)
        guard case .applicationTimelineChunk(let first) = try await runtime.handle(.applicationTimelineChunk(id: id, offset: 0)),
              case .applicationTimelineChunk(let last) = try await runtime.handle(.applicationTimelineChunk(id: id, offset: first.data.count)) else {
            Issue.record("Expected bounded pages"); return
        }
        #expect(first.data + last.data == data)
        #expect(!(await runtime.hasTimelineTransfer()))
        await #expect(throws: (any Error).self) { try await runtime.handle(.applicationTimelineChunk(id: id, offset: 0)) }
    }
}

@Test func replacedExpiredAndMisalignedTransfersAreRejected() async throws {
    try await withRegressionRuntime { runtime, _, _, _, _ in
        let data = Data(repeating: 97, count: ApplicationTimelineChunk.maximumChunkBytes + 100)
        let old = try await runtime.installTransfer(data, expires: SamplingClock.nowNanoseconds + 30_000_000_000)
        let current = try await runtime.installTransfer(data, expires: SamplingClock.nowNanoseconds + 30_000_000_000)
        await #expect(throws: (any Error).self) { try await runtime.handle(.applicationTimelineChunk(id: old, offset: 0)) }
        await #expect(throws: (any Error).self) { try await runtime.handle(.applicationTimelineChunk(id: current, offset: 1)) }
        let expired = try await runtime.installTransfer(data, expires: 0)
        await #expect(throws: (any Error).self) { try await runtime.handle(.applicationTimelineChunk(id: expired, offset: 0)) }
        #expect(!(await runtime.hasTimelineTransfer()))
    }
}
