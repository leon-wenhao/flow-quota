import Foundation
import FlowQuotaCore

struct ClashCapacityCache: Sendable {
    struct CategoryState: Sendable {
        var knownSources: [String: Bool]
        var nonAppCount: Int
        var rowCount: Int64
    }
    var day: String?
    var dataVersion: Int64?
    var categories: [TrafficCategory: CategoryState] = [:]

    mutating func clear() {
        day = nil
        dataVersion = nil
        categories.removeAll()
    }
}

extension QuotaStore {
    private static let maxDailyClashSources = 512
    private static let maxDailyNonAppClashSources = 384
    private static let maxDailyClashRows: Int64 = 65_536

    /// One API frame, in one transaction. Overflowing new sources or rows are skipped
    /// without rolling back updates to already-known sources; genuine errors roll back.
    @discardableResult
    public func recordClashSources(_ sources: [ClashUsageSource], at date: Date,
                                   category: TrafficCategory) throws -> ClashSourceWriteOutcome {
        let now = clock()
        let cal = calendar
        let day = try StoreDay.label(at: date, calendar: cal)
        let today = try StoreDay.label(at: now, calendar: cal)
        guard day == today, sources.count <= Self.maxDailyClashSources,
              Set(sources.map(\.id)).count == sources.count else {
            throw StoreError.configuration("Clash 来源批次日期或容量无效")
        }
        let ms = try StoreDay.milliseconds(date)
        let minute = ms / 60_000 * 60_000
        guard minute > 0 else { throw StoreError.configuration("Clash 来源分钟时间戳无效") }
        for source in sources {
            try source.validate()
            guard !source.identified || !Self.isReservedClashID(source.id) else {
                throw StoreError.configuration("Clash 来源标识保留给未识别流量")
            }
        }
        let active = sources.filter { $0.uploadedBytes > 0 || $0.downloadedBytes > 0 }
        guard !active.isEmpty else { return ClashSourceWriteOutcome() }

        do {
            return try database.transaction {
                guard day == (try StoreDay.label(at: clock(), calendar: cal)) else {
                    throw StoreError.configuration("Clash 来源批次日期或容量无效")
                }
                let bindings: [SQLValue] = [.text(day), .text(category.rawValue)]
                var state = try loadClashCapacityState(day: day, category: category)
                for source in active {
                    if let existingIdentified = state.knownSources[source.id], existingIdentified != source.identified {
                        throw StoreError.configuration("Clash 来源身份冲突")
                    }
                }
                let ordered = Self.prioritizedClashSources(active, known: state.knownSources)
                var droppedSources = 0
                var rowLimitReached = false
                for source in ordered {
                    let isKnown = state.knownSources[source.id] != nil
                    let isApp = source.id.hasPrefix("application:")
                    if !isKnown {
                        if state.knownSources.count >= Self.maxDailyClashSources
                            || (!isApp && state.nonAppCount >= Self.maxDailyNonAppClashSources) {
                            droppedSources += 1
                            continue
                        }
                    }
                    let key = bindings + [.integer(minute), .text(source.id)]
                    let old = try database.query("""
                        SELECT identified, uploaded_bytes, downloaded_bytes, sample_count
                        FROM clash_source_usage_minutes
                        WHERE day = ? AND category = ? AND minute_start_ms = ? AND source_id = ?
                        """, key) { ($0.integer(0), $0.integer(1), $0.integer(2), $0.integer(3)) }.first
                    guard old == nil || old?.0 == (source.identified ? 1 : 0) else {
                        throw StoreError.configuration("Clash 来源身份冲突")
                    }
                    if old == nil && state.rowCount >= Self.maxDailyClashRows {
                        rowLimitReached = true
                        droppedSources += 1
                        continue
                    }
                    let upload = try checkedAdd(old?.1 ?? 0, source.uploadedBytes)
                    let download = try checkedAdd(old?.2 ?? 0, source.downloadedBytes)
                    _ = try checkedAdd(upload, download)
                    let samples = try checkedAdd(old?.3 ?? 0, 1)
                    try database.execute("""
                        INSERT INTO clash_source_usage_minutes
                          (day, category, minute_start_ms, source_id, name, identified, uploaded_bytes, downloaded_bytes, sample_count)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(day, category, minute_start_ms, source_id) DO UPDATE SET
                          name = excluded.name,
                          uploaded_bytes = excluded.uploaded_bytes, downloaded_bytes = excluded.downloaded_bytes,
                          sample_count = excluded.sample_count
                        """, key + [.text(source.name), .integer(source.identified ? 1 : 0),
                            .integer(upload), .integer(download), .integer(samples)])
                    if !isKnown {
                        state.knownSources[source.id] = source.identified
                        if !isApp { state.nonAppCount += 1 }
                    }
                    if old == nil { state.rowCount += 1 }
                }
                clashCapacityCache.categories[category] = state
                return ClashSourceWriteOutcome(droppedSources: droppedSources, rowLimitReached: rowLimitReached)
            }
        } catch {
            clashCapacityCache.clear()
            throw error
        }
    }

