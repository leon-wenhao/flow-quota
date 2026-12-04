import FlowQuotaCore

/// Display rows use the reconciled physical-meter breakdown when available,
/// merging direct and Clash-attributed traffic for the same canonical app.
/// Application rules and alerts continue to use the raw canonical ledger.
struct ApplicationUsageDetails: Equatable {
    let totalBytes: Int64?
    let uploadedBytes: Int64
    let downloadedBytes: Int64
    let directBytes: Int64
    let clashBytes: Int64

    var hasSplit: Bool { directBytes > 0 && clashBytes > 0 }
    var isClashOnly: Bool { directBytes == 0 && clashBytes > 0 }
}

enum ApplicationUsageItem: Identifiable {
    case application(ApplicationSnapshot, ApplicationUsageDetails)
    case applicationEvidence(ReconciledTrafficSource)
    case clash(MihomoProxySource, Int64?)
    case unidentified(ReconciledTrafficSource)

    var id: String {
        switch self {
        case .application(let app, _): "application:" + app.id
        case .applicationEvidence(let source): source.id
        case .clash(let source, _): "clash:" + source.id
        case .unidentified(let source): "unidentified:" + source.id
        }
    }

    var bytes: Int64? {
        switch self {
        case .application(_, let details): details.totalBytes
        case .clash(_, let bytes): bytes
        case .unidentified(let source), .applicationEvidence(let source): source.totalBytes
        }
    }
}

extension AppState {
    var categoryMihomoProxy: MihomoProxySnapshot? {
        let proxy = categorySnapshot?.mihomoProxy ?? snapshot?.mihomoProxy
        guard proxy?.day == Self.localDay(), proxy?.category == selectedTrafficCategory else { return nil }
        return proxy
    }

