import SwiftUI

/// One law: what it does in plain language, its path through Parliament with where it stands now,
/// and the news stories covering it.
struct LawDetailView: View {
    let law: Law
    @State private var detail: Law?
    @State private var selectedStory: Story?
    @Namespace private var zoom
    @State private var showsPath = false
    @State private var follows = LawFollowStore.shared
    @State private var showsNotificationsOff = false
    @Environment(\.openURL) private var openURL

    private var shown: Law { detail ?? law }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.xxl) {
                VStack(alignment: .leading, spacing: AppSpacing.m) {
                    titleBlock
                }
                pathBlock
                VStack(alignment: .leading, spacing: AppSpacing.l) {
                    stories
                    links
                }
            }
            .padding(.vertical, AppSpacing.m)
            .padding(.bottom, AppSpacing.xxl)
        }
        .background(AppColors.Adaptive.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .appBackButton()
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleFollow) {
                    NavIcon("bell", filled: follows.isFollowing(law.uid))
                }
                .accessibilityLabel(follows.isFollowing(law.uid) ? "Ne plus suivre cette loi" : "Suivre cette loi")
            }
        }
        .alert("Notifications désactivées", isPresented: $showsNotificationsOff) {
            Button("Ouvrir les réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Activez-les dans les réglages pour être prévenu des avancées de cette loi.")
        }
        .navigationDestination(isPresented: $showsPath) {
            LawStepsCarousel(law: shown, selectedStep: .constant(nil), vertical: true)
            .background(AppColors.Adaptive.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .appBackButton()
        }
        .navigationDestination(item: $selectedStory) { story in
            StoryDetailView(story: story)
                .zoomDestination(id: story.id, in: zoom)
        }
        .onAppear { Analytics.track(.lawOpen, ["law": law.uid]) }
        .task {
            // The law's page as last received (often prefetched by the list) shows at once.
            if detail == nil, let cached = await LawRepository.shared.cachedLaw(uid: law.uid) { detail = cached }
            while !Task.isCancelled {
                if let fresh = try? await LawRepository.shared.fetchLaw(uid: law.uid) { detail = fresh; follows.markSeen(fresh) }
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private func toggleFollow() {
        Haptics.selection()
        if follows.isFollowing(law.uid) { follows.unfollow(law.uid); return }
        Task {
            let manager = NotificationManager.shared
            if manager.authorizationStatus == .notDetermined { try? await manager.requestAuthorization() }
            await manager.checkAuthorizationStatus()
            guard manager.authorizationStatus == .authorized || manager.authorizationStatus == .provisional else {
                showsNotificationsOff = true
                return
            }
            follows.follow(shown)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: AppSpacing.s) {
            if let name = shown.authorName {
                HStack(spacing: AppSpacing.s) {
                    AuthorAvatar(url: shown.authorPhoto)
                    Text(name)
                        .typeStyle(.meta)
                        .foregroundStyle(AppColors.Adaptive.textMeta)
                }
            } else {
                Text(shown.kindLine)
                    .typeStyle(.meta)
                    .foregroundStyle(AppColors.Adaptive.textMeta)
            }
            Text(shown.displayTitle)
                .typeStyle(.display)
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppSpacing.m)
    }

    /// Parcours: where the law stands in a plain sentence with the four-stage bar, then one card per
    /// stage (same carousel as the story page's position cards).
    private var pathBlock: some View {
        VStack(alignment: .leading, spacing: AppSpacing.m) {
            VStack(alignment: .leading, spacing: AppSpacing.st) {
                Text(LawExplainer.headline(for: shown))
                    .typeStyle(.body)
                    .foregroundStyle(AppColors.Adaptive.textBody)
                LawProgressBar(law: shown, showsLabels: true)
                if let next = LawExplainer.next(for: shown) {
                    Text("Prochaine étape : \(next)")
                        .typeStyle(.body)
                        .foregroundStyle(AppColors.Adaptive.textBody)
                }
                Button { showsPath = true } label: {
                    HStack(spacing: AppSpacing.s) {
                        Text("Voir tout le parcours")
                        // Lucide ships the left arrow only; mirrored it is the right one.
                        LucideIcon("arrow-left", size: 16)
                            .scaleEffect(x: -1)
                    }
                }
                .buttonStyle(.darkCTA)
                .padding(.top, AppSpacing.s)
            }
            .padding(.horizontal, AppSpacing.m)
        }
    }

    @ViewBuilder
    private var stories: some View {
        if let stories = shown.stories, !stories.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(stories) { story in
                    Button { selectedStory = story } label: { StoryRow(story: story).zoomSource(id: story.id, in: zoom) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, AppSpacing.m)
        }
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: AppSpacing.st) {
            if let url = shown.assembleeURL {
                link("Dossier sur le site de l'Assemblée", url)
            }
            if let senat = shown.senatUrl, let url = URL(string: senat) {
                link("Dossier sur le site du Sénat", url)
            }
            if let prom = shown.steps.first(where: { $0.code == "PROM" }), let target = prom.url, let url = URL(string: target) {
                link("Texte publié sur Légifrance", url)
            }
            Text("Données : Assemblée nationale et Sénat, via l'API Parlement de Tricoteuses.")
                .typeStyle(.meta)
                .foregroundStyle(AppColors.Adaptive.textMeta)
        }
        .padding(.horizontal, AppSpacing.m)
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Button { openURL(url) } label: {
            HStack(spacing: AppSpacing.s) {
                LucideIcon("link", size: 18)
                Text(title)
                    .typeStyle(.body)
            }
            .foregroundStyle(AppColors.Adaptive.textPrimary)
        }
        .buttonStyle(.plain)
    }
}
