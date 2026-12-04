import Foundation
import FlowQuotaCore

extension QuotaStore {
    /// Evidence is immutable; only validated compact summaries are cached. Read
    /// scheduling metadata every time so ACK changes remain immediately visible.
    public func trafficAlertSummaries(day: String, limit: Int = 256, offset: Int = 0,
                                      category: TrafficCategory = .metered) throws -> [TrafficAlertEvent] {
        try StoreDay.validate(day)
        guard (1...256).contains(limit), (0...256).contains(offset) else { throw TrafficAlertError.invalidEvent }
        let columns = TrafficAlertRecord.columns.replacingOccurrences(of: "applications_json", with: "NULL")
        let metadata = try database.query("""
            SELECT \(columns) FROM traffic_alert_events
            WHERE day = ? AND category = ? ORDER BY occurred_at_ms DESC, id DESC LIMIT ? OFFSET ?
            """, [.text(day), .text(category.rawValue), .integer(Int64(limit)), .integer(Int64(offset))]) { row in
                try TrafficAlertRecord.read(row, summary: trafficAlertSummaryCache[row.text(0)]?.applicationSummary)
            }
        return try metadata.map { event in
            if trafficAlertSummaryCache[event.id] != nil { return event }
            guard let full = try trafficAlert(id: event.id) else { throw TrafficAlertError.invalidEvent }
            let summary = full.summaryOnly()
            if trafficAlertSummaryCache.count >= 256 { trafficAlertSummaryCache.removeAll() }
            trafficAlertSummaryCache[event.id] = summary
            return summary
        }
    }
}
