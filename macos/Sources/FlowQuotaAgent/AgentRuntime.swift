import Foundation
import FlowQuotaCore
import FlowQuotaPlatform
import FlowQuotaStore

/// The service owns sampling and storage even while the menu panel is hidden.
actor AgentRuntime {
    let store: QuotaStore
    let intentStore: MonitoringIntentStore?
    let network: NetworkObserver
    let observeNetwork: @Sendable () -> NetworkObservation
    var lastPrunedDay: String?
    var retentionTask: Task<Void, Never>?
    var retentionError: String?
    var monitoring: MonitoringStatus = .unavailable
    var shuttingDown = false
    var sampledAt: Date?
    var sampledUptime: UInt64?
    var sampledAtByCategory: [TrafficCategory: Date] = [:]
    var interfaceSampledCategory: TrafficCategory?
    var samplingStartedAt: Date?
    var samplingStartedUptime: UInt64?
    var monitoringMessage = "采集尚未启动。"
    var coverageMessage = "分别累计服务运行期间的热点／高成本与普通网络观测增量；不代表完整账单。"
    var accumulator = TrafficAccumulator()
    var sampler: NettopSampler?
    var samplingTask: Task<Void, Never>?
    var samplingGeneration: UInt64 = 0
    var gaps = 0
    var interfaceAlertWindow = TrafficAlertWindow()
    var applicationAlertWindow = TrafficAlertWindow()
    var alertAttributionWindow = TrafficAlertAttributionWindow()
    var clashAlertWindow = ClashAlertSourceWindow()
    var alertAttributionMessage = ""
    var clashAlertAttributionMessage = ""
    var trafficAlertWrites = TrafficAlertWriteBuffer()
    var trafficAlertEpoch: UInt64 = 0
    var interfaceAlertIssues: [String] = []
    var applicationAlertIssues: [String] = []
    var interfaceAlertMessage = "接口短时窗口待建立。"
    var applicationAlertMessage = "应用短时窗口待建立。"
    let interfaceReader: any InterfaceCounterReading
    let samplingTime: @Sendable () -> UInt64
    var interfaceAccumulator = InterfaceTrafficAccumulator()
    var interfaceTask: Task<Void, Never>?
    var interfaceSampledAt: Date?
    var interfaceSampledUptime: UInt64?
    var interfaceMessage = "接口总量尚未就绪；旧应用合计不作为接口历史。"
    let mihomoController: MihomoControllerClient
    var mihomoTask: Task<Void, Never>?
    var mihomoAccumulator = MihomoProxyAccumulator()
    var mihomoProxy = MihomoProxySnapshot(status: .paused, message: "Mihomo API 观测尚未启动。")
    var clashCapacityNotices: [TrafficCategory: String] = [:]
    let readLiveNettop: @Sendable () async throws -> LiveConnectionBatch
    let readLiveClash: @Sendable () async throws -> LiveConnectionBatch
    var liveConnectionID: UUID?
    var liveConnectionTask: Task<[LiveConnectionBatch], Never>?
    var lastLiveConnectionRead: UInt64?
    var cancelledLiveConnectionIDs: [UUID: UInt64] = [:]
    var timelineTransfer: TimelineTransfer?
    var cacheEpoch: UInt64 = 0
    var reconciledTrafficCache: [TrafficCategory: (day: String, value: ReconciledTrafficBreakdown)] = [:]
    var clashObservationsCache: [TrafficCategory: (day: String, value: [ClashUsageSource])] = [:]

    init(store: QuotaStore,
         intentStore: MonitoringIntentStore? = nil,
         interfaceReader: any InterfaceCounterReading = SystemInterfaceTrafficCounter(),
         networkObservation: (@Sendable () -> NetworkObservation)? = nil,
         samplingTime: @escaping @Sendable () -> UInt64 = { SamplingClock.nowNanoseconds },
         mihomoController: MihomoControllerClient = MihomoControllerClient(),
         readLiveNettop: @escaping @Sendable () async throws -> LiveConnectionBatch = { try await NettopConnectionReader.snapshot() },
         readLiveClash: (@Sendable () async throws -> LiveConnectionBatch)? = nil) {
        self.store = store
        self.intentStore = intentStore
        self.interfaceReader = interfaceReader
        self.samplingTime = samplingTime
        self.mihomoController = mihomoController
        self.readLiveNettop = readLiveNettop
        self.readLiveClash = readLiveClash ?? {
            let task = Task.detached(priority: .utility) { try mihomoController.readConnections().liveConnectionBatch() }
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
        let network = NetworkObserver()
        self.network = network
        observeNetwork = networkObservation ?? { network.snapshot() }
    }

    func handle(_ request: AgentRequest) async throws -> AgentReply {
        expireTimelineTransfer()
        switch request {
        case .beginApplicationTimeline(let query):
            return try await beginTimelineTransfer(query)
        case .applicationTimelineChunk(let id, let offset):
            return try timelineChunk(id: id, offset: offset)
        case .liveConnections(let id, let category):
            return .liveConnections(try await liveConnections(id: id, category: category))
        case .cancelLiveConnections(let id):
            cancelLiveConnections(id: id)
            return .acknowledged
        case .applicationTimeline(let query):
            try await pruneIfNeeded(day: try LocalDay.key(for: Date(), in: .current))
            let timeline = try await store.sourceTimeline(query)
            guard query.day == (try LocalDay.key(for: Date(), in: .current)) else {
                throw PlatformError.unavailable("应用分时查询日期已变化，请刷新。")
            }
            return .applicationTimeline(timeline)
        case .snapshot:
            return .snapshot(try await snapshot())
        case .trafficAlertDetails(let category, let day, let id):
            return .trafficAlertDetails(try await store.trafficAlertDetails(id: id, day: day, category: category))
        case .trafficAlertHistory(let day, let offset):
            let today = try LocalDay.key(for: Date(), in: .current)
            do { try await pruneIfNeeded(day: today) } catch {}
            guard day == today, (0...256).contains(offset) else {
                throw TrafficAlertError.invalidEvent
            }
            return .trafficAlertHistory(try await store.trafficAlertSummaries(day: day, limit: 32, offset: offset))
        case .categoryTrafficAlertHistory(let category, let day, let offset):
            let today = try LocalDay.key(for: Date(), in: .current)
            do { try await pruneIfNeeded(day: today) } catch {}
            guard day == today, (0...256).contains(offset) else {
                throw TrafficAlertError.invalidEvent
            }
            return .trafficAlertHistory(try await store.trafficAlertSummaries(day: day, limit: 32, offset: offset, category: category))
        case .saveCategoryTrafficAlertPolicy(let category, let policy):
            try await store.saveTrafficAlertPolicy(policy, category: category)
            try trafficAlertPolicyChanged(policy, category: category)
            return .acknowledged
        case .saveCategoryRule(let category, let appKey, let rule):
            try await store.saveRule(appKey: appKey, rule: rule, category: category)
            return .acknowledged
        case .saveTrafficAlertPolicy(let policy):
            try await store.saveTrafficAlertPolicy(policy)
            try trafficAlertPolicyChanged(policy, category: .metered)
            return .acknowledged
        case .acknowledgeTrafficAlert(let id):
            let day = try LocalDay.key(for: Date(), in: .current)
            do { try await pruneIfNeeded(day: day) } catch {}
            try await store.acknowledgeTrafficAlert(id: id, day: day)
            return .acknowledged
        case .saveRule(let appKey, let rule):
            // ACK confirms a notification configuration transaction, not traffic control.
            try await store.saveRule(appKey: appKey, rule: rule)
            return .acknowledged
        case .setHotspotOverride(let marked):
            let changed = try network.markCurrentPath(marked)
            if changed {
                resetTrafficAlertWindows()
                accumulator.reset()
                interfaceAccumulator.reset()
                interfaceSampledAt = nil
                interfaceSampledUptime = nil
                interfaceMessage = "计量范围已变化，接口总量将从下一次基线开始累计。"
            }
            return .acknowledged
        case .startMonitoring:
            guard !shuttingDown else {
                throw PlatformError.unavailable("本地服务正在退出，不再启动采集。")
            }
            try intentStore?.savePaused(false)
            await startMonitoring()
            return .acknowledged
        case .acknowledgeNotification(let key):
            let day = try LocalDay.key(for: Date(), in: .current)
            do { try await pruneIfNeeded(day: day) } catch {}
            guard key.identity.day == day else {
                throw PlatformError.unavailable("通知日期已变化，旧提醒不再确认。")
            }
            let rows = try await store.snapshot(day: day, category: key.category)
            guard let row = rows.first(where: { $0.identity.key == key.identity.appKey }),
                  let rule = row.rule, rule.version == key.identity.ruleVersion else {
                throw PlatformError.unavailable("提醒规则已变化，请重新读取状态。")
            }
            let decision = try QuotaEvaluator.evaluate(rule: rule, usage: row.usage,
                network: key.category == .metered ? .hotspot : .ordinary)
            let eligible = key.kind == .blocked ? decision.status == .blocked
                : decision.status == .warning || decision.status == .blocked
            guard eligible else { throw PlatformError.unavailable("尚未达到对应提醒阈值。") }
            _ = try await store.claimNotification(appKey: key.identity.appKey, day: day,
                                                  kind: key.kind, ruleVersion: key.identity.ruleVersion, category: key.category)
            return .acknowledged
        case .stopProtection:
            await stopMonitoring()
            try intentStore?.savePaused(true)
            return .acknowledged
        }
    }

    func applyStartupMonitoringIntent() async {
        guard let intentStore else {
            await startMonitoring()
            return
        }
        do {
            if try intentStore.readPaused() {
                await stopMonitoring()
            } else {
                await startMonitoring()
            }
        } catch {
            await stopMonitoring()
            monitoringMessage = "无法读取已保存的采集状态，已保持暂停：\(error.localizedDescription)"
        }
    }

    func shutdownForTermination() async {
        shuttingDown = true
        stopRetentionMaintenance()
        await stopMonitoring()
    }

    func reconciledTraffic(for day: String, category: TrafficCategory) async -> (ReconciledTrafficBreakdown?, String?) {
        if let cached = reconciledTrafficCache[category], cached.day == day { return (cached.value, nil) }
        let capturedEpoch = cacheEpoch
        do {
            let breakdown = try await store.dailyReconciledTrafficBreakdown(day: day, category: category)
            if let breakdown, cacheEpoch == capturedEpoch,
               (try? LocalDay.key(for: Date(), in: .current)) == day {
                reconciledTrafficCache[category] = (day, breakdown)
            }
            return (breakdown, nil)
        } catch {
            let message = error.localizedDescription
            return (nil, message)
        }
    }

    func clashObservations(for day: String, category: TrafficCategory) async throws -> [ClashUsageSource] {
        if let cached = clashObservationsCache[category], cached.day == day { return cached.value }
        let capturedEpoch = cacheEpoch
        let observations = try await store.dailyClashObservations(day: day, category: category)
        if cacheEpoch == capturedEpoch,
           (try? LocalDay.key(for: Date(), in: .current)) == day {
            clashObservationsCache[category] = (day, observations)
        }
        return observations
    }

    func invalidateReconciledTraffic(_ category: TrafficCategory) {
        cacheEpoch &+= 1
        reconciledTrafficCache.removeValue(forKey: category)
    }

    func invalidateClashCaches(_ category: TrafficCategory) {
        cacheEpoch &+= 1
        reconciledTrafficCache.removeValue(forKey: category)
        clashObservationsCache.removeValue(forKey: category)
    }

}
