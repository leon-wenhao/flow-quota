import FlowQuotaCore
import Testing
@testable import FlowQuotaApp

@MainActor @Test func actualTargetsKeepTheirMeaningAcrossTheListAndMenu() async throws {
    let (state, client) = try await remediationState()
    let now = client.state.generatedAt
    let day = try LocalDay.key(for: now, in: .current)
    let domain = ClashDestination(kind: .domain, value: "api.alpha.example")
    let ip = ClashDestination(kind: .ip, value: "2001:db8::7")
    let category = TrafficCategorySnapshot(category: .metered, applications: [], applicationsAvailable: true, sampledAt: now,
        interfaceUsage: InterfaceUsage(day: day, uploadedBytes: 10, downloadedBytes: 90), interfaceSampledAt: now, interfaceMessage: "Offline fixture",
        trafficAlertPolicy: .initial, trafficAlertEvents: [], reconciledTraffic: ReconciledTrafficBreakdown(sources: [
            ReconciledTrafficSource(id: "clash:" + domain.sourceID, name: domain.value + "（Clash）", kind: .clash,
                uploadedBytes: 5, downloadedBytes: 55),
            ReconciledTrafficSource(id: "clash:" + ip.sourceID, name: ip.value + "（Clash）", kind: .clash,
                uploadedBytes: 4, downloadedBytes: 26),
            ReconciledTrafficBreakdown.unknown(upload: 1, download: 9)]))
    client.state = AgentSnapshot(generatedAt: now, network: .expensive, readiness: .notInstalled,
        applications: [], message: "Offline fixture", monitoring: .collecting, samplingEnabled: true,
        trafficCategories: [category])
    await state.refresh()
    #expect(state.totalUsage == 100)
    #expect(state.applicationUsageItems.compactMap(\.bytes).reduce(0, +) == 100)
    let targets = state.topUsageItems.compactMap { item -> MihomoProxySource? in
        guard case .clash(let source, _) = item else { return nil }
        return source
    }
    #expect(targets.map(\.target) == [domain, ip])
    #expect(targets.allSatisfy { $0.appIdentity == nil })
    #expect(targets.first?.displayName == "api.alpha.example")
    #expect(targets.first?.target?.attributionNotice == "访问目标，来源应用未确认")
}
