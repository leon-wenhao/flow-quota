import Foundation

/// API source evidence for alerts. No wall-clock minute reconstruction: only
/// complete monotonic intervals contained in the triggering window may contribute.
public struct ClashAlertSourceWindow: Sendable {
    public static let maximumSources = 128
    public static let maximumBuckets = 450

    private struct Bucket: Sendable {
        let start: UInt64
        let end: UInt64
        let sources: [ClashUsageSource]
    }
    private var buckets: [Bucket] = []
    private var scope: String?
    public private(set) var sourceLimitReached = false
    public init() {}
    public mutating func reset() { self = Self() }

    public mutating func consume(_ sources: [ClashUsageSource], start: UInt64?, end: UInt64,
                                 scope: String, windowSeconds: Int) throws {
        guard (60...900).contains(windowSeconds) else { reset(); throw TrafficAlertError.invalidPolicy }
        guard let start, start < end, end - start <= TrafficAlertWindow.maximumGapNanoseconds else { reset(); return }
        if let existingScope = self.scope, existingScope != scope {
            reset()
            self.scope = scope
            return
        }
        if let lastEnd = buckets.last?.end, lastEnd != start {
            reset()
            self.scope = scope
            return
        }
        self.scope = scope
        let span = UInt64(windowSeconds) * 1_000_000_000
        let cutoff = end > span ? end - span : 0
        buckets.removeAll { $0.start < cutoff }
        if buckets.isEmpty { sourceLimitReached = false }
        do {
            for source in sources { try source.validate() }
            let active = sources.filter { $0.uploadedBytes > 0 || $0.downloadedBytes > 0 }
            guard buckets.count < Self.maximumBuckets else { throw TrafficAlertError.bucketLimit }
            var nextBuckets = buckets + [Bucket(start: start, end: end, sources: active)]
            // Catch cumulative overflow and identified conflicts now, while the caller can expose them.
            let aggregated = try ClashUsageBreakdown.aggregate(nextBuckets.flatMap(\.sources))
            let identified = aggregated.filter(\.identified)
            if identified.count > Self.maximumSources {
                let retainedIDs = Set(Self.prioritized(identified).prefix(Self.maximumSources).map(\.id))
                nextBuckets = try nextBuckets.map { bucket in
                    Bucket(start: bucket.start, end: bucket.end,
                           sources: try Self.foldOverflow(bucket.sources, keeping: retainedIDs))
                }
                sourceLimitReached = true
            }
            buckets = nextBuckets
        } catch { reset(); throw error }
    }

    public func sources(since start: UInt64, through end: UInt64, scope: String) -> [ClashUsageSource] {
        guard self.scope == scope, start <= end else { return [] }
        let contained = buckets.filter { $0.start >= start && $0.end <= end }
        return (try? ClashUsageBreakdown.aggregate(contained.flatMap(\.sources))) ?? []
    }

    private static func prioritized(_ sources: [ClashUsageSource]) -> [ClashUsageSource] {
        sources.sorted { lhs, rhs in
            let leftApp = lhs.id.hasPrefix("application:")
            let rightApp = rhs.id.hasPrefix("application:")
            if leftApp != rightApp { return leftApp }
            let leftTotal = lhs.totalBytes ?? .max
            let rightTotal = rhs.totalBytes ?? .max
            return leftTotal == rightTotal ? lhs.id < rhs.id : leftTotal > rightTotal
        }
    }

    private static func foldOverflow(_ sources: [ClashUsageSource], keeping retainedIDs: Set<String>) throws -> [ClashUsageSource] {
        var kept: [ClashUsageSource] = []
        var unknownUpload: Int64 = 0
        var unknownDownload: Int64 = 0
        for source in sources {
            if source.identified && retainedIDs.contains(source.id) {
                kept.append(source)
            } else {
                unknownUpload = try ClashUsageBreakdown.add(unknownUpload, source.uploadedBytes)
                unknownDownload = try ClashUsageBreakdown.add(unknownDownload, source.downloadedBytes)
            }
        }
        if unknownUpload > 0 || unknownDownload > 0 {
            kept.append(ClashUsageBreakdown.unknown(upload: unknownUpload, download: unknownDownload))
        }
        return kept
    }
}
