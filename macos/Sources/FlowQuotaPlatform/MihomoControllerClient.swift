import Darwin
import Foundation

/// Minimal read-only client for Mihomo's documented HTTP controller over a Unix socket.
/// The socket is local and user-owned; no controller secret or config mutation is used.
public struct MihomoControllerClient: Sendable {
    public typealias Request = @Sendable (String) throws -> Data
    private let request: Request

    public init(socketPath: String? = nil) {
        let path = socketPath ?? Self.defaultSocketPath
        request = MihomoUnixSocketTransport(path: path).get
    }

    init(request: @escaping Request) { self.request = request }

    public func readConnections() throws -> MihomoAPIResponse {
        let data = try request("/connections")
        return try MihomoAPIResponse.decode(data)
    }

    public static var defaultSocketPath: String {
        "/var/run/clash-verge-service/users/\(getuid())/verge-mihomo.sock"
    }
}

struct MihomoUnixSocketTransport: Sendable {
    let path: String
    static let maximumResponseBytes = 2 * 1_048_576
    static let timeoutSeconds: Int = 3
    private static let pollSliceMs: Int32 = 50

    func get(_ endpoint: String) throws -> Data {
        guard path.utf8.count < MemoryLayout<sockaddr_un>.size - 2,
              endpoint.hasPrefix("/"), !endpoint.contains("\0") else {
            throw PlatformError.unavailable("Mihomo API 地址无效。")
        }
        try Task.checkCancellation()
        try Self.verifySocketOwnership(at: path)
        let deadline = SamplingClock.nowNanoseconds + UInt64(Self.timeoutSeconds) * 1_000_000_000
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PlatformError.unavailable("无法创建 Mihomo 本地连接。") }
        defer { close(fd) }
        try Self.suppressBrokenPipe(fd)
        try Self.setNonBlocking(fd)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.initializeMemory(as: UInt8.self, repeating: 0)
            buffer.copyBytes(from: path.utf8)
        }
        let addressLength = socklen_t(MemoryLayout<UInt8>.size + MemoryLayout<sa_family_t>.size + path.utf8.count + 1)
        address.sun_len = UInt8(addressLength)
        try connectWithDeadline(fd: fd, address: &address, length: addressLength, deadline: deadline)
        let request = Data("GET \(endpoint) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n".utf8)
        try sendAll(request, fd: fd, deadline: deadline)
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            try Task.checkCancellation()
            let sliceMs = try pollWaitMs(deadline: deadline, timeoutMessage: "读取 Mihomo API 超时。")
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN | POLLHUP), revents: 0)
            let ready = poll(&descriptor, 1, sliceMs)
            if ready < 0, errno == EINTR { continue }
            if ready == 0 { continue }
            guard ready > 0 else { throw PlatformError.unavailable("等待 Mihomo API 响应失败：\(String(cString: strerror(errno)))") }
            let count = buffer.withUnsafeMutableBytes { bytes in
                recv(fd, bytes.baseAddress, bytes.count, 0)
            }
            if count < 0, errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            if count == 0 { break }
            guard count > 0 else { throw PlatformError.unavailable("读取 Mihomo API 失败：\(String(cString: strerror(errno)))") }
            response.append(buffer, count: count)
            guard response.count <= Self.maximumResponseBytes else {
                throw PlatformError.unavailable("Mihomo API 响应超过安全上限。")
            }
        }
        return try Self.body(from: response)
    }

    func sendAll(_ data: Data, fd: Int32, deadline: UInt64) throws {
        var sent = 0
        while sent < data.count {
            try Task.checkCancellation()
            let sliceMs = try pollWaitMs(deadline: deadline, timeoutMessage: "发送 Mihomo API 请求超时。")
            var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&descriptor, 1, sliceMs)
            if ready < 0, errno == EINTR { continue }
            if ready == 0 { continue }
            guard ready > 0 else { throw PlatformError.unavailable("等待 Mihomo API 发送就绪失败：\(String(cString: strerror(errno)))") }
            let count = data.withUnsafeBytes { bytes in
                send(fd, bytes.baseAddress!.advanced(by: sent), data.count - sent, 0)
            }
            if count < 0, errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            guard count > 0 else { throw PlatformError.unavailable("发送 Mihomo API 请求失败：\(String(cString: strerror(errno)))") }
            sent += count
        }
    }

    private func connectWithDeadline(fd: Int32, address: inout sockaddr_un, length: socklen_t, deadline: UInt64) throws {
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, length)
            }
        }
        if connected == 0 { return }
        guard errno == EINPROGRESS || errno == EAGAIN else {
            throw PlatformError.unavailable("无法连接 Mihomo API：\(String(cString: strerror(errno)))")
        }
        while true {
            try Task.checkCancellation()
            let sliceMs = try pollWaitMs(deadline: deadline, timeoutMessage: "连接 Mihomo API 超时。")
            var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&descriptor, 1, sliceMs)
            if ready < 0, errno == EINTR { continue }
            if ready == 0 { continue }
            guard ready > 0 else { throw PlatformError.unavailable("等待 Mihomo API 连接失败：\(String(cString: strerror(errno)))") }
            var soError: Int32 = 0
            var soLength = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soLength) == 0, soError == 0 else {
                let code = soError != 0 ? soError : errno
                throw PlatformError.unavailable("无法连接 Mihomo API：\(String(cString: strerror(code)))")
            }
            return
        }
    }

    private func pollWaitMs(deadline: UInt64, timeoutMessage: String) throws -> Int32 {
        let now = SamplingClock.nowNanoseconds
        guard now < deadline else { throw PlatformError.unavailable(timeoutMessage) }
        let remainingMs = Int64((deadline - now) / 1_000_000)
        return Int32(min(Int64(Self.pollSliceMs), max(1, remainingMs)))
    }

    static func verifySocketOwnership(at path: String) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw PlatformError.unavailable("无法访问 Mihomo API：\(String(cString: strerror(errno)))")
        }
        let fileType = info.st_mode & S_IFMT
        guard fileType == S_IFSOCK, info.st_uid == getuid() else {
            throw PlatformError.unavailable("Mihomo 本地接口权限或文件类型无效。")
        }
    }

    private static func setNonBlocking(_ fd: Int32) throws {
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw PlatformError.unavailable("无法配置 Mihomo API 非阻塞连接。")
        }
    }

    /// Darwin send(2) raises SIGPIPE on a disconnected stream unless suppressed
    /// per socket. Keep failure local to this source instead of terminating Agent.
    static func suppressBrokenPipe(_ fd: Int32) throws {
        var enabled: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw PlatformError.unavailable("无法设置 Mihomo API 连接错误处理。")
        }
    }

    static func body(from response: Data) throws -> Data {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = response.range(of: separator) else {
            throw PlatformError.unavailable("Mihomo API 响应格式无效。")
        }
        let header = String(decoding: response[..<range.lowerBound], as: UTF8.self)
        guard header.hasPrefix("HTTP/1.1 200 ") || header.hasPrefix("HTTP/1.0 200 ") else {
            throw PlatformError.unavailable("Mihomo API 返回非成功状态。")
        }
        let body = Data(response[range.upperBound...])
        if header.localizedCaseInsensitiveContains("transfer-encoding: chunked") {
            return try decodeChunked(body)
        }
        return body
    }

    private static func decodeChunked(_ body: Data) throws -> Data {
        var cursor = body.startIndex
        var decoded = Data()
        while true {
            guard let lineEnd = body[cursor...].range(of: Data("\r\n".utf8)) else {
                throw PlatformError.unavailable("Mihomo API 分块长度无效。")
            }
            let line = String(decoding: body[cursor..<lineEnd.lowerBound], as: UTF8.self)
            let parts = line.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            var sizeText = parts.first ?? ""
            if parts.count > 1 {
                // RFC 9112 allows optional BWS (SP / HTAB) between chunk-size and chunk-ext `;`.
                while sizeText.last == " " || sizeText.last == "\t" { sizeText = sizeText.dropLast() }
            }
            guard !sizeText.isEmpty, sizeText.allSatisfy({ $0.isHexDigit }),
                  let size = Int(sizeText, radix: 16), size <= Self.maximumResponseBytes - decoded.count else {
                throw PlatformError.unavailable("Mihomo API 分块长度无效。")
            }
            cursor = lineEnd.upperBound
            if size == 0 {
                let tail = body[cursor...]
                let hasEmptyTrailer = tail.starts(with: Data("\r\n".utf8))
                let hasTrailerTerminator = tail.range(of: Data("\r\n\r\n".utf8)) != nil
                guard hasEmptyTrailer || hasTrailerTerminator else {
                    throw PlatformError.unavailable("Mihomo API 分块结尾无效。")
                }
                return decoded
            }
            let available = body.distance(from: cursor, to: body.endIndex)
            guard available >= 2, size <= available - 2 else {
                throw PlatformError.unavailable("Mihomo API 分块内容不完整。")
            }
            decoded.append(body[cursor..<body.index(cursor, offsetBy: size)])
            cursor = body.index(cursor, offsetBy: size)
            guard body[cursor..<body.index(cursor, offsetBy: 2)] == Data("\r\n".utf8) else {
                throw PlatformError.unavailable("Mihomo API 分块结尾无效。")
            }
            cursor = body.index(cursor, offsetBy: 2)
            guard decoded.count <= Self.maximumResponseBytes else {
                throw PlatformError.unavailable("Mihomo API 响应超过安全上限。")
            }
        }
    }
}