    /// Reconciled rows sum to the measured interface parent. Same-app direct and Clash
    /// entries are merged into one row so users see each app's full footprint at a glance.
    var applicationUsageItems: [ApplicationUsageItem] {
        guard connected, snapshotIsCurrent, totalUsage != nil else { return [] }
        guard let sources = categorySnapshot?.reconciledTraffic?.sources else {
            return unidentifiedInterfaceItems
        }
        let appsByKey = Dictionary(uniqueKeysWithValues: applications.map { ($0.identity.key, $0) })
        guard sources.allSatisfy({ $0.kind != .application || $0.appKey != nil }) else {
            return unidentifiedInterfaceItems
        }

        // Accumulate direct and Clash traffic per canonical appKey.
        struct MergedApp {
            var directUpload: Int64 = 0
            var directDownload: Int64 = 0
            var clashUpload: Int64 = 0
            var clashDownload: Int64 = 0
            var fallbackSource: ReconciledTrafficSource?
        }

        var mergedApps: [String: MergedApp] = [:]
        var standaloneItems: [ApplicationUsageItem] = []

        for source in sources {
            switch source.kind {
            case .application:
                guard let appKey = source.appKey else { continue }
                var entry = mergedApps[appKey] ?? MergedApp()
                entry.directUpload = saturatingAdd(entry.directUpload, source.uploadedBytes)
                entry.directDownload = saturatingAdd(entry.directDownload, source.downloadedBytes)
                if entry.fallbackSource == nil { entry.fallbackSource = source }
                mergedApps[appKey] = entry
            case .clash:
                let rawID = source.id.hasPrefix("clash:") ? String(source.id.dropFirst("clash:".count)) : source.id
                if rawID.hasPrefix("application:") {
                    let appKey = String(rawID.dropFirst("application:".count))
                    if appsByKey[appKey] != nil || mergedApps[appKey] != nil {
                        var entry = mergedApps[appKey] ?? MergedApp()
                        entry.clashUpload = saturatingAdd(entry.clashUpload, source.uploadedBytes)
                        entry.clashDownload = saturatingAdd(entry.clashDownload, source.downloadedBytes)
                        mergedApps[appKey] = entry
                        continue
                    }
                    let cleanName = Self.stripClashSuffix(source.name)
                    let identity = AppIdentity(key: appKey, name: cleanName)
                    let proxySource = MihomoProxySource(id: rawID, displayName: cleanName, connectionCount: 0,
                        uploadedBytes: source.uploadedBytes, downloadedBytes: source.downloadedBytes,
                        appIdentity: identity, viaClash: true)
                    standaloneItems.append(.clash(proxySource, source.totalBytes))
                } else {
                    let cleanName = Self.stripClashSuffix(source.name)
                    let proxySource = MihomoProxySource(id: rawID, displayName: cleanName, connectionCount: 0,
                        uploadedBytes: source.uploadedBytes, downloadedBytes: source.downloadedBytes, viaClash: true)
                    standaloneItems.append(.clash(proxySource, source.totalBytes))
                }
            case .unidentified:
                standaloneItems.append(.unidentified(source))
            }
        }

        var items: [ApplicationUsageItem] = standaloneItems
        for (appKey, entry) in mergedApps {
            let totalUpload = saturatingAdd(entry.directUpload, entry.clashUpload)
            let totalDownload = saturatingAdd(entry.directDownload, entry.clashDownload)
            let directTotal = saturatingAdd(entry.directUpload, entry.directDownload)
            let clashTotal = saturatingAdd(entry.clashUpload, entry.clashDownload)
            let combinedTotal = saturatingAdd(totalUpload, totalDownload)
            if let app = appsByKey[appKey] {
                let details = ApplicationUsageDetails(
                    totalBytes: combinedTotal,
                    uploadedBytes: totalUpload,
                    downloadedBytes: totalDownload,
                    directBytes: directTotal,
                    clashBytes: clashTotal
                )
                items.append(.application(app, details))
            } else if let fallback = entry.fallbackSource {
                let merged = ReconciledTrafficSource(id: fallback.id, name: fallback.name, kind: .application,
                    appKey: appKey, uploadedBytes: totalUpload, downloadedBytes: totalDownload)
                items.append(.applicationEvidence(merged))
            }
        }

        return items.sorted {
            let left = $0.bytes ?? -1
            let right = $1.bytes ?? -1
            return left == right ? $0.id < $1.id : left > right
        }
    }

    private static func stripClashSuffix(_ name: String) -> String {
        if name.hasSuffix("（Clash）") { return String(name.dropLast("（Clash）".count)) }
        if name.hasSuffix(" (Clash)") { return String(name.dropLast(" (Clash)".count)) }
        return name
    }

    private func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? Int64.max : sum
    }

    /// Failed or absent source evidence can preserve a confirmed interface parent,
    /// never substitute raw process observations for its sources.
    private var unidentifiedInterfaceItems: [ApplicationUsageItem] {
        guard totalUsage != nil, let parent = categoryInterfaceUsage else { return [] }
        return [.unidentified(ReconciledTrafficSource(id: ReconciledTrafficBreakdown.unidentifiedID,
            name: ReconciledTrafficBreakdown.unidentifiedName, kind: .unidentified,
            uploadedBytes: parent.uploadedBytes, downloadedBytes: parent.downloadedBytes))]
    }

    var topUsageItems: [ApplicationUsageItem] {
        Array(applicationUsageItems.filter { ($0.bytes ?? 0) > 0 }.prefix(5))
    }

    var trafficBreakdownError: String? { categorySnapshot?.reconciledTrafficError }
    var trafficBreakdownNotice: String? { categorySnapshot?.reconciledTraffic?.notice }

    var clashSourceFailure: String? {
        if let failure = categorySnapshot?.clashSourceError { return failure }
        guard let proxy = categoryMihomoProxy else { return nil }
        if proxy.status == .unavailable && proxy.message.hasPrefix("正在连接") { return nil }
        if proxy.status == .stale || proxy.status == .unavailable || proxy.capacityLimited == true {
            return proxy.message
        }
        return nil
    }
}
