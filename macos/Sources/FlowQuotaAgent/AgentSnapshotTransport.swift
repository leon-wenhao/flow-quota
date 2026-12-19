import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

extension AgentSnapshot {
    /// Ensures the encoded `AgentReply.snapshot` never exceeds the XPC transport limit.
    /// Snapshots already within budget are returned untouched to preserve legacy compatibility.
    func boundedForTransport(limit: Int = AgentEndpoint.maximumMessageBytes) -> AgentSnapshot {
        guard Self.encodedSize(self) > limit else { return self }

        // Stage 1: Strip duplicated top-level legacy fields already carried in `trafficCategories`.
        var current = replacing(applications: [], trafficAlertEvents: [], mihomoProxy: nil)
        if Self.encodedSize(current) <= limit { return current }

        // Stage 2: Progressively cap Clash observations and per-category proxy sources.
        for cap in [256, 128, 64, 32, 16, 0] {
            let trimmed = current.trimmingClashSources(maxEntries: cap)
            if Self.encodedSize(trimmed) <= limit { return trimmed }
            current = trimmed
        }

        // Stage 3: Fold tail of `reconciledTraffic.sources` into `unidentified`, conserving total bytes.
        for cap in [256, 128, 64, 32, 16, 0] {
            let folded = current.foldingReconciledSources(maxNamed: cap)
            if Self.encodedSize(folded) <= limit { return folded }
            current = folded
        }

        // Stage 4: Trim per-category alert summary pages (preserving total counts & pending alerts).
        for cap in [32, 16, 0] {
            let trimmed = current.trimmingCategoryAlertEvents(maxEntries: cap)
            if Self.encodedSize(trimmed) <= limit { return trimmed }
            current = trimmed
        }

        // Last-resort safeguard for adversarial app lists while preserving interface/monitoring/errors.
        for cap in [128, 64, 32, 16, 0] {
            let trimmed = current.trimmingCategoryApplications(maxEntries: cap)
            if Self.encodedSize(trimmed) <= limit { return trimmed }
            current = trimmed
        }
        return current
    }

    static func encodedSize(_ snapshot: AgentSnapshot) -> Int {
        (try? JSONEncoder().encode(AgentReply.snapshot(snapshot)).count) ?? .max
    }

    private func replacing(applications: [ApplicationSnapshot]? = nil,
                           trafficAlertEvents: [TrafficAlertEvent]? = nil,
                           mihomoProxy: MihomoProxySnapshot?? = nil,
                           trafficCategories: [TrafficCategorySnapshot]? = nil) -> AgentSnapshot {
        AgentSnapshot(generatedAt: generatedAt, network: network, readiness: readiness,
            applications: applications ?? self.applications, message: message,
            monitoring: monitoring, samplingEnabled: samplingEnabled, sampledAt: sampledAt,
            notifications: notifications, coverageMessage: coverageMessage,
            interfaceUsage: interfaceUsage, interfaceSampledAt: interfaceSampledAt,
            interfaceMessage: interfaceMessage, trafficAlertPolicy: trafficAlertPolicy,
            trafficAlertEvents: trafficAlertEvents ?? self.trafficAlertEvents,
            pendingTrafficAlerts: pendingTrafficAlerts,
            trafficAlertMessage: trafficAlertMessage,
            trafficCategories: trafficCategories ?? self.trafficCategories,
            mihomoProxy: mihomoProxy ?? self.mihomoProxy,
            networkGeneration: networkGeneration,
            trafficAlertDiagnostics: trafficAlertDiagnostics)
    }

    private func trimmingClashSources(maxEntries: Int) -> AgentSnapshot {
        guard let categories = trafficCategories else { return self }
        let updated = categories.map { category -> TrafficCategorySnapshot in
            var observations = category.clashSourceObservations
            var sourceError = category.clashSourceError
            if let existing = observations, existing.count > maxEntries {
                observations = Array(existing.prefix(maxEntries))
                let note = "部分 Clash 观测明细因协议容量限制未完整展示，计量详情不受影响。"
                sourceError = Self.appendNotice(sourceError, note)
            }
            var proxy = category.mihomoProxy
            if let existingProxy = proxy, existingProxy.sources.count > maxEntries {
                let note = "部分明细因协议容量限制已省略。"
                let nextMessage = existingProxy.message.contains(note)
                    ? existingProxy.message : (existingProxy.message + " " + note)
                proxy = MihomoProxySnapshot(status: existingProxy.status,
                    activeConnectionCount: existingProxy.activeConnectionCount,
                    uploadedBytes: existingProxy.uploadedBytes, downloadedBytes: existingProxy.downloadedBytes,
                    sources: Array(existingProxy.sources.prefix(maxEntries)),
                    sampledAt: existingProxy.sampledAt, message: nextMessage,
                    day: existingProxy.day, category: existingProxy.category, capacityLimited: true)
            }
            return category.withUpdated(mihomoProxy: proxy, clashSourceError: sourceError,
                                        clashSourceObservations: observations)
        }
        return replacing(trafficCategories: updated)
    }

