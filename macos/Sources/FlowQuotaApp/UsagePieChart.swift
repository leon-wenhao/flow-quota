import Charts
import SwiftUI

enum UsageChartPalette {
    static let upload = Color(red: 0.08, green: 0.65, blue: 0.63)
    static let download = Color(red: 0.22, green: 0.48, blue: 0.90)

    static func color(_ id: String) -> Color {
        if ["remaining", "clash:interface-unidentified", "clash:unidentified"].contains(id) { return .gray }
        // Stable across ranking changes and launches; Swift Hasher is randomized.
        // Derive a hue instead of recycling a ten-item palette for large lists.
        let hash = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return Color(hue: Double(hash % 3600) / 3600, saturation: 0.64, brightness: 0.78)
    }
}

enum PieHoverSelection {
    static func isInRing(_ point: CGPoint, plot: CGRect) -> Bool {
        let radius = min(plot.width, plot.height) / 2
        let distance = hypot(point.x - plot.midX, point.y - plot.midY)
        return radius > 0 && distance >= radius * 0.6 && distance <= radius
    }

    static func slice(at value: Double, data: UsagePieData) -> UsagePieSlice? {
        guard let totalBytes = data.totalBytes, value.isFinite, value >= 0, value < Double(totalBytes) else { return nil }
        var upper: Double = 0
        for slice in data.slices {
            upper += Double(slice.bytes)
            if value < upper { return slice }
        }
        return nil
    }
}

struct UsagePieChart: View {
    let data: UsagePieData
    let title: String
    var chartHeight: CGFloat = 174
    @Environment(\.chartTooltipViewport) private var tooltipViewport
    @State private var hoverPoint: CGPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            if data.totalBytes == nil {
                Text("流量数据异常").font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, minHeight: chartHeight)
            } else if data.totalBytes == 0 {
                Text("已观测用量为 0 B").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: chartHeight)
            } else {
                Chart(data.slices) { item in
                    // Gaps can erase tiny slices; keep exact proportions and contiguous colors.
                    SectorMark(angle: .value("字节", Double(item.bytes)), innerRadius: .ratio(0.6), angularInset: 0)
                        .foregroundStyle(UsageChartPalette.color(item.id))
                        .accessibilityLabel(item.label)
                        .accessibilityValue(description(item))
                }
                .chartLegend(.hidden)
                .frame(height: chartHeight)
                .chartBackground { _ in
                    Text(UsageFormatter.bytes(data.totalBytes)).font(.caption.bold()).monospacedDigit()
                        .allowsHitTesting(false)
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let anchor = proxy.plotFrame {
                            overlay(proxy: proxy, plot: geometry[anchor], size: geometry.size,
                                bounds: ChartTooltipLayout.visibleBounds(chartFrame: geometry.frame(in: .global), viewport: tooltipViewport))
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(title)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onChange(of: data) { _, _ in hoverPoint = nil }
        .onDisappear { hoverPoint = nil }
    }

    private func overlay(proxy: ChartProxy, plot: CGRect, size: CGSize, bounds: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverPoint = PieHoverSelection.isInRing(point, plot: plot) ? point : nil
                case .ended: hoverPoint = nil
                }
            }
            if let point = hoverPoint,
               let relative = ChartTooltipLayout.plotLocation(point, in: plot),
               let value: Double = proxy.value(atAngle: proxy.angle(at: relative)),
               let item = PieHoverSelection.slice(at: value, data: data) {
                let tooltipSize = CGSize(width: min(184, max(0, size.width - 8)), height: 68)
                let origin = ChartTooltipLayout.origin(at: point, size: tooltipSize, bounds: bounds)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.label).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(UsageFormatter.bytes(item.bytes)).font(.caption).monospacedDigit()
                }
                .padding(10)
                .frame(width: tooltipSize.width, height: tooltipSize.height, alignment: .topLeading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .offset(x: origin.x, y: origin.y).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func description(_ item: UsagePieSlice) -> String { UsageFormatter.bytes(item.bytes) }
}
