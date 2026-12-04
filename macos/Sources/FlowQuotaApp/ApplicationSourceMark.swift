import AppKit
import SwiftUI

/// Caches resolved macOS application icons by canonical appKey (`bundle:...` or `exec:...`).
@MainActor
private enum AppIconCache {
    private static let cache = NSCache<NSString, NSImage>()
    private static let missing = NSImage()

    static func icon(for appKey: String?) -> NSImage? {
        guard let appKey, !appKey.isEmpty else { return nil }
        let key = appKey as NSString
        if let cached = cache.object(forKey: key) {
            return cached === missing ? nil : cached
        }
        let resolved = resolve(appKey).map(downsample)
        cache.setObject(resolved ?? missing, forKey: key)
        return resolved
    }

    /// Pre-renders high-res system icons once to 32pt (64px Retina) so LazyVStack scrolling stays 60fps.
    private static func downsample(_ image: NSImage) -> NSImage {
        let targetSize = NSSize(width: 32, height: 32)
        return NSImage(size: targetSize, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }

    private static func resolve(_ appKey: String) -> NSImage? {
        if appKey.hasPrefix("app:") {
            let bundlePath = String(appKey.dropFirst("app:".count))
            guard bundlePath.hasPrefix("/"), FileManager.default.fileExists(atPath: bundlePath) else {
                return nil
            }
            return NSWorkspace.shared.icon(forFile: bundlePath)
        }
        if appKey.hasPrefix("bundle:") {
            let bundleID = String(appKey.dropFirst("bundle:".count))
            guard !bundleID.isEmpty,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return nil
            }
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        if appKey.hasPrefix("exec:") {
            let path = String(appKey.dropFirst("exec:".count))
            guard path.hasPrefix("/") else { return nil }
            if let appRange = path.range(of: ".app/") {
                let bundlePath = String(path[..<appRange.upperBound].dropLast())
                if FileManager.default.fileExists(atPath: bundlePath) {
                    return NSWorkspace.shared.icon(forFile: bundlePath)
                }
            }
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return NSWorkspace.shared.icon(forFile: path)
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

    private var tint: Color {
        switch symbol {
        case "exclamationmark.octagon": return .red
        case "exclamationmark.triangle": return .orange
        case "questionmark.circle": return .secondary
        case "globe": return .teal
        default: return .accentColor
        }
    }

    var body: some View {
        Group {
            if let icon = AppIconCache.icon(for: appKey) {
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
    }
}
