import AppKit
import SwiftUI

/// Caches resolved macOS application icons by canonical appKey (`app:`, `bundle:`, or `exec:`).
/// Keeps `body` free of synchronous filesystem/icon I/O by serving cache hits synchronously
/// and resolving misses asynchronously off the main actor.
@MainActor
private enum AppIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()
    private static let missingTTL: TimeInterval = 60
    private static let maxMissingEntries = 256
    private static var missingUntil: [String: Date] = [:]
    private static var inFlight: [String: Task<NSImage?, Never>] = [:]

    static func cachedIcon(for appKey: String?) -> NSImage? {
        guard let appKey, !appKey.isEmpty else { return nil }
        return cache.object(forKey: appKey as NSString)
    }

    static func loadIcon(for appKey: String) async -> NSImage? {
        guard !appKey.isEmpty else { return nil }
        if let cached = cache.object(forKey: appKey as NSString) { return cached }
        let now = Date()
        if let expiry = missingUntil[appKey], expiry > now { return nil }
        missingUntil.removeValue(forKey: appKey)
        if let existing = inFlight[appKey] { return await existing.value }

        let task = Task<NSImage?, Never> {
            let cgImage = await Task.detached(priority: .utility) {
                Self.resolveCGImage(for: appKey)
            }.value
            guard let cgImage else {
                Self.recordMissing(appKey)
                return nil
            }
            let image = NSImage(cgImage: cgImage, size: NSSize(width: 32, height: 32))
            cache.setObject(image, forKey: appKey as NSString)
            return image
        }
        inFlight[appKey] = task
        let image = await task.value
        inFlight.removeValue(forKey: appKey)
        return image
    }

    private static func recordMissing(_ appKey: String) {
        let now = Date()
        if missingUntil.count >= maxMissingEntries {
            missingUntil = missingUntil.filter { $0.value > now }
            if missingUntil.count >= maxMissingEntries,
               let oldest = missingUntil.min(by: { $0.value < $1.value })?.key {
                missingUntil.removeValue(forKey: oldest)
            }
        }
        missingUntil[appKey] = now.addingTimeInterval(missingTTL)
    }

    nonisolated private static func resolveCGImage(for appKey: String) -> CGImage? {
        guard let filePath = resolvePath(appKey) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: filePath)
        var rect = NSRect(x: 0, y: 0, width: 64, height: 64)
        return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    nonisolated private static func resolvePath(_ appKey: String) -> String? {
        if appKey.hasPrefix("app:") {
            let bundlePath = String(appKey.dropFirst("app:".count))
            guard bundlePath.hasPrefix("/"), FileManager.default.fileExists(atPath: bundlePath) else {
                return nil
            }
            return bundlePath
        }
        if appKey.hasPrefix("bundle:") {
            let bundleID = String(appKey.dropFirst("bundle:".count))
            guard !bundleID.isEmpty,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return nil
            }
            return url.path
        }
        if appKey.hasPrefix("exec:") {
            let path = String(appKey.dropFirst("exec:".count))
            guard path.hasPrefix("/") else { return nil }
            if let appRange = path.range(of: ".app/") {
                let bundlePath = String(path[..<appRange.upperBound].dropLast())
                if FileManager.default.fileExists(atPath: bundlePath) {
                    return bundlePath
                }
            }
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return path
        }
        return nil
    }
}

/// Decorative source identity shared by list rows and detail headers, never a checkbox.
struct ApplicationSourceMark: View {
    let name: String
    var appKey: String? = nil
    var symbol = "app"
    var size: CGFloat = 32
    @State private var loadedIcon: NSImage?

    private var tint: Color {
        switch symbol {
        case "exclamationmark.octagon": return .red
        case "exclamationmark.triangle": return .orange
        case "questionmark.circle": return .secondary
        case "globe": return .teal
        default: return .accentColor
        }
    }

    private var icon: NSImage? {
        AppIconCache.cachedIcon(for: appKey) ?? loadedIcon
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(tint.opacity(0.12))
                    if symbol == "app" {
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: size * 0.46, weight: .semibold, design: .rounded))
                            .foregroundStyle(tint)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.46, weight: .medium))
                            .foregroundStyle(tint)
                    }
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
        .task(id: appKey) {
            guard let appKey, !appKey.isEmpty else {
                loadedIcon = nil
                return
            }
            if let cached = AppIconCache.cachedIcon(for: appKey) {
                loadedIcon = cached
                return
            }
            loadedIcon = nil
            let resolved = await AppIconCache.loadIcon(for: appKey)
            guard !Task.isCancelled else { return }
            loadedIcon = resolved
        }
    }
}
