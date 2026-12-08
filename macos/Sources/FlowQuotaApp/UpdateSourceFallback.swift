import Foundation

/// A check starts on GitHub every time. Only an unsuccessful probe selects Gitee;
/// an authenticated, valid "no update" result is a success and never retries.
///
/// The GitHub attempt must first pass a short reachability gate: a host that
/// answers too slowly is treated as a failed GitHub attempt, so the existing
/// fallback rules apply unchanged. The Gitee attempt keeps Sparkle's normal
/// behaviour because it is the domestic mirror this gate exists to protect.
@MainActor final class UpdateSourceFallback {
    enum Next: Equatable { case preflight, probe, resolveGitee, interactive, done, failed(String) }
    private(set) var manual = false
    private(set) var probing = false
    private(set) var feedURL: URL?
    private(set) var source = "GitHub"
    private var primaryFailure: String?

    func begin(manual: Bool) -> Next {
        self.manual = manual
        probing = true
        feedURL = nil
        source = "GitHub"
        primaryFailure = nil
        return .preflight
    }

    /// The primary host did not answer inside the deadline. It is recorded as a
    /// GitHub failure so the mirror switch and the error reporting stay in one
    /// place; a reachable host simply continues to the signed probe.
    func preflightFinished(failure: String?, fallbackAllowed: Bool = true) -> Next {
        guard let failure else { return .probe }
        if !fallbackAllowed {
            probing = false
            return .failed("GitHub：\(failure)")
        }
        primaryFailure = failure
        source = "Gitee"
        return .resolveGitee
    }

    /// The check was cancelled before the primary host answered, for example
    /// while the application quits. It ends the source selection without a
    /// mirror switch and without an error message.
    func preflightCancelled() -> Next {
        probing = false
        return .done
    }

    func probeFinished(failure: String?, fallbackAllowed: Bool = true) -> Next {
        if let failure {
            if source == "GitHub", !fallbackAllowed {
                probing = false
                return .failed("GitHub：\(failure)")
            }
            if source == "GitHub" {
                primaryFailure = failure
                source = "Gitee"
                return .resolveGitee
            }
            return giteeFailed(failure)
        }
        probing = false
        return manual ? .interactive : .done
    }

    func resolvedGitee(_ url: URL) -> Next {
        feedURL = url
        return .probe
    }

    func cancel() { probing = false }

    func giteeFailed(_ failure: String) -> Next {
        probing = false
        return .failed("GitHub：\(primaryFailure ?? "检查失败")\nGitee：\(failure)")
    }
}
