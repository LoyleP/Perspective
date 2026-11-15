import SwiftUI

/// State of the home page's search: the header field and the page under it share it.
@MainActor @Observable
final class FeedSearchState {
    var isActive = false
    var text = ""
    private(set) var recents: [String]

    private let key: String

    init(key: String = "recentSearches") {
        self.key = key
        recents = (UserDefaults.standard.string(forKey: key) ?? "").split(separator: "\n").map(String.init)
    }

    /// Reads the list again: another search page may have added to it since.
    func reload() {
        recents = (UserDefaults.standard.string(forKey: key) ?? "").split(separator: "\n").map(String.init)
    }

    func remember(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return }
        recents = Array(([q] + recents.filter { $0.caseInsensitiveCompare(q) != .orderedSame }).prefix(6))
        UserDefaults.standard.set(recents.joined(separator: "\n"), forKey: key)
    }

    func clearRecents() {
        recents = []
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - Header

/// The home header: profile, logo and a search button that grows leftwards into the field (avatar and logo
/// step aside, "Annuler" slides in) and shrinks back.
struct FeedHeader: View {
    @Bindable var search: FeedSearchState
    /// The topic on screen and how far its page has scrolled: once the pills have left, the topic shows up here.
    var topicTitle: String = ""
    var topicIcon: String?
    var scroll: PillsScroll?
    var placeholder = "Rechercher un sujet"
    let onProfile: () -> Void

    @FocusState private var focused: Bool
    private let side: CGFloat = 44
    private let margin: CGFloat = 16
    private let cancelWidth: CGFloat = 52

    var body: some View {
        GeometryReader { geo in
            let active = search.isActive
            let expanded = geo.size.width - margin * 2 - cancelWidth
            ZStack(alignment: .trailing) {
                // Profile and logo.
                ZStack {
                    HStack {
                        Button(action: onProfile) {
                            Image("ProfilePlaceholder")
                                .resizable().scaledToFill()
                                .frame(width: 34, height: 34)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(AppColors.stroke, lineWidth: 1))
                                .frame(width: side, height: side)
                                .glassCircle()
                        }
                        .accessibilityLabel("Mon Optique")
                        Spacer()
                    }
                }
                .opacity(active ? 0 : 1)
                .scaleEffect(active ? 0.92 : 1)
                .allowsHitTesting(!active)

                if let scroll, !topicTitle.isEmpty {
                    HeaderTopicPill(title: topicTitle, icon: topicIcon, scroll: scroll)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .opacity(active ? 0 : 1)
                }

                // Annuler
                HStack {
                    Spacer()
                    Button {
                        focused = false
                        withAnimation(.morph) { search.isActive = false }
                        search.text = ""
                    } label: {
                        LucideIcon("x", size: 18)
                            .foregroundStyle(AppColors.Adaptive.textPrimary)
                            .frame(width: side, height: side)
                            .glassCircle()
                    }
                    .accessibilityLabel("Fermer la recherche")
                    .frame(width: cancelWidth, alignment: .trailing)
                    .opacity(active ? 1 : 0)
                    .offset(x: active ? 0 : 24)
                    .allowsHitTesting(active)
                }

                // The search button, which is also the field.
                HStack(spacing: AppSpacing.s) {
                    LucideIcon("search", size: 18)
                        .foregroundStyle(active ? AppColors.Adaptive.textMeta : AppColors.Adaptive.textPrimary)
                    TextField(placeholder, text: $search.text)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit { search.remember(search.text) }
                        .typeStyle(.ui)
                        .autocorrectionDisabled()
                        .opacity(active ? 1 : 0)
                        .allowsHitTesting(active)
                    if active, !search.text.isEmpty {
                        Button { search.text = "" } label: {
                            LucideIcon("x", size: 14)
                                .foregroundStyle(AppColors.Adaptive.textMeta)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Effacer")
                    }
                }
                .padding(.horizontal, active ? AppSpacing.st : (side - 18) / 2)
                .frame(width: active ? expanded : side, height: side, alignment: .leading)
                .glassCapsule()
                .clipShape(Capsule())
                .contentShape(Capsule())
                .onTapGesture {
                    guard !active else { return }
                    withAnimation(.morph) { search.isActive = true }
                    focused = true
                }
                .offset(x: active ? -cancelWidth : 0)
                .accessibilityElement(children: active ? .contain : .ignore)
                .accessibilityLabel("Rechercher")
                .accessibilityAddTraits(active ? [] : .isButton)
            }
            .padding(.horizontal, margin)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 44)
    }
}

extension View {
    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(AppColors.Adaptive.surfaceElevated, in: Circle())
        }
    }

    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(AppColors.Adaptive.surfaceElevated, in: Capsule())
        }
    }
}