    public func dailyClashObservations(day: String, category: TrafficCategory) throws -> [ClashUsageSource] {
        try StoreDay.validate(day)
        let rows = try database.query("""
            SELECT g.source_id, latest.name, g.min_id, g.max_id, g.up, g.down, g.min_ms, g.has_nul, g.min_len
            FROM (
                SELECT source_id,
                       MIN(identified) AS min_id, MAX(identified) AS max_id,
                       SUM(uploaded_bytes) AS up, SUM(downloaded_bytes) AS down,
                       MIN(minute_start_ms) AS min_ms, MAX(minute_start_ms) AS max_ms,
                       MAX(instr(name, char(0))) AS has_nul, MIN(length(trim(name))) AS min_len
                FROM clash_source_usage_minutes
                WHERE day = ? AND category = ?
                GROUP BY source_id
            ) g
            JOIN clash_source_usage_minutes latest
              ON latest.day = ? AND latest.category = ?
             AND latest.minute_start_ms = g.max_ms AND latest.source_id = g.source_id
            """, [.text(day), .text(category.rawValue), .text(day), .text(category.rawValue)]) { row -> ClashUsageSource in
                guard row.isInteger(4), row.isInteger(5),
                      row.integer(2) == row.integer(3),
                      row.integer(6) > 0, row.integer(7) == 0, row.integer(8) > 0 else {
                    throw ClashBreakdownError.invalid
                }
                let source = ClashUsageSource(id: row.text(0), name: row.text(1),
                    uploadedBytes: row.integer(4), downloadedBytes: row.integer(5),
                    identified: row.integer(2) == 1)
                try source.validate()
                return source
            }
        return rows.sorted {
            let left = $0.totalBytes ?? .max
            let right = $1.totalBytes ?? .max
            return left == right ? $0.id < $1.id : left > right
        }
    }

    public func clashMinuteRows(day: String, category: TrafficCategory, start: Int64 = 0, end: Int64 = .max) throws -> [ClashMinuteUsage] {
        try StoreDay.validate(day)
        return try database.query("""
            SELECT minute_start_ms, source_id, name, identified, uploaded_bytes, downloaded_bytes
            FROM clash_source_usage_minutes
            WHERE day = ? AND category = ? AND minute_start_ms >= ? AND minute_start_ms < ?
            ORDER BY minute_start_ms, source_id
            """, [.text(day), .text(category.rawValue), .integer(start), .integer(end)]) { row in
                let minute = row.integer(0)
                let source = ClashUsageSource(id: row.text(1), name: row.text(2),
                    uploadedBytes: row.integer(4), downloadedBytes: row.integer(5),
                    identified: row.integer(3) == 1)
                guard minute > 0, minute % 60_000 == 0 else {
                    throw StoreError.configuration("Clash 来源分钟时间戳无效")
                }
                try source.validate()
                guard !source.identified || !Self.isReservedClashID(source.id) else {
                    throw StoreError.configuration("Clash 来源标识无效")
                }
                return ClashMinuteUsage(minute: minute, source: source)
            }
    }

    private func loadClashCapacityState(day: String, category: TrafficCategory) throws -> ClashCapacityCache.CategoryState {
        let version = try database.scalar("PRAGMA data_version")
        if clashCapacityCache.day != day || clashCapacityCache.dataVersion != version {
            clashCapacityCache.clear()
            clashCapacityCache.day = day
            clashCapacityCache.dataVersion = version
        }
        if let cached = clashCapacityCache.categories[category] { return cached }
        var known: [String: Bool] = [:]
        var nonAppCount = 0
        var totalRows: Int64 = 0
        let summary = try database.query("""
            SELECT source_id, MIN(identified), MAX(identified), COUNT(*)
            FROM clash_source_usage_minutes WHERE day = ? AND category = ?
            GROUP BY source_id
            """, [.text(day), .text(category.rawValue)]) {
                ($0.text(0), $0.integer(1), $0.integer(2), $0.integer(3))
            }
        for (sourceID, minIdentified, maxIdentified, count) in summary {
            guard minIdentified == maxIdentified else {
                throw StoreError.configuration("Clash 来源身份冲突")
            }
            known[sourceID] = minIdentified == 1
            if !sourceID.hasPrefix("application:") { nonAppCount += 1 }
            totalRows += count
        }
        let state = ClashCapacityCache.CategoryState(knownSources: known, nonAppCount: nonAppCount, rowCount: totalRows)
        clashCapacityCache.categories[category] = state
        return state
    }

    private static func prioritizedClashSources(_ sources: [ClashUsageSource], known: [String: Bool]) -> [ClashUsageSource] {
        sources.sorted { lhs, rhs in
            let leftKnown = known[lhs.id] != nil
            let rightKnown = known[rhs.id] != nil
            if leftKnown != rightKnown { return leftKnown }
            let leftApp = lhs.id.hasPrefix("application:")
            let rightApp = rhs.id.hasPrefix("application:")
            if leftApp != rightApp { return leftApp }
            let leftTotal = lhs.totalBytes ?? .max
            let rightTotal = rhs.totalBytes ?? .max
            return leftTotal == rightTotal ? lhs.id < rhs.id : leftTotal > rightTotal
        }
    }

    private static func isReservedClashID(_ id: String) -> Bool {
        id == ClashUsageBreakdown.unknownID || id == ReconciledTrafficBreakdown.unidentifiedID
    }
}
