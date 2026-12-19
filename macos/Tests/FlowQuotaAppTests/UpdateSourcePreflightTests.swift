import Foundation
import Testing
@testable import FlowQuotaApp

/// A stub transport that answers by request path, so parallel tests never
/// share mutable state. "/hang" never answers and only the deadline can end it.
private final class StubFeedProtocol: URLProtocol {
    private static let recorded = RecordedHeaders()

    /// Captures the headers the gate sent, keyed by request path.
    final class RecordedHeaders: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]
        func record(_ path: String, _ value: String?) {
            guard let value else { return }
            lock.lock()
            values[path] = value
            lock.unlock()
        }
        func value(for path: String) -> String? {
            lock.lock()
            defer { lock.unlock() }
            return values[path]
        }
    }

    static func userAgent(for path: String) -> String? { recorded.value(for: path) }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        StubFeedProtocol.recorded.record(path, request.value(forHTTPHeaderField: "User-Agent"))
        switch path {
        case "/ok", "/agent":
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                headerFields: ["Content-Type": "application/xml"]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("<rss/>".utf8))
            client?.urlProtocolDidFinishLoading(self)
        case "/missing":
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1",
                                                headerFields: nil) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
        case "/error":
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost,
                                                                userInfo: [NSLocalizedDescriptionKey: "无法连接"]))
        case "/cancel":
            // How URLSession reports a cancelled request to the protocol client.
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
        case "/timeout":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        default:
            break // No answer at all: the deadline decides.
        }
    }

    override func stopLoading() {}
}

private func stubFeedSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubFeedProtocol.self]
    configuration.timeoutIntervalForRequest = 60
    return URLSession(configuration: configuration)
}

@Test func preflightReportsReachableWhenTheFeedHostAnswers() async {
    let outcome = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/ok")!,
                                                       session: stubFeedSession(), deadline: 5)
    #expect(outcome == .reachable)
    #expect(UpdateSourcePreflight.reason(for: outcome) == nil)
}

@Test func preflightReportsTheStatusCodeForAnErrorResponse() async {
    let outcome = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/missing")!,
                                                       session: stubFeedSession(), deadline: 5)
    #expect(outcome == .failed("HTTP 404"))
    #expect(UpdateSourcePreflight.reason(for: outcome) == "HTTP 404")
}

@Test func preflightReportsTheTransportFailure() async {
    let outcome = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/error")!,
                                                       session: stubFeedSession(), deadline: 5)
    guard case .failed = outcome else {
        Issue.record("传输失败必须报告为失败，实际：\(outcome)")
        return
    }
}

@Test func preflightGivesUpWhenTheHostDoesNotAnswer() async {
    let started = Date()
    let outcome = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/hang")!,
                                                       session: stubFeedSession(), deadline: 0.3)
    #expect(outcome == .timedOut)
    #expect(Date().timeIntervalSince(started) < 5)
    #expect(UpdateSourcePreflight.reason(for: outcome, deadline: 5) == "5 秒内未响应")
}

@Test func preflightMapsURLErrorTimedOutToTimedOutOutcome() async {
    let outcome = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/timeout")!,
                                                       session: stubFeedSession(), deadline: 5)
    #expect(outcome == .timedOut)
    #expect(UpdateSourcePreflight.reason(for: outcome, deadline: 5) == "5 秒内未响应")
}

@Test func preflightKeepsCancellationApartFromASourceFailure() async {
    let outcome = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/cancel")!,
                                                       session: stubFeedSession(), deadline: 5)
    #expect(outcome == .cancelled)
    #expect(UpdateSourcePreflight.reason(for: outcome) == nil)
}

@Test func preflightIdentifiesItselfLikeSparkleDoes() async {
    let info: [String: Any] = ["CFBundleName": "Flow Quota", "CFBundleShortVersionString": "0.1.19"]
    #expect(UpdateSourcePreflight.userAgent(from: info) == "Flow Quota/0.1.19 Sparkle/2.10.1")
    #expect(UpdateSourcePreflight.userAgent(from: [:]) == "FlowQuota/? Sparkle/2.10.1")
    _ = await UpdateSourcePreflight.outcome(for: URL(string: "https://feed.test/agent")!,
                                             session: stubFeedSession(), deadline: 5,
                                             userAgent: "Flow Quota/0.1.19 Sparkle/2.10.1")
    #expect(StubFeedProtocol.userAgent(for: "/agent") == "Flow Quota/0.1.19 Sparkle/2.10.1")
}

@Test func preflightReadsThePrimaryFeedURLFromTheInstalledBundleMetadata() {
    #expect(UpdateSourcePreflight.feedURL(from: ["SUFeedURL": "https://feed.test/appcast-arm64.xml"])
            == URL(string: "https://feed.test/appcast-arm64.xml"))
    #expect(UpdateSourcePreflight.feedURL(from: [:]) == nil)
    #expect(UpdateSourcePreflight.feedURL(from: ["SUFeedURL": "http://feed.test/appcast.xml"]) == nil)
    #expect(UpdateSourcePreflight.feedURL(from: ["SUFeedURL": "not a url"]) == nil)
}
