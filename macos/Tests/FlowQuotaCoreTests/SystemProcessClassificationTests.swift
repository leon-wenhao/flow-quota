import XCTest
@testable import FlowQuotaCore

final class SystemProcessClassificationTests: XCTestCase {
    func testSystemComponentsKeepPlatformNamesWithoutAssigningPurpose() {
        let examples = [
            ("app:/System/Library/CoreServices/WallpaperAgent.app", "WallpaperAgent",
             SystemProcessClassification.Category.application),
            ("exec:/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent",
             "WallpaperAgent", .unconfirmed),
            ("exec:/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension",
             "WallpaperAerialsExtension", .unconfirmed),
            ("exec:/System/Library/ExtensionKit/Extensions/Wallpaper.appex/Contents/MacOS/Wallpaper",
             "Wallpaper", .unconfirmed),
            ("exec:/usr/libexec/nsurlsessiond", "nsurlsessiond", .unconfirmed),
            ("exec:/usr/libexec/other", "其他组件自身名称", .unconfirmed),
        ]
        for (key, name, category) in examples {
            let identity = AppIdentity(key: key, name: name)
            let result = SystemProcessClassification(identity: identity)
            XCTAssertEqual(result.displayName, name)
            XCTAssertEqual(result.category, category)
            XCTAssertEqual(result.identity, identity)
            XCTAssertTrue(result.detail.contains("用途未确认"))
        }
        let shared = SystemProcessClassification(identity: AppIdentity(
            key: "exec:/usr/libexec/nsurlsessiond", name: "nsurlsessiond"))
        XCTAssertTrue(shared.detail.contains("来源应用及连接用途未确认"))
        XCTAssertTrue(shared.detail.contains("共享服务"))
    }

    func testApplicationAndUnknownIdentitiesRetainOriginalKeysAndNames() {
        let examples: [(String, SystemProcessClassification.Category)] = [
            ("app:/Applications/Wallpaper.app", .application),
            ("app:/Applications/nsurlsessiond.app", .application),
            ("app:/System/Library/CoreServices/WallpaperAgent.app/", .unconfirmed),
            ("app:relative.app", .unconfirmed),
            ("exec:/tmp/Cafe\u{301}", .unconfirmed),
            ("exec:/usr/libexec/other", .unconfirmed),
            ("nsurlsessiond", .unconfirmed),
            ("", .unconfirmed),
        ]
        for (key, category) in examples {
            let identity = AppIdentity(key: key, name: "原名 Cafe\u{301}")
            let result = SystemProcessClassification(identity: identity)
            XCTAssertEqual(result.category, category, key)
            // Preserve the platform's name exactly, including its Unicode representation.
            XCTAssertEqual(Array(result.displayName.utf8), Array(identity.name.utf8), key)
            XCTAssertEqual(Array(result.identity.key.utf8), Array(identity.key.utf8), key)
            XCTAssertEqual(Array(result.identity.name.utf8), Array(identity.name.utf8), key)
        }
    }

    func testNamesDoNotAssignResponsibilitiesOrMergeProcesses() {
        let identities = [
            AppIdentity(key: "exec:/tmp/first", name: "WallpaperAgent"),
            AppIdentity(key: "exec:/tmp/second", name: "WallpaperAgent"),
            AppIdentity(key: "exec:/tmp/nsurlsessiond", name: "nsurlsessiond"),
        ]
        let results = identities.map { SystemProcessClassification(identity: $0) }
        XCTAssertEqual(results.map(\.identity), identities)
        XCTAssertEqual(results.map(\.displayName), identities.map(\.name))
        XCTAssertTrue(results.allSatisfy { $0.category == .unconfirmed })
        XCTAssertEqual(Set(results.map { $0.identity.key }).count, identities.count)
    }

    func testProxyIntegrationKeepsSourceSplittingAndOriginalName() {
        let path = "/Library/Application Support/clash-verge-service/cores/verge-mihomo"
        let identity = AppIdentity(key: "exec:" + path, name: "verge-mihomo")
        let result = SystemProcessClassification(identity: identity)
        XCTAssertTrue(ClashUsageBreakdown.isProxy(identity))
        XCTAssertEqual(result.category, .sharedProxy)
        XCTAssertEqual(result.displayName, identity.name)
        XCTAssertEqual(result.identity, identity)
        for key in ["exec:/tmp/verge-mihomo", "exec:" + path + ".copy",
                    "exec:" + path + "/", "app:" + path, "exec:/usr/local/bin/mihomo"] {
            let other = AppIdentity(key: key, name: "Clash")
            XCTAssertFalse(ClashUsageBreakdown.isProxy(other), key)
            XCTAssertEqual(SystemProcessClassification(identity: other).category, .unconfirmed, key)
        }
    }
}
