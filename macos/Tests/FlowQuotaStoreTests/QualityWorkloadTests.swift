import Foundation
import FlowQuotaCore
import Testing
@testable import FlowQuotaStore

/// Synthetic, fixed input for comparing SQLite write and rolling window costs.
/// Timing is reported separately from correctness to avoid host-dependent failures.
@Test func qualityWorkloadPreservesDirectionalTotals() async throws {
    let fixture = try StoreFixture()
    defer { fixture.cleanup() }
    let store = try fixture.open()
    let inputs = (1...32).map { index in
        UsageIncrement(identity: AppIdentity(key: "app:\(index)", name: "Fixture \(index)"),
                       uploadedBytes: Int64(index), downloadedBytes: 100)
    }
    let bytes = Dictionary(uniqueKeysWithValues: inputs.map { ($0.identity.key, $0.uploadedBytes) })
    let start = fixture.clock.now()
    let day = fixture.day
    let before = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<24 {
        try await store.recordSample(day: day, increments: inputs, category: .ordinary,
                                     applicationObservedAt: fixture.clock.now(), observedApplicationKeys: Set(bytes.keys))
        fixture.clock.advance(2)
    }
    let written = DispatchTime.now().uptimeNanoseconds
    var window = TrafficAlertWindow()
    var totals: [String: WindowUsage] = [:]
    for index in 0...90 {
        totals = try window.consume(bytes, uptime: UInt64(index) * 2_000_000_000,
                                    scope: "fixture", windowSeconds: 180, continuous: true)
    }
    let finished = DispatchTime.now().uptimeNanoseconds
    #expect(totals.count == 32)
    #expect(totals["app:32"]?.bytes == Int64(2880))
    for category in TrafficCategory.allCases {
        let query = ApplicationTimelineQuery(day: day, category: category, start: start,
                                             end: start.addingTimeInterval(3600))
        let rows = try await store.applicationTimeline(query).buckets
        let repetitions: Int64 = category == .ordinary ? 24 : 0
        #expect(rows.reduce(0) { $0 + $1.uploadedBytes } == 528 * repetitions)
        #expect(rows.reduce(0) { $0 + $1.downloadedBytes } == 3200 * repetitions)
    }
    try await store.close()
    print("FQ_TIMING store_ns=\(written - before) window_ns=\(finished - written)")
}
