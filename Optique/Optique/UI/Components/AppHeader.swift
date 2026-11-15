import SwiftUI

/// Round profile button: opens Mon Optique. There are no accounts, so it shows a placeholder photo
/// (`Assets.xcassets/ProfilePlaceholder`).
struct ProfileAvatarButton: View {
    /// A plain `Button` (not a `NavigationLink`): in a toolbar the glass background of a link comes out oval.
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image("ProfilePlaceholder")
                .resizable()
                .scaledToFill()
                .frame(width: 34, height: 34)
                .clipShape(Circle())
                .overlay(Circle().stroke(AppColors.stroke, lineWidth: 1))
        }
        .accessibilityLabel("Mon Optique")
    }
}

/// App header for screens that hide the navigation bar: profile avatar at the left, logo in the
/// center, nothing at the right (the leading button's width is mirrored to keep the logo centered).
struct AppHeader: View {
    var body: some View {
        HStack {
            NavigationLink { ProfileView() } label: {
                Color.clear.frame(width: 44, height: 44)
                    .overlay {
                        Image("ProfilePlaceholder").resizable().scaledToFill()
                            .frame(width: 34, height: 34).clipShape(Circle())
                            .overlay(Circle().stroke(AppColors.stroke, lineWidth: 1))
                    }
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Mon Optique")
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, AppSpacing.s)
        .frame(height: 48)
        .background(AppColors.Adaptive.background)
    }
}

private struct AppHeaderToolbar: ViewModifier {
    var onSearch: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            // No frosted band behind the avatar and the logo: the content shows through.
            .toolbarBackground(.hidden, for: .navigationBar)
            .modifier(HiddenTopEdgeEffect())
            .toolbar {
                if let onSearch {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: onSearch) {
                            LucideIcon("search", size: 18)
                                .foregroundStyle(AppColors.Adaptive.textPrimary)
                                .frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Rechercher")
                    }
                }
            }
    }
}

private struct HiddenTopEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

extension View {
    /// Same header as `AppHeader`, built from navigation-bar items: the profile picture as a toolbar
    /// button (a circle) and the logo at the centre.
    func appHeaderToolbar(onSearch: (() -> Void)? = nil) -> some View {
        modifier(AppHeaderToolbar(onSearch: onSearch))
    }
}

/// Pills under the header: rounded chips (with an optional icon), the selected one filled. The fill
/// slides from pill to pill, and the row scrolls to keep the selected one in view.
struct PillTabs<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    var icon: (Item) -> String? = { _ in nil }
    /// Where the pages being swiped are, in pills (1.5 is halfway from the second pill to the third). When
    /// given, the black pill follows it, so it moves with a swipe as well as with a tap; nil falls back to
    /// the selection.
    var progress: CGFloat? = nil
    /// Each pill's frame inside the row, so the grey capsules and the highlight can be drawn as
    /// layers of their own: grey capsules, then the highlight, then every label on top.
    @State private var frames: [Item: CGRect] = [:]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let isSelected = isHighlighted(index: index, item: item)
                        Button {
                            withAnimation(.select) { selection = item }
                        } label: {
                            HStack(spacing: 5) {
                                if let name = icon(item) { LucideIcon(name, size: 14) }
                                Text(title(item))
                                    .typeStyle(.metaMedium)
                            }
                            .foregroundStyle(isSelected ? AppColors.Adaptive.background : AppColors.Adaptive.textPrimary)
                            .padding(.leading, icon(item) == nil ? 12 : 9)
                            .padding(.trailing, 12)
                            .frame(height: 32)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pills")) } action: { frames[item] = $0 }
                        .id(item)
                    }
                }
                .background(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        ForEach(items) { item in
                            if let frame = frames[item] {
                                restPill()
                                    .frame(width: frame.width, height: frame.height)
                                    .offset(x: frame.minX, y: frame.minY)
                            }
                        }
                        if let frame = highlightFrame() {
                            selectedPill()
                                .frame(width: frame.width, height: frame.height)
                                .offset(x: frame.minX, y: frame.minY)
                        }
                    }
                }
                .coordinateSpace(name: "pills")
                .padding(.horizontal, AppSpacing.m)
                .padding(.vertical, AppSpacing.s)
            }
            .onChange(of: selection) { _, new in
                withAnimation(.select) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    /// Whether this pill's label sits on the black pill: the selected one, or the one the pages are mostly on.
    private func isHighlighted(index: Int, item: Item) -> Bool {
        if let progress { return abs(progress - CGFloat(index)) < 0.5 }
        return item == selection
    }

    /// The black pill's frame: on the selected pill, or between two pills while a swipe is in between.
    private func highlightFrame() -> CGRect? {
        guard let progress, !items.isEmpty else { return frames[selection] }
        let clamped = min(max(progress, 0), CGFloat(items.count - 1))
        let lower = Int(clamped.rounded(.down))
        let fraction = clamped - CGFloat(lower)
        guard let a = frames[items[lower]] else { return frames[selection] }
        guard fraction > 0.001, lower + 1 < items.count, let b = frames[items[lower + 1]] else { return a }
        return CGRect(x: a.minX + (b.minX - a.minX) * fraction, y: a.minY,
                      width: a.width + (b.width - a.width) * fraction, height: a.height)
    }

    /// An unselected pill: liquid glass where it exists, a grey capsule before.
    @ViewBuilder
    private func restPill() -> some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(AppColors.Adaptive.surfaceElevated)
        }
    }

    /// The selected pill: black, and glass tinted black where glass exists.
    @ViewBuilder
    private func selectedPill() -> some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(AppColors.Adaptive.textPrimary), in: Capsule())
        } else {
            Capsule().fill(AppColors.Adaptive.textPrimary)
        }
    }
}

/// The home page's topic pills.
struct TopicPills: View {
    let topics: [StoryTopic]
    @Binding var selection: StoryTopic
    /// Position of the pages being swiped, in pills.
    var progress: CGFloat? = nil
    /// Read here, in the pills' own body, so only they redraw while the pages move.
    var tracker: PageProgress? = nil

    var body: some View {
        PillTabs(
            items: topics,
            selection: $selection,
            title: { $0 == .tout ? "Pour toi" : $0.rawValue },
            icon: { $0 == .tout ? nil : $0.lucideIcon },
            progress: tracker?.value ?? progress
        )
    }
}

#if DEBUG
#Preview("Header and tabs") {
    @Previewable @State var topic: StoryTopic = .tout
    return NavigationStack {
        VStack(spacing: 0) {
            AppHeader()
            TopicPills(topics: [.tout] + StoryTopic.selectable, selection: $topic)
            Spacer()
        }
        .toolbar(.hidden, for: .navigationBar)
        .background(AppColors.Adaptive.background)
    }
    .environment(BookmarkStore())
    .environment(ReadingHistoryStore())
    .environment(SessionState())
}
#endif