    private func foldingReconciledSources(maxNamed: Int) -> AgentSnapshot {
        guard let categories = trafficCategories else { return self }
        let updated = categories.map { category -> TrafficCategorySnapshot in
            guard let reconciled = category.reconciledTraffic else { return category }
            let named = reconciled.sources.filter { $0.kind != .unidentified }
            guard named.count > maxNamed else { return category }
            var kept = Array(named.prefix(maxNamed))
            var unknownUpload: Int64 = 0
            var unknownDownload: Int64 = 0
            for item in reconciled.sources where item.kind == .unidentified {
                unknownUpload = Self.saturatedAdd(unknownUpload, max(0, item.uploadedBytes))
                unknownDownload = Self.saturatedAdd(unknownDownload, max(0, item.downloadedBytes))
            }
            for item in named.dropFirst(maxNamed) {
                unknownUpload = Self.saturatedAdd(unknownUpload, max(0, item.uploadedBytes))
                unknownDownload = Self.saturatedAdd(unknownDownload, max(0, item.downloadedBytes))
            }
            kept.append(ReconciledTrafficBreakdown.unknown(upload: unknownUpload, download: unknownDownload))
            let note = "来源数量过多，部分低用量来源已合并入其他未识别以满足协议容量上限。"
            let nextNotice = Self.appendNotice(reconciled.notice, note)
            let folded = ReconciledTrafficBreakdown(sources: kept, notice: nextNotice,
                                                    diagnostics: reconciled.diagnostics)
            return category.withUpdated(reconciledTraffic: folded)
        }
        return replacing(trafficCategories: updated)
    }

    private func trimmingCategoryAlertEvents(maxEntries: Int) -> AgentSnapshot {
        guard let categories = trafficCategories else { return self }
        let updated = categories.map { category -> TrafficCategorySnapshot in
            guard category.trafficAlertEvents.count > maxEntries else { return category }
            return category.withUpdated(trafficAlertEvents: Array(category.trafficAlertEvents.prefix(maxEntries)))
        }
        return replacing(trafficCategories: updated)
    }

    private func trimmingCategoryApplications(maxEntries: Int) -> AgentSnapshot {
        guard let categories = trafficCategories else { return self }
        let updated = categories.map { category -> TrafficCategorySnapshot in
            guard category.applications.count > maxEntries else { return category }
            let note = "应用列表因协议容量限制未完整展示。"
            return category.withUpdated(applications: Array(category.applications.prefix(maxEntries)),
                                        applicationError: Self.appendNotice(category.applicationError, note))
        }
        return replacing(trafficCategories: updated)
    }

    private static func appendNotice(_ existing: String?, _ note: String) -> String {
        guard let existing, !existing.isEmpty else { return note }
        return existing.contains(note) ? existing : existing + " " + note
    }

    private static func saturatedAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }
}

private extension TrafficCategorySnapshot {
    func withUpdated(applications: [ApplicationSnapshot]? = nil,
                     trafficAlertEvents: [TrafficAlertEvent]? = nil,
                     mihomoProxy: MihomoProxySnapshot?? = nil,
                     clashSourceError: String?? = nil,
                     clashSourceObservations: [ClashUsageSource]?? = nil,
                     reconciledTraffic: ReconciledTrafficBreakdown?? = nil,
                     applicationError: String?? = nil) -> TrafficCategorySnapshot {
        TrafficCategorySnapshot(category: category, applications: applications ?? self.applications,
            applicationsAvailable: applicationsAvailable, sampledAt: sampledAt,
            interfaceUsage: interfaceUsage, interfaceSampledAt: interfaceSampledAt,
            interfaceMessage: interfaceMessage, trafficAlertPolicy: trafficAlertPolicy,
            trafficAlertEvents: trafficAlertEvents ?? self.trafficAlertEvents,
            interfaceUsageMinutes: interfaceUsageMinutes,
            mihomoProxy: mihomoProxy ?? self.mihomoProxy, clashBreakdown: clashBreakdown,
            clashSourceError: clashSourceError ?? self.clashSourceError,
            clashSourceObservations: clashSourceObservations ?? self.clashSourceObservations,
            reconciledTraffic: reconciledTraffic ?? self.reconciledTraffic,
            reconciledTrafficError: reconciledTrafficError,
            applicationError: applicationError ?? self.applicationError,
            trafficAlertError: trafficAlertError,
            trafficAlertTotalCount: trafficAlertTotalCount)
    }
}
