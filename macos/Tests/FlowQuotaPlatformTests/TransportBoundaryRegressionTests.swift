import Darwin
import Foundation
import Testing
@testable import FlowQuotaPlatform

@Test(arguments: ["\r\n", ";ext=x\r\n", "7fffffffffffffff\r\n", "ffffffffffffffffffff\r\n", "5\r\nab\r\n", "-1\r\n", "1\r\naX\n"])
func malformedChunkedResponsesThrow(body: String) {
    let response = Data(("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" + body).utf8)
    #expect(throws: (any Error).self) { try MihomoUnixSocketTransport.body(from: response) }
}

@Test func chunkExtensionsRemainSupported() throws {
    let response = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2;x=y\r\n{}\r\n0\r\n\r\n".utf8)
    #expect(try MihomoUnixSocketTransport.body(from: response) == Data("{}".utf8))
}

@Test func disconnectedUnixSocketThrowsWithoutSIGPIPE() throws {
    var pair: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
    defer {
        close(pair[0])
        close(pair[1])
    }
    try MihomoUnixSocketTransport.suppressBrokenPipe(pair[0])
    // Explicit shutdown also disables peer I/O if a parallel child still holds a duplicate.
    try #require(shutdown(pair[1], SHUT_RDWR) == 0)
    #expect(throws: (any Error).self) {
        try MihomoUnixSocketTransport(path: "unused").sendAll(Data("offline".utf8), fd: pair[0],
            deadline: SamplingClock.nowNanoseconds + 1_000_000_000)
    }
}

@Test func terminalEOFDoesNotAllowUnboundedChildWait() throws {
    let reader = NettopConnectionReader(executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "trap '' TERM; exec 0<&- 1>&- 2>&-; while :; do :; done"],
        timeoutNanoseconds: 100_000_000)
    let start = ContinuousClock.now
    #expect(throws: (any Error).self) { try reader.read() }
    #expect(start.duration(to: .now) < .seconds(3))
}

@Test func childIgnoringTERMGetsKilledAndReaped() throws {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sh")
    child.arguments = ["-c", "trap '' TERM; while :; do :; done"]
    let exit = BoundedProcessExit(child)
    try child.run()
    try exit.stopAndWait(child)
    #expect(!child.isRunning)
}

@Test func cancelledConnectionReadCleansUpWithoutWaitingForItsDeadline() async throws {
    let reader = NettopConnectionReader(executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "trap '' TERM; while :; do :; done"], timeoutNanoseconds: 30_000_000_000)
    let task = Task.detached { try reader.read() }
    try await Task.sleep(for: .milliseconds(50))
    let start = ContinuousClock.now
    task.cancel()
    await #expect(throws: (any Error).self) { try await task.value }
    #expect(start.duration(to: .now) < .seconds(3))
}
