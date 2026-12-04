import Foundation
import Testing
import FlowQuotaCore
@testable import FlowQuotaPlatform

/// Synthetic formats only. These tests do not run nettop or connect to any endpoint.
struct LiveConnectionParserTests {
    func parse(_ text: String) throws -> LiveConnectionBatch {
        try NettopConnectionParser.parse(Data(text.utf8), capturedAt: Date(), resolve: { _, _ in nil })
    }

    @Test func processParentsAreNotDoubleCountedAndIPv6LabelsStayRaw() throws {
        let sample = """
        ,bytes_in,bytes_out,
        Browser.42,1000,500,
        tcp4 192.0.2.1:1234<->203.0.113.1:443,900,450,
        tcp6 [2001:db8::1]:1234<->[2001:db8::2]:443,100,50,
        tcphelper.43,200,10,
        udp4 *:*<->203.0.113.2:443,200,10,
        """
        let result = try parse(sample)
        #expect(result.rows.count == 3)
        #expect(result.rows.map(\.processName) == ["Browser", "tcphelper", "Browser"])
        #expect(result.rows.reduce(0) { $0 + $1.downloadedBytes } == 1200)
        #expect(result.rows.last?.connection?.contains("[2001:db8::2]") == true)
        #expect(result.rows.last?.destination == nil)
        #expect(result.rows.last?.pid == 42)
    }

    @Test func unsupportedOrOrphanRowsFailRatherThanInventingAttribution() throws {
        for sample in ["", "new header", ",bytes_in,bytes_out,\ntcp4 a<->b,1,2,",
                       ",bytes_in,bytes_out,\nApp.1,2,3,\nunknown row,2,3,",
                       ",bytes_in,bytes_out,\nApp.1,-1,0,",
                       ",bytes_in,bytes_out,\nApp.1,1,2,\n,bytes_in,bytes_out,",
                       ",bytes_in,bytes_out,\nApp.1,0,0,\ntcp4 a<->b,9223372036854775807,1,"] {
            #expect(throws: (any Error).self) { try parse(sample) }
        }
        #expect(try parse(",bytes_in,bytes_out,").rows.isEmpty)
        #expect(throws: (any Error).self) {
            try NettopConnectionParser.parse(Data(repeating: 65, count: NettopConnectionParser.maximumOutputBytes + 1),
                                               capturedAt: Date(), resolve: { _, _ in nil })
        }
    }

    @Test func topRowsAreBoundedAndTruncationIsVisible() throws {
        let rows = (0..<140).map { "tcp4 a:\($0)<->b:443,\($0),0," }.joined(separator: "\n")
        let result = try parse(",bytes_in,bytes_out,\nApp.1,0,0,\n" + rows)
        #expect(result.truncated)
        #expect(result.rows.count == 128)
        #expect(result.rows.first?.downloadedBytes == 139)
    }

    @Test func clashExposesRawTargetsWithoutSiteMappingsAndKeepsMissingFieldsUnknown() throws {
        let json = #"{"uploadTotal":1,"downloadTotal":2,"connections":[{"id":"a","upload":1,"download":2,"metadata":{"host":"media.example.test","sniffHost":"sniff.example.test","process":"helper","processPath":"/test/helper","destinationIP":"2001:db8::8","destinationPort":"443","network":"tcp"},"chains":[]},{"id":"b","upload":0,"download":0,"metadata":{},"chains":[]}]}"#
        let result = try MihomoAPIResponse.decode(Data(json.utf8)).liveConnectionBatch()
        #expect(result.rows.first?.destination == "[2001:db8::8]:443")
        #expect(result.rows.first?.host == "media.example.test")
        #expect(result.rows.first?.sniffHost == "sniff.example.test")
        #expect(result.rows.first?.processName == "helper")
        #expect(result.rows.last?.destination == nil)
        #expect(result.rows.last?.processName == "进程未提供")
        let unsafe = json.replacingOccurrences(of: "media.example.test", with: "bad\\nlabel")
        #expect(throws: (any Error).self) { try MihomoAPIResponse.decode(Data(unsafe.utf8)).liveConnectionBatch() }
    }

    @Test func maximumMetadataFitsExistingIPCAndBadBytesFailValidation() throws {
        let row = LiveConnection(id: "x", processName: String(repeating: "a", count: 256),
            processPath: String(repeating: "\"", count: 512), connection: String(repeating: "\"", count: 256),
            destination: String(repeating: "\"", count: 128), host: String(repeating: "\"", count: 253),
            sniffHost: String(repeating: "\"", count: 253), network: String(repeating: "\"", count: 16),
            uploadedBytes: 1, downloadedBytes: 2)
        // Protocol limits must bound the entire response, including adversarial optional fields.
        try row.validate()
        let rows = (0..<128).map { index in
            LiveConnection(id: "row:\(index)", processName: row.processName, processPath: row.processPath,
                connection: row.connection, destination: row.destination, host: row.host,
                sniffHost: row.sniffHost, network: row.network, uploadedBytes: 1, downloadedBytes: 2)
        }
        let snapshot = LiveConnectionSnapshot(capturedAt: Date(), day: "2026-11-10", category: .ordinary,
            networkGeneration: 1, batches: [LiveConnectionBatch(source: .nettop, rows: rows),
                                           LiveConnectionBatch(source: .clash, rows: rows)])
        try snapshot.validate()
        #expect(try JSONEncoder().encode(AgentReply.liveConnections(snapshot)).count < AgentEndpoint.maximumMessageBytes)
        let unsafe = LiveConnection(id: "x", processName: "app", uploadedBytes: .max, downloadedBytes: 1)
        #expect(throws: (any Error).self) { try unsafe.validate() }
        let batch = LiveConnectionBatch(source: .nettop, rows: [row, row])
        #expect(throws: (any Error).self) { try batch.validate() }
        let encoded = try JSONEncoder().encode(AgentRequest.liveConnections(id: UUID(), category: .ordinary))
        guard case .liveConnections(_, .ordinary) = try JSONDecoder().decode(AgentRequest.self, from: encoded) else {
            Issue.record("connection request lost its category")
            return
        }
    }
}
