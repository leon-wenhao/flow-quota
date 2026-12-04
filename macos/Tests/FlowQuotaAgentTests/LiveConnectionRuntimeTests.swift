import Foundation
import FlowQuotaCore
import FlowQuotaPlatform
import FlowQuotaStore
import Testing
@testable import FlowQuotaAgent

private final class LivePathBox: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 1
    private var entered = false
    func read() -> NetworkObservation {
        lock.lock()
        defer { lock.unlock() }
        return NetworkObservation(state: .ordinary, message: "fixture", generation: generation)
    }
    func change() { lock.lock(); generation += 1; lock.unlock() }
    func markEntered() { lock.lock(); entered = true; lock.unlock() }
    func hasEntered() -> Bool { lock.lock(); defer { lock.unlock() }; return entered }
}

private extension AgentRuntime {
    func prepareLiveFixture() { monitoring = .collecting }
    func activeLiveID() -> UUID? { liveConnectionID }
}

private struct LiveStoreFixture {
    let folder: URL
    let store: QuotaStore
    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try QuotaStore(path: folder.appendingPathComponent("quota.sqlite").path)
    }
    func cleanup() async throws {
        try await store.close()
        try FileManager.default.removeItem(at: folder)
    }
}

private func waitForLiveRead(_ path: LivePathBox) async {
    let deadline = ContinuousClock.now + .seconds(2)
    while !path.hasEntered(), ContinuousClock.now < deadline { await Task.yield() }
    #expect(path.hasEntered())
}

struct LiveConnectionRuntimeTests {
    @Test func independentSourceFailureDoesNotWriteTrafficAndPausedReadsAreRejected() async throws {
        let fixture = try LiveStoreFixture()
        let path = LivePathBox()
        let row = LiveConnection(id: "fixture", processName: "helper", connection: "tcp4 fixture",
                                 uploadedBytes: 10, downloadedBytes: 20)
        let runtime = AgentRuntime(store: fixture.store, networkObservation: path.read,
            readLiveNettop: { LiveConnectionBatch(source: .nettop, rows: [row]) },
            readLiveClash: { throw LiveConnectionError.invalid })
        // Paused/unstarted requests must never invoke either platform reader.
        await #expect(throws: (any Error).self) {
            try await runtime.handle(.liveConnections(id: UUID(), category: .ordinary))
        }
        await runtime.prepareLiveFixture()
        guard case .liveConnections(let result) = try await runtime.handle(.liveConnections(id: UUID(), category: .ordinary)) else {
            Issue.record("missing connection response")
            return
        }
        #expect(result.batches[0].rows == [row])
        #expect(result.batches[1].error != nil)
        #expect(result.networkGeneration == 1)
        let day = try LocalDay.key(for: Date(), in: .current)
        #expect(try await fixture.store.snapshot(day: day, category: .ordinary).isEmpty)
        #expect(try await fixture.store.interfaceUsage(day: day, category: .ordinary) == nil)
        await #expect(throws: (any Error).self) {
            try await runtime.handle(.liveConnections(id: UUID(), category: .ordinary))
        }
        try await fixture.cleanup()
    }

    @Test func cancellationBeforeReadNeverStartsPlatformReaders() async throws {
        let fixture = try LiveStoreFixture()
        let path = LivePathBox()
        let runtime = AgentRuntime(store: fixture.store, networkObservation: path.read,
            readLiveNettop: {
                path.markEntered()
                return LiveConnectionBatch(source: .nettop)
            }, readLiveClash: {
                path.markEntered()
                return LiveConnectionBatch(source: .clash)
            })
        await runtime.prepareLiveFixture()
        let id = UUID()
        _ = try await runtime.handle(.cancelLiveConnections(id: id))
        await #expect(throws: CancellationError.self) {
            try await runtime.handle(.liveConnections(id: id, category: .ordinary))
        }
        #expect(!path.hasEntered())
        #expect(await runtime.activeLiveID() == nil)
        try await fixture.cleanup()
    }

    @Test func matchingCancellationStopsRequestAndWrongIDCannotCancelIt() async throws {
        let fixture = try LiveStoreFixture()
        let path = LivePathBox()
        let runtime = AgentRuntime(store: fixture.store, networkObservation: path.read,
            readLiveNettop: {
                path.markEntered()
                try await Task.sleep(for: .seconds(2))
                return LiveConnectionBatch(source: .nettop)
            }, readLiveClash: { LiveConnectionBatch(source: .clash) })
        await runtime.prepareLiveFixture()
        let id = UUID()
        let pending = Task { try await runtime.handle(.liveConnections(id: id, category: .ordinary)) }
        await waitForLiveRead(path)
        _ = try await runtime.handle(.cancelLiveConnections(id: UUID()))
        #expect(await runtime.activeLiveID() == id)
        _ = try await runtime.handle(.cancelLiveConnections(id: id))
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(await runtime.activeLiveID() == nil)
        try await fixture.cleanup()
    }

    @Test func changedPathAndPauseDiscardResultsAndDoNotLeaveAnActiveRequest() async throws {
        for pause in [false, true] {
            let fixture = try LiveStoreFixture()
            let path = LivePathBox()
            let runtime = AgentRuntime(store: fixture.store, networkObservation: path.read,
                readLiveNettop: {
                    path.markEntered()
                    try await Task.sleep(for: .milliseconds(80))
                    return LiveConnectionBatch(source: .nettop)
                }, readLiveClash: { LiveConnectionBatch(source: .clash) })
            await runtime.prepareLiveFixture()
            let pending = Task { try await runtime.handle(.liveConnections(id: UUID(), category: .ordinary)) }
            await waitForLiveRead(path)
            if pause { await runtime.stopMonitoring() } else { path.change() }
            await #expect(throws: (any Error).self) { try await pending.value }
            #expect(await runtime.activeLiveID() == nil)
            try await fixture.cleanup()
        }
    }
}
