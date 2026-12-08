import Foundation
import Sparkle
import Testing
@testable import FlowQuotaApp

@MainActor @Test func fallbackKeepsManualIntentAndResetsToGitHubNextTime() {
    let route = UpdateSourceFallback()
    #expect(route.begin(manual: true) == .preflight)
    #expect(route.feedURL == nil)
    #expect(route.preflightFinished(failure: nil) == .probe)
    #expect(route.probeFinished(failure: "timeout") == .resolveGitee)
    let url = URL(string: "https://gitee.com/feed.xml")!
    #expect(route.resolvedGitee(url) == .probe)
    #expect(route.feedURL == url)
    #expect(route.probeFinished(failure: nil) == .interactive)
    #expect(!route.probing)
    #expect(route.begin(manual: false) == .preflight)
    #expect(route.source == "GitHub" && route.feedURL == nil)
    #expect(route.preflightFinished(failure: nil) == .probe)
    #expect(route.probeFinished(failure: nil) == .done)
}

@MainActor @Test func successfulNoUpdateNeverFallsBackAndQuietCheckNeverOpensUI() {
    for manual in [true, false] {
        let route = UpdateSourceFallback()
        _ = route.begin(manual: manual)
        #expect(route.preflightFinished(failure: nil) == .probe)
        #expect(route.probeFinished(failure: nil) == (manual ? .interactive : .done))
        #expect(route.source == "GitHub")
    }
}

@MainActor @Test func doubleFailureRetainsBothReasonsAndDoesNotLoop() {
    let route = UpdateSourceFallback()
    _ = route.begin(manual: false)
    #expect(route.probeFinished(failure: "network") == .resolveGitee)
    _ = route.resolvedGitee(URL(string: "https://gitee.com/feed.xml")!)
    #expect(route.probeFinished(failure: "signature") == .failed("GitHub：network\nGitee：signature"))
    #expect(!route.probing)
}

@MainActor @Test func preflightTimeoutCountsAsGitHubFailureAndSwitchesToGitee() {
    let route = UpdateSourceFallback()
    _ = route.begin(manual: false)
    #expect(route.preflightFinished(failure: "5 秒内未响应") == .resolveGitee)
    #expect(route.source == "Gitee")
    let url = URL(string: "https://gitee.com/feed.xml")!
    #expect(route.resolvedGitee(url) == .probe)
    #expect(route.feedURL == url)
    #expect(route.probeFinished(failure: nil) == .done)
}

@MainActor @Test func preflightFailureKeepsBothSourceReasonsWhenGiteeAlsoFails() {
    let route = UpdateSourceFallback()
    _ = route.begin(manual: true)
    #expect(route.preflightFinished(failure: "5 秒内未响应") == .resolveGitee)
    _ = route.resolvedGitee(URL(string: "https://gitee.com/feed.xml")!)
    #expect(route.probeFinished(failure: "signature")
            == .failed("GitHub：5 秒内未响应\nGitee：signature"))
    #expect(!route.probing)
}

@MainActor @Test func preflightFailureWithoutFallbackStopsOnGitHub() {
    let route = UpdateSourceFallback()
    _ = route.begin(manual: false)
    #expect(route.preflightFinished(failure: "5 秒内未响应", fallbackAllowed: false) == .failed("GitHub：5 秒内未响应"))
    #expect(!route.probing)
    #expect(route.source == "GitHub")
}

@Test(arguments: ["arm64", "x86_64"])
func giteeFeedUsesFixedArchitectureFileWithoutReleaseMetadata(architecture: String) async throws {
    let url = try await GiteeUpdateFeed.resolve(architecture: architecture)
    #expect(url.absoluteString == "https://gitee.com/Leon-wh/flow-quota/raw/codex/update-feeds/updates/appcast-\(architecture).xml")
    #expect(url.scheme == "https" && url.host == "gitee.com")
    #expect(url.query == nil && url.fragment == nil && url.user == nil)
}

