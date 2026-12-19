import FlowQuotaCore
import Foundation
import Testing
@testable import FlowQuotaApp

private func listedApp(_ key: String, bytes: Int64) throws -> ApplicationSnapshot {
    ApplicationSnapshot(identity: AppIdentity(key: key, name: key), rule: nil,
        usage: DailyUsage(appKey: key, day: try LocalDay.key(for: Date(), in: .current),
                          uploadedBytes: bytes, downloadedBytes: 0))
}

@Test func usagePollingUpdatesValuesWithoutMovingExistingApplications() throws {
    let first = try [listedApp("a", bytes: 200), listedApp("b", bytes: 100)]
    let later = try [listedApp("b", bytes: 900), listedApp("a", bytes: 250)]
    var order = ApplicationListOrder()
    order.reconcile(first)
    order.reconcile(later)
    #expect(order.ordered(later).map(\.id) == ["a", "b"])
    #expect(order.ordered(later).map { $0.usage.uploadedBytes } == [250, 900])
    order.sortByUsage(later)
    #expect(order.ordered(later).map(\.id) == ["b", "a"])
}

@Test func membershipChangesAppendNewSourcesAndRemoveOnlyMissingSources() throws {
    var order = ApplicationListOrder()
    order.reconcile(try [listedApp("a", bytes: 200), listedApp("b", bytes: 100)])
    let later = try [listedApp("c", bytes: 900), listedApp("b", bytes: 150)]
    order.reconcile(later)
    #expect(order.ordered(later).map(\.id) == ["b", "c"])
    order.reconcile(later)
    #expect(order.keys == ["b", "c"])
}

@MainActor @Test func pausedCostlyNetworkDoesNotClaimActiveMetering() async throws {
    let client = FakeAgentClient(monitoring: .paused, network: .expensive,
                                 interfaceUsage: try interfaceUsage(), interfaceSampledAt: Date())
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    #expect(state.networkName == "手机热点")
    #expect(state.interfaceUsageReason.contains("保留"))
    #expect(MonitoringPresentation(state: state).title == "监控已暂停")
    #expect(!MonitoringPresentation(state: state).collecting)
}

@MainActor @Test func compactInterfacePresentationRemainsIndependentOfApplicationFailure() async throws {
    let client = FakeAgentClient(monitoring: .failed, network: .expensive,
                                 interfaceUsage: try interfaceUsage(), interfaceSampledAt: Date())
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    #expect(state.totalUsage == 200)
    #expect(state.interfaceSummary == "正在实时统计")
    #expect(MonitoringPresentation(state: state).failed)
    client.fetchFails = true
    await state.refresh()
    #expect(state.interfaceSummary == "后台服务未连接")
    #expect(state.totalUsage == nil)
}

@MainActor @Test func manualRefreshDoesNotInsertAnOperationRowOrDiscardPreviousUsage() async throws {
    let client = FakeAgentClient(monitoring: .paused, interfaceUsage: try interfaceUsage())
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    let count = client.fetchCount
    state.refreshOnce()
    #expect(state.operation == nil)
    #expect(state.totalUsage == 200)
    let deadline = ContinuousClock.now + .seconds(2)
    while client.fetchCount == count && ContinuousClock.now < deadline { await Task.yield() }
    #expect(client.fetchCount > count)
    #expect(state.operation == nil)
    #expect(state.totalUsage == 200)
}

@MainActor @Test func capacityAndEvaluationFailuresRemainVisibleInCompactOverview() async {
    let client = FakeAgentClient()
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    for message in ["应用预警覆盖不完整：活跃应用超过 128 项。",
                    "接口预警未完成：今日预警记录已达 256 条上限。"] {
        client.state = AgentSnapshot(generatedAt: Date(), network: .expensive, readiness: .notInstalled,
            applications: [], message: "Fixture", monitoring: .collecting, trafficAlertMessage: message)
        await state.refresh()
        #expect(state.trafficAlertWarning == message)
    }
    client.fetchFails = true
    await state.refresh()
    #expect(state.trafficAlertWarning == nil)
}

@MainActor @Test func viewingUnobservedCategoryWhileOrdinaryNetworkCollectsDoesNotShowStarting() async throws {
    let day = try LocalDay.key(for: Date(), in: .current)
    let now = Date()
    let metered = TrafficCategorySnapshot(category: .metered, applications: [], applicationsAvailable: false,
        sampledAt: nil, interfaceUsage: nil, interfaceSampledAt: nil,
        interfaceMessage: "当前连接不属于手机热点", trafficAlertPolicy: .initial, trafficAlertEvents: [])
    let ordinary = TrafficCategorySnapshot(category: .ordinary, applications: [try listedApp("a", bytes: 200)],
        applicationsAvailable: true, sampledAt: now,
        interfaceUsage: InterfaceUsage(day: day, uploadedBytes: 200, downloadedBytes: 0),
        interfaceSampledAt: now, interfaceMessage: "正在实时统计",
        trafficAlertPolicy: .disabled, trafficAlertEvents: [])
    let client = FakeAgentClient()
    client.state = AgentSnapshot(generatedAt: now, network: .ordinary, readiness: .notInstalled,
        applications: [], message: "正在采集", monitoring: .collecting, samplingEnabled: true,
        sampledAt: now, interfaceUsage: nil, trafficAlertPolicy: .initial,
        trafficCategories: [metered, ordinary])
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()

    #expect(state.selectedTrafficCategory == .metered)
    #expect(!state.usageAvailable)
    let presentation = MonitoringPresentation(state: state)
    #expect(!presentation.isStarting)
    #expect(presentation.title == "正在监控流量")
    #expect(presentation.collecting)

    client.state = AgentSnapshot(generatedAt: now, network: .ordinary, readiness: .notInstalled,
        applications: [], message: "正在采集", monitoring: .collecting, samplingEnabled: true,
        sampledAt: nil, interfaceUsage: nil, trafficAlertPolicy: .initial,
        trafficCategories: [
            metered,
            TrafficCategorySnapshot(category: .ordinary, applications: [], applicationsAvailable: false,
                sampledAt: nil, interfaceUsage: nil, interfaceSampledAt: nil,
                interfaceMessage: "等待首次采样", trafficAlertPolicy: .disabled, trafficAlertEvents: [])
        ])
    await state.refresh()
    let startingPresentation = MonitoringPresentation(state: state)
    #expect(startingPresentation.isStarting)
    #expect(startingPresentation.title == "正在启动监控…")
}