public struct MihomoAPIResponse: Decodable, Sendable {
    public static let maximumConnections = 512

    public let uploadTotal: Int64
    public let downloadTotal: Int64
    public let connections: [MihomoAPIConnection]

    private enum CodingKeys: String, CodingKey {
        case uploadTotal, downloadTotal, connections
    }

    public init(uploadTotal: Int64, downloadTotal: Int64, connections: [MihomoAPIConnection]) {
        self.uploadTotal = uploadTotal
        self.downloadTotal = downloadTotal
        self.connections = connections
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uploadTotal = try container.decode(Int64.self, forKey: .uploadTotal)
        downloadTotal = try container.decode(Int64.self, forKey: .downloadTotal)
        connections = try container.decodeIfPresent([MihomoAPIConnection].self, forKey: .connections) ?? []
    }

    public static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.uploadTotal >= 0, value.downloadTotal >= 0 else {
            throw PlatformError.unavailable("Mihomo API 返回的连接数据无效。")
        }
        let bounded = Array(value.connections.prefix(Self.maximumConnections))
        var ids = Set<String>()
        for connection in bounded {
            guard !connection.id.isEmpty, ids.insert(connection.id).inserted,
                  connection.upload >= 0, connection.download >= 0 else {
                throw PlatformError.unavailable("Mihomo API 返回了重复或无效连接。")
            }
        }
        return Self(uploadTotal: value.uploadTotal, downloadTotal: value.downloadTotal, connections: bounded)
    }
}

public struct MihomoAPIConnection: Decodable, Sendable {
    public let id: String
    public let upload: Int64
    public let download: Int64
    public let metadata: MihomoConnectionMetadata
    public let chains: [String]
    public let rule: String?
}

public struct MihomoConnectionMetadata: Decodable, Sendable {
    public let host: String?
    public let sniffHost: String?
    public let process: String?
    public let processPath: String?
    public let uid: Int64?
    public let destinationIP: String?
    public let destinationPort: String?
    public let network: String?
}
