import SwiftUI
import StoreKit
import PhotosUI

/// The reader's page, built around their own reading spectrum (Letterboxd, Goodreads, Spotify and
/// Speak patterns): a hero coloured by what they read with three numbers, the plan, an interactive
/// gauge of their spectrum, then two shelves of covers: what they read last and what they saved.
struct ProfileView: View {

    @Environment(BookmarkStore.self) private var bookmarks
    @Environment(ReadingHistoryStore.self) private var history
    @Environment(SessionState.self) private var session
    @Environment(\.profilePresenter) private var presenter
    @Environment(AuthStore.self) private var auth: AuthStore?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showSettings = false
    @State private var showPaywall = false
    @State private var showManage = false
    /// The story being read. Opened from state (not from a link inside a shelf): reading a story
    /// reorders the history, which rebuilt the link that opened it and sent the reader back here.
    @State private var openedStory: Story?
    @Namespace private var zoom
    @State private var selectedLean: PoliticalLean?
    @State private var countersShown = false
    @AppStorage("profileSince") private var since: Double = 0
    @AppStorage("preferredTopics") private var preferredTopicsRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: AppSpacing.xl) {
                    AccountCard()
                    if AppConfig.paywallEnabled {
                        PlanCard(
                            isPremium: session.isPremium,
                            used: session.storiesOpened,
                            total: session.freeLimit,
                            onUpgrade: { showPaywall = true },
                            onManage: session.storeManager.isPremium ? { showManage = true } : nil
                        )
                        .padding(.horizontal, AppSpacing.m)
                    }
                    spectrumSection
                    themesSection
                    shelf("Récemment lu", stories: history.stories, list: .history)
                    shelf("Enregistrés", stories: bookmarks.stories, list: .saved)
                }
                .padding(.top, AppSpacing.m)
                .padding(.bottom, AppSpacing.xxl)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(AppColors.Adaptive.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .appBackButton()
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if presenter.isOpen {
                ToolbarItem(placement: .topBarLeading) {
                    Button { presenter.isOpen = false } label: { NavIcon("x") }
                        .accessibilityLabel("Fermer")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { NavIcon("settings") }
                    .accessibilityLabel("Réglages")
            }
        }
        .tint(AppColors.Adaptive.textPrimary)
        .navigationDestination(item: $openedStory) { story in
            StoryDetailView(story: story)
                .zoomDestination(id: story.id, in: zoom)
        }
        .fullScreenCover(isPresented: $showPaywall) { PaywallView() }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .navigationDestination(isPresented: $showSettings) {
            SettingsView()
        }
        .sensoryFeedback(.selection, trigger: selectedLean)
        .onAppear {
            if since == 0 { since = Date().timeIntervalSince1970 }
            // The numbers count up and the gauge lands on the side the reader leans to.
            if reduceMotion {
                countersShown = true
                selectedLean = dominantLean
            } else {
                withAnimation(.data.delay(0.35)) { countersShown = true }
                withAnimation(.emphasis.delay(0.55)) { selectedLean = dominantLean }
            }
        }
    }

    // MARK: - Hero

    /// The picture; a signed-in reader can tap it to change it.
    @ViewBuilder
    private var avatar: some View {
        if let auth, auth.isSignedIn {
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                AccountAvatar(size: 88)
                    .overlay(alignment: .bottomTrailing) {
                        LucideIcon("pencil", size: 12)
                            .foregroundStyle(AppColors.Adaptive.background)
                            .frame(width: 26, height: 26)
                            .background(AppColors.Adaptive.textPrimary, in: Circle())
                            .overlay(Circle().stroke(AppColors.Adaptive.background, lineWidth: 2))
                    }
            }
            .accessibilityLabel("Changer la photo de profil")
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await auth.setAvatar(image)
                    }
                }
            }
        } else {
            AccountAvatar(size: 88)
        }
    }

    private var hero: some View {
        VStack(spacing: AppSpacing.st) {
            avatar

            VStack(spacing: 4) {
                HStack(spacing: AppSpacing.s) {
                    Text(auth?.account?.name ?? "Lecteur Optique")
                        .typeStyle(.screenTitle)
                        .foregroundStyle(AppColors.Adaptive.textPrimary)
                    if AppConfig.paywallEnabled && session.isPremium {
                        HStack(spacing: 4) {
                            LucideIcon("sparkles", size: 12)
                            Text("PLUS").typeStyle(.meta)
                        }
                        .foregroundStyle(AppColors.Brand.onInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AppColors.Brand.accent, in: Capsule())
                        .transition(.pop)
                    }
                }
                .animation(.enter, value: session.isPremium)
                Text("Avec Optique depuis \(sinceText)")
                    .typeStyle(.meta)
                    .foregroundStyle(AppColors.Adaptive.textMeta)
            }

            HStack(spacing: AppSpacing.st) {
                stat(history.leans.count, "articles lus")
                stat(history.stories.count, "sujets ouverts")
                stat(bookmarks.stories.count, "enregistrés")
            }
            .padding(.top, AppSpacing.s)
            .padding(.horizontal, AppSpacing.m)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 108)
        .padding(.bottom, AppSpacing.l)
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(countersShown ? value : 0)")
                .typeStyle(.screenTitle)
                .monospacedDigit()
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .contentTransition(.numericText())
            Text(label)
                .typeStyle(.meta)
                .foregroundStyle(AppColors.Adaptive.textMeta)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.m)
        .background(AppColors.Adaptive.cardSurface, in: RoundedRectangle(cornerRadius: AppRadius.xl))
        .accessibilityElement(children: .combine)
    }

    private var sinceText: String {
        Date(timeIntervalSince1970: since == 0 ? Date().timeIntervalSince1970 : since)
            .formatted(.dateTime.month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
    }

    // MARK: - Spectrum

    /// Readings needed before the spectrum says anything.
    private static let minimumReads = 5

    private var dominantLean: PoliticalLean? {
        guard let coverage = history.coverage, coverage.totalCount > 0 else { return nil }
        return PoliticalLean.allCases.max { coverage.share(of: $0) < coverage.share(of: $1) }
    }

    private var spectrumSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.m) {
            Text("Votre spectre")
                .typeStyle(.section)
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .padding(.horizontal, AppSpacing.m)

            VStack(alignment: .leading, spacing: AppSpacing.m) {
                if let coverage = history.coverage, coverage.totalCount >= Self.minimumReads {
                    Text(history.insight)
                        .font(.geist(.heading, .medium))
                        .foregroundStyle(AppColors.Adaptive.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    CoverageDial(
                        shares: PoliticalLean.allCases.map { (lean: $0, share: coverage.share(of: $0)) },
                        selected: selectedLean,
                        onSelect: { selectedLean = $0 }
                    )
                    Text(balanceHint(coverage))
                        .typeStyle(.body)
                        .foregroundStyle(AppColors.Adaptive.textBody)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(coverage.totalCount == 1 ? "Sur 1 article lu" : "Sur \(coverage.totalCount) articles lus")
                        .typeStyle(.meta)
                        .foregroundStyle(AppColors.Adaptive.textMeta)
                } else {
                    // Too little reading to say anything: a locked state with progress, not a misleading chart.
                    let read = history.coverage?.totalCount ?? 0
                    HStack(spacing: 4) {
                        ForEach(0..<Self.minimumReads, id: \.self) { index in
                            Capsule()
                                .fill(index < read ? AppColors.Brand.accent : AppColors.Adaptive.surfaceElevated)
                                .frame(height: 6)
                        }
                    }
                    Text(read == 0 ? "Pas encore de spectre" : "\(read) sur \(Self.minimumReads) articles lus")
                        .font(.geist(.heading, .medium))
                        .foregroundStyle(AppColors.Adaptive.textPrimary)
                    Text("Lisez \(Self.minimumReads) articles pour découvrir de quel bord vous lisez le plus. Chaque article compte selon la position de son média.")
                        .typeStyle(.body)
                        .foregroundStyle(AppColors.Adaptive.textBody)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.Adaptive.cardSurface, in: RoundedRectangle(cornerRadius: AppRadius.xl))
            .padding(.horizontal, AppSpacing.m)
        }
    }

    /// A nudge toward the side the reader opens least, once there is enough reading to say so.
    private func balanceHint(_ coverage: CoverageStats) -> String {
        guard coverage.totalCount >= 5 else {
            return "Touchez une tranche pour voir sa part dans vos lectures."
        }
        if coverage.leftShare > coverage.rightShare + 0.15 {
            return "Vous lisez peu la droite. Un sujet vu depuis l'autre bord élargit le tableau."
        }
        if coverage.rightShare > coverage.leftShare + 0.15 {
            return "Vous lisez peu la gauche. Un sujet vu depuis l'autre bord élargit le tableau."
        }
        return "Vos lectures sont réparties des deux côtés. Continuez ainsi."
    }

    // MARK: - Themes

    /// The topics put first in the feed, with a way to change them.
    @ViewBuilder
    private var themesSection: some View {
        let chosen = StoryTopic.preferred(from: preferredTopicsRaw)
        let topics = StoryTopic.selectable.filter(chosen.contains)
        if !topics.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.m) {
                HStack {
                    Text("Vos thèmes")
                        .typeStyle(.section)
                        .foregroundStyle(AppColors.Adaptive.textPrimary)
                    Spacer()
                    Button("Modifier") { showSettings = true }
                        .typeStyle(.ui)
                        .foregroundStyle(AppColors.Adaptive.textMeta)
                }
                .padding(.horizontal, AppSpacing.m)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.s) {
                        ForEach(topics) { topic in
                            HStack(spacing: 6) {
                                LucideIcon(topic.lucideIcon, size: 16)
                                Text(topic.rawValue).typeStyle(.ui)
                            }
                            .foregroundStyle(AppColors.Adaptive.textPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(AppColors.Adaptive.cardSurface, in: Capsule())
                        }
                    }
                }
                .contentMargins(.horizontal, AppSpacing.m, for: .scrollContent)
            }
        }
    }

    // MARK: - Shelves

    @ViewBuilder
    private func shelf(_ title: String, stories: [Story], list: ProfileStoriesView.StoryList) -> some View {
        if !stories.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.m) {
                NavigationLink {
                    ProfileStoriesView(list: list)
                } label: {
                    HStack(spacing: AppSpacing.s) {
                        Text(title)
                            .typeStyle(.section)
                            .foregroundStyle(AppColors.Adaptive.textPrimary)
                        Text("\(stories.count)")
                            .typeStyle(.meta)
                            .monospacedDigit()
                            .foregroundStyle(AppColors.Adaptive.textMeta)
                        Spacer()
                        LucideIcon("chevron-right", size: 16)
                            .foregroundStyle(AppColors.Adaptive.textMeta)
                    }
                    .padding(.horizontal, AppSpacing.m)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: AppSpacing.st) {
                        ForEach(stories.prefix(12)) { story in
                            Button { openedStory = story } label: {
                                StoryPoster(story: story)
                                    .zoomSource(id: story.id, in: zoom)
                            }
                            .buttonStyle(CardPressStyle())
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, AppSpacing.m, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

/// A story as a small poster: its photo, a fade, the headline over it.
private struct StoryPoster: View {
    let story: Story
    private let width: CGFloat = 148
    private let height: CGFloat = 196

    var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .overlay { RemoteImage(url: story.leadImageURL, tint: tint, maxPixel: 480, topic: story.placeholderTopic, alternates: story.imageAlternates) }
            .overlay(alignment: .bottomLeading) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                    Text(story.title)
                        .font(.geist(.caption, .medium))
                        .foregroundStyle(.white)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                        .padding(AppSpacing.s)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.l))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(story.title)
    }

    private var tint: Color? {
        story.computedCoverage.flatMap { PoliticalLean(rawValue: $0.dominantLean)?.spectrumColor }
    }
}