@MainActor @Test func unknownNetworkAndSameDayRestartWithoutFreshSampleStayStarting() async throws {
    let day = try LocalDay.key(for: Date(), in: .current)
    let now = Date()
    let meteredWithDB = TrafficCategorySnapshot(category: .metered, applications: [try listedApp("a", bytes: 100)],
        applicationsAvailable: true, sampledAt: nil,
        interfaceUsage: InterfaceUsage(day: day, uploadedBytes: 100, downloadedBytes: 0),
        interfaceSampledAt: nil, interfaceMessage: "等待首次采样",
        trafficAlertPolicy: .initial, trafficAlertEvents: [])
    let ordinaryEmpty = TrafficCategorySnapshot(category: .ordinary, applications: [],
        applicationsAvailable: false, sampledAt: nil, interfaceUsage: nil, interfaceSampledAt: nil,
        interfaceMessage: "等待首次采样", trafficAlertPolicy: .disabled, trafficAlertEvents: [])
    let client = FakeAgentClient()
    // Unknown network with sampledAt == nil: switching viewed categories must not flip starting state.
    client.state = AgentSnapshot(generatedAt: now, network: .unknown, readiness: .notInstalled,
        applications: [], message: "正在采集", monitoring: .collecting, samplingEnabled: true,
        sampledAt: nil, interfaceUsage: nil, trafficAlertPolicy: .initial,
        trafficCategories: [meteredWithDB, ordinaryEmpty])
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    state.selectedTrafficCategory = .metered
    #expect(MonitoringPresentation(state: state).isStarting)
    state.selectedTrafficCategory = .ordinary
    #expect(MonitoringPresentation(state: state).isStarting)

    // Same-day restart on metered network with prior DB rows (applicationsAvailable: true, sampledAt: nil).
    client.state = AgentSnapshot(generatedAt: now, network: .expensive, readiness: .notInstalled,
        applications: [], message: "正在采集", monitoring: .collecting, samplingEnabled: true,
        sampledAt: nil, interfaceUsage: nil, trafficAlertPolicy: .initial,
        trafficCategories: [meteredWithDB, ordinaryEmpty])
    await state.refresh()
    state.selectedTrafficCategory = .metered
    #expect(MonitoringPresentation(state: state).isStarting)
    #expect(MonitoringPresentation(state: state).title == "正在启动监控…")
}

@MainActor @Test func overviewWarningCombinesAllActiveFailureSourcesWithoutShadowing() async throws {
    let now = Date()
    let metered = TrafficCategorySnapshot(category: .metered, applications: [],
        applicationsAvailable: false, sampledAt: now, interfaceUsage: nil, interfaceSampledAt: nil,
        interfaceMessage: "接口正常", trafficAlertPolicy: .initial, trafficAlertEvents: [],
        clashSourceError: "Clash 来源超限", applicationError: "应用账本读取失败")
    let client = FakeAgentClient()
    client.state = AgentSnapshot(generatedAt: now, network: .expensive, readiness: .notInstalled,
        applications: [], message: "应用采样异常", monitoring: .failed, samplingEnabled: true,
        sampledAt: now, trafficAlertMessage: "预警写入失败",
        trafficCategories: [metered],
        trafficAlertDiagnostics: [ServiceDiagnostic(area: .storage, message: "预警写入失败")])
    let state = AppState(client: client, scheduler: FakeReminderScheduler())
    await state.refresh()
    let warning = try #require(state.overviewWarning)
    #expect(warning.contains("应用采样异常"))
    #expect(warning.contains("预警写入失败"))
    #expect(warning.contains("应用账本读取失败"))
    #expect(warning.contains("Clash 来源超限"))
    #expect(!state.canEdit)
    #expect(state.unavailableReason == "应用账本读取失败")
}

@MainActor @Test func expiredSnapshotAndMissingOrdinaryCategoryExposeClearReasons() async {
    let staleClient = FakeAgentClient(date: Date().addingTimeInterval(-30), monitoring: .paused, network: .expensive)
    let staleState = AppState(client: staleClient, scheduler: FakeReminderScheduler())
    await staleState.refresh()
    #expect(staleState.connected)
    #expect(!staleState.snapshotIsCurrent)
    #expect(staleState.networkName == "状态已过期")
    #expect(MonitoringPresentation(state: staleState).title == "数据已过期")
    #expect(staleState.overviewWarning == nil)

    let legacyClient = FakeAgentClient(monitoring: .collecting, sampledAt: Date(), network: .expensive)
    let legacyState = AppState(client: legacyClient, scheduler: FakeReminderScheduler())
    await legacyState.refresh()
    legacyState.selectedTrafficCategory = .ordinary
    #expect(!legacyState.canEdit)
    #expect(legacyState.unavailableReason.contains("常规网络"))
}
