import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

extension AgentRuntime {
    func snapshot() async throws -> AgentSnapshot {
        let now = Date()
        let path = observeNetwork()
        let day = try LocalDay.key(for: now, in: .current)
        // Retention failure must surface via `retentionError` in `coverageMessage` rather than bricking snapshot().
        do { try await pruneIfNeeded(day: day) } catch {}
        var categories: [TrafficCategorySnapshot] = []
        var notices: [ReminderNotification] = []
        var pending: [TrafficAlertEvent] = []
        var receiptErrors: [String] = []
        let currentSample = currentDaySample(sampledAt, day: day)
        for category in TrafficCategory.allCases {
            let result = try await categorySnapshot(category, day: day, path: path, now: now)
            let data = result.snapshot
            categories.append(data)
            let policy = data.trafficAlertPolicy
            if monitoring != .paused, data.trafficAlertError == nil {
                // Extract pending delivery queue from ALL events before slicing the snapshot page to 64.
                pending += result.allEvents.filter {
                    $0.scheduledAt == nil && $0.policyVersion == policy.version
                        && policy.threshold(for: $0.kind) == $0.thresholdBytes
                        && ($0.kind == .dailyInterface || $0.windowSeconds == policy.windowSeconds)
                }
            }
            // A path change must not suppress an earned notification from the other
            // ledger. Versions, durable receipts and OS IDs are category-scoped.
            if monitoring == .collecting, currentSample != nil {
                let delivered: Set<QuotaNotificationKey>
                do { delivered = try await store.deliveredNotifications(day: day, category: category) }
                catch { receiptErrors.append("提醒回执读取失败：\(error.localizedDescription)"); continue }
                for row in data.applications {
                    guard let rule = row.rule, let limit = rule.limitBytes else { continue }
                    let identity = try QuotaIdentity(appKey: row.identity.key, day: day, ruleVersion: rule.version)
                    let transition = try QuotaTransitions.evaluate(identity: identity, rule: rule,
                        usage: row.usage, network: category == .metered ? .hotspot : .ordinary,
                        delivered: delivered, category: category)
                    if let key = transition.notification {
                        notices.append(ReminderNotification(key: key, appName: row.identity.name,
                            usedBytes: row.usage.totalBytes, limitBytes: limit))
                    }
                }
            }
        }
        let metered = categories[0]
        let readErrors = categories.flatMap { [$0.applicationError, $0.trafficAlertError].compactMap { $0 } } + receiptErrors
        let currentUptime = samplingTime()
        let stale = (sampledUptime ?? samplingStartedUptime).map {
            currentUptime >= $0 && currentUptime - $0 > 12_000_000_000
        } ?? false
        let active = monitoring == .collecting || monitoring == .unavailable
        let status: MonitoringStatus = active && stale ? .failed : monitoring
        pending.sort { $0.occurredAt < $1.occurredAt }
        let attributionMessages = [alertAttributionMessage, clashAlertAttributionMessage].filter { !$0.isEmpty }
        let snapshot = AgentSnapshot(generatedAt: now, network: path.state, readiness: .notInstalled,
            applications: metered.applications,
            message: (stale && active ? "采样超时，当前用量不再更新。" : monitoringMessage) + " " + path.message,
            monitoring: status,
            samplingEnabled: monitoring != .paused && (samplingTask != nil || interfaceTask != nil),
            sampledAt: currentSample, notifications: status == .collecting ? notices : [], coverageMessage: coverageMessage + (retentionError.map { " 数据清理异常：" + $0 } ?? ""),
            interfaceUsage: metered.interfaceUsage, interfaceSampledAt: metered.interfaceSampledAt,
            interfaceMessage: metered.interfaceMessage, trafficAlertPolicy: metered.trafficAlertPolicy,
            trafficAlertEvents: Array(metered.trafficAlertEvents.prefix(64)), pendingTrafficAlerts: Array(pending.prefix(16)),
            trafficAlertMessage: ([interfaceAlertMessage, applicationAlertMessage] + attributionMessages + readErrors).joined(separator: " "),
            trafficCategories: categories, mihomoProxy: mihomoProxy, networkGeneration: path.generation,
            trafficAlertDiagnostics: interfaceAlertIssues.map { ServiceDiagnostic(area: .interfaceAlert, message: $0) }
                + applicationAlertIssues.map { ServiceDiagnostic(area: .applicationAlert, message: $0) }
                + attributionMessages.map { ServiceDiagnostic(area: .attribution, message: $0) }
                + readErrors.map { ServiceDiagnostic(area: .storage, message: $0) })
        return snapshot.boundedForTransport()
    }