@Test(arguments: ["", "amd64", "../arm64", "arm64?access_token=secret"])
func giteeFeedRejectsUnsupportedArchitecture(architecture: String) async {
    await #expect(throws: (any Error).self) {
        _ = try await GiteeUpdateFeed.resolve(architecture: architecture)
    }
}

@MainActor @Test func disablingAutomaticChecksStopsSubsequentFallbackButManualStillWorks() {
    let route = UpdateSourceFallback()
    _ = route.begin(manual: false)
    #expect(route.preflightFinished(failure: "offline", fallbackAllowed: false) == .failed("GitHub：offline"))
    #expect(!route.probing)
    _ = route.begin(manual: true)
    #expect(route.preflightFinished(failure: "offline") == .resolveGitee)
}

@MainActor @Test func updaterQuietFallbackSelectsFeedAndLeavesServiceHandoffUntouched() async throws {
    let suite = "flowquota-fallback-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let url = URL(string: "https://gitee.com/Leon-wh/flow-quota/feed.xml")!
    let app = AppUpdater(defaults: defaults, giteeFeed: { url },
                          githubFeedURL: { URL(string: "https://github.com/leon-wenhao/flow-quota/appcast.xml")! },
                          preflight: { _ in .reachable })
    let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                             userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
    app.beginSourceCheck(manual: false)
    await app.sourceTask?.value
    try app.updater(sparkle, mayPerform: .updateInformation)
    app.updater(sparkle, didFinishUpdateCycleFor: .updateInformation,
                error: URLError(.cannotConnectToHost))
    await app.sourceTask?.value
    #expect(app.feedURLString(for: sparkle) == url.absoluteString)
    #expect(app.pendingSourceCheck == false)
    #expect(app.checking)
    let noUpdate = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue))
    app.updater(sparkle, didFinishUpdateCycleFor: .updateInformation, error: noUpdate)
    #expect(!app.checking && app.automaticChecks.lastSuccess != nil)
    #expect(!app.installing && !app.recovering && !app.hasPendingInstall && !app.needsRecovery)
}

@MainActor @Test func preflightTimeoutSwitchesToGiteeBeforeAnySparkleProbe() async throws {
    let suite = "flowquota-preflight-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let url = URL(string: "https://gitee.com/Leon-wh/flow-quota/feed.xml")!
    let app = AppUpdater(defaults: defaults, giteeFeed: { url },
                          githubFeedURL: { URL(string: "https://github.com/leon-wenhao/flow-quota/appcast.xml")! },
                          preflight: { _ in .timedOut })
    let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                             userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
    app.beginSourceCheck(manual: false)
    await app.sourceTask?.value
    await app.sourceTask?.value
    #expect(app.sources.source == "Gitee")
    #expect(app.feedURLString(for: sparkle) == url.absoluteString)
    #expect(app.errorMessage == nil)
    #expect(app.checking)
}

@MainActor @Test func reachablePreflightKeepsGitHubAndTheBundleFeed() async throws {
    let suite = "flowquota-reachable-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let app = AppUpdater(defaults: defaults,
                          githubFeedURL: { URL(string: "https://github.com/leon-wenhao/flow-quota/appcast.xml")! },
                          preflight: { _ in .reachable })
    let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                             userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
    app.beginSourceCheck(manual: false)
    await app.sourceTask?.value
    #expect(app.sources.source == "GitHub")
    // A nil feed URL means Sparkle keeps using the bundle's own GitHub appcast.
    #expect(app.feedURLString(for: sparkle) == nil)
    #expect(app.errorMessage == nil)
}

@MainActor @Test func cancelledPreflightEndsQuietlyWithoutSwitchingMirrors() async throws {
    let suite = "flowquota-cancel-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let app = AppUpdater(defaults: defaults,
                          githubFeedURL: { URL(string: "https://github.com/leon-wenhao/flow-quota/appcast.xml")! },
                          preflight: { _ in .cancelled })
    let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                             userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
    app.beginSourceCheck(manual: false)
    await app.sourceTask?.value
    #expect(app.sources.source == "GitHub")
    #expect(app.feedURLString(for: sparkle) == nil)
    #expect(app.errorMessage == nil)
    #expect(!app.checking)
}
