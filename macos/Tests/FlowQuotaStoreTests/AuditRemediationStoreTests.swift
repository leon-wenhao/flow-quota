import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaStore

struct AuditRemediationStoreTests {
    private let kernel = AppIdentity(
        key: "exec:/Library/Application Support/clash-verge-service/cores/verge-mihomo",
        name: "verge-mihomo"
    )

    private func recordKernel(_ store: QuotaStore, _ f: StoreFixture, down: Int64, seconds: Double = 0) async throws {
        try await store.recordSample(
            day: f.day,
            increments: [UsageIncrement(identity: kernel, uploadedBytes: 0, downloadedBytes: down)],
            interfaceIncrement: InterfaceUsage(day: f.day, uploadedBytes: 0, downloadedBytes: down),
            applicationObservedAt: f.clock.now().addingTimeInterval(seconds),
            observedApplicationKeys: [kernel.key],
            interfaceObservedAt: f.clock.now().addingTimeInterval(seconds)
        )
    }

    @Test func dailyAlertApplicationsFolds512ClashSourcesCleanlyAndPersistsAlert() async throws {
        let f = try StoreFixture(); defer { f.cleanup() }
        let store = try f.open()
        let domains = (0..<384).map {
            ClashUsageSource(id: "target:domain:d\($0).example", name: "d\($0).example（Clash）", uploadedBytes: 0, downloadedBytes: 10)
        }
        let apps = (0..<128).map {
            ClashUsageSource(id: "application:exec:/Applications/App\($0).app", name: "App\($0)（Clash）", uploadedBytes: 0, downloadedBytes: 5)
        }
        let total = domains.reduce(Int64(0)) { $0 + $1.downloadedBytes } + apps.reduce(Int64(0)) { $0 + $1.downloadedBytes }
        try await recordKernel(store, f, down: total)
        let outcome = try await store.recordClashSources(domains + apps, at: f.clock.now(), category: .metered)
        #expect(!outcome.hasCapacityLimit)

        let alertApps = try await store.dailyAlertApplications(day: f.day, category: .metered, observedAt: f.clock.now())
        let children = try #require(alertApps.items.first?.clashSources)
        #expect(children.count == 129)
        #expect(children.filter(\.identified).count == 128)
        #expect(apps.allSatisfy { app in children.contains { $0.id == app.id } })
        #expect(children.reduce(0) { $0 + $1.downloadedBytes } == total)
        #expect(alertApps.notice?.contains("其他未识别") == true)

        let event = TrafficAlertEvent(day: f.day, kind: .dailyInterface, sourceName: "Physical interface",
                                      observedBytes: 1_000_000_000, thresholdBytes: 1_000_000_000,
                                      windowSeconds: 0, observedSeconds: 0, policyVersion: 1,
                                      occurredAt: f.clock.now(), applications: alertApps)
        #expect(try await store.recordTrafficAlert(event))
        try await store.close()
    }

    @Test func clashPersistenceFiltersZerosReservesAppSlotsAndRejectsReservedIDs() async throws {
        let f = try StoreFixture(); defer { f.cleanup() }
        let store = try f.open()
        // Zero-byte sources do not consume slots or write rows.
        let zeros = (0..<10).map {
            ClashUsageSource(id: "target:domain:zero\($0).example", name: "zero\($0)", uploadedBytes: 0, downloadedBytes: 0)
        }
        let zeroOutcome = try await store.recordClashSources(zeros, at: f.clock.now(), category: .metered)
        #expect(!zeroOutcome.hasCapacityLimit)
        #expect(try await store.clashMinuteRows(day: f.day, category: .metered).isEmpty)

        // Reserved IDs with identified == true are rejected (P2-14).
        for reserved in [ClashUsageBreakdown.unknownID, ReconciledTrafficBreakdown.unidentifiedID] {
            await #expect(throws: StoreError.self) {
                try await store.recordClashSources([
                    ClashUsageSource(id: reserved, name: "Spoof", uploadedBytes: 0, downloadedBytes: 1, identified: true)
                ], at: f.clock.now(), category: .metered)
            }
        }

        // Non-app targets cap at 384, leaving 128 reserved slots for confirmed apps across restarts (P1-11).
        let domains = (0..<385).map {
            ClashUsageSource(id: "target:domain:dom\($0).example", name: "dom\($0)", uploadedBytes: 0, downloadedBytes: 1)
        }
        let domainOutcome = try await store.recordClashSources(domains, at: f.clock.now(), category: .metered)
        #expect(domainOutcome == ClashSourceWriteOutcome(droppedSources: 1, rowLimitReached: false))
        #expect(try await store.clashMinuteRows(day: f.day, category: .metered).count == 384)

