import SwiftUI

/// Shared row geometry keeps ordinary apps, merged Clash apps, and targets cleanly aligned
/// with a horizontal share bar for instant visual scanning.
struct TrafficSourceRowContent: View {
    let name: String
    var appKey: String? = nil
    let symbol: String
    let status: String
    let usage: String
    var share: Double = 0
    var barTint: Color = .accentColor
    var tag: String? = nil
    var compact = false

    private var clampedShare: Double { min(max(share, 0), 1) }
    private var percentText: String? {
        guard clampedShare > 0 else { return nil }
        let pct = clampedShare * 100
        if pct < 0.1 { return "<0.1%" }
        if pct < 10 { return String(format: "%.1f%%", pct) }
        return String(format: "%.0f%%", pct)
    }

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            ApplicationSourceMark(name: name, appKey: appKey, symbol: symbol, size: compact ? 22 : 32)
            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(compact ? .subheadline.weight(.medium) : .subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let tag, !tag.isEmpty {
                        Text(tag)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                    Spacer(minLength: 4)
                    Text(usage)
                        .font(compact ? .subheadline.weight(.semibold) : .subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                if compact {
                    shareBar(height: 3)
                } else {
                    HStack(spacing: 8) {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let percentText {
                            Text(percentText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    shareBar(height: 4)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, compact ? 6 : 10)
        .padding(.vertical, compact ? 5 : 8)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func shareBar(height: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.secondary.opacity(0.14))
            if clampedShare > 0 {
                Capsule()
                    .fill(barTint.opacity(0.85))
                    .scaleEffect(x: max(0.015, clampedShare), y: 1, anchor: .leading)
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
    }
}
