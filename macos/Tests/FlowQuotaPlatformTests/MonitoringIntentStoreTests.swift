import Darwin
import Foundation
import Testing
@testable import FlowQuotaPlatform

struct MonitoringIntentStoreTests {
    @Test func defaultsToUnpausedPersistsStateWithPrivatePermissionsAndRejectsCorruptionOrSymlink() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("monitoring-intent.json")
        let store = MonitoringIntentStore(fileURL: file)
        #expect(try store.readPaused() == false)

        try store.savePaused(true)
        #expect(try store.readPaused() == true)
        var info = stat()
        #expect(lstat(file.path, &info) == 0)
        #expect((info.st_mode & 0o777) == 0o600)

        try store.savePaused(false)
        #expect(try store.readPaused() == false)

        try Data("not-json".utf8).write(to: file)
        #expect(throws: (any Error).self) { _ = try store.readPaused() }
        // Saving over a corrupt regular file owned by the current user recovers cleanly.
        try store.savePaused(true)
        #expect(try store.readPaused() == true)

        let external = dir.appendingPathComponent("target.json")
        try Data("{\"paused\":false}".utf8).write(to: external)
        let link = dir.appendingPathComponent("symlink-intent.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: external)
        let linkStore = MonitoringIntentStore(fileURL: link)
        #expect(throws: (any Error).self) { _ = try linkStore.readPaused() }
        #expect(throws: (any Error).self) { try linkStore.savePaused(true) }
    }
}
