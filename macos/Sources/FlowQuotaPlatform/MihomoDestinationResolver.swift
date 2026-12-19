import Darwin
import Foundation
import FlowQuotaCore

/// Pure string/address parsing: never DNS, probes, brand lists or suffix guesses.
struct MihomoDestinationResolver {
    func destination(_ metadata: MihomoConnectionMetadata) -> ClashDestination? {
        // Mihomo RuleHost prefers a nonempty sniffHost. Invalid primary evidence
        // must not resurrect an older declared host or silently switch to its IP.
        if let sniff = metadata.sniffHost, !sniff.isEmpty {
            guard let target = parse(sniff) else { return nil }
            if let host = metadata.host, !host.isEmpty {
                guard let declared = parse(host) else { return nil }
                // A domain and its IP are complementary; two different domains
                // (or two different IPs) do not establish one certain target.
                if declared.kind == target.kind, declared != target { return nil }
            }
            return target
        }
        if let host = metadata.host, !host.isEmpty { return parse(host) }
        return metadata.destinationIP.flatMap(ip)
    }

    private func parse(_ raw: String) -> ClashDestination? {
        if let address = ip(raw) { return address }
        guard raw.utf8.count <= 254, raw.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        var host = raw.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, host.utf8.count <= 253 else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }), !labels.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        return ClashDestination(kind: .domain, value: host)
    }

    /// Collapses multi-level subdomains (e.g. `cdn1.oaistatic.com` -> `oaistatic.com`)
    /// using generic DNS TLD structure only, reducing source fragmentation without brand lists.
    static func collapsed(_ destination: ClashDestination) -> ClashDestination {
        guard destination.kind == .domain else { return destination }
        let labels = destination.value.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 2 else { return destination }
        let last = labels[labels.count - 1]
        let secondLast = labels[labels.count - 2]
        // Generic registry second-level labels under 2-letter ISO ccTLDs (strictly structural, no brand list).
        let secondLevelRegistryLabels: Set<Substring> = [
            "co", "com", "net", "org", "gov", "edu", "ac", "mil",
            "ne", "or", "go", "gr", "ed", "id", "me", "sch",
            "nhs", "plc", "ltd", "gob", "gouv", "ind", "inf",
            "nom", "pro", "res", "rec", "web", "biz", "info",
            "int", "gen", "asn", "firm", "store", "arts", "med", "nic"
        ]
        let isTwoLevelCCTLD = last.count == 2 && secondLevelRegistryLabels.contains(secondLast)
        let keepCount = (isTwoLevelCCTLD && labels.count >= 3) ? 3 : 2
        return ClashDestination(kind: .domain, value: labels.suffix(keepCount).joined(separator: "."))
    }

    private func ip(_ raw: String) -> ClashDestination? {
        guard !raw.isEmpty, raw.utf8.count < Int(INET6_ADDRSTRLEN),
              raw.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0)
                  || (97...102).contains($0) || $0 == 46 || $0 == 58 }) else { return nil }
        var v4 = in_addr()
        if raw.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 {
            return formatted(&v4, family: AF_INET)
        }
        var v6 = in6_addr()
        if raw.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 {
            return formatted(&v6, family: AF_INET6)
        }
        return nil
    }

    private func formatted<T>(_ address: inout T, family: Int32) -> ClashDestination? {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let converted = withUnsafePointer(to: &address) {
            inet_ntop(family, UnsafeRawPointer($0), &buffer, socklen_t(buffer.count)) != nil
        }
        guard converted else { return nil }
        let value = String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return ClashDestination(kind: .ip, value: value)
    }
}
