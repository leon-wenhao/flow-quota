import SwiftUI

/// Only the header is a button; controls inside the expanded content keep their own actions.
/// When `card` is true, the header and expanded body share one unified macOS settings card.
struct FullRowDisclosureStyle: DisclosureGroupStyle {
    var card = false

    func makeBody(configuration: Configuration) -> some View {
        let body = VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    configuration.label
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: 12)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, card ? 14 : 6)
                .padding(.vertical, card ? 11 : 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(FlowQuotaRowButtonStyle())
            .accessibilityValue(configuration.isExpanded ? "已展开" : "已收起")
            .accessibilityHint(configuration.isExpanded ? "收起内容" : "展开内容")

            if configuration.isExpanded {
                if card {
                    Divider()
                }
                // Keep nested disclosures on the inline full-row interaction style.
                configuration.content
                    .disclosureGroupStyle(FullRowDisclosureStyle(card: false))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(card ? EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14)
                                  : EdgeInsets(top: 6, leading: 6, bottom: 4, trailing: 6))
            }
        }

        if card {
            body
                .background(FlowQuotaTheme.cardFill, in: RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: FlowQuotaTheme.cardRadius, style: .continuous)
                        .strokeBorder(FlowQuotaTheme.border, lineWidth: 0.8)
                )
        } else {
            body
        }
    }
}
