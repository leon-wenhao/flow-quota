import AppKit
import FlowQuotaCore
import FlowQuotaPlatform
import SwiftUI
import Testing
@testable import FlowQuotaApp

@MainActor func remediationState(reconciled: Bool = true, previousDay: Bool = false, applicationReadFails: Bool = false) async throws -> (AppState, FakeAgentClient) {
    let now = Date(), day = try LocalDay.key(for: now.addingTimeInterval(previousDay ? -86_400 : 0), in: .current)
    let app = ApplicationSnapshot(identity: AppIdentity(key: "app:/Review.app", name: "Review App"), rule: nil,
        usage: DailyUsage(appKey: "app:/Review.app", day: day, uploadedBytes: 200, downloadedBytes: 900))
    let category = TrafficCategorySnapshot(category: .metered, applications: applicationReadFails ? [] : [app], applicationsAvailable: !applicationReadFails,
        sampledAt: now, interfaceUsage: InterfaceUsage(day: day, uploadedBytes: 10, downloadedBytes: 90),
        interfaceSampledAt: now, interfaceMessage: "离线审查样例", trafficAlertPolicy: .initial, trafficAlertEvents: [],
        reconciledTraffic: reconciled ? ReconciledTrafficBreakdown(sources: [
            ReconciledTrafficSource(id: "application:" + app.id, name: app.identity.name, kind: .application,
                appKey: app.id, uploadedBytes: 5, downloadedBytes: 45),
            ReconciledTrafficBreakdown.unknown(upload: 5, download: 45)]) : nil,
        reconciledTrafficError: reconciled ? nil : "injected breakdown failure",
        applicationError: applicationReadFails ? "injected app rule read failure" : nil)
    let client = FakeAgentClient()
    client.state = AgentSnapshot(generatedAt: now, network: .expensive, readiness: .notInstalled,
        applications: [app], message: "离线审查样例", monitoring: .paused, samplingEnabled: false,
        trafficCategories: [category])
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    return (state, client)
}

// A failed or unavailable source query must never fall back to raw process bytes.
@MainActor @Test func disconnectedSourcesLoseNumericRanking() async throws {
    let (state, client) = try await remediationState()
    client.fetchFails = true
    await state.refresh()
    #expect(!state.connected)
    #expect(state.totalUsage == nil)
    #expect(state.applicationUsageItems.compactMap(\.bytes).reduce(0,+) == 0)
    #expect(state.topUsageItems.isEmpty)
}

@MainActor @Test func failedReconciliationKeepsOnlyInterfaceParent() async throws {
    let (state, _) = try await remediationState(reconciled: false)
    #expect(state.totalUsage == 100)
    #expect(state.applicationUsageItems.compactMap(\.bytes).reduce(0,+) == 100)
}


@MainActor @Test func previousDayInterfaceInvalidatesReconciledRanking() async throws {
    let (state, _) = try await remediationState(previousDay: true)
    #expect(state.snapshotIsCurrent)
    #expect(state.totalUsage == nil)
    #expect(state.applicationUsageItems.isEmpty)
    #expect(state.topUsageItems.isEmpty)
}

@MainActor @Test func expiredSnapshotInvalidatesReconciledRanking() async throws {
    let (state, client) = try await remediationState()
    client.state = AgentSnapshot(generatedAt: Date().addingTimeInterval(-60), network: .expensive,
        readiness: .notInstalled, applications: [], message: "Expired fixture", trafficCategories: client.state.trafficCategories)
    await state.refresh()
    #expect(state.connected && !state.snapshotIsCurrent)
    #expect(state.applicationUsageItems.isEmpty && state.topUsageItems.isEmpty)
}

@MainActor @Test func independentRuleReadFailureKeepsValidReconciledSourceEvidence() async throws {
    let (state, _) = try await remediationState(applicationReadFails: true)
    #expect(state.applicationUsageItems.compactMap(\.bytes).reduce(0, +) == 100)
    #expect(state.applicationUsageItems.contains { if case .applicationEvidence = $0 { true } else { false } })
    #expect(state.categoryApplications.isEmpty)
    #expect(!state.canEdit && state.canEditTrafficAlerts)
}
