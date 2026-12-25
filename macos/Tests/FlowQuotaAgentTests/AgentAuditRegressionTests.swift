import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaPlatform
@testable import FlowQuotaStore
@testable import FlowQuotaAgent

private final class MutablePathClock: @unchecked Sendable {
    private let lock = NSLock()
    private var path = NetworkObservation(state: .expensive, message: "test", generation: 1, interfaceIndexes: [4])
    private var uptime: UInt64 = 1_000_000_000

    func currentPath() -> NetworkObservation { lock.withLock { path } }
    func setPath(_ next: NetworkObservation) { lock.withLock { path = next } }
    func currentUptime() -> UInt64 { lock.withLock { uptime } }
    func setUptime(_ next: UInt64) { lock.withLock { uptime = next } }
}

private final class FirstRunGate: @unchecked Sendable {
    private let lock = NSLock()
    private var startedFirst = false

    func claimFirst() -> Bool {
        lock.withLock {
            if !startedFirst { startedFirst = true; return true }
            return false
        }
    }

    var hasStarted: Bool { lock.withLock { startedFirst } }
}

private func makeTempStore() throws -> (URL, QuotaStore) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = try QuotaStore(path: dir.appendingPathComponent("quota.sqlite").path)
    return (dir, store)
}

struct AgentAuditRegressionTests {
    // MARK: - P0-1: Worst-case dual-category snapshot <= 1 MiB XPC limit

    @Test func worstCaseDualCategorySnapshotFitsWithinOneMiBAndPreservesPendingAlerts() async throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = MutablePathClock()
        let runtime = AgentRuntime(store: store, networkObservation: { clock.currentPath() },
                                   samplingTime: { clock.currentUptime() })
        let start = Calendar.current.startOfDay(for: Date())
        let day = try LocalDay.key(for: start, in: .current)
        let longPrefix = String(repeating: "segment/", count: 24)
        var categorySnapshots: [TrafficCategorySnapshot] = []
        var expectedPendingIDs: Set<String> = []
        var savedPolicy = TrafficAlertPolicy.disabled

        for category in TrafficCategory.allCases {
            let currentPolicy = try await store.trafficAlertPolicy(category: category)
            let updatedPolicy = try TrafficAlertPolicy(dailyInterfaceBytes: 100_000_000, interfaceBurstBytes: 100_000_000,
                applicationBurstBytes: 100_000_000, windowSeconds: 180, cooldownSeconds: 600, version: currentPolicy.version + 1)
            try await store.saveTrafficAlertPolicy(updatedPolicy, category: category)
            let activePolicy = try await store.trafficAlertPolicy(category: category)
            savedPolicy = activePolicy

            // Insert 80 distinct applicationBurst events per category (160 total <= 256 DB cap).
            // Acknowledge the newest 79 so the oldest event sits at index 79 (past the 64-event snapshot slice).
            for i in 0..<80 {
                let event = TrafficAlertEvent(category: category, day: day, kind: .applicationBurst,
                    sourceKey: "app:/Applications/PendingTest\(i).app", sourceName: "PendingTest\(i)",
                    observedBytes: 200_000_000 + Int64(i), thresholdBytes: 100_000_000,
                    windowSeconds: 180, observedSeconds: 60, policyVersion: activePolicy.version,
                    occurredAt: start.addingTimeInterval(Double(i + 1)))
                #expect(try await store.recordTrafficAlert(event) == true)
                if i == 0 {
                    expectedPendingIDs.insert(event.id)
                } else {
                    try await store.acknowledgeTrafficAlert(id: event.id, day: day)
                }
            }

            let apps: [ApplicationSnapshot] = (0..<128).map { i in
                let key = "app:/Applications/\(longPrefix)App\(i).app"
                let identity = AppIdentity(key: key, name: "Application \(i) " + String(repeating: "A", count: 80))
                return ApplicationSnapshot(identity: identity, rule: nil,
                    usage: DailyUsage(appKey: key, day: day, uploadedBytes: Int64(i + 1) * 100, downloadedBytes: Int64(i + 1) * 200))
            }
            let minutes: [InterfaceUsageMinute] = (0..<1_440).map { m in
                InterfaceUsageMinute(minuteStartMilliseconds: Int64(start.timeIntervalSince1970 * 1000) + Int64(m) * 60_000,
                    uploadedBytes: 1_000, downloadedBytes: 2_000, sampleCount: 30)
            }
            let clashObs: [ClashUsageSource] = (0..<512).map { i in
                ClashUsageSource(id: "application:app:/Applications/\(longPrefix)ClashApp\(i).app",
                    name: "ClashSource-\(i)-" + String(repeating: "X", count: 90) + "（Clash）",
                    uploadedBytes: Int64(1000 - i), downloadedBytes: Int64(2000 - i))
            }
            let proxySources = clashObs.map(\.proxySource)
            let reconciledSources: [ReconciledTrafficSource] = clashObs.map {
                ReconciledTrafficSource(id: "clash:" + $0.id, name: $0.name, kind: .clash,
                    uploadedBytes: $0.uploadedBytes, downloadedBytes: $0.downloadedBytes)
            }
            let syntheticEvents: [TrafficAlertEvent] = (0..<256).map { i in
                TrafficAlertEvent(category: category, day: day, kind: .interfaceBurst,
                    sourceName: "本机计量接口", observedBytes: 200_000_000 + Int64(i), thresholdBytes: 100_000_000,
                    windowSeconds: 180, observedSeconds: 60, policyVersion: activePolicy.version,
                    occurredAt: start.addingTimeInterval(Double(i + 1)),
                    scheduledAt: start.addingTimeInterval(Double(i + 2)),
                    applicationSummary: "App0, App1, App2")
            }

            categorySnapshots.append(TrafficCategorySnapshot(category: category, applications: apps,
                applicationsAvailable: true, sampledAt: start.addingTimeInterval(60),
                interfaceUsage: InterfaceUsage(day: day, uploadedBytes: 1_440_000, downloadedBytes: 2_880_000),
                interfaceSampledAt: start.addingTimeInterval(60), interfaceMessage: "ok",
                trafficAlertPolicy: activePolicy, trafficAlertEvents: syntheticEvents,
                interfaceUsageMinutes: minutes,
                mihomoProxy: MihomoProxySnapshot(status: .observing, activeConnectionCount: 512,
                    uploadedBytes: 500_000, downloadedBytes: 1_000_000, sources: proxySources,
                    sampledAt: start.addingTimeInterval(60), message: "ok", day: day, category: category),
                clashBreakdown: nil, clashSourceObservations: clashObs,
                reconciledTraffic: ReconciledTrafficBreakdown(sources: reconciledSources),
                trafficAlertTotalCount: syntheticEvents.count))
        }

