import Foundation

/// Immutable nettop attribution at an alert, separate from the physical meter.
public struct TrafficAlertApplication: Codable, Sendable, Equatable, Identifiable {
    public let identity: AppIdentity
    public let uploadedBytes: Int64
    public let downloadedBytes: Int64
    public let clashSources: [ClashUsageSource]?
    public var id: String { identity.key }
    public var totalBytes: Int64 {
        let (total, overflow) = uploadedBytes.addingReportingOverflow(downloadedBytes)
        return overflow ? .max : total
    }
    public var displayName: String { SystemProcessClassification(identity: identity).displayName }

    public init(identity: AppIdentity, uploadedBytes: Int64, downloadedBytes: Int64, clashSources: [ClashUsageSource]? = nil) {
        self.clashSources = clashSources
        self.identity = identity
        self.uploadedBytes = uploadedBytes
        self.downloadedBytes = downloadedBytes
    }

    public var displaySources: [ClashUsageSource] {
        if ClashUsageBreakdown.isProxy(identity) {
            return clashSources ?? [ClashUsageBreakdown.unknown(upload: uploadedBytes, download: downloadedBytes)]
        }
        return [ClashUsageSource(id: "app:" + id, name: displayName, uploadedBytes: uploadedBytes, downloadedBytes: downloadedBytes)]
    }

    public func validate() throws {
        if let clashSources {
            guard ClashUsageBreakdown.isProxy(identity), !clashSources.isEmpty, clashSources.count <= 129,
                  clashSources.filter(\.identified).count <= 128,
                  Set(clashSources.map(\.id)).count == clashSources.count else { throw TrafficAlertError.invalidEvent }
            for source in clashSources { try source.validate() }
            guard try clashSources.reduce(Int64(0), { try ClashUsageBreakdown.add($0, $1.uploadedBytes) }) == uploadedBytes,
                  try clashSources.reduce(Int64(0), { try ClashUsageBreakdown.add($0, $1.downloadedBytes) }) == downloadedBytes else {
                throw TrafficAlertError.invalidEvent
            }
        }
        guard AppKey.isCanonical(identity.key), identity.key.utf8.count <= 2048,
              !identity.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              identity.name.utf8.count <= 256, !identity.name.contains("\0"),
              uploadedBytes >= 0, downloadedBytes >= 0,
              !uploadedBytes.addingReportingOverflow(downloadedBytes).overflow else {
            throw TrafficAlertError.invalidEvent
        }
    }
}

public struct TrafficAlertApplications: Codable, Sendable, Equatable {
    public static let maximumEncodedBytes = 524_288
    public static let maximumIdentifiedClashSources = 128

    public let items: [TrafficAlertApplication]
    public let observedAt: Date?
    public let omittedCount: Int
    public let notice: String?

    public init(items: [TrafficAlertApplication], observedAt: Date?, omittedCount: Int = 0, notice: String? = nil) {
        self.items = items.sorted {
            $0.totalBytes == $1.totalBytes ? $0.id < $1.id : $0.totalBytes > $1.totalBytes
        }
        self.observedAt = observedAt
        self.omittedCount = omittedCount
        self.notice = notice
    }

    public var displaySources: [ClashUsageSource] {
        items.flatMap(\.displaySources).sorted {
            let a = $0.totalBytes ?? .max
            let b = $1.totalBytes ?? .max
            return a == b ? $0.id < $1.id : a > b
        }
    }

    /// Freeze display children without changing the canonical triggering identity.
    /// Multiple proxy identities cannot share the same child evidence safely.
    public func resolvingClash(_ sources: [ClashUsageSource]) -> Self {
        let parents = items.filter { ClashUsageBreakdown.isProxy($0.identity) }
        var foldedClash = false
        let mapped = items.map { item -> TrafficAlertApplication in
            guard ClashUsageBreakdown.isProxy(item.identity) else { return item }
            let result = try? ClashUsageBreakdown.split(upload: item.uploadedBytes, download: item.downloadedBytes,
                sources: parents.count == 1 ? sources : [])
            let rawSources = result?.sources
                ?? [ClashUsageBreakdown.unknown(upload: item.uploadedBytes, download: item.downloadedBytes)]
            let (boundedSources, folded) = Self.boundClashSources(rawSources,
                parentUpload: item.uploadedBytes, parentDownload: item.downloadedBytes,
                maximumIdentified: Self.maximumIdentifiedClashSources)
            if folded { foldedClash = true }
            return TrafficAlertApplication(identity: item.identity, uploadedBytes: item.uploadedBytes,
                downloadedBytes: item.downloadedBytes, clashSources: boundedSources)
        }
        let mergedNotice = Self.appendNotice(notice, foldedClash ? "部分 Clash 来源已合并至其他未识别。" : nil)
        return Self(items: mapped, observedAt: observedAt, omittedCount: omittedCount, notice: mergedNotice)
            .boundedForStorage()
    }

