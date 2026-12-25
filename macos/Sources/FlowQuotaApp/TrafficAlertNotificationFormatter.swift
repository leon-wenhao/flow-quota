import FlowQuotaCore
import Foundation

enum NotificationDestination: Equatable, Sendable {
    case trafficAlert(category: TrafficCategory, alertID: String?)
    case appReminder(category: TrafficCategory, appKey: String)
}

/// Encodes and decodes local navigation metadata inside UNNotificationContent.userInfo.
/// Contains only local category/event/app identifiers, never network content or URLs.
enum NotificationRoute {
    static let kindKey = "flowquota.route.kind"
    static let categoryKey = "flowquota.route.category"
    static let alertIDKey = "flowquota.route.alertID"
    static let appKeyField = "flowquota.route.appKey"
    static let trafficAlertKind = "trafficAlert"
    static let appReminderKind = "appReminder"

    static func userInfo(for alert: TrafficAlertEvent) -> [AnyHashable: Any] {
        [
            kindKey: trafficAlertKind,
            categoryKey: alert.category.rawValue,
            alertIDKey: alert.id,
        ]
    }

    static func userInfo(for notification: ReminderNotification) -> [AnyHashable: Any] {
        [
            kindKey: appReminderKind,
            categoryKey: notification.key.category.rawValue,
            appKeyField: notification.key.identity.appKey,
        ]
    }

    static func destination(userInfo: [AnyHashable: Any], identifier: String) -> NotificationDestination? {
        let kind = userInfo[kindKey] as? String
        let categoryRaw = userInfo[categoryKey] as? String
        let category = categoryRaw.flatMap(TrafficCategory.init(rawValue:)) ?? .metered
        if kind == trafficAlertKind {
            let alertID = (userInfo[alertIDKey] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .trafficAlert(category: category, alertID: alertID)
        }
        if kind == appReminderKind, let appKey = userInfo[appKeyField] as? String, !appKey.isEmpty {
            return .appReminder(category: category, appKey: appKey)
        }
        if identifier.hasPrefix("flowquota:traffic:") {
            let suffix = String(identifier.dropFirst("flowquota:traffic:".count))
            return .trafficAlert(category: category, alertID: suffix.isEmpty ? nil : suffix)
        }
        return nil
    }
}

struct TrafficAlertNotificationCopy: Equatable {
    let title: String
    let subtitle: String
    let body: String
}

/// Formats high-signal macOS notification banners that put the top surging app/source
/// and its measured bytes in the title/subtitle instead of burying them behind boilerplate.
enum TrafficAlertNotificationFormatter {
    private struct RankedSource {
        let id: String
        let name: String
        let uploadedBytes: Int64
        let downloadedBytes: Int64
        let isUnidentified: Bool
        let isUnconfirmedProcess: Bool

        var totalBytes: Int64 {
            let (sum, overflow) = uploadedBytes.addingReportingOverflow(downloadedBytes)
            return overflow ? .max : sum
        }
    }