        // Verify live runtime.snapshot() slices events to 64, sets totalCount == 80, extracts pending past index 64, and omits clashBreakdown.
        let liveSnap = try await runtime.snapshot()
        for category in TrafficCategory.allCases {
            let cat = try #require(liveSnap.usage(for: category))
            #expect(cat.trafficAlertEvents.count == 64)
            #expect(cat.trafficAlertTotalCount == 80)
            #expect(cat.clashBreakdown == nil)
        }
        #expect(Set(liveSnap.pendingTrafficAlerts.map(\.id)) == expectedPendingIDs)

        // Now stress-test boundedForTransport() on the full worst-case 512x2 + 256x2 + 1440x2 + 128x2 snapshot.
        let oversized = AgentSnapshot(generatedAt: start.addingTimeInterval(60), network: .expensive,
            readiness: .notInstalled, applications: categorySnapshots[0].applications,
            message: "ok", monitoring: .collecting, samplingEnabled: true, sampledAt: start.addingTimeInterval(60),
            coverageMessage: "coverage", interfaceUsage: categorySnapshots[0].interfaceUsage,
            interfaceSampledAt: start.addingTimeInterval(60), interfaceMessage: "ok",
            trafficAlertPolicy: savedPolicy, trafficAlertEvents: categorySnapshots[0].trafficAlertEvents,
            pendingTrafficAlerts: liveSnap.pendingTrafficAlerts, trafficAlertMessage: "ok",
            trafficCategories: categorySnapshots, mihomoProxy: categorySnapshots[0].mihomoProxy,
            networkGeneration: 1, trafficAlertDiagnostics: [ServiceDiagnostic(area: .storage, message: "diag")])

