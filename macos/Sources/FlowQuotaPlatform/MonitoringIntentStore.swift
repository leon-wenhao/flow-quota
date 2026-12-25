import Darwin
import Foundation

/// Persists the user's explicit monitoring pause intent inside the agent's private
/// 0700 data directory so LaunchAgent restarts cannot silently resume a paused collector.
public struct MonitoringIntentStore: Sendable {
    private struct Record: Codable {
        let paused: Bool
    }

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func readPaused() throws -> Bool {
        let directory = fileURL.deletingLastPathComponent()
        try verifyDirectory(directory)
        let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return false }
            throw PlatformError.unavailable("无法安全读取采集开关状态，请检查 FlowQuota 数据目录权限。")
        }
        defer { _ = close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_nlink == 1,
              info.st_size >= 0, info.st_size <= 4_096 else {
            throw PlatformError.unavailable("采集开关状态文件类型、权限或大小异常。")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.readToEnd() ?? Data()
        do {
            return try JSONDecoder().decode(Record.self, from: data).paused
        } catch {
            throw PlatformError.unavailable("采集开关状态文件已损坏。")
        }
    }

    public func savePaused(_ paused: Bool) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try verifyDirectory(directory)
        try verifyExistingRegularFileIfPresent(fileURL)
        let data = try JSONEncoder().encode(Record(paused: paused))
        let tempURL = directory.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw PlatformError.unavailable("无法创建采集开关临时状态文件。")
        }
        var committed = false
        defer {
            if !committed { _ = unlink(tempURL.path) }
        }
        do {
            guard fchmod(fd, 0o600) == 0 else {
                _ = close(fd)
                throw PlatformError.unavailable("无法设置采集开关状态文件权限。")
            }
            try writeAll(data, to: fd)
            guard fsync(fd) == 0 else {
                _ = close(fd)
                throw PlatformError.unavailable("无法落盘采集开关状态。")
            }
            guard close(fd) == 0 else {
                throw PlatformError.unavailable("无法关闭采集开关状态文件。")
            }
            guard rename(tempURL.path, fileURL.path) == 0 else {
                throw PlatformError.unavailable("无法原子更新采集开关状态文件。")
            }
            committed = true
        } catch {
            throw error
        }
    }

    private func verifyDirectory(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_DIRECTORY)
        guard fd >= 0 else {
            throw PlatformError.unavailable("无法安全访问采集状态目录，可能包含符号链接或权限不正确。")
        }
        defer { _ = close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              fchmod(fd, 0o700) == 0 else {
            throw PlatformError.unavailable("采集状态目录所有者或权限不正确。")
        }
    }

    private func verifyExistingRegularFileIfPresent(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return }
            throw PlatformError.unavailable("无法安全校验已有采集状态文件，可能包含符号链接。")
        }
        defer { _ = close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_nlink == 1 else {
            throw PlatformError.unavailable("已有采集状态文件类型或所有者不正确。")
        }
    }

    private func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var written = 0
            while written < rawBuffer.count {
                let count = Darwin.write(fd, base.advanced(by: written), rawBuffer.count - written)
                if count < 0 {
                    if errno == EINTR { continue }
                    _ = close(fd)
                    throw PlatformError.unavailable("写入采集开关状态失败。")
                }
                written += count
            }
        }
    }
}