        try await store.close()
        let reopened = try f.open()
        let confirmedApp = ClashUsageSource(id: "application:exec:/Safari", name: "Safari（Clash）", uploadedBytes: 0, downloadedBytes: 42)
        let extraDomain = ClashUsageSource(id: "target:domain:extra.example", name: "extra", uploadedBytes: 0, downloadedBytes: 1)
        let postRestart = try await reopened.recordClashSources([confirmedApp, extraDomain], at: f.clock.now(), category: .metered)
        #expect(postRestart == ClashSourceWriteOutcome(droppedSources: 1, rowLimitReached: false))
        let obs = try await reopened.dailyClashObservations(day: f.day, category: .metered)
        #expect(obs.contains { $0.id == confirmedApp.id && $0.downloadedBytes == 42 })
        #expect(!obs.contains { $0.id == extraDomain.id })
        try await reopened.close()
    }

    @Test func midDayNameChangeSucceedsWhileIdentifiedFlipAcrossMinutesConflicts() async throws {
        let f = try StoreFixture(); defer { f.cleanup() }
        let store = try f.open()
        try await recordKernel(store, f, down: 100, seconds: 0)
        try await recordKernel(store, f, down: 100, seconds: 60)
        let id = "application:exec:/Applications/Browser.app"
        try await store.recordClashSources([
            ClashUsageSource(id: id, name: "Browser v1（Clash）", uploadedBytes: 0, downloadedBytes: 40)
        ], at: f.clock.now(), category: .metered)
        try await store.recordClashSources([
            ClashUsageSource(id: id, name: "Browser v2（Clash）", uploadedBytes: 0, downloadedBytes: 60)
        ], at: f.clock.now().addingTimeInterval(60), category: .metered)

        let observations = try await store.dailyClashObservations(day: f.day, category: .metered)
        #expect(observations.first?.name == "Browser v2（Clash）")
        #expect(observations.first?.downloadedBytes == 100)
        let reconciled = try #require(try await store.dailyReconciledTrafficBreakdown(day: f.day, category: .metered))
        #expect(reconciled.sources.first { $0.id == "clash:" + id }?.name == "Browser v2（Clash）")
        let query = ApplicationTimelineQuery(day: f.day, category: .metered, start: f.clock.now(), end: f.clock.now().addingTimeInterval(300))
        let timeline = try await store.sourceTimeline(query)
        #expect(timeline.buckets.first { $0.clashSourceID == id }?.name == "Browser v2（Clash）")

        // Flipping identified from true to false across minutes must still be rejected.
        await #expect(throws: StoreError.self) {
            try await store.recordClashSources([
                ClashUsageSource(id: id, name: "Browser v2（Clash）", uploadedBytes: 0, downloadedBytes: 1, identified: false)
            ], at: f.clock.now().addingTimeInterval(120), category: .metered)
        }
        try await store.close()
    }

    @Test func embeddedNULAndInvalidTimelineParamsAndDuplicateSampleCountAreHandled() async throws {
        let f = try StoreFixture(); defer { f.cleanup() }
        let store = try f.open()
        let db = try SQLiteConnection(path: f.path)
        let minute = Int64(f.clock.now().timeIntervalSince1970 * 1_000)
        try db.execute("""
            INSERT INTO clash_source_usage_minutes
            VALUES (?, 'metered', ?, 'bad' || char(0) || 'id', 'Bad', 1, 0, 1, 1)
            """, [.text(f.day), .integer(minute)])
        await #expect(throws: (any Error).self) {
            _ = try await store.clashMinuteRows(day: f.day, category: .metered)
        }
        await #expect(throws: (any Error).self) {
            _ = try await store.dailyClashObservations(day: f.day, category: .metered)
        }
        try db.execute("DELETE FROM clash_source_usage_minutes")

        // P2-16: bucketMinutes validation & duplicate key sample_count deduplication.
        let app = AppIdentity(key: "signed:dup", name: "Dup")
        try await store.recordSample(day: f.day, increments: [
            UsageIncrement(identity: app, uploadedBytes: 10, downloadedBytes: 20),
            UsageIncrement(identity: app, uploadedBytes: 5, downloadedBytes: 15)
        ], applicationObservedAt: f.clock.now(), observedApplicationKeys: [app.key])
        let query = ApplicationTimelineQuery(day: f.day, category: .metered, start: f.clock.now(), end: f.clock.now().addingTimeInterval(300), appKey: app.key)
        await #expect(throws: StoreError.self) {
            _ = try await store.applicationTimelineRows(query, bucketMinutes: 0)
        }
        await #expect(throws: StoreError.self) {
            _ = try await store.applicationTimelineRows(query, bucketMinutes: 1441)
        }
        let singleTimeline = try await store.sourceTimeline(query)
        #expect(singleTimeline.sourcesResolved == false)
        #expect(singleTimeline.buckets.first?.sampleCount == 1)
        #expect(singleTimeline.buckets.first?.uploadedBytes == 15)
        #expect(singleTimeline.buckets.first?.downloadedBytes == 35)

        // P2-19: Alert at 23:59:59.9996 must not roll over into next day.
        let endOfDay = f.calendar.startOfDay(for: f.clock.now()).addingTimeInterval(86_399.9996)
        let alert = f.alert(at: endOfDay)
        #expect(try await store.recordTrafficAlert(alert))
        try db.close(); try await store.close()
    }
}
