import Foundation
import Testing
@testable import FlowQuotaPlatform
import FlowQuotaCore

private let resolverAppPath = "/Applications/Browser.app/Contents/MacOS/Browser"
private let resolverProxyPath = "/Library/Application Support/clash-verge-service/cores/verge-mihomo"

private func resolvedMihomoSource(metadata: [String: String] = [:], chains: [String] = [],
                                  connectionID: String = "fixture", upload: Int64 = 123,
                                  download: Int64 = 456) throws -> MihomoProxySource {
    let data = try JSONSerialization.data(withJSONObject: [
        "uploadTotal": upload, "downloadTotal": download,
        "connections": [["id": connectionID, "upload": upload, "download": download,
                         "metadata": metadata, "chains": chains]]
    ])
    let connection = try #require(MihomoAPIResponse.decode(data).connections.first)
    return MihomoSourceResolver().source(for: connection)
}

@Test func mihomoResolverRecognizesArbitraryDomainsWithoutBrandRules() throws {
    let cases = [
        ("alpha.example", "alpha.example"),
        ("metrics.beta.example", "beta.example"),
        ("cdn.alpha.example", "alpha.example"),
        ("xn--fiqs8s.example", "xn--fiqs8s.example")
    ]
    for (host, collapsed) in cases {
        let source = try resolvedMihomoSource(metadata: ["host": host])
        #expect(source.id == "target:domain:" + collapsed)
        #expect(source.target == ClashDestination(kind: .domain, value: collapsed))
        #expect(source.displayName == collapsed + "（Clash）")
        #expect(source.appIdentity == nil)
        #expect(source.viaClash == true)
    }
    // Generic subdomain collapsing groups CDN/shard subdomains under their root domain.
    #expect(try resolvedMihomoSource(metadata: ["host": "a.alpha.example"]).id
            == resolvedMihomoSource(metadata: ["host": "b.alpha.example"]).id)
    #expect(try resolvedMihomoSource(metadata: ["host": "edge.example.co.uk"]).target?.value == "example.co.uk")
}

@Test func mihomoResolverNormalizesDomainAndIPv6Spellings() throws {
    let domain = try resolvedMihomoSource(metadata: ["host": "API.ALPHA.EXAMPLE."])
    #expect(domain.target?.value == "alpha.example")
    for metadata in [["host": "2001:0DB8:0:0:0:0:0:1"], ["destinationIP": "2001:db8::1"]] {
        #expect(try resolvedMihomoSource(metadata: metadata).id == "target:ip:2001:db8::1")
    }
    #expect(try resolvedMihomoSource(metadata: ["destinationIP": "192.0.2.7"]).id == "target:ip:192.0.2.7")
}

@Test func mihomoResolverRejectsMalformedTargetsWithoutInventingFallbacks() throws {
    for host in ["https://alpha.example", "alpha.example:443", "user@alpha.example", "alpha.example/",
                 ".alpha.example", "a..example", "alpha.example..", "-bad.example", "bad-.example",
                 " alpha.example", "alpha.example\n", "alpha.example\0", "💻.example", "192.0.2.999",
                 "[2001:db8::1]", "2001:db8::1%en0"] {
        let source = try resolvedMihomoSource(metadata: ["host": host, "destinationIP": "192.0.2.7"])
        #expect(source.target == nil)
        #expect(source.appIdentity == nil)
        #expect(source.id == "unknown:source")
    }
    for ip in ["192.0.2.1:443", "192.0.2.1\0junk", "bad.example", "2001::db8::1", " 192.0.2.1"] {
        #expect(try resolvedMihomoSource(metadata: ["destinationIP": ip]).target == nil)
    }
}

@Test func mihomoResolverSniffPriorityAndConflictsAreExplicit() throws {
    for metadata in [["sniffHost": "api.alpha.example"], ["sniffHost": "api.alpha.example", "host": "API.ALPHA.EXAMPLE."],
                     ["sniffHost": "api.alpha.example", "host": "192.0.2.7"],
                     ["sniffHost": "", "host": "api.alpha.example"]] {
        #expect(try resolvedMihomoSource(metadata: metadata).target?.value == "alpha.example")
    }
    for sniff in [" ", "https://alpha.example", "a..example", String(repeating: "a", count: 255)] {
        #expect(try resolvedMihomoSource(metadata: ["sniffHost": sniff, "host": "alpha.example",
                                                    "destinationIP": "192.0.2.7"]).target == nil)
    }
    #expect(try resolvedMihomoSource(metadata: ["sniffHost": "alpha.example", "host": "beta.example"]).target == nil)
    #expect(try resolvedMihomoSource(metadata: ["sniffHost": "192.0.2.7", "host": "192.0.2.8"]).target == nil)
    #expect(try resolvedMihomoSource(metadata: ["host": "", "sniffHost": "", "destinationIP": "192.0.2.7"]).target?.kind == .ip)
}