    static func format(_ alert: TrafficAlertEvent) -> TrafficAlertNotificationCopy {
        let categoryTitle = alert.category.title
        let totalText = UsageFormatter.bytes(alert.observedBytes)
        let thresholdText = UsageFormatter.bytes(alert.thresholdBytes)
        let ranked = rankedSources(from: alert.applications)
        let identified = ranked.filter { !$0.isUnidentified }
        let unidentifiedBytes = ranked.filter(\.isUnidentified).reduce(Int64(0)) { saturatingAdd($0, $1.totalBytes) }
        let totalCount = ranked.count + (alert.applications?.omittedCount ?? 0)

        switch alert.kind {
        case .interfaceBurst:
            let title = "\(categoryTitle) · 流量激增 \(totalText)"
            let subtitle: String
            let detailClause: String
            if !identified.isEmpty {
                subtitle = topHeadline(prefix: "主要来源：", sources: identified)
                detailClause = "明细：\(detailList(identified, unidentifiedBytes: unidentifiedBytes, totalCount: totalCount))。"
            } else if alert.applications != nil {
                subtitle = unidentifiedBytes > 0
                    ? "主要来源：其他未识别（Clash） \(UsageFormatter.bytes(unidentifiedBytes))"
                    : "主要来源暂未确认（点此查看明细）"
                detailClause = unidentifiedBytes > 0
                    ? "经 Clash 产生 \(UsageFormatter.bytes(unidentifiedBytes))，未识别到具体应用或域名。"
                    : "当前未观测到明确应用增量，点此查看记录。"
            } else if let summary = alert.applicationSummary, !summary.isEmpty {
                subtitle = "主要来源：\(summary)"
                detailClause = ""
            } else {
                subtitle = "点此查看预警记录"
                detailClause = ""
            }
            let body = "连续观测 \(alert.observedSeconds) 秒内 Mac 总流量 \(totalText)（阈值 \(thresholdText)）。\(detailClause)仅提醒，连接继续。"
            return TrafficAlertNotificationCopy(title: title, subtitle: subtitle, body: body)

        case .applicationBurst:
            let classification = SystemProcessClassification(identity: AppIdentity(key: alert.sourceKey, name: alert.sourceName))
            if classification.category == .sharedProxy {
                let title = "\(categoryTitle) · Clash 流量激增 \(totalText)"
                let subtitle: String
                let detailClause: String
                if !identified.isEmpty {
                    subtitle = topHeadline(prefix: "主要来源：", sources: identified)
                    detailClause = "明细：\(detailList(identified, unidentifiedBytes: unidentifiedBytes, totalCount: totalCount))。"
                } else if let summary = alert.applicationSummary, !summary.isEmpty {
                    subtitle = "主要来源：\(summary)"
                    detailClause = ""
                } else {
                    subtitle = "经 Clash 转发（来源未确认）"
                    detailClause = "未识别到具体应用或域名。"
                }
                let body = "经 Clash 连续观测 \(alert.observedSeconds) 秒内消耗 \(totalText)（阈值 \(thresholdText)）。\(detailClause)仅提醒，连接继续。"
                return TrafficAlertNotificationCopy(title: title, subtitle: subtitle, body: body)
            }

            let name = classification.displayName
            let title = "\(categoryTitle) · \(name) 流量激增 \(totalText)"
            let subtitle: String
            if let item = alert.applications?.items.first {
                let split = "↑ \(UsageFormatter.bytes(item.uploadedBytes)) / ↓ \(UsageFormatter.bytes(item.downloadedBytes))"
                subtitle = classification.category == .unconfirmed
                    ? "\(split) · 来源应用未确认"
                    : "\(split) · 超 \(thresholdText) 阈值"
            } else {
                subtitle = classification.category == .unconfirmed
                    ? "超 \(thresholdText) 阈值 · 来源应用未确认"
                    : "连续观测 \(alert.observedSeconds) 秒超 \(thresholdText) 阈值"
            }
            let body = "连续观测 \(alert.observedSeconds) 秒内 \(name) 消耗 \(totalText)（阈值 \(thresholdText)）。仅提醒，连接继续。"
            return TrafficAlertNotificationCopy(title: title, subtitle: subtitle, body: body)

        case .dailyInterface:
            let title = "\(categoryTitle) · 今日流量达 \(totalText)"
            let subtitle: String
            let detailClause: String
            if !identified.isEmpty {
                subtitle = topHeadline(prefix: "主要消耗：", sources: identified)
                detailClause = "主要来源：\(detailList(identified, unidentifiedBytes: unidentifiedBytes, totalCount: totalCount))。"
            } else if let summary = alert.applicationSummary, !summary.isEmpty {
                subtitle = "主要消耗：\(summary)"
                detailClause = ""
            } else {
                subtitle = "今日 Mac 总流量达到提醒阈值"
                detailClause = ""
            }
            let body = "Mac 总流量今日累计 \(totalText)（阈值 \(thresholdText)）。\(detailClause)仅提醒，连接继续。"
            return TrafficAlertNotificationCopy(title: title, subtitle: subtitle, body: body)
        }
    }

    private static func topHeadline(prefix: String, sources: [RankedSource]) -> String {
        guard let first = sources.first else { return "" }
        let firstBytes = UsageFormatter.bytes(first.totalBytes)
        if first.isUnconfirmedProcess {
            return "\(prefix)\(first.name) \(firstBytes)（应用未确认）"
        }
        if sources.count >= 2 {
            let second = sources[1]
            let (quadSecond, overflow) = second.totalBytes.multipliedReportingOverflow(by: 4)
            if !overflow, quadSecond >= first.totalBytes {
                return "\(prefix)\(first.name) \(firstBytes)、\(second.name) \(UsageFormatter.bytes(second.totalBytes))"
            }
        }
        return "\(prefix)\(first.name) \(firstBytes)"
    }

