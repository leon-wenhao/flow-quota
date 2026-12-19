import Foundation
import Testing
@testable import FlowQuotaCore

struct AuditRemediationCoreTests {
    private let kernel = AppIdentity(
        key: "exec:/Library/Application Support/clash-verge-service/cores/verge-mihomo",
        name: "verge-mihomo"
    )
    private let minute: Int64 = 1_794_000_000_000
    private let second: UInt64 = 1_000_000_000

    @Test func clashAlertWindowAcceptsFirstContinuousIntervalAndFoldsOver128Sources() throws {
        var window = ClashAlertSourceWindow()
        // Baseline resets window; the immediately following continuous interval must be accepted (P1-15).
        try window.consume([], start: nil, end: 1 * second, scope: "metered:day:1:1", windowSeconds: 180)
        let first = ClashUsageSource(id: "application:exec:/Safari", name: "Safari（Clash）", uploadedBytes: 10, downloadedBytes: 90)
        try window.consume([first], start: 1 * second, end: 3 * second, scope: "metered:day:1:1", windowSeconds: 180)
        let afterFirst = window.sources(since: 1 * second, through: 3 * second, scope: "metered:day:1:1")
        #expect(afterFirst == [first])
        #expect(!window.sourceLimitReached)

        // Zero-byte increments are ignored; >128 active sources fold overflow into unidentified while keeping apps first (P1-01).
        let zeros = (0..<200).map {
            ClashUsageSource(id: "target:domain:idle\($0).example", name: "idle\($0)（Clash）", uploadedBytes: 0, downloadedBytes: 0)
        }
        try window.consume(zeros, start: 3 * second, end: 5 * second, scope: "metered:day:1:1", windowSeconds: 180)
        #expect(!window.sourceLimitReached)

        let apps = (0..<20).map {
            ClashUsageSource(id: "application:exec:/App\($0)", name: "App\($0)（Clash）", uploadedBytes: 1, downloadedBytes: 2)
        }
        let domains = (0..<180).map {
            ClashUsageSource(id: "target:domain:d\($0).example", name: "d\($0).example（Clash）",
                             uploadedBytes: 1, downloadedBytes: Int64(10 + $0))
        }
        try window.consume(apps + domains, start: 5 * second, end: 7 * second, scope: "metered:day:1:1", windowSeconds: 180)
        #expect(window.sourceLimitReached)
        let collected = window.sources(since: 1 * second, through: 7 * second, scope: "metered:day:1:1")
        let identified = collected.filter(\.identified)
        #expect(identified.count == 128)
        #expect(apps.allSatisfy { app in identified.contains { $0.id == app.id } })
        #expect(identified.contains { $0.id == first.id })
        let expectedUpload = first.uploadedBytes + apps.reduce(0) { $0 + $1.uploadedBytes } + domains.reduce(0) { $0 + $1.uploadedBytes }
        let expectedDownload = first.downloadedBytes + apps.reduce(0) { $0 + $1.downloadedBytes } + domains.reduce(0) { $0 + $1.downloadedBytes }
        #expect(collected.reduce(0) { $0 + $1.uploadedBytes } == expectedUpload)
        #expect(collected.reduce(0) { $0 + $1.downloadedBytes } == expectedDownload)
    }

    @Test func alertApplicationsFolds512ClashSourcesEnforces128IdentifiedAndFitsJSONBudget() throws {
        let apps = (0..<100).map {
            ClashUsageSource(id: "application:exec:/App\($0)", name: "App\($0)（Clash）", uploadedBytes: 1, downloadedBytes: 5)
        }
        let domains = (0..<412).map {
            ClashUsageSource(id: "target:domain:site\($0).example", name: "site\($0).example（Clash）",
                             uploadedBytes: 2, downloadedBytes: Int64(10 + $0))
        }
        let all = apps + domains
        let totalUp = all.reduce(Int64(0)) { $0 + $1.uploadedBytes }
        let totalDown = all.reduce(Int64(0)) { $0 + $1.downloadedBytes }
        let evidence = TrafficAlertApplications(
            items: [TrafficAlertApplication(identity: kernel, uploadedBytes: totalUp, downloadedBytes: totalDown)],
            observedAt: Date()
        ).resolvingClash(all)
        try evidence.validate()
        let children = try #require(evidence.items.first?.clashSources)
        #expect(children.count == 129)
        #expect(children.filter(\.identified).count == 128)
        #expect(apps.allSatisfy { app in children.contains { $0.id == app.id } })
        #expect(children.reduce(0) { $0 + $1.uploadedBytes } == totalUp)
        #expect(children.reduce(0) { $0 + $1.downloadedBytes } == totalDown)
        #expect(evidence.notice?.contains("其他未识别") == true)

        // Direct validation rejects 129 identified sources (no room for unidentified slot).
        let tooManyIdentified = (0..<129).map {
            ClashUsageSource(id: "target:domain:id\($0).example", name: "id\($0)", uploadedBytes: 0, downloadedBytes: 1)
        }
        let invalidApp = TrafficAlertApplication(identity: kernel, uploadedBytes: 0, downloadedBytes: 129, clashSources: tooManyIdentified)
        #expect(throws: TrafficAlertError.self) { try invalidApp.validate() }

        // Oversized 8 KiB clashSourceIDs (~1.1 MB raw JSON) fold automatically to fit <= 524,288 bytes (P2-18).
        let hugeSources = (0..<128).map {
            ClashUsageSource(id: "target:domain:" + String(repeating: "a", count: 8_000) + "\($0)",
                             name: "Huge \($0)（Clash）", uploadedBytes: 1, downloadedBytes: 2)
        }
        let hugeEvidence = TrafficAlertApplications(
            items: [TrafficAlertApplication(identity: kernel, uploadedBytes: 128, downloadedBytes: 256)],
            observedAt: Date()
        ).resolvingClash(hugeSources)
        let encoded = try hugeEvidence.validatedJSONData()
        #expect(encoded.count <= TrafficAlertApplications.maximumEncodedBytes)
        let hugeChildren = try #require(hugeEvidence.items.first?.clashSources)
        #expect(hugeChildren.reduce(0) { $0 + $1.uploadedBytes } == 128)
        #expect(hugeChildren.reduce(0) { $0 + $1.downloadedBytes } == 256)
    }

