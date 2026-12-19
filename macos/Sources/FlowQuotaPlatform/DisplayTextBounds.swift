import Foundation

/// Safe display-name bounding on Swift `Character` boundaries so UTF-8 byte limits
/// in core/store validators never fail due to localized bundle names or long paths.
public enum DisplayTextBounds {
    public static func truncateUTF8(_ text: String, maximumUTF8Bytes: Int) -> String {
        guard maximumUTF8Bytes > 0 else { return "" }
        let normalized = text.precomposedStringWithCanonicalMapping
        if normalized.utf8.count <= maximumUTF8Bytes { return normalized }
        var result = ""
        var usedBytes = 0
        for character in normalized {
            let size = String(character).utf8.count
            if usedBytes + size > maximumUTF8Bytes { break }
            result.append(character)
            usedBytes += size
        }
        return result
    }
}
