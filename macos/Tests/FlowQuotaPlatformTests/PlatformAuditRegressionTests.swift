import Darwin
import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaPlatform

struct PlatformAuditRegressionTests {
    // MARK: - P1-07: Aggregate new short-connection budget

    @Test func mihomoNewShortConnectionsAreValidatedCollectivelyAgainstRemainingFrameBudget() throws {
        let origin = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3_600)
        func makeResponse(upTotal: Int64, downTotal: Int64, conns: [[String: Any]]) throws -> MihomoAPIResponse {
            try MihomoAPIResponse.decode(JSONSerialization.data(withJSONObject: [
                "uploadTotal": upTotal, "downloadTotal": downTotal, "connections": conns
            ]))
        }
        func conn(_ id: String, up: Int64, down: Int64, host: String) -> [String: Any] {
            ["id": id, "upload": up, "download": down, "metadata": ["host": host], "chains": []]
        }

        var acc = MihomoProxyAccumulator()
        // Baseline with one existing connection at (100, 100)
        _ = try acc.consume(try makeResponse(upTotal: 100, downTotal: 100, conns: [
            conn("existing", up: 100, down: 100, host: "alpha.example")
        ]), scope: "p", capturedAt: origin, category: .metered, uptime: 1_000_000_000)

        // Frame delta is (100, 100). Existing grew by (40, 40) -> remaining budget is (60, 60).
        // Two new short connections each <= 100 individually (40 + 40 = 80 > 60 remaining) must be rejected collectively.
        let rejected = try acc.consume(try makeResponse(upTotal: 200, downTotal: 200, conns: [
            conn("existing", up: 140, down: 140, host: "alpha.example"),
            conn("short-1", up: 40, down: 40, host: "beta.example"),
            conn("short-2", up: 40, down: 40, host: "gamma.example")
        ]), scope: "p", capturedAt: origin.addingTimeInterval(2), category: .metered, uptime: 3_000_000_000)
        #expect(acc.sourceIncrements.count == 1)
        #expect(acc.sourceIncrements.first?.id == "target:domain:alpha.example")
        #expect(acc.sourceIncrements.first?.uploadedBytes == 40)
        #expect(rejected.sources.first { $0.id == "target:domain:beta.example" }?.uploadedBytes == 0)
        #expect(rejected.sources.first { $0.id == "target:domain:gamma.example" }?.uploadedBytes == 0)

