import Foundation
import Testing
import FlowQuotaCore
import FlowQuotaPlatform
@testable import FlowQuotaStore
@testable import FlowQuotaAgent
@Test func brokenApplicationReadPreservesIndependentInterfaceSnapshot() async throws {
    try await withRegressionRuntime { runtime, store, _, _, url in
        let day = try LocalDay.key(for: Date(), in: .current)
        let identity = AppIdentity(key: "exec:/review", name: "Review")
        try await store.recordSample(day: day,
            increments: [UsageIncrement(identity: identity, uploadedBytes: 1, downloadedBytes: 2)],
            interfaceIncrement: InterfaceUsage(day: day, uploadedBytes: 10, downloadedBytes: 90), interfaceObservedAt: Date())
        try await store.saveRule(appKey: identity.key, rule: QuotaRule(limitBytes: 100))
        _ = try await runtime.snapshot()
        let db = try SQLiteConnection(path: url.path)
        try db.execute("PRAGMA ignore_check_constraints=ON")
        try db.execute("UPDATE quota_rules SET warning_percent=0")
        let result = try await runtime.snapshot()
        #expect(result.interfaceUsage?.totalBytes == 100)
        #expect(result.usage(for: .metered)?.interfaceUsageMinutes?.first?.downloadedBytes == 90)
        #expect(result.usage(for: .metered)?.applicationError != nil)
        #expect(result.usage(for: .metered)?.applicationsAvailable == false)
        #expect(result.trafficAlertDiagnostics?.isEmpty == false)
        try db.close()
    }
}

private extension AgentRuntime {
    func preparePausedReadFixture() { monitoring = .paused }
}

@Test func pausedSourceReadFailureIsRetriedAfterStorageRecovers() async throws {
    try await withRegressionRuntime { runtime, store, _, _, url in
        await runtime.preparePausedReadFixture()
        let day = try LocalDay.key(for: Date(), in: .current)
        try await store.recordSample(day: day, increments: [],
            interfaceIncrement: InterfaceUsage(day: day, uploadedBytes: 10, downloadedBytes: 90), interfaceObservedAt: Date())
        let db = try SQLiteConnection(path: url.path)
        try db.execute("ALTER TABLE interface_usage_minutes RENAME TO temporarily_unavailable_minutes")
        let failed = await runtime.reconciledTraffic(for: day, category: .metered)
        #expect(failed.0 == nil && failed.1 != nil)
        try db.execute("ALTER TABLE temporarily_unavailable_minutes RENAME TO interface_usage_minutes")
        let recovered = await runtime.reconciledTraffic(for: day, category: .metered)
        #expect(recovered.0?.sources.first?.totalBytes == 100 && recovered.1 == nil)
        try db.close()
    }
}
