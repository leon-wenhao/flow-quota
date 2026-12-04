import Darwin
import Foundation

/// Install before launch. Foundation reaps the child; waiting never uses its
/// unbounded waitUntilExit. Called only from dedicated subprocess I/O threads.
final class BoundedProcessExit: @unchecked Sendable {
    private let exited = DispatchSemaphore(value: 0)

    init(_ process: Process) {
        process.terminationHandler = { [exited] _ in exited.signal() }
    }

    func wait(_ process: Process, deadline: UInt64) throws {
        while process.isRunning {
            try Task.checkCancellation()
            let now = SamplingClock.nowNanoseconds
            guard now < deadline else { throw PlatformError.unavailable("等待连接采样进程退出超时。") }
            if exited.wait(timeout: .now() + .nanoseconds(Int(min(deadline - now, 50_000_000)))) == .success { return }
        }
    }

    /// TERM grace period, then KILL, with a finite reap deadline. Never report
    /// cleanup success while the child is still running, even during cancellation.
    func stopAndWait(_ process: Process) throws {
        guard process.isRunning else { return }
        process.terminate()
        if exited.wait(timeout: .now() + .milliseconds(250)) == .success { return }
        if process.isRunning {
            guard kill(process.processIdentifier, SIGKILL) == 0 || errno == ESRCH else {
                throw PlatformError.unavailable("无法终止连接采样进程，退出状态未确认。")
            }
        }
        guard exited.wait(timeout: .now() + .seconds(1)) == .success || !process.isRunning else {
            throw PlatformError.unavailable("连接采样进程回收超时，退出状态未确认。")
        }
    }
}
