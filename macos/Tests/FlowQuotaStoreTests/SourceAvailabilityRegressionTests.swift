import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaStore

@Test func timelineWithoutInterfaceCannotPresentRawProcessSources() async throws {
    let fixture = try StoreFixture(); defer { fixture.cleanup() }
    let store = try fixture.open()
    let now = fixture.clock.now()
    let key = "exec:/review"
    try await store.recordSample(day: fixture.day, increments: [
        UsageIncrement(identity: AppIdentity(key: key, name: "Review"), uploadedBytes: 100, downloadedBytes: 900)
    ], applicationObservedAt: now, observedApplicationKeys: [key])
    let start = fixture.calendar.startOfDay(for: now)
    let end = try #require(fixture.calendar.date(byAdding: .day, value: 1, to: start))
    let result = try await store.sourceTimeline(ApplicationTimelineQuery(day: fixture.day, category: .metered, start: start, end: end))
    #expect(result.sourcesResolved == true)
    #expect(result.buckets.isEmpty)
    #expect(try await store.interfaceUsage(day: fixture.day) == nil)
    try await store.close()
}
