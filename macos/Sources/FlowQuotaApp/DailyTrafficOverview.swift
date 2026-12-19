import FlowQuotaCore
import SwiftUI

/// Clean modern summary card leading with the physical interface meter and upload/download split.
struct DailyTrafficOverview: View {
    let state: AppState

    private var uploadBytes: Int64? {
        state.totalUsage.flatMap { _ in state.categoryInterfaceUsage?.uploadedBytes }
    }

    private var downloadBytes: Int64? {
        state.totalUsage.flatMap { _ in state.categoryInterfaceUsage?.downloadedBytes }
    }

    private var directionTotal: Int64? {
        guard let up = uploadBytes, let down = downloadBytes else { return nil }
        return UsageFormatter.total([up, down])
    }

    private var uploadRatio: Double {
        guard let up = uploadBytes, let total = directionTotal, total > 0 else { return 0 }
        return Double(up) / Double(total)
    }

    private var hasSplit: Bool {
        guard let total = directionTotal else { return false }
        return total > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("今日总流量 · \(state.selectedTrafficCategory.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(UsageFormatter.bytes(state.totalUsage))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
                HStack(spacing: 16) {
                    directionMetric(title: "上传", bytes: uploadBytes, color: UsageChartPalette.upload)
                    directionMetric(title: "下载", bytes: downloadBytes, color: UsageChartPalette.download)
                }
            }
            if hasSplit {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(UsageChartPalette.download.opacity(0.88))
                    if uploadRatio > 0 {
                        Rectangle()
                            .fill(UsageChartPalette.upload.opacity(0.9))
                            .scaleEffect(x: max(0.02, uploadRatio), y: 1, anchor: .leading)
                    }
                }
                .frame(height: 6)
                .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(FlowQuotaTheme.cardFill, in: RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous)
                .strokeBorder(FlowQuotaTheme.border, lineWidth: 0.8)
        )
        .padding(.bottom, 12)
    }

    private func directionMetric(title: String, bytes: Int64?, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(UsageFormatter.bytes(bytes))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
    }
}