    private static func detailList(_ identified: [RankedSource], unidentifiedBytes: Int64, totalCount: Int) -> String {
        let top = Array(identified.prefix(3))
        var parts: [String] = top.enumerated().map { index, source in
            let total = UsageFormatter.bytes(source.totalBytes)
            if index == 0, identified.count <= 2 {
                return "\(source.name) \(total)（↑\(UsageFormatter.bytes(source.uploadedBytes)) ↓\(UsageFormatter.bytes(source.downloadedBytes))）"
            }
            return "\(source.name) \(total)"
        }
        if top.count < 3 && unidentifiedBytes > 0 {
            parts.append("其他未识别 \(UsageFormatter.bytes(unidentifiedBytes))")
        }
        let listedCount = top.count + (top.count < 3 && unidentifiedBytes > 0 ? 1 : 0)
        let suffix = totalCount > listedCount ? " 等 \(totalCount) 项" : ""
        return parts.joined(separator: "、") + suffix
    }

    /// Merges direct process usage and Clash-attributed traffic for the same canonical appKey,
    /// mirroring the main usage list while keeping unconfirmed processes and targets distinct.
    private static func rankedSources(from applications: TrafficAlertApplications?) -> [RankedSource] {
        guard let applications, !applications.items.isEmpty else { return [] }
        struct Merged {
            let id: String
            var name: String
            var upload: Int64 = 0
            var download: Int64 = 0
            var isUnidentified: Bool
            var isUnconfirmedProcess: Bool
            var hasDirect = false
        }
        var buckets: [String: Merged] = [:]

        for item in applications.items {
            if ClashUsageBreakdown.isProxy(item.identity) {
                for child in item.displaySources {
                    let isUnidentified = !child.identified || child.id == ClashUsageBreakdown.unknownID
                    let key: String
                    let cleanName: String
                    let isUnconfirmed: Bool
                    if !isUnidentified, child.id.hasPrefix("application:") {
                        let appKey = String(child.id.dropFirst("application:".count))
                        key = "app:" + appKey
                        cleanName = child.name
                        isUnconfirmed = SystemProcessClassification(identity: AppIdentity(key: appKey, name: stripClashSuffix(child.name))).category == .unconfirmed
                    } else if isUnidentified {
                        key = "unidentified"
                        cleanName = child.name
                        isUnconfirmed = false
                    } else {
                        key = "clash:" + child.id
                        cleanName = child.name
                        isUnconfirmed = false
                    }
                    var existing = buckets[key] ?? Merged(id: key, name: cleanName,
                        isUnidentified: isUnidentified, isUnconfirmedProcess: isUnconfirmed)
                    if existing.hasDirect {
                        // Direct entry already owns the clean app name without the Clash suffix.
                    }
                    existing.upload = saturatingAdd(existing.upload, child.uploadedBytes)
                    existing.download = saturatingAdd(existing.download, child.downloadedBytes)
                    buckets[key] = existing
                }
            } else {
                let key = "app:" + item.identity.key
                let classification = SystemProcessClassification(identity: item.identity)
                var existing = buckets[key] ?? Merged(id: key, name: classification.displayName,
                    isUnidentified: false, isUnconfirmedProcess: classification.category == .unconfirmed)
                existing.name = classification.displayName
                existing.hasDirect = true
                existing.isUnconfirmedProcess = classification.category == .unconfirmed
                existing.upload = saturatingAdd(existing.upload, item.uploadedBytes)
                existing.download = saturatingAdd(existing.download, item.downloadedBytes)
                buckets[key] = existing
            }
        }

        return buckets.values.compactMap { entry -> RankedSource? in
            let ranked = RankedSource(id: entry.id, name: entry.name, uploadedBytes: entry.upload,
                downloadedBytes: entry.download, isUnidentified: entry.isUnidentified,
                isUnconfirmedProcess: entry.isUnconfirmedProcess)
            return ranked.totalBytes > 0 ? ranked : nil
        }.sorted {
            $0.totalBytes == $1.totalBytes ? $0.id < $1.id : $0.totalBytes > $1.totalBytes
        }
    }

    private static func stripClashSuffix(_ name: String) -> String {
        if name.hasSuffix("（Clash）") { return String(name.dropLast("（Clash）".count)) }
        if name.hasSuffix(" (Clash)") { return String(name.dropLast(" (Clash)".count)) }
        return name
    }

    private static func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : sum
    }
}