        // Next frame: frame delta is (100, 100). Existing grew by (20, 20) -> remaining (80, 80).
        // Two new short connections sum to (30 + 50 = 80 <= 80) -> accepted!
        let accepted = try acc.consume(try makeResponse(upTotal: 300, downTotal: 300, conns: [
            conn("existing", up: 160, down: 160, host: "alpha.example"),
            conn("short-3", up: 30, down: 30, host: "delta.example"),
            conn("short-4", up: 50, down: 50, host: "epsilon.example")
        ]), scope: "p", capturedAt: origin.addingTimeInterval(4), category: .metered, uptime: 5_000_000_000)
        #expect(accepted.sources.first { $0.id == "target:domain:delta.example" }?.uploadedBytes == 30)
        #expect(accepted.sources.first { $0.id == "target:domain:epsilon.example" }?.uploadedBytes == 50)
    }

    // MARK: - P1-08: Oversized names & paths

    @Test func oversizedLocalizedNamesAndPathsAreBoundedSafelyOnCharacterBoundaries() throws {
        let longCJK = String(repeating: "测", count: 120) // 360 UTF-8 bytes
        let longURL = URL(fileURLWithPath: "/Applications/\(longCJK).app/Contents/MacOS/\(longCJK)")
        let identity = ProcessIdentityResolver.identity(executable: longURL)
        #expect(identity.name.utf8.count <= 200)
        #expect(!identity.name.isEmpty)

        // MihomoSourceResolver keeps ClashUsageSource name <= 512 UTF-8 bytes including suffix.
        let mihomoData = try JSONSerialization.data(withJSONObject: [
            "uploadTotal": 10, "downloadTotal": 20,
            "connections": [[
                "id": "c1", "upload": 10, "download": 20,
                "metadata": ["processPath": "/Applications/\(longCJK).app/Contents/MacOS/bin"],
                "chains": []
            ]]
        ])
        let connection = try #require(MihomoAPIResponse.decode(mihomoData).connections.first)
        let source = MihomoSourceResolver().source(for: connection)
        let clashSource = ClashUsageSource(id: source.id, name: source.displayName,
                                           uploadedBytes: 10, downloadedBytes: 20)
        try clashSource.validate()
        #expect(source.displayName.hasSuffix("（Clash）"))

        // Live connection batches truncate oversized processName (>256B) and omit oversized processPath (>512B).
        let longPath = "/" + String(repeating: "dir/", count: 160) + "worker" // >640B
        let longProcess = String(repeating: "界", count: 120) // 360B
        let clashLiveData = try JSONSerialization.data(withJSONObject: [
            "uploadTotal": 10, "downloadTotal": 20,
            "connections": [[
                "id": "c2", "upload": 10, "download": 20,
                "metadata": ["process": longProcess, "processPath": longPath, "destinationIP": "192.0.2.9", "destinationPort": ""],
                "chains": []
            ]]
        ])
        let clashBatch = try MihomoAPIResponse.decode(clashLiveData).liveConnectionBatch()
        #expect(clashBatch.rows.count == 1)
        #expect(clashBatch.rows[0].processName.utf8.count <= 256)
        #expect(clashBatch.rows[0].processPath == nil)
        // P2-02: empty destinationPort emits bare IP without trailing colon, preserved by LiveConnectionEvidence.
        #expect(clashBatch.rows[0].destination == "192.0.2.9")
        let evidence = LiveConnectionEvidence(row: clashBatch.rows[0])
        #expect(evidence.target == ClashDestination(kind: .ip, value: "192.0.2.9"))

        let nettopSample = ",bytes_in,bytes_out,\n\(longProcess).77,100,50,\ntcp4 192.0.2.1:1234<->203.0.113.1:443,100,50,\n"
        let nettopBatch = try NettopConnectionParser.parse(Data(nettopSample.utf8), capturedAt: Date(), resolve: { _, _ in
            AppIdentity(key: "exec:" + longPath, name: longProcess)
        })
        #expect(nettopBatch.rows.count == 1)
        #expect(nettopBatch.rows[0].processName.utf8.count <= 256)
        #expect(nettopBatch.rows[0].processPath == nil)
    }

    // MARK: - P2-01: Mihomo connections null, >512 truncation, chunked framing, socket lstat

    @Test func mihomoDecodesNullConnectionsTruncatesOver512AndValidatesChunkedFraming() throws {
        let nullJSON = #"{"uploadTotal":10,"downloadTotal":20,"connections":null}"#
        let empty = try MihomoAPIResponse.decode(Data(nullJSON.utf8))
        #expect(empty.connections.isEmpty)
        #expect(empty.uploadTotal == 10 && empty.downloadTotal == 20)

        let over512: [[String: Any]] = (0..<600).map { i in
            ["id": "conn-\(i)", "upload": 1, "download": 2, "metadata": ["host": "h\(i).example"], "chains": []]
        }
        let largeData = try JSONSerialization.data(withJSONObject: [
            "uploadTotal": 600, "downloadTotal": 1200, "connections": over512
        ])
        let truncated = try MihomoAPIResponse.decode(largeData)
        #expect(truncated.connections.count == 512)
        #expect(truncated.connections.first?.id == "conn-0")

        // Chunked: whitespace before `;` allowed, missing trailing CRLF after 0-chunk rejected.
        let validBWS = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2 \t;ext=1\r\n{}\r\n0\r\n\r\n".utf8)
        #expect(try MihomoUnixSocketTransport.body(from: validBWS) == Data("{}".utf8))
        let missingTrailerCRLF = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n".utf8)
        #expect(throws: (any Error).self) { try MihomoUnixSocketTransport.body(from: missingTrailerCRLF) }

        // lstat rejects regular file and symlink.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let regular = dir.appendingPathComponent("not-a-socket")
        try Data().write(to: regular)
        let link = dir.appendingPathComponent("symlink")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: regular)
        #expect(throws: (any Error).self) { try MihomoUnixSocketTransport.verifySocketOwnership(at: regular.path) }
        #expect(throws: (any Error).self) { try MihomoUnixSocketTransport.verifySocketOwnership(at: link.path) }
    }

    // MARK: - P2-03, P2-04, P2-05, P2-07

    @Test func outerAppResolutionCCTLDCollapsingNettopSyntaxAndNilResumeStore() throws {
        // P2-03: Nested .app path resolves to outermost .app in LiveConnectionEvidence.
        let nestedRow = LiveConnection(id: "r1", processName: "Inner",
            processPath: "/Applications/Outer.app/Contents/Helpers/Inner.app",
            uploadedBytes: 1, downloadedBytes: 2)
        let nestedEvidence = LiveConnectionEvidence(row: nestedRow)
        #expect(nestedEvidence.application?.key == "app:/Applications/Outer.app")

        // P2-04: Generic 2-letter ccTLD + second-level registry labels keep 3 labels.
        for (input, expected) in [
            ("a.b.co.nz", "b.co.nz"),
            ("a.b.gov.hk", "b.gov.hk"),
            ("a.b.ac.cn", "b.ac.cn"),
            ("a.b.co.za", "b.co.za"),
            ("cdn.sub.example.com", "example.com")
        ] {
            let collapsed = MihomoDestinationResolver.collapsed(ClashDestination(kind: .domain, value: input))
            #expect(collapsed.value == expected)
        }

        // P2-05: Process named `tcp helper` is parsed as parent, not connection row; >4096 rows truncate; trailing dot rejected.
        let tcpProcess = ",bytes_in,bytes_out,\ntcp helper.42,100,50,\ntcp4 192.0.2.1:1000<->203.0.113.1:443,100,50,\n"
        let parsed = try NettopConnectionParser.parse(Data(tcpProcess.utf8), capturedAt: Date(), resolve: { _, _ in nil })
        #expect(parsed.rows.count == 1)
        #expect(parsed.rows[0].processName == "tcp helper")

        let manyRows = (0..<4_150).map { "tcp4 192.0.2.1:\($0 % 60000 + 1)<->203.0.113.1:443,\($0),0," }.joined(separator: "\n")
        let truncatedNettop = try NettopConnectionParser.parse(
            Data((",bytes_in,bytes_out,\nApp.1,0,0,\n" + manyRows).utf8),
            capturedAt: Date(), resolve: { _, _ in nil })
        #expect(truncatedNettop.truncated)
        #expect(truncatedNettop.rows.count == LiveConnectionBatch.maximumRows)

        var parser = NettopParser()
        #expect(throws: (any Error).self) {
            try parser.append(Data(",bytes_in,bytes_out,\nfoo.123.,10,20,\n,bytes_in,bytes_out,\n".utf8))
        }

        // P2-07: UpdateResumeStore(defaults: nil) never crashes and throws explicit error on mutations/reads.
        let missingStore = UpdateResumeStore(defaults: nil)
        #expect(!missingStore.hasPendingInstallation)
        #expect(throws: (any Error).self) { _ = try missingStore.read() }
        #expect(throws: (any Error).self) {
            try missingStore.save(UpdateResumeRecord(sourceBuild: "1", targetBuild: "2", registered: true, resumeSampling: true))
        }
        #expect(throws: (any Error).self) { try missingStore.clear() }
    }
}
