import Testing
@testable import FlowQuotaCore

@Test(arguments: [false, true])
func invalidMinutePreservesOtherGoodMinutes(identityConflict: Bool) throws {
    let minute: Int64 = 1_794_000_000_000
    let parents = [minute, minute + 60_000].map {
        InterfaceUsageMinute(minuteStartMilliseconds: $0, uploadedBytes: 10, downloadedBytes: 90, sampleCount: 1)
    }
    var rows = [ApplicationUsageBucket(appKey: "exec:/good", name: "Good", startMilliseconds: minute,
        uploadedBytes: 5, downloadedBytes: 45, sampleCount: 1)]
    rows.append(ApplicationUsageBucket(appKey: "exec:/bad", name: "Bad", startMilliseconds: minute + 60_000,
        uploadedBytes: identityConflict ? 1 : -1, downloadedBytes: 1, sampleCount: 1))
    if identityConflict {
        rows.append(ApplicationUsageBucket(appKey: "exec:/bad", name: "Conflicting", startMilliseconds: minute + 60_000,
            uploadedBytes: 1, downloadedBytes: 1, sampleCount: 1))
    }
    let result = try ReconciledTrafficBreakdown.resolve(interfaceMinutes: parents, processMinutes: rows, clashMinutes: [])
    #expect(result.sources.first { $0.appKey == "exec:/good" }?.totalBytes == 50)
    #expect(result.sources.filter { $0.kind == .unidentified }.reduce(0) { $0 + ($1.totalBytes ?? 0) } == 150)
    #expect(result.diagnostics?.conflictedMinutes == 1)
}
