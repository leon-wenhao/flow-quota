import Foundation

/// A reachability gate for the primary update feed.
///
/// The GitHub appcast can answer slowly enough to make the whole update
/// unusable while still counting as a success for Sparkle. Probing it with a
/// hard deadline turns "slow" into "unusable", so the Gitee mirror takes over
/// before an interactive download starts from the slow host.
///
/// The gate only proves that the feed host answered in time. It does not
/// measure package throughput, and it never replaces Sparkle's own signed-feed
/// verification: the reachable answer is not trusted content, only a signal.
enum UpdateSourcePreflight {
    /// Deadline for the primary feed host. Long enough for a normal response,
    /// short enough that a stalled connection is abandoned quickly.
    static let deadline: TimeInterval = 5

    enum Outcome: Equatable, Sendable {
        case reachable
        case timedOut
        case failed(String)
        /// The request was cancelled, for example while the application quits.
        /// It is not a source failure and must not switch mirrors.
        case cancelled
    }

    /// The Sparkle version this app is pinned to in `macos/Package.swift`.
    static let sparkleVersion = "2.10.1"

    /// The feed URL Sparkle itself will use for the primary source. Reading the
    /// installed bundle keeps the gate aligned with the built architecture
    /// specific appcast instead of duplicating the URL here.
    static func primaryFeedURL(bundle: Bundle = .main) -> URL? {
        feedURL(from: bundle.infoDictionary ?? [:])
    }

    static func feedURL(from info: [String: Any]) -> URL? {
        guard let value = info["SUFeedURL"] as? String,
              let url = URL(string: value), url.scheme == "https" else { return nil }
        return url
    }

    /// Sparkle identifies itself as "Name/Version Sparkle/SparkleVersion". The
    /// gate uses the same identity so a server that treats the two requests
    /// differently cannot make the gate fail while Sparkle would succeed.
    static func userAgent(bundle: Bundle = .main) -> String {
        userAgent(from: bundle.infoDictionary ?? [:])
    }

    static func userAgent(from info: [String: Any]) -> String {
        let name = info["CFBundleName"] as? String ?? "FlowQuota"
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        return "\(name)/\(version) Sparkle/\(sparkleVersion)"
    }

    static func outcome(for url: URL,
                         session: URLSession = .shared,
                         deadline: TimeInterval = UpdateSourcePreflight.deadline,
                         userAgent: String = UpdateSourcePreflight.userAgent()) async -> Outcome {
        await withTaskGroup(of: Outcome.self) { group in
            group.addTask {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.timeoutInterval = deadline
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("application/xml, text/xml;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    bytes.task.cancel()
                    guard let http = response as? HTTPURLResponse else { return .failed("更新源响应无效") }
                    guard (200..<300).contains(http.statusCode) else { return .failed("HTTP \(http.statusCode)") }
                    return .reachable
                } catch {
                    // URLSession reports a cancelled request as URLError.cancelled
                    // and a cancelled task as CancellationError. Both mean the
                    // check was abandoned, not that the source failed.
                    if Task.isCancelled || error is CancellationError { return .cancelled }
                    if let urlError = error as? URLError {
                        if urlError.code == .cancelled { return .cancelled }
                        if urlError.code == .timedOut { return .timedOut }
                    }
                    let nsError = error as NSError
                    if nsError.domain == NSURLErrorDomain {
                        if nsError.code == NSURLErrorCancelled { return .cancelled }
                        if nsError.code == NSURLErrorTimedOut { return .timedOut }
                    }
                    return .failed(error.localizedDescription)
                }
            }
            // The request timeout alone is not a hard deadline: a custom
            // transport can outlive it. This timer decides the outcome.
            group.addTask {
                do {
                    try await Task.sleep(for: .seconds(deadline))
                    return .timedOut
                } catch {
                    // The whole check was cancelled, not the host.
                    return .cancelled
                }
            }
            let outcome = await group.next() ?? .cancelled
            group.cancelAll()
            return outcome
        }
    }

    static func reason(for outcome: Outcome, deadline: TimeInterval = UpdateSourcePreflight.deadline) -> String? {
        switch outcome {
        case .reachable: return nil
        case .timedOut: return "\(Int(deadline)) 秒内未响应"
        case .failed(let reason): return reason
        case .cancelled: return nil
        }
    }
}
