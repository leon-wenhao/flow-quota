import Darwin
import Foundation
import FlowQuotaCore

/// One demand-driven, bounded subprocess. Cancellation terminates and reaps it;
/// neither CSV nor endpoint information is written to disk or stderr.
public final class NettopConnectionReader: @unchecked Sendable {
    private let lock = NSLock()
    private var child: Process?
    private var cancelled = false

    private let executable: URL
    private let arguments: [String]
    private let timeoutNanoseconds: UInt64

    public convenience init() {
        self.init(executable: URL(fileURLWithPath: "/usr/bin/nettop"),
            arguments: ["-L", "1", "-n", "-x", "-t", "external", "-J", "bytes_in,bytes_out"])
    }

    init(executable: URL, arguments: [String], timeoutNanoseconds: UInt64 = 3_000_000_000) {
        self.executable = executable
        self.arguments = arguments
        self.timeoutNanoseconds = timeoutNanoseconds
    }

    public static func snapshot() async throws -> LiveConnectionBatch {
        let reader = NettopConnectionReader()
        let task = Task.detached(priority: .utility) { try reader.read() }
        return try await withTaskCancellationHandler {
            defer { reader.stop() }
            let result = try await task.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            reader.stop()
            task.cancel()
        }
    }

    public func stop() {
        lock.lock()
        cancelled = true
        let process = child
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }

    func read() throws -> LiveConnectionBatch {
        let deadline = SamplingClock.nowNanoseconds + timeoutNanoseconds
        let terminal = try SamplerTerminal()
        defer {
            try? terminal.reader.close()
            try? terminal.writer.close()
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "TERM": "dumb"]
        process.standardInput = terminal.writer
        process.standardOutput = terminal.writer
        process.standardError = FileHandle.nullDevice
        let exit = BoundedProcessExit(process)
        try launch(process)
        defer {
            lock.lock()
            child = nil
            lock.unlock()
        }
        do {
            try terminal.writer.close()
            var data = Data()
            var outputTruncated = false
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                try Task.checkCancellation()
                guard SamplingClock.nowNanoseconds < deadline else {
                    throw PlatformError.unavailable("读取 nettop 连接超时，请重试。")
                }
                var descriptor = pollfd(fd: terminal.reader.fileDescriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
                let ready = poll(&descriptor, 1, 50)
                if ready < 0, errno == EINTR { continue }
                guard ready >= 0 else { throw PlatformError.unavailable("无法等待 nettop 连接输出。") }
                if ready == 0 { continue }
                let count = buffer.withUnsafeMutableBytes { Darwin.read(terminal.reader.fileDescriptor, $0.baseAddress, $0.count) }
                if count < 0, errno == EINTR { continue }
                if count == 0 || (count < 0 && errno == EIO) { break }
                guard count > 0 else { throw PlatformError.unavailable("读取 nettop 连接失败。") }
                let remaining = NettopConnectionParser.maximumOutputBytes - data.count
                if remaining > 0 {
                    let take = min(remaining, count)
                    data.append(contentsOf: buffer.prefix(take))
                    if take < count { outputTruncated = true }
                } else {
                    outputTruncated = true
                }
            }
            try Task.checkCancellation()
            // EOF means the child has closed its terminal; exit is reaped before responding.
            try exit.wait(process, deadline: deadline)
            guard process.terminationStatus == 0 else {
                throw PlatformError.unavailable("nettop 连接读取失败（退出状态 \(process.terminationStatus)）；可能受系统可见性或权限限制。")
            }
            // Capture timestamp after subprocess completes so newly spawned processes seen by nettop are not rejected.
            let capturedAt = Date()
            return try NettopConnectionParser.parse(data, capturedAt: capturedAt, deadline: deadline,
                                                    truncatedInput: outputTruncated)
        } catch {
            let original = error
            do { try exit.stopAndWait(process) }
            catch { throw PlatformError.unavailable("连接读取失败且子进程退出未确认：\(error.localizedDescription)") }
            throw original
        }
    }

    private func launch(_ process: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { throw CancellationError() }
        try process.run()
        child = process
    }
}