        #expect(AgentSnapshot.encodedSize(oversized) > AgentEndpoint.maximumMessageBytes)
        let bounded = oversized.boundedForTransport()
        let encodedBytes = try JSONEncoder().encode(AgentReply.snapshot(bounded)).count
        #expect(encodedBytes <= AgentEndpoint.maximumMessageBytes)
        // Must never drop core telemetry, pending alerts, monitoring, or diagnostics.
        #expect(bounded.interfaceUsage == oversized.interfaceUsage)
        #expect(bounded.pendingTrafficAlerts == oversized.pendingTrafficAlerts)
        #expect(bounded.monitoring == .collecting)
        #expect(bounded.trafficAlertDiagnostics == oversized.trafficAlertDiagnostics)
        #expect(bounded.usage(for: .metered)?.interfaceUsageMinutes?.count == 1_440)
        #expect(bounded.usage(for: .ordinary)?.interfaceUsageMinutes?.count == 1_440)
        try await store.close()
    }

    // MARK: - P1-01: Alert window & DB capacity isolation without baseline reset

    @Test func clashAlertWindowLimitAndPolicyFailureNeverResetMihomoBaseline() async throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = MutablePathClock()
        let runtime = AgentRuntime(store: store, networkObservation: { clock.currentPath() },
                                   samplingTime: { clock.currentUptime() })
        let origin = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3_600)

        func makeBatch(count: Int, bytes: Int64) throws -> MihomoAPIResponse {
            let conns: [[String: Any]] = (0..<count).map { i in
                ["id": "c-\(i)", "upload": bytes, "download": bytes * 2,
                 "metadata": ["host": "s\(i).example"], "chains": []]
            }
            return try MihomoAPIResponse.decode(JSONSerialization.data(withJSONObject: [
                "uploadTotal": Int64(count) * bytes, "downloadTotal": Int64(count) * bytes * 2, "connections": conns
            ]))
        }

        // Frame 1 (baseline) + Frame 2 with 135 distinct Clash sources (>128 alert window cap).
        clock.setUptime(1_000_000_000)
        await runtime.ingestMihomo(try makeBatch(count: 135, bytes: 100), generation: 0, capturedAt: origin)
        clock.setUptime(3_000_000_000)
        await runtime.ingestMihomo(try makeBatch(count: 135, bytes: 110), generation: 0, capturedAt: origin.addingTimeInterval(2))

        #expect(await runtime.mihomoProxy.status == .observing)
        #expect(await runtime.mihomoProxy.uploadedBytes == 1_350)
        #expect(await runtime.clashAlertAttributionMessage.contains("128"))

        // Frame 3 must continue accumulating seamlessly without a baseline reset!
        clock.setUptime(5_000_000_000)
        await runtime.ingestMihomo(try makeBatch(count: 135, bytes: 120), generation: 0, capturedAt: origin.addingTimeInterval(4))
        #expect(await runtime.mihomoProxy.status == .observing)
        #expect(await runtime.mihomoProxy.uploadedBytes == 2_700)
        let snap = try await runtime.snapshot()
        #expect(snap.trafficAlertDiagnostics?.contains { $0.area == .attribution && $0.message.contains("128") } == true)
        try await store.close()
    }

    // MARK: - P1-03: pruneIfNeeded failure surfaces retentionError without bricking snapshot or killing nettop

    @Test func retentionFailureSurfacesInSnapshotAndDoesNotKillIngest() async throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = MutablePathClock()
        let runtime = AgentRuntime(store: store, networkObservation: { clock.currentPath() },
                                   samplingTime: { clock.currentUptime() })
        let yesterday = try LocalDay.key(for: Date().addingTimeInterval(-86_400), in: .current)
        try await store.recordSample(day: yesterday, increments: [],
            interfaceIncrement: InterfaceUsage(day: yesterday, uploadedBytes: 10, downloadedBytes: 20))
        // Inject a DELETE trigger fault on daily_interface_usage so prunePreviousDays() fails.
        try await store.setPruneFault(true)

        // snapshot() must NOT throw; it must surface retentionError in coverageMessage.
        let snap = try await runtime.snapshot()
        #expect(snap.coverageMessage.contains("simulated prune lock"))

        // ingest() must NOT throw (keeping nettop alive) and must refuse writing stale-day bytes.
        let frame = NettopFrame(sequence: 1, capturedAt: Date(), uptime: clock.currentUptime(), counters: [])
        try await runtime.ingest(frame, generation: 0)
        #expect(await runtime.monitoring != .failed)
        #expect(await runtime.retentionError?.contains("simulated prune lock") == true)

        // Clear fault: next snapshot prunes cleanly and clears retentionError.
        try await store.setPruneFault(false)
        let recovered = try await runtime.snapshot()
        #expect(!recovered.coverageMessage.contains("simulated prune lock"))
        #expect(try await store.interfaceUsage(day: yesterday) == nil)
        try await store.close()
    }

    // MARK: - P1-04 & P1-06 & P1-09 & P2-08

    @Test func retentionPurgesStagedOldDayAlertsAndTerminationRejectsStartMonitoring() async throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = MutablePathClock()
        let runtime = AgentRuntime(store: store, networkObservation: { clock.currentPath() },
                                   samplingTime: { clock.currentUptime() })
        let yesterdayDate = Date().addingTimeInterval(-86_400)
        let yesterday = try LocalDay.key(for: yesterdayDate, in: .current)
        let today = try LocalDay.key(for: Date(), in: .current)

        // Stage Day-1 alert event on inactive .ordinary category (P1-04c).
        let staleEvent = TrafficAlertEvent(category: .ordinary, day: yesterday, kind: .interfaceBurst,
            sourceName: "本机计量接口", observedBytes: 5_000, thresholdBytes: 1_000,
            windowSeconds: 180, observedSeconds: 60, policyVersion: 1, occurredAt: yesterdayDate)
        try await runtime.stageAlertForTest(staleEvent)
        #expect(await runtime.trafficAlertWrites.count == 1)

        try await runtime.pruneIfNeeded(day: today)
        #expect(await runtime.trafficAlertWrites.count == 0)

        // P1-09: Monotonic staleness triggers > 12s regardless of wall clock.
        await runtime.markSamplingStartedForTest(uptime: 1_000_000_000)
        clock.setUptime(14_000_000_001)
        let staleSnap = try await runtime.snapshot()
        #expect(staleSnap.monitoring == .failed)
        #expect(staleSnap.message.contains("采样超时"))

        // P1-06: shutdownForTermination rejects subsequent .startMonitoring.
        await runtime.shutdownForTermination()
        await #expect(throws: (any Error).self) {
            _ = try await runtime.handle(.startMonitoring)
        }
        try await store.close()
    }

    @Test func cancelledLiveConnectionReadClearsThrottleCooldownImmediately() async throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = MutablePathClock()
        let gate = FirstRunGate()
        let runtime = AgentRuntime(store: store, networkObservation: { clock.currentPath() },
            readLiveNettop: {
                if gate.claimFirst() { try await Task.sleep(for: .seconds(2)) }
                return LiveConnectionBatch(source: .nettop)
            }, readLiveClash: { LiveConnectionBatch(source: .clash) })
        await runtime.markCollectingForTest()

        let id1 = UUID()
        let pending = Task { try await runtime.handle(.liveConnections(id: id1, category: .metered)) }
        let deadline = ContinuousClock.now + .seconds(2)
        while !gate.hasStarted, ContinuousClock.now < deadline { await Task.yield() }
        _ = try await runtime.handle(.cancelLiveConnections(id: id1))
        await #expect(throws: CancellationError.self) { _ = try await pending.value }

        // Immediate retry must succeed without hitting the 2-second throttle cooldown!
        guard case .liveConnections = try await runtime.handle(.liveConnections(id: UUID(), category: .metered)) else {
            Issue.record("Expected immediate retry to succeed after cancelled read")
            return
        }
        try await store.close()
    }

    @Test func pausedMonitoringIntentSurvivesAgentRestartAndCorruptionFailsSafePaused() async throws {
        let (dir, store) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let intentURL = dir.appendingPathComponent("monitoring-intent.json")
        let intentStore = MonitoringIntentStore(fileURL: intentURL)
        let clock = MutablePathClock()

        let runtime1 = AgentRuntime(store: store, intentStore: intentStore,
                                    networkObservation: { clock.currentPath() },
                                    samplingTime: { clock.currentUptime() })
        _ = try await runtime1.handle(.stopProtection)
        #expect(try intentStore.readPaused() == true)

        // Simulated LaunchAgent restart must keep monitoring paused rather than resuming collection.
        let runtime2 = AgentRuntime(store: store, intentStore: intentStore,
                                    networkObservation: { clock.currentPath() },
                                    samplingTime: { clock.currentUptime() })
        await runtime2.applyStartupMonitoringIntent()
        #expect(await runtime2.monitoring == .paused)
        #expect(await runtime2.samplingTask == nil)
        #expect(await runtime2.interfaceTask == nil)

        // Termination of an active agent does not overwrite an unpaused intent.
        try intentStore.savePaused(false)
        await runtime2.shutdownForTermination()
        #expect(try intentStore.readPaused() == false)

        // Corrupt intent file fails safe into paused with a visible diagnostic message.
        try Data("{corrupt".utf8).write(to: intentURL)
        let runtime3 = AgentRuntime(store: store, intentStore: intentStore,
                                    networkObservation: { clock.currentPath() },
                                    samplingTime: { clock.currentUptime() })
        await runtime3.applyStartupMonitoringIntent()
        #expect(await runtime3.monitoring == .paused)
        #expect(await runtime3.samplingTask == nil)
        #expect(await runtime3.monitoringMessage.contains("保持暂停"))
        try await store.close()
    }
}

private extension QuotaStore {
    func setPruneFault(_ enabled: Bool) throws {
        if enabled {
            try database.execute("""
                CREATE TRIGGER fail_prune BEFORE DELETE ON daily_interface_usage
                BEGIN SELECT RAISE(ABORT, 'simulated prune lock'); END
                """)
        } else {
            try database.execute("DROP TRIGGER fail_prune")
        }
    }
}

private extension AgentRuntime {
    func stageAlertForTest(_ event: TrafficAlertEvent) throws {
        try trafficAlertWrites.stage(event)
    }

    func markSamplingStartedForTest(uptime: UInt64) {
        monitoring = .collecting
        samplingStartedAt = Date()
        samplingStartedUptime = uptime
        sampledAt = nil
        sampledUptime = nil
    }

    func markCollectingForTest() {
        monitoring = .collecting
    }
}
