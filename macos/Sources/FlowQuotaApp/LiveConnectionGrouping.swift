import Foundation
import FlowQuotaCore
import FlowQuotaPlatform

/// Checked sums cover only returned rows, never the interface meter or today's ledger.
struct LiveConnectionTotals {
    let uploaded: Int64?
    let downloaded: Int64?
    let total: Int64?

    init(rows: [LiveConnection]) {
        func sum(_ values: [Int64]) -> Int64? {
            var result: Int64 = 0
            for value in values {
                let next = result.addingReportingOverflow(value)
                guard value >= 0, !next.overflow else { return nil }
                result = next.partialValue
            }
            return result
        }
        uploaded = sum(rows.map(\.uploadedBytes))
        downloaded = sum(rows.map(\.downloadedBytes))
        total = sum(rows.flatMap { [$0.uploadedBytes, $0.downloadedBytes] })
    }
}

struct LiveConnectionGroup: Identifiable {
    enum Kind { case application, target, system }
    let id: String
    let title: String
    let kind: Kind
    let evidence: [LiveConnectionEvidence]
    let rows: [LiveConnection]
    let totals: LiveConnectionTotals
    let targets: [LiveConnectionGroup]

    init(id: String, title: String, kind: Kind, evidence: [LiveConnectionEvidence], buildTargets: Bool = true) {
        self.id = id
        self.title = title
        self.kind = kind
        self.evidence = evidence
        let extractedRows = evidence.map(\.row)
        self.rows = extractedRows
        self.totals = LiveConnectionTotals(rows: extractedRows)
        if buildTargets && kind == .application {
            self.targets = Dictionary(grouping: evidence, by: { $0.target?.sourceID ?? "target:unknown" }).map { key, values in
                LiveConnectionGroup(id: key, title: values.first?.target?.value ?? "局域网 / 未指定目标",
                                    kind: .target, evidence: values, buildTargets: false)
            }.sorted(by: Self.precedes)
        } else {
            self.targets = []
        }
    }

    static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
        let left = lhs.totals.total ?? -1
        let right = rhs.totals.total ?? -1
        return left == right ? lhs.id < rhs.id : left > right
    }
}

struct LiveConnectionGrouping {
    let primary: [LiveConnectionGroup]
    let system: [LiveConnectionGroup]
    let systemRows: [LiveConnection]

    init(batch: LiveConnectionBatch) {
        let evidence = batch.rows.map(LiveConnectionEvidence.init)
        let grouped = Dictionary(grouping: evidence) { value in
            if let app = value.application { return app.key }
            if let target = value.target { return target.sourceID }
            // Unresolved names never establish identity across different PIDs.
            if let path = value.row.processPath { return "exec:" + path }
            return "unconfirmed:\(value.row.pid.map(String.init) ?? value.row.id)"
        }
        let groups = grouped.map { key, values -> LiveConnectionGroup in
            let first = values[0]
            let kind: LiveConnectionGroup.Kind = first.application != nil ? .application
                : first.target != nil ? .target : .system
            return LiveConnectionGroup(id: key,
                title: first.application?.name ?? first.target?.value ?? first.row.processName,
                kind: kind, evidence: values)
        }.sorted(by: LiveConnectionGroup.precedes)
        let primaryGroups = groups.filter { $0.kind != .system }
        let systemGroups = groups.filter { $0.kind == .system }
        primary = primaryGroups
        system = systemGroups
        systemRows = systemGroups.flatMap(\.rows)
    }
}
