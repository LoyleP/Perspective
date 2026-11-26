import SwiftUI

/// The app's tab bar: a floating glass capsule, with the selected tab on a darker inner
/// capsule. Each icon has its name underneath.
struct FloatingTabBar: View {

    struct Item: Identifiable {
        let id: Int
        /// The name under the icon.
        let title: String
        let accessibilityLabel: String
        /// Lucide icon name, or an asset name when `isAsset` is true.
        let icon: String
        var isAsset = false
        /// Shows a small dot on the icon (unread alerts).
        var showsBadge = false
    }

    let items: [Item]
    @Binding var selection: Int
    /// Called on every tap, including a tap on the tab already shown (to pop to its root).
    var onTap: ((Int) -> Void)? = nil

    @Namespace private var indicator

    /// Height the bar occupies at the bottom of the screen (for content insets).
    static let margin: CGFloat = 24
    static let height: CGFloat = 64 + margin

    private let itemHeight: CGFloat = 56
    private let iconSize: CGFloat = 24

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                button(for: item)
            }
        }
        .padding(4)
        .background { barBackground }
        .sensoryFeedback(.selection, trigger: selection)
        .padding(.horizontal, Self.margin)
        .padding(.bottom, Self.margin)
    }

    // MARK: - Items

    private func button(for item: Item) -> some View {
        let isSelected = selection == item.id
        return Button {
            onTap?(item.id)
            guard selection != item.id else { return }
            withAnimation(.select) { selection = item.id }
        } label: {
            VStack(spacing: 3) {
                icon(for: item, isSelected: isSelected)
                    .overlay(alignment: .topTrailing) {
                        if item.showsBadge {
                            Circle()
                                .fill(AppColors.Adaptive.textPrimary)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(AppColors.Adaptive.background, lineWidth: 2))
                                .offset(x: 3, y: -2)
                                .accessibilityHidden(true)
                        }
                    }
                Text(item.title)
                    .font(.custom("Geist-SemiBold", size: 11))
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? AppColors.Adaptive.textPrimary : AppColors.Adaptive.textPrimary.opacity(0.62))
            }
            // Geist's line box leaves more room under the glyphs than above, so the pair sits high; this centres
            // what is drawn in the capsule.
            .offset(y: 3)
                .frame(maxWidth: .infinity)
                .frame(height: itemHeight)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color(light: "1409090B", dark: "7309090B"))
                            .matchedGeometryEffect(id: "indicator", in: indicator)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func icon(for item: Item, isSelected: Bool) -> some View {
        let color = isSelected ? AppColors.Adaptive.textPrimary : AppColors.Adaptive.textPrimary.opacity(0.62)
        Group {
            if item.isAsset {
                Image(item.icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
            } else {
                LucideIcon(item.icon, size: iconSize)
            }
        }
        .foregroundStyle(color)
    }

    // MARK: - Background

    @ViewBuilder
    private var barBackground: some View {
        if #available(iOS 26.0, *) {
            Capsule()
                .fill(AppColors.Adaptive.background.opacity(0.25))
                .background(.regularMaterial, in: Capsule())
                .glassEffect(.regular, in: .capsule)
        } else {
            Capsule()
                .fill(.regularMaterial)
                .overlay(Capsule().fill(AppColors.Adaptive.background.opacity(0.25)))
                .overlay(Capsule().stroke(AppColors.stroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        }
    }
}

#if DEBUG
#Preview("Tab bar") {
    @Previewable @State var selection = 0
    return ZStack(alignment: .bottom) {
        AppColors.Adaptive.background.ignoresSafeArea()
        FloatingTabBar(
            items: [
                .init(id: 0, title: "Accueil", accessibilityLabel: "Accueil", icon: "house"),
                .init(id: 1, title: "Explorer", accessibilityLabel: "Explorer", icon: "search"),
                .init(id: 2, title: "Alertes", accessibilityLabel: "Alertes", icon: "bell")
            ],
            selection: $selection
        )
    }
}
#endif
