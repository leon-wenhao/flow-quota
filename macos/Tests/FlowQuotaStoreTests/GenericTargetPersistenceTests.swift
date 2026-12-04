import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaStore

struct GenericTargetPersistenceTests {
    private let kernel = AppIdentity(key: "exec:/Library/Application Support/clash-verge-service/cores/verge-mihomo", name: "verge-mihomo")

    private func record(_ store: QuotaStore, fixture f: StoreFixture,
                        category: TrafficCategory = .metered) async throws -> [ClashUsageSource] {
        try await store.recordSample(day: f.day, increments: [UsageIncrement(identity: kernel,
            uploadedBytes: 200, downloadedBytes: 400)],
            interfaceIncrement: InterfaceUsage(day: f.day, uploadedBytes: 200, downloadedBytes: 400), category: category,
            applicationObservedAt: f.clock.now(), observedApplicationKeys: [kernel.key], interfaceObservedAt: f.clock.now())
        let targets = [ClashDestination(kind: .domain, value: "api.alpha.example"),
                       ClashDestination(kind: .ip, value: "2001:db8::7")]
        let sources = targets.map { target in
            ClashUsageSource(id: target.sourceID, name: target.value + "（Clash）", uploadedBytes: 20, downloadedBytes: 40)
        }
        try await store.recordClashSources(sources, at: f.clock.now(), category: category)
        return sources
    }

    private func event(_ f: StoreFixture, evidence: TrafficAlertApplications) -> TrafficAlertEvent {
        TrafficAlertEvent(day: f.day, kind: .interfaceBurst, sourceName: "Physical interface",
            observedBytes: 200_000_000, thresholdBytes: 200_000_000, windowSeconds: 180,
            observedSeconds: 10, policyVersion: 1, occurredAt: f.clock.now(), applications: evidence)
    }

    @Test func targetsSurviveRestartAndAlertsFreezeThemWithoutChangingLedgers() async throws {
        let f = try StoreFixture(); defer { f.cleanup() }
        let store = try f.open()
        let sources = try await record(store, fixture: f)
        #expect(try await store.clashMinuteRows(day: f.day, category: .ordinary).isEmpty)
        let rawBefore = try await store.snapshot(day: f.day)
        let interfaceBefore = try await store.interfaceUsage(day: f.day)
        let daily = try #require(try await store.dailyReconciledTrafficBreakdown(day: f.day, category: .metered))
        #expect(daily.sources.reduce(0) { $0 + ($1.totalBytes ?? 0) } == 600)
        for source in sources {
            #expect(daily.sources.first { $0.id == "clash:" + source.id }?.totalBytes == 60)
        }
        let snapshot = try await store.dailyAlertApplications(day: f.day, category: .metered, observedAt: f.clock.now())
        let alert = event(f, evidence: snapshot)
        #expect(try await store.recordTrafficAlert(alert))
        // Later source updates must never rewrite the event's frozen target bytes.
        try await store.recordClashSources(sources, at: f.clock.now(), category: .metered)
        _ = try await record(store, fixture: f, category: .ordinary)
        let rawAfter = try await store.snapshot(day: f.day)
        #expect(rawAfter.map(\.identity) == rawBefore.map(\.identity))
        #expect(rawAfter.map(\.usage) == rawBefore.map(\.usage))
        #expect(try await store.interfaceUsage(day: f.day) == interfaceBefore)
        try await store.close()

        let reopened = try f.open()
        let rows = try await reopened.clashMinuteRows(day: f.day, category: .metered)
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.source.uploadedBytes == 40 && $0.source.downloadedBytes == 80 })
        #expect(rows.allSatisfy { $0.source.proxySource.target != nil })
        let ordinary = try await reopened.clashMinuteRows(day: f.day, category: .ordinary)
        #expect(ordinary.allSatisfy { $0.source.uploadedBytes == 20 && $0.source.downloadedBytes == 40 })
        let saved = try await reopened.trafficAlertDetails(id: alert.id, day: f.day, category: .metered)
        #expect(saved.applications == snapshot)
        #expect(saved.applications?.displaySources.filter { ClashDestination(sourceID: $0.id) != nil } == sources)
        let query = ApplicationTimelineQuery(day: f.day, category: .metered, start: f.clock.now(), end: f.clock.now().addingTimeInterval(300))
        let timeline = try await reopened.sourceTimeline(query)
        #expect(timeline.buckets.reduce(0) { $0 + $1.uploadedBytes + $1.downloadedBytes } == 600)
        #expect(timeline.buckets.filter { $0.clashSourceID?.hasPrefix("target:") == true }.count == 2)
        let db = try SQLiteConnection(path: f.path)
        #expect(try db.scalar("PRAGMA user_version") == 9)
        #expect(try db.query("PRAGMA integrity_check", row: { $0.text(0) }) == ["ok"])
        try db.close(); try await reopened.close()
    }

    @Test(arguments: [-86_400.0, 86_400.0])
    func changingDateDeletesAllTargetAggregatesAndFrozenLabels(delta: TimeInterval) async throws {
        let f = try StoreFixture(); defer { f.cleanup() }
        let store = try f.open()
        _ = try await record(store, fixture: f)
        let snapshot = try await store.dailyAlertApplications(day: f.day, category: .metered, observedAt: f.clock.now())
        #expect(try await store.recordTrafficAlert(event(f, evidence: snapshot)))
        let oldDay = f.day
        f.clock.advance(delta)
        try await store.prunePreviousDays()
        #expect(try await store.clashMinuteRows(day: oldDay, category: .metered).isEmpty)
        let db = try SQLiteConnection(path: f.path)
        #expect(try db.scalar("SELECT COUNT(*) FROM clash_source_usage_minutes") == 0)
        #expect(try db.scalar("SELECT COUNT(*) FROM traffic_alert_events") == 0)
        #expect(try db.scalar("PRAGMA secure_delete") == 1)
        try db.close(); try await store.close()
    }
}
