import FlowQuotaCore
import SwiftUI

struct MonitoringBanner: View {
    let state: AppState

    private var presentation: MonitoringPresentation { MonitoringPresentation(state: state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(presentation.statusColor)
                    .frame(width: 9, height: 9)
                Text(presentation.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                SamplingControl(state: state)
            }
            if presentation.showsFailureReason, let message = state.snapshot?.message, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(presentation.failed ? Color.red : Color.secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(presentation.statusColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(presentation.statusColor.opacity(0.18)))
    }
}
