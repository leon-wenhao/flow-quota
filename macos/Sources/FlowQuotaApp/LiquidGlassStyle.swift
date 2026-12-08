import SwiftUI

/// Native macOS 26 Liquid Glass styling for the menu bar popover.
/// Follows Apple's Tahoe HIG: the NSPopover provides the continuous Liquid Glass
/// backdrop; content floats directly on it (with only whisper-light inset wells
/// for dense lists), while interactive controls use native `.glassEffect(.regular.interactive())`
/// with zero glass-on-glass nesting.
extension View {
    @ViewBuilder
    func flowQuotaGlassPopoverSurface() -> some View {
        if #available(macOS 26.0, *) {
            self.background(Color.clear)
        } else {
            self
                .background(.ultraThinMaterial, in: Rectangle())
                .overlay(Rectangle().strokeBorder(FlowQuotaTheme.border).allowsHitTesting(false))
        }
    }

    /// Subtle translucent inset well for grouping list rows on top of the Liquid Glass
    /// popover without blocking the glass or stacking nested `.glassEffect` borders.
    func flowQuotaGlassInsetWell(cornerRadius: CGFloat = 14) -> some View {
        modifier(FlowQuotaGlassInsetWellModifier(cornerRadius: cornerRadius))
    }

    /// Native interactive Liquid Glass capsule for floating pills (status, alerts, etc.).
    @ViewBuilder
    func flowQuotaGlassPill(tint: Color? = nil, interactive: Bool = true) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            self.glassEffect(interactive ? base.interactive() : base, in: Capsule())
        } else {
            self
                .background(tint ?? Color.primary.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(FlowQuotaTheme.border, lineWidth: 0.7))
        }
    }

    /// Recessed borderless capsule track for the Liquid Glass segmented control.
    func flowQuotaGlassTrack() -> some View {
        modifier(FlowQuotaGlassTrackModifier())
    }
}

private struct FlowQuotaGlassInsetWellModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape.fill(isDark ? Color.white.opacity(0.04) : Color.white.opacity(0.14))
            )
    }
}

private struct FlowQuotaGlassTrackModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        content
            .background(
                Capsule().fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
            )
    }
}

/// Native circular Liquid Glass icon button for the menu bar popover header.
struct FlowQuotaGlassIconButtonStyle: ButtonStyle {
    var emphasized = false

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(emphasized ? FlowQuotaTheme.accent : Color.primary.opacity(0.8))
            .frame(width: 34, height: 34)
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)

        if #available(macOS 26.0, *) {
            label.glassEffect(.regular.interactive(), in: Circle())
        } else {
            label
                .background(.thinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(FlowQuotaTheme.border, lineWidth: 0.7))
        }
    }
}

struct FlowQuotaGlassDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
            .frame(height: 0.5)
    }
}
