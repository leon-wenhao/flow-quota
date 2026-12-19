import Foundation

/// Sources are sent once, then integer rows reference them. Long executable paths
/// do not repeat for every bucket. The in-memory model stays independent of IPC.
extension ApplicationUsageTimeline {
    private struct Source: Codable {
        let appKey: String?
        let clashSourceID: String?
        let name: String
    }
    private enum Keys: String, CodingKey {
        case query, bucketMinutes, sources, rows, clashNotice, sourcesResolved
    }

    public func encode(to encoder: any Encoder) throws {
        guard buckets.count <= Self.maximumRows else { throw TimelineCodingError.invalid }
        var sources: [Source] = []
        var indices: [String: Int] = [:]
        var rows: [[Int64]] = []
        for bucket in buckets {
            let index: Int
            if let previous = indices[bucket.sourceID] {
                guard sources[previous].name == bucket.name else { throw TimelineCodingError.invalid }
                index = previous
            } else {
                index = sources.count
                indices[bucket.sourceID] = index
                sources.append(Source(appKey: bucket.appKey, clashSourceID: bucket.clashSourceID, name: bucket.name))
            }
            rows.append([Int64(index), bucket.startMilliseconds, bucket.uploadedBytes,
                         bucket.downloadedBytes, bucket.sampleCount])
        }
        guard sources.count <= Self.maximumNamedSources + 1 else { throw TimelineCodingError.invalid }
        var box = encoder.container(keyedBy: Keys.self)
        try box.encode(query, forKey: .query)
        try box.encode(bucketMinutes, forKey: .bucketMinutes)
        try box.encode(sources, forKey: .sources)
        try box.encode(rows, forKey: .rows)
        try box.encodeIfPresent(clashNotice, forKey: .clashNotice)
        try box.encodeIfPresent(sourcesResolved, forKey: .sourcesResolved)
    }

    public init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        let query = try box.decode(ApplicationTimelineQuery.self, forKey: .query)
        let minutes = try box.decode(Int.self, forKey: .bucketMinutes)
        let sources = try box.decode([Source].self, forKey: .sources)
        let rows = try box.decode([[Int64]].self, forKey: .rows)
        guard sources.count <= Self.maximumNamedSources + 1, rows.count <= Self.maximumRows,
              minutes == query.bucketMinutes, minutes > 0,
              query.start.timeIntervalSince1970.isFinite, query.end.timeIntervalSince1970.isFinite,
              query.end > query.start else { throw TimelineCodingError.invalid }
        let queryStart = Int64((query.start.timeIntervalSince1970 * 1_000).rounded(.down))
        let queryEnd = Int64((query.end.timeIntervalSince1970 * 1_000).rounded(.down))
        let step = Int64(minutes) * 60_000
        var seenSources = Set<String>()
        for source in sources {
            guard source.appKey == nil || source.clashSourceID == nil,
                  source.appKey.map({ AppKey.isCanonical($0) }) ?? true,
                  source.clashSourceID.map({ !$0.isEmpty && $0.utf8.count <= 8192 && !$0.contains("\0") }) ?? true,
                  !source.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  source.clashSourceID == nil || source.name.utf8.count <= 512,
                  !source.name.contains("\0") else { throw TimelineCodingError.invalid }
            let identity = source.clashSourceID.map { "clash:" + $0 } ?? source.appKey.map { "app:" + $0 } ?? "remaining"
            guard seenSources.insert(identity).inserted else { throw TimelineCodingError.invalid }
        }
        var seenRows = Set<String>()
        let buckets = try rows.map { row -> ApplicationUsageBucket in
            guard row.count == 5, row[0] >= 0, row[0] < sources.count,
                  row[1] >= 0, row[1] % 60_000 == 0,
                  row[1] >= queryStart, row[1] < queryEnd, (row[1] - queryStart) % step == 0,
                  row[2] >= 0, row[3] >= 0, row[4] > 0,
                  !row[2].addingReportingOverflow(row[3]).overflow else { throw TimelineCodingError.invalid }
            let source = sources[Int(row[0])]
            let bucket = ApplicationUsageBucket(appKey: source.appKey, name: source.name,
                startMilliseconds: row[1], uploadedBytes: row[2], downloadedBytes: row[3],
                sampleCount: row[4], clashSourceID: source.clashSourceID)
            guard seenRows.insert(bucket.id).inserted else { throw TimelineCodingError.invalid }
            return bucket
        }
        self.init(query: query, bucketMinutes: minutes, buckets: buckets,
            clashNotice: try box.decodeIfPresent(String.self, forKey: .clashNotice),
            sourcesResolved: try box.decodeIfPresent(Bool.self, forKey: .sourcesResolved))
    }
}

private enum TimelineCodingError: LocalizedError {
    case invalid
    var errorDescription: String? { "应用分时数据格式无效或超出容量限制。" }
}