/// The glass search field of the home header, as a plain field (Explorer keeps it pinned at the top).
struct GlassSearchField: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var placeholder = "Rechercher un sujet"

    var body: some View {
        HStack(spacing: AppSpacing.s) {
            LucideIcon("search", size: 18)
                .foregroundStyle(AppColors.Adaptive.textMeta)
            TextField(placeholder, text: $text)
                .focused(focus)
                .submitLabel(.search)
                .typeStyle(.ui)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    LucideIcon("x", size: 14)
                        .foregroundStyle(AppColors.Adaptive.textMeta)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Effacer")
            }
        }
        .padding(.horizontal, AppSpacing.st)
        .frame(height: 44)
        .glassCapsule()
        .clipShape(Capsule())
    }
}

/// The round glass cross next to the field.
struct GlassCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LucideIcon("x", size: 18)
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .frame(width: 44, height: 44)
                .glassCircle()
        }
        .accessibilityLabel("Fermer la recherche")
    }
}

// MARK: - The shared search takeover

/// The page that covers a screen while its search is open, the same on every screen: the recent searches, then what
/// the screen offers while the field is empty (`suggestions`), and what matches once something is typed (`results`).
struct SearchTakeoverPage<Suggestions: View, Results: View>: View {
    @Bindable var search: FeedSearchState
    /// What to say when there are no recent searches and the screen has no suggestions of its own.
    var hint: String?
    @ViewBuilder let suggestions: Suggestions
    @ViewBuilder let results: Results

    private var isEmpty: Bool { search.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            if isEmpty {
                LazyVStack(alignment: .leading, spacing: AppSpacing.xl) {
                    RecentSearchesList(search: search, hint: hint)
                    suggestions
                }
                .padding(.top, AppSpacing.m)
                .padding(.bottom, AppSpacing.xxl)
            } else {
                results
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 52) }
        .background(AppColors.Adaptive.background.ignoresSafeArea())
    }
}

/// A screen with its own pinned search bar (Explorer, Lois): a glass field and, while searching, the round cross. The
/// bar floats over the page, and the takeover covers the page while the field is focused or holds text.
struct SearchTakeover<Page: View>: ViewModifier {
    @Bindable var search: FeedSearchState
    let placeholder: String
    /// Changes when something asks for the field to open, with the keyboard (the Explorer tab button).
    var focusToken = 0
    let page: Page

    @FocusState private var focused: Bool
    private var active: Bool { focused || !search.text.isEmpty }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 44) }
            .overlay {
                if active { page }
            }
            .overlay(alignment: .top) { bar }
            .transaction(value: active) { $0.animation = nil }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: focusToken) { _, _ in focused = true }
            .onChange(of: focused) { _, now in
                if now { search.reload() } else { search.remember(search.text) }
            }
    }

    private var bar: some View {
        HStack(spacing: AppSpacing.s) {
            GlassSearchField(text: $search.text, focus: $focused, placeholder: placeholder)
                .onSubmit { search.remember(search.text) }
            if active {
                GlassCloseButton {
                    search.text = ""
                    focused = false
                }
                .transition(.pop)
            }
        }
        .animation(.morph, value: active)
        .padding(.horizontal, AppSpacing.m)
        .frame(height: 44)
    }
}

extension View {
    func searchTakeover<Page: View>(
        _ search: FeedSearchState,
        placeholder: String,
        focusToken: Int = 0,
        @ViewBuilder page: () -> Page
    ) -> some View {
        modifier(SearchTakeover(search: search, placeholder: placeholder, focusToken: focusToken, page: page()))
    }
}

// MARK: - Stories

/// Search over the stories (home and Explorer): the recent searches, the themes and the most covered stories, then
/// headline results while typing.
struct FeedSearchContent: View {
    @Bindable var search: FeedSearchState