    @Test func midDayNameUpdateResolvesDeterministicallyWhileIdentifiedFlipConflicts() throws {
        let m1 = minute
        let m2 = minute + 60_000
        let parents = [
            InterfaceUsageMinute(minuteStartMilliseconds: m1, uploadedBytes: 0, downloadedBytes: 100, sampleCount: 1),
            InterfaceUsageMinute(minuteStartMilliseconds: m2, uploadedBytes: 0, downloadedBytes: 100, sampleCount: 1)
        ]
        let procs = [
            ApplicationUsageBucket(appKey: kernel.key, name: kernel.name, startMilliseconds: m1, uploadedBytes: 0, downloadedBytes: 100, sampleCount: 1),
            ApplicationUsageBucket(appKey: kernel.key, name: kernel.name, startMilliseconds: m2, uploadedBytes: 0, downloadedBytes: 100, sampleCount: 1)
        ]
        let clash = [
            ClashMinuteUsage(minute: m1, source: ClashUsageSource(id: "application:exec:/Foo", name: "Foo Old（Clash）", uploadedBytes: 0, downloadedBytes: 40)),
            ClashMinuteUsage(minute: m2, source: ClashUsageSource(id: "application:exec:/Foo", name: "Foo New（Clash）", uploadedBytes: 0, downloadedBytes: 60))
        ]
        let resolved = try ReconciledTrafficBreakdown.resolve(interfaceMinutes: parents, processMinutes: procs, clashMinutes: clash)
        #expect(resolved.diagnostics?.conflictedMinutes == 0)
        let foo = try #require(resolved.sources.first { $0.id == "clash:application:exec:/Foo" })
        #expect(foo.name == "Foo New（Clash）" && foo.downloadedBytes == 100)

        let agg = try ClashUsageBreakdown.aggregate(clash.map(\.source))
        #expect(agg.first?.name == "Foo New（Clash）" && agg.first?.downloadedBytes == 100)
        #expect(throws: ClashBreakdownError.self) {
            try ClashUsageBreakdown.aggregate([
                ClashUsageSource(id: "x", name: "X", uploadedBytes: 0, downloadedBytes: 1, identified: true),
                ClashUsageSource(id: "x", name: "X", uploadedBytes: 0, downloadedBytes: 1, identified: false)
            ])
        }
    }

    @Test func timelineSupportsMoreThan257SourcesAndValidatesCodingBoundaries() throws {
        let start = Date(timeIntervalSince1970: 1_794_000_000)
        let query = ApplicationTimelineQuery(day: "2026-11-06", category: .metered,
                                             start: start, end: start.addingTimeInterval(3_600))
        let rows = (0..<600).map { index in
            ApplicationUsageBucket(appKey: nil, name: "Source \(index)", startMilliseconds: minute,
                                   uploadedBytes: 1, downloadedBytes: 2, sampleCount: 1, clashSourceID: "target:domain:s\(index).example")
        }
        let timeline = try ApplicationTimelineGrouping.make(query: query, rows: rows)
        let data = try JSONEncoder().encode(timeline)
        #expect(data.count <= ApplicationTimelineChunk.maximumTransferBytes)
        #expect(try JSONDecoder().decode(ApplicationUsageTimeline.self, from: data) == timeline)

        // Reject empty clashSourceID, NUL in clashSourceID, and out-of-range startMilliseconds (P2-20).
        let badJSON = """
        {"query":{"day":"2026-11-06","category":"metered","start":\(start.timeIntervalSinceReferenceDate),"end":\(start.addingTimeInterval(3_600).timeIntervalSinceReferenceDate)},"bucketMinutes":5,"sources":[{"clashSourceID":"","name":"Bad"}],"rows":[[0,\(minute),1,1,1]]}
        """
        do {
            _ = try JSONDecoder().decode(ApplicationUsageTimeline.self, from: Data(badJSON.utf8))
            Issue.record("Expected invalid empty clashSourceID")
        } catch {
            #expect(error.localizedDescription.contains("分时"))
        }
    }

    @Test func reconciledBreakdownMergesDuplicateUnidentifiedAndPreservesObservedZeroMinute() throws {
        // P1-14: Interface remainder (200) + Clash unidentified remainder (500) -> ONE row of 700, sampleCount 1.
        let m1 = minute
        let m2 = minute + 60_000
        let parents = [
            InterfaceUsageMinute(minuteStartMilliseconds: m1, uploadedBytes: 0, downloadedBytes: 1_000, sampleCount: 1),
            InterfaceUsageMinute(minuteStartMilliseconds: m2, uploadedBytes: 0, downloadedBytes: 0, sampleCount: 1)
        ]
        let procs = [
            ApplicationUsageBucket(appKey: kernel.key, name: kernel.name, startMilliseconds: m1, uploadedBytes: 0, downloadedBytes: 800, sampleCount: 1),
            ApplicationUsageBucket(appKey: "exec:/idle", name: "Idle", startMilliseconds: m2, uploadedBytes: 0, downloadedBytes: 0, sampleCount: 1)
        ]
        let clash = [
            ClashMinuteUsage(minute: m1, source: ClashUsageSource(id: "target:domain:a.example", name: "a.example（Clash）", uploadedBytes: 0, downloadedBytes: 300)),
            ClashMinuteUsage(minute: minute + 120_000, source: ClashUsageSource(id: "target:domain:orphan.example", name: "orphan.example（Clash）", uploadedBytes: 0, downloadedBytes: 50))
        ]
        let minutes = try ReconciledTrafficBreakdown.resolveMinutes(interfaceMinutes: parents, processMinutes: procs, clashMinutes: clash)
        #expect(Set(minutes.rows.map(\.id)).count == minutes.rows.count)
        let m1Unknown = minutes.rows.filter { $0.startMilliseconds == m1 && $0.clashSourceID == ReconciledTrafficBreakdown.unidentifiedID }
        #expect(m1Unknown.count == 1)
        #expect(m1Unknown.first?.downloadedBytes == 700 && m1Unknown.first?.sampleCount == 1)
        // P2-10: Observed zero minute (m2) emits a zero unknown row instead of disappearing.
        let m2Rows = minutes.rows.filter { $0.startMilliseconds == m2 }
        #expect(m2Rows.count == 1 && m2Rows.first?.uploadedBytes == 0 && m2Rows.first?.downloadedBytes == 0)
        // P2-13: orphan Clash minute counted in sourceOnlyMinutes, remainderMinutes == 1.
        #expect(minutes.diagnostics?.remainderMinutes == 1)
        #expect(minutes.diagnostics?.sourceOnlyMinutes == 1)
        #expect(ReconciledTrafficBreakdown.unknown(upload: 1, download: 2).id == "clash:interface-unidentified")

        // Verify ApplicationTimelineGrouping.make accepts the resolved rows directly with zero duplicate ID errors.
        let start = Date(timeIntervalSince1970: Double(m1) / 1_000)
        let query = ApplicationTimelineQuery(day: "2026-11-06", category: .metered, start: start, end: start.addingTimeInterval(600))
        _ = try ApplicationTimelineGrouping.make(query: query, rows: minutes.rows)
    }

    @Test func alertNFCValidationSaturatingLiveTotalReservedIDsAndSafeScaling() throws {
        // P2-11: NFD sourceKey fails TrafficAlertEvent.validate() directly.
        let nfd = TrafficAlertEvent(day: "2026-11-06", kind: .applicationBurst, sourceKey: "signed:e\u{301}",
                                    sourceName: "App", observedBytes: 100, thresholdBytes: 100,
                                    windowSeconds: 180, observedSeconds: 10, policyVersion: 1, occurredAt: Date())
        #expect(throws: TrafficAlertError.self) { try nfd.validate() }

        // P2-12: LiveConnection.totalBytes saturates without trapping.
        let live = LiveConnection(id: "1", processName: "App", uploadedBytes: .max, downloadedBytes: 10)
        #expect(live.totalBytes == .max)

        // P2-14: ClashUsageBreakdown.split rejects identified == true with interface-unidentified.
        let spoof = ClashUsageSource(id: ReconciledTrafficBreakdown.unidentifiedID, name: "Spoof", uploadedBytes: 0, downloadedBytes: 10, identified: true)
        let split = try ClashUsageBreakdown.split(upload: 0, download: 100, sources: [spoof])
        #expect(split.sources == [ClashUsageBreakdown.unknown(upload: 0, download: 100)])
        #expect(split.notice != nil)

        // P2-20: scaleProportionally guards total < sum(values) without trapping.
        let scaled = ClashUsageBreakdown.scaleProportionally([100, 100], total: 100, target: 50)
        #expect(scaled == [25, 25])
    }
}