    private func categorySnapshot(_ category: TrafficCategory, day: String,
                                  path: NetworkObservation, now: Date) async throws -> (snapshot: TrafficCategorySnapshot, allEvents: [TrafficAlertEvent]) {
        var apps: [ApplicationSnapshot] = []
        var observed = false
        var applicationError: String?
        do {
            apps = try await store.snapshot(day: day, category: category)
            observed = try await store.hasApplicationUsage(day: day, category: category)
        } catch { applicationError = "应用记录读取失败：\(error.localizedDescription)" }
        var policy = TrafficAlertPolicy.disabled
        var events: [TrafficAlertEvent] = []
        var trafficAlertError: String?
        do {
            policy = try await store.trafficAlertPolicy(category: category)
            events = try await store.trafficAlertSummaries(day: day, category: category)
        } catch { trafficAlertError = "预警记录或配置读取失败：\(error.localizedDescription)" }
        let usage = try await store.interfaceUsage(day: day, category: category)
        let minutes = try await store.interfaceUsageMinutes(day: day, category: category)
        var sourceError: String?
        var sourceObservations: [ClashUsageSource]?
        let reconciledResult = await reconciledTraffic(for: day, category: category)
        do {
            sourceObservations = try await clashObservations(for: day, category: category)
        } catch {
            // Source failures must never make the independent interface snapshot unavailable.
            sourceError = "Clash 来源记录读取失败，内核用量保留为其他未识别：\(error.localizedDescription)"
        }
        let isActiveCategory = path.state.trafficCategory == category
        let interfaceDate = isActiveCategory && interfaceSampledCategory == category
            ? currentDaySample(interfaceSampledAt, day: day) : nil
        var categoryProxy = mihomoAccumulator.snapshot(category: category, day: day,
            status: mihomoProxy.status, message: mihomoProxy.message)
        if let capacityNote = clashCapacityNotices[category] {
            let nextMessage = categoryProxy.message.contains(capacityNote)
                ? categoryProxy.message : (categoryProxy.message + " " + capacityNote)
            categoryProxy = MihomoProxySnapshot(status: categoryProxy.status,
                activeConnectionCount: categoryProxy.activeConnectionCount,
                uploadedBytes: categoryProxy.uploadedBytes, downloadedBytes: categoryProxy.downloadedBytes,
                sources: categoryProxy.sources, sampledAt: categoryProxy.sampledAt,
                message: nextMessage, day: categoryProxy.day, category: categoryProxy.category,
                capacityLimited: true)
        }
        let categorySnap = TrafficCategorySnapshot(category: category, applications: apps, applicationsAvailable: observed,
            sampledAt: currentDaySample(sampledAtByCategory[category], day: day), interfaceUsage: usage,
            interfaceSampledAt: interfaceDate,
            interfaceMessage: isActiveCategory ? interfaceStatusMessage(at: now)
                : "当前连接不属于\(category.title)；仅显示该类今日已观测累计，未观测区间未知。",
            trafficAlertPolicy: policy, trafficAlertEvents: Array(events.prefix(64)), interfaceUsageMinutes: minutes,
            mihomoProxy: categoryProxy, clashBreakdown: nil,
            clashSourceError: sourceError, clashSourceObservations: sourceObservations,
            reconciledTraffic: reconciledResult.0, reconciledTrafficError: reconciledResult.1,
            applicationError: applicationError, trafficAlertError: trafficAlertError,
            trafficAlertTotalCount: events.count)
        return (categorySnap, events)
    }

    private func currentDaySample(_ date: Date?, day: String) -> Date? {
        date.flatMap { (try? LocalDay.key(for: $0, in: .current)) == day ? $0 : nil }
    }
}