@Test func mihomoResolverAppPathTakesPriorityWithoutCountingItsTargetsAgain() throws {
    let plain = try resolvedMihomoSource(metadata: ["processPath": resolverAppPath])
    for host in ["alpha.example", "beta.example", "bad\n"] {
        let source = try resolvedMihomoSource(metadata: ["processPath": resolverAppPath, "host": host])
        #expect(source.appIdentity?.key == "app:/Applications/Browser.app")
        #expect(source.id == plain.id)
        #expect(source.target == nil)
        #expect(source.displayName == "Browser（Clash）")
    }
}

@Test func mihomoResolverKeepsAllRuleChainsLabeledAsClash() throws {
    for chains in [[], ["DIRECT"], ["Proxy", "Some Node"]] {
        let source = try resolvedMihomoSource(metadata: ["host": "alpha.example"], chains: chains)
        #expect(source.displayName == "alpha.example（Clash）")
        #expect(source.viaClash == true)
    }
}

@Test func mihomoResolverDoesNotMergeSameExecutableNamesAtDifferentPaths() throws {
    let a = try resolvedMihomoSource(metadata: ["processPath": "/opt/fixture-a/worker"])
    let b = try resolvedMihomoSource(metadata: ["processPath": "/opt/fixture-b/worker"])
    #expect(a.displayName == b.displayName)
    #expect(a.id != b.id)
}

@Test func mihomoResolverProcessNamesAndConnectionIDsAreNotIdentities() throws {
    let unnamed = try resolvedMihomoSource()
    for name in ["Browser", "worker", "", "worker\0other", String(repeating: "a", count: 257)] {
        #expect(try resolvedMihomoSource(metadata: ["process": name]).id == unnamed.id)
        let withTarget = try resolvedMihomoSource(metadata: ["process": name, "host": "alpha.example"], connectionID: "alternate")
        #expect(withTarget.id == "target:domain:alpha.example")
        #expect(withTarget.appIdentity == nil)
    }
}

@Test func mihomoResolverSharedProxyPathIsNotTheCaller() throws {
    let core = try resolvedMihomoSource(metadata: ["processPath": resolverProxyPath])
    #expect(core.appIdentity == nil)
    #expect(core.id == "unknown:source")
    let target = try resolvedMihomoSource(metadata: ["processPath": resolverProxyPath, "host": "alpha.example"])
    #expect(target.appIdentity == nil)
    #expect(target.id == "target:domain:alpha.example")
    let lookalike = try resolvedMihomoSource(metadata: ["processPath": "/opt/fixture/verge-mihomo"])
    #expect(lookalike.appIdentity?.key == "exec:/opt/fixture/verge-mihomo")
}

@Test func mihomoResolverInvalidPathsFallBackOnlyToValidTargetEvidence() throws {
    for path in ["", "Browser", "relative/worker", "/", "/tmp/..", "/tmp/.", "/opt/..", "/tmp/worker/",
                 "/tmp/work\0er", "/tmp/work\ner", "/" + String(repeating: "a", count: 4_096)] {
        let source = try resolvedMihomoSource(metadata: ["processPath": path])
        #expect(source.appIdentity == nil)
        #expect(source.id == "unknown:source")
        #expect(try resolvedMihomoSource(metadata: ["processPath": path, "host": "alpha.example"]).target != nil)
    }
    let normalized = try resolvedMihomoSource(metadata: ["processPath": "/opt/fixture/a/../worker"])
    #expect(normalized.appIdentity?.key == "exec:/opt/fixture/worker")
}

@Test func mihomoResolverBoundsTargetLabelsAndNeverCopiesConnectionTotals() throws {
    let label = String(repeating: "a", count: 63)
    let maximum = [label, label, label, String(repeating: "b", count: 61)].joined(separator: ".")
    #expect(maximum.utf8.count == 253)
    let source = try resolvedMihomoSource(metadata: ["host": maximum + "."], upload: 9_000, download: 8_000)
    #expect(source.target?.value == [label, String(repeating: "b", count: 61)].joined(separator: "."))
    #expect(source.connectionCount == 0 && source.uploadedBytes == 0 && source.downloadedBytes == 0)
    for host in [String(repeating: "a", count: 64) + ".example", "b" + maximum,
                 String(repeating: "x", count: 10_000) + ".example"] {
        #expect(try resolvedMihomoSource(metadata: ["host": host]).target == nil)
    }
}
