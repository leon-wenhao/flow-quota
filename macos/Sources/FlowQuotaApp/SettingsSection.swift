import SwiftUI

/// Visual grouping only; settings state and mutations stay with their owning views.
/// Direct children each receive a card; separators belong inside a child container.
/// Pages with dense visualizations can reduce card padding without changing other settings sections.
struct SettingsSection<Content: View>: View {
    let title: String
    var cardPadding: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .flowQuotaCard(padding: cardPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
