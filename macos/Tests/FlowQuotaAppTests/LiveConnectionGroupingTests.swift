import Foundation
import FlowQuotaCore
import Testing
@testable import FlowQuotaApp

struct LiveConnectionGroupingTests {
    func row(_ id: String, name: String = "Example", pid: Int32? = 42,
             path: String? = nil, destination: String? = nil, host: String? = nil,
             sniff: String? = nil, upload: Int64 = 10, download: Int64 = 20) -> LiveConnection {
        LiveConnection(id: id, processName: name, pid: pid, processPath: path,
            connection: "udp4 *:5353<->*:*", destination: destination, host: host, sniffHost: sniff,
            uploadedBytes: upload, downloadedBytes: download)
    }

    @Test func applicationGroupsMergeHelperProcessesButNotSameNamedDifferentApps() {
        let rows = [row("a", path: "/Applications/Example.app"),
                    row("b", name: "Example Helper", pid: 43,
                        path: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/helper"),
                    row("c", path: "/Volumes/Other/Example.app")]
        let groups = LiveConnectionGrouping(batch: LiveConnectionBatch(source: .nettop, rows: rows))
        #expect(groups.primary.count == 2)
        let app = groups.primary.first { $0.id == "app:/Applications/Example.app" }
        #expect(app?.rows.map(\.id) == ["a", "b"])
        #expect(app?.totals.uploaded == 20)
        #expect(app?.totals.downloaded == 40)
        #expect(app?.totals.total == 60)
        #expect(app?.targets.first?.title == "局域网 / 未指定目标")
        #expect(groups.system.isEmpty)
    }

    @Test func targetsNormalizeWithoutBrandMappingAndStayInsideTheirApplication() {
        let groups = LiveConnectionGrouping(batch: LiveConnectionBatch(source: .clash, rows: [
            row("a", host: "Media.Example.test."), row("b", host: "media.example.test"),
            row("c", path: "/Applications/Browser.app", host: "media.example.test"),
            row("d", destination: "[2001:db8::2]:443"), row("e", destination: "[2001:db8::2]:8443")]))
        #expect(groups.primary.count == 3)
        let target = groups.primary.first { $0.id == "target:domain:media.example.test" }
        #expect(target?.kind == .target)
        #expect(target?.rows.count == 2)
        #expect(groups.primary.first { $0.id == "target:ip:2001:db8::2" }?.rows.count == 2)
        let app = groups.primary.first { $0.kind == .application }
        #expect(app?.targets.first?.title == "media.example.test")
        #expect(app?.rows.count == 1)
    }

    @Test func unknownProcessesAndConflictingOrInvalidTargetsKeepAllRawEvidence() {
        let rows = [row("a", name: "mDNSResponder", path: "/usr/sbin/mDNSResponder"),
                    row("b", name: "verge-mihomo", path: "/Library/Application Support/clash-verge-service/cores/verge-mihomo"),
                    row("c", host: "first.example.test", sniff: "other.example.test"),
                    row("d", pid: 43, host: "https://invalid.example.test/path"),
                    row("e", pid: 44, path: "/tmp/../Example.app"),
                    row("f", pid: 45, destination: "[2001:db8::2]invalid"),
                    row("g", pid: 46, destination: "203.0.113.2:99999")]
        let groups = LiveConnectionGrouping(batch: LiveConnectionBatch(source: .nettop, rows: rows))
        #expect(groups.primary.isEmpty)
        #expect(groups.systemRows.count == rows.count)
        #expect(Set(groups.systemRows.map(\.id)) == Set(rows.map(\.id)))
        #expect(groups.systemRows.allSatisfy { $0.connection == "udp4 *:5353<->*:*" })
        #expect(LiveConnectionTotals(rows: groups.systemRows).total == 210)
    }

    @Test func truncationDoesNotInventMissingConnectionsOrCombineBatches() {
        let rows = [row("a", path: "/Applications/Example.app")]
        let nettop = LiveConnectionGrouping(batch: LiveConnectionBatch(source: .nettop, rows: rows, truncated: true))
        let clash = LiveConnectionGrouping(batch: LiveConnectionBatch(source: .clash, rows: rows))
        #expect(nettop.primary[0].rows.count == 1)
        #expect(nettop.primary[0].totals.total == 30)
        #expect(clash.primary[0].totals.total == 30)
    }

    @Test func groupSumOverflowIsVisibleWithoutLosingOriginalRows() {
        let rows = [row("a", path: "/Applications/Example.app", upload: .max, download: 0),
                    row("b", path: "/Applications/Example.app", upload: 1, download: 0)]
        let groups = LiveConnectionGrouping(batch: LiveConnectionBatch(source: .nettop, rows: rows))
        #expect(groups.primary[0].totals.total == nil)
        #expect(groups.primary[0].totals.uploaded == nil)
        #expect(groups.primary[0].totals.downloaded == 0)
        #expect(groups.primary[0].rows.count == 2)
    }
}