    @State private var viewModel = DiscoverViewModel()

    /// The five most covered stories of the moment.
    private var trending: [Story] {
        Array(viewModel.stories.sorted { $0.sources.count > $1.sources.count }.prefix(5))
    }

    var body: some View {
        SearchTakeoverPage(search: search, hint: nil) {
            suggestions
        } results: {
            results
        }
        .onChange(of: search.text, initial: true) { _, new in viewModel.searchText = new }
        .task(id: search.text) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await viewModel.search()
        }
        .task { await viewModel.load() }
    }

    @ViewBuilder
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: AppSpacing.m) {
            SectionHeader(title: "Thèmes")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(StoryTopic.selectable) { topic in
                    NavigationLink(value: topic) { ThemeTile(topic: topic) }
                        .buttonStyle(CardPressStyle())
                }
            }
        }
        .padding(.horizontal, AppSpacing.m)

        if !trending.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Les plus couverts", subtitle: "Ce que tout le monde reprend")
                    .padding(.bottom, AppSpacing.xs)
                ForEach(trending) { story in
                    storyLink(story)
                }
            }
            .padding(.horizontal, AppSpacing.m)
        }
    }

    @ViewBuilder
    private var results: some View {
        if viewModel.searchResults.isEmpty {
            if viewModel.isSearching || viewModel.trimmedQuery.count < 2 {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, AppSpacing.xxl)
            } else {
                ContentUnavailableView.search(text: viewModel.trimmedQuery)
                    .padding(.top, AppSpacing.xxl)
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(viewModel.searchResults) { story in
                    storyLink(story)
                }
            }
            .padding(.horizontal, AppSpacing.m)
            .padding(.bottom, AppSpacing.xxl)
        }
    }

    private func storyLink(_ story: Story) -> some View {
        NavigationLink {
            StoryDetailView(story: story)
                .onAppear { search.remember(search.text) }
        } label: {
            StoryRow(story: story)
        }
        .buttonStyle(CardPressStyle())
    }
}

/// The selected pill, repeated at the centre of the header. It arrives as the pills under the header scroll away.
private struct HeaderTopicPill: View {
    let title: String
    let icon: String?
    let scroll: PillsScroll

    private var shown: Double {
        guard scroll.height > 0 else { return 0 }
        let scrolled = min(max(scroll.y, 0), scroll.height)
        return Double(min(max((scrolled - scroll.height * 0.3) / (scroll.height * 0.5), 0), 1))
    }

    var body: some View {
        Button { scroll.toTop += 1 } label: {
            HStack(spacing: 5) {
                if let icon { LucideIcon(icon, size: 14) }
                Text(title).typeStyle(.metaMedium)
            }
            .foregroundStyle(AppColors.Adaptive.background)
            .padding(.leading, icon == nil ? 12 : 9)
            .padding(.trailing, 12)
            .frame(height: 32)
            .background(AppColors.Adaptive.textPrimary, in: Capsule())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(shown > 0.5)
        .accessibilityLabel("\(title), revenir en haut")
        .opacity(shown)
        .offset(y: (1 - shown) * 8)
        .animation(.fade, value: title)
    }
}


/// The recent searches, listed under a search field while it is open and empty.
struct RecentSearchesList: View {
    @Bindable var search: FeedSearchState
    var hint: String?

    var body: some View {
        if search.recents.isEmpty {
            if let hint {
                Text(hint)
                    .typeStyle(.body)
                    .foregroundStyle(AppColors.Adaptive.textMeta)
                    .padding(.horizontal, AppSpacing.m)
            }
        } else {
            VStack(alignment: .leading, spacing: AppSpacing.s) {
                SectionHeader(title: "Récentes", actionTitle: "Effacer") { search.clearRecents() }
                ForEach(search.recents, id: \.self) { recent in
                    Button { search.text = recent } label: {
                        HStack(spacing: AppSpacing.st) {
                            LucideIcon("clock", size: 16)
                                .foregroundStyle(AppColors.Adaptive.textMeta)
                            Text(recent)
                                .typeStyle(.ui)
                                .foregroundStyle(AppColors.Adaptive.textPrimary)
                            Spacer()
                        }
                        .frame(height: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, AppSpacing.m)
        }
    }
}
