import SwiftUI

/// Navigation owns selection; this view only renders destinations and their visual identity.
struct PreferencesSidebar: View {
    let navigation: PreferencesNavigation
    let version: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                FlowQuotaAppIcon().frame(width: 32, height: 32)
                Text("Flow Quota").font(.headline)
            }
            .padding(.horizontal, 8)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(PreferencesNavigation.Page.allCases) { page in
                        if page == .general {
                            Divider().padding(.horizontal, 8).padding(.vertical, 6)
                        }
                        destination(page)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(10).padding(.top, 10)
        .frame(width: 184)
        .background(.regularMaterial)
    }

    private func destination(_ page: PreferencesNavigation.Page) -> some View {
        let selected = navigation.page == page
        return Button {
            navigation.select(page)
        } label: {
            HStack(spacing: 9) {
                PreferencesPageIcon(page: page, selected: selected)
                Text(page.title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                Spacer(minLength: 0)
                if page == .about {
                    Text(version)
                        .font(.caption2)
                        .foregroundStyle(selected ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.tertiary))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FlowQuotaTheme.accent.gradient)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(FlowQuotaRowButtonStyle(highlightOnHover: !selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PreferencesPageIcon: View {
    let page: PreferencesNavigation.Page
    let selected: Bool

    var body: some View {
        Image(systemName: page.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(selected ? .white : tint)
            .frame(width: 22, height: 22)
            .background(
                selected ? Color.white.opacity(0.18) : tint.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .accessibilityHidden(true)
    }

    private var tint: Color {
        switch page {
        case .applications: .indigo
        case .charts: .cyan
        case .details: .teal
        case .reminders: .orange
        case .history: .purple
        case .general: .secondary
        case .help: .blue
        case .about: .orange
        }
    }
}