// MARK: - Saved stories and history

/// The saved stories or the reading history, as a list of story rows.
struct ProfileStoriesView: View {
    @Environment(BookmarkStore.self) private var bookmarks
    @Environment(ReadingHistoryStore.self) private var history
    @State var list: StoryList
    @State private var confirmClearHistory = false
    /// Opened from state, as on the profile: the history reorders when a story is read.
    @State private var openedStory: Story?
    @Namespace private var zoom

    enum StoryList: String {
        case saved = "Enregistrés"
        case history = "Historique"
    }

    init(list: StoryList) { _list = State(initialValue: list) }

    var body: some View {
        ScrollView {
            storyList
                .padding(.horizontal, AppSpacing.m)
                .padding(.bottom, AppSpacing.xxl)
        }
        .background(AppColors.Adaptive.background.ignoresSafeArea())
        .navigationDestination(item: $openedStory) { story in
            StoryDetailView(story: story)
                .zoomDestination(id: story.id, in: zoom)
        }
        .navigationTitle(list.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .appBackButton()
        .confirmationDialog("Effacer l'historique ?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("Effacer", role: .destructive) { history.reset(); Haptics.warning() }
        } message: {
            Text("Votre spectre de lecture sera aussi remis à zéro.")
        }
    }

    // MARK: - Lists

    @ViewBuilder
    private var storyList: some View {
        let stories = list == .saved ? bookmarks.stories : history.stories
        if stories.isEmpty {
            Group {
                if list == .saved {
                    ContentUnavailableView(
                        "Aucun sujet enregistré",
                        lucide: "bookmark",
                        description: Text("Touchez le signet d'un sujet pour le retrouver ici.")
                    )
                } else {
                    ContentUnavailableView(
                        "Aucun historique",
                        lucide: "clock",
                        description: Text("Les sujets que vous ouvrez apparaîtront ici.")
                    )
                }
            }
            .padding(.top, AppSpacing.l)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if list == .history {
                    HStack {
                        Text(stories.count == 1 ? "1 sujet" : "\(stories.count) sujets")
                            .typeStyle(.meta)
                            .foregroundStyle(AppColors.Adaptive.textMeta)
                        Spacer()
                        Button("Effacer") { confirmClearHistory = true }
                            .typeStyle(.meta)
                            .foregroundStyle(AppColors.Brand.accent)
                    }
                }
                ForEach(stories) { story in
                    Button { openedStory = story } label: {
                        StoryRow(story: story)
                            .zoomSource(id: story.id, in: zoom)
                    }
                    .buttonStyle(CardPressStyle())
                    .contextMenu {
                        Button(role: .destructive) {
                            if list == .saved { bookmarks.toggle(story) } else { history.remove(story) }
                        } label: {
                            Label(
                                list == .saved ? "Retirer des enregistrés" : "Retirer de l'historique",
                                lucide: "trash-2"
                            )
                        }
                    }
                }
            }
        }
    }
}

#if DEBUG
#Preview("Mon Optique") {
    NavigationStack { ProfileView() }
        .environment(BookmarkStore())
        .environment(ReadingHistoryStore())
}
#endif
