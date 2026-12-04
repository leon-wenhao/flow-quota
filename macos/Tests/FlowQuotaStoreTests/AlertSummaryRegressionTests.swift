import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaStore

@Test func warmSummaryReadsAvoidRepeatedEvidenceDecodingAndKeepACKCurrent() async throws {
    let f = try StoreFixture(); defer { f.cleanup() }
    let store = try f.open()
    try await store.saveTrafficAlertPolicy(TrafficAlertPolicy(dailyInterfaceBytes: nil,
        interfaceBurstBytes: 200_000_000, applicationBurstBytes: nil, cooldownSeconds: 60, version: 2))
    let start = f.calendar.startOfDay(for: f.clock.now())
    let items = (0..<128).map { index in
        TrafficAlertApplication(identity: AppIdentity(key: "app:/Applications/" + String(repeating: "LongPath", count: 50) + "\(index).app",
            name: "Application \(index)"), uploadedBytes: 100, downloadedBytes: 200)
    }
    let evidence = TrafficAlertApplications(items: items, observedAt: f.clock.now())
    for index in 0..<256 {
        let event = TrafficAlertEvent(day: f.day, kind: .interfaceBurst, sourceName: "Interface",
            observedBytes: 200_000_000, thresholdBytes: 200_000_000, windowSeconds: 180, observedSeconds: 180,
            policyVersion: 2, occurredAt: start.addingTimeInterval(Double(index * 60)), applications: evidence)
        #expect(try await store.recordTrafficAlert(event))
    }
    let queryDB = try SQLiteConnection(path: f.path)
    let plan = try queryDB.query("""
        EXPLAIN QUERY PLAN SELECT id, scheduled_at_ms FROM traffic_alert_events
        WHERE day = ? AND category = ? ORDER BY occurred_at_ms DESC, id DESC LIMIT 256
        """, [.text(f.day), .text("metered")]) { $0.text(3) }
    print("Alert metadata query plan: \(plan)")
    try queryDB.close()
    let coldStart = ContinuousClock.now
    let cold = try await store.trafficAlertSummaries(day: f.day)
    let coldDuration = coldStart.duration(to: .now)
    #expect(cold.count == 256 && cold.allSatisfy { $0.applications == nil && $0.applicationSummary != nil })
    let warmStart = ContinuousClock.now
    for _ in 0..<3 { #expect(try await store.trafficAlertSummaries(day: f.day) == cold) }
    let warmDuration = warmStart.duration(to: .now)
    let event = try #require(cold.first)
    try await store.acknowledgeTrafficAlert(id: event.id, day: f.day)
    let acknowledged = try await store.trafficAlertSummaries(day: f.day)
    #expect(acknowledged.first?.scheduledAt != nil)
    #expect(acknowledged.first?.applicationSummary == event.applicationSummary)
    let detail = try await store.trafficAlertDetails(id: event.id, day: f.day, category: .metered)
    #expect(detail.applications?.items.count == 128)
    #expect(await store.trafficAlertSummaryCache.count == 256)
    f.clock.advance(86_400)
    try await store.prunePreviousDays()
    #expect(await store.trafficAlertSummaryCache.isEmpty)
    #expect(try await store.trafficAlertSummaries(day: f.day).isEmpty)
    print("Alert fixture 256×128: cold \(coldDuration), three warm reads \(warmDuration)")
    try await store.close()
}

@Test func invalidEvidenceIsVisibleAndNeverCachedAsHealthy() async throws {
    let f = try StoreFixture(); defer { f.cleanup() }
    let store = try f.open()
    let event = TrafficAlertEvent(day: f.day, kind: .dailyInterface, sourceName: "Interface",
        observedBytes: 1_000_000_000, thresholdBytes: 1_000_000_000, windowSeconds: 0, observedSeconds: 0,
        policyVersion: 1, occurredAt: f.clock.now())
    #expect(try await store.recordTrafficAlert(event))
    let db = try SQLiteConnection(path: f.path)
    try db.execute("UPDATE traffic_alert_events SET applications_json = '{invalid'")
    await #expect(throws: (any Error).self) { try await store.trafficAlertSummaries(day: f.day) }
    #expect(await store.trafficAlertSummaryCache.isEmpty)
    try db.execute("UPDATE traffic_alert_events SET applications_json = NULL")
    #expect(try await store.trafficAlertSummaries(day: f.day).count == 1)
    try db.close()
    try await store.close()
}