    /// Ensures application names, keys, Clash children, and serialized JSON stay
    /// within storage bounds without discarding the entire alert attribution.
    public func boundedForStorage() -> Self {
        var sanitized: [TrafficAlertApplication] = []
        sanitized.reserveCapacity(items.count)
        var extraOmitted = 0
        var foldedClash = false
        for item in items {
            guard AppKey.isCanonical(item.identity.key), item.identity.key.utf8.count <= 2048 else {
                extraOmitted += 1
                continue
            }
            let cleanName = Self.sanitizedName(item.identity.name)
            let identity = cleanName == item.identity.name ? item.identity : AppIdentity(key: item.identity.key, name: cleanName)
            var clashSources = item.clashSources
            if let existing = clashSources {
                let (boundedSources, folded) = Self.boundClashSources(existing,
                    parentUpload: item.uploadedBytes, parentDownload: item.downloadedBytes,
                    maximumIdentified: Self.maximumIdentifiedClashSources)
                clashSources = boundedSources
                if folded { foldedClash = true }
            }
            sanitized.append(TrafficAlertApplication(identity: identity, uploadedBytes: item.uploadedBytes,
                downloadedBytes: item.downloadedBytes, clashSources: clashSources))
        }
        var currentNotice = Self.appendNotice(notice, extraOmitted > 0 ? "部分应用标识超长已省略。" : nil)
        currentNotice = Self.appendNotice(currentNotice, foldedClash ? "部分 Clash 来源已合并至其他未识别。" : nil)
        var candidate = Self(items: sanitized, observedAt: observedAt,
            omittedCount: omittedCount + extraOmitted, notice: currentNotice)
        if let encoded = try? JSONEncoder().encode(candidate), encoded.count <= Self.maximumEncodedBytes {
            return candidate
        }
        // Step 1: Progressively fold Clash child sources into unidentified while conserving parent bytes.
        if candidate.items.contains(where: { ($0.clashSources?.filter(\.identified).count ?? 0) > 0 }) {
            let maxIdentified = candidate.items.compactMap { $0.clashSources?.filter(\.identified).count }.max() ?? 0
            var low = 0
            var high = maxIdentified
            var best = Self.foldingAllClash(candidate, maximumIdentified: 0)
            while low <= high {
                let mid = (low + high) / 2
                let attempt = Self.foldingAllClash(candidate, maximumIdentified: mid)
                if let size = try? JSONEncoder().encode(attempt).count, size <= Self.maximumEncodedBytes {
                    best = attempt
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            candidate = best
        }
        if let encoded = try? JSONEncoder().encode(candidate), encoded.count <= Self.maximumEncodedBytes {
            return candidate
        }
        // Step 2: Trim lowest-byte items until JSON fits within the 512 KiB budget.
        var low = 0
        var high = candidate.items.count
        var best = Self(items: [], observedAt: candidate.observedAt,
            omittedCount: candidate.omittedCount + candidate.items.count,
            notice: Self.appendNotice(candidate.notice, "部分应用明细因体积限制已省略。"))
        while low <= high {
            let mid = (low + high) / 2
            let dropped = candidate.items.count - mid
            let attempt = Self(items: Array(candidate.items.prefix(mid)), observedAt: candidate.observedAt,
                omittedCount: candidate.omittedCount + dropped,
                notice: dropped > 0 ? Self.appendNotice(candidate.notice, "部分应用明细因体积限制已省略。") : candidate.notice)
            if let size = try? JSONEncoder().encode(attempt).count, size <= Self.maximumEncodedBytes {
                best = attempt
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    public static func unavailable(_ reason: String) -> Self {
        Self(items: [], observedAt: nil, notice: bounded(reason, bytes: 512))
    }

    /// Polling transports only a bounded name summary. Full identities/directions
    /// are fetched for one expanded event, keeping the existing 1 MiB XPC limit.
    public var summary: String {
        guard !items.isEmpty else { return observedAt == nil ? "应用明细暂不可用" : "未观测到应用正用量" }
        let names = displaySources.prefix(3).map(\.name).joined(separator: "、")
        let count = displaySources.count + omittedCount
        return Self.bounded(names, bytes: 220) + (count > 3 ? " 等 \(count) 项" : "")
    }

    public func validate() throws {
        _ = try validatedJSONData()
    }

    public func validatedJSONData() throws -> Data {
        guard items.count <= 128, omittedCount >= 0, omittedCount <= 1_000_000,
              Set(items.map(\.id)).count == items.count,
              notice.map({ $0.utf8.count <= 512 && !$0.contains("\0") }) ?? true,
              observedAt != nil || (items.isEmpty && notice != nil),
              observedAt.map({ $0.timeIntervalSince1970.isFinite && $0.timeIntervalSince1970 > 0
                  && $0.timeIntervalSince1970 < 253_402_300_800 }) ?? true else {
            throw TrafficAlertError.invalidEvent
        }
        for item in items { try item.validate() }
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumEncodedBytes else { throw TrafficAlertError.invalidEvent }
        return data
    }

    public static func bounded(_ text: String, bytes: Int) -> String {
        var result = ""
        for character in text {
            guard result.utf8.count + String(character).utf8.count <= bytes else { break }
            result.append(character)
        }
        return result
    }

    private static func sanitizedName(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: "\0", with: "")
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "未命名应用" }
        let truncated = bounded(stripped, bytes: 256)
        return truncated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名应用" : truncated
    }

    private static func appendNotice(_ existing: String?, _ addition: String?) -> String? {
        guard let addition, !addition.isEmpty else { return existing }
        let cleanAddition = addition.replacingOccurrences(of: "\0", with: "")
        guard let existing, !existing.isEmpty else { return bounded(cleanAddition, bytes: 512) }
        if existing.contains(cleanAddition) { return existing }
        return bounded(existing + " " + cleanAddition, bytes: 512)
    }

    private static func foldingAllClash(_ candidate: Self, maximumIdentified: Int) -> Self {
        var folded = false
        let mapped = candidate.items.map { item -> TrafficAlertApplication in
            guard let existing = item.clashSources else { return item }
            let (boundedSources, didFold) = boundClashSources(existing,
                parentUpload: item.uploadedBytes, parentDownload: item.downloadedBytes,
                maximumIdentified: maximumIdentified)
            if didFold { folded = true }
            return TrafficAlertApplication(identity: item.identity, uploadedBytes: item.uploadedBytes,
                downloadedBytes: item.downloadedBytes, clashSources: boundedSources)
        }
        let nextNotice = folded ? appendNotice(candidate.notice, "部分 Clash 来源已合并至其他未识别。") : candidate.notice
        return Self(items: mapped, observedAt: candidate.observedAt, omittedCount: candidate.omittedCount, notice: nextNotice)
    }

    private static func boundClashSources(_ rawSources: [ClashUsageSource], parentUpload: Int64,
                                          parentDownload: Int64, maximumIdentified: Int) -> ([ClashUsageSource], Bool) {
        let identified = rawSources.filter(\.identified)
        let unidentifiedCount = rawSources.count - identified.count
        if identified.count <= maximumIdentified && unidentifiedCount <= 1 && !rawSources.isEmpty {
            return (rawSources, false)
        }
        let prioritized = identified.sorted { lhs, rhs in
            let leftApp = lhs.id.hasPrefix("application:")
            let rightApp = rhs.id.hasPrefix("application:")
            if leftApp != rightApp { return leftApp }
            let leftTotal = lhs.totalBytes ?? .max
            let rightTotal = rhs.totalBytes ?? .max
            return leftTotal == rightTotal ? lhs.id < rhs.id : leftTotal > rightTotal
        }
        let kept = Array(prioritized.prefix(max(0, maximumIdentified)))
        let keptUpload = kept.reduce(Int64(0)) { $0 + $1.uploadedBytes }
        let keptDownload = kept.reduce(Int64(0)) { $0 + $1.downloadedBytes }
        var result = kept
        let unknownUpload = max(0, parentUpload - keptUpload)
        let unknownDownload = max(0, parentDownload - keptDownload)
        if unknownUpload > 0 || unknownDownload > 0 || result.isEmpty {
            result.append(ClashUsageBreakdown.unknown(upload: unknownUpload, download: unknownDownload))
        }
        let sorted = result.sorted {
            let left = $0.totalBytes ?? .max
            let right = $1.totalBytes ?? .max
            return left == right ? $0.id < $1.id : left > right
        }
        return (sorted, identified.count > kept.count)
    }
}
