import SwiftUI

// The sitting card at the top of Lois, and the "canal" it opens: a read-only channel in which the sitting posts as it
// goes (opening, agenda, one poll-style card per vote, closing), like a broadcast channel on Instagram.

/// Soft, desaturated tones. On the card's dark surface (dark in both modes) the light variants are used; on the canal's
/// adaptive surface they follow the interface style.
private enum VoteColor {
    static func pour(onDark: Bool = false) -> Color { onDark ? Color(hex: "78B994") : Color(light: "5E9C77", dark: "78B994") }
    static func contre(onDark: Bool = false) -> Color { onDark ? Color(hex: "DC9496") : Color(light: "C46A6C", dark: "DC9496") }
    static func abstention(onDark: Bool = false) -> Color { onDark ? Color.white.opacity(0.35) : AppColors.Adaptive.textMeta.opacity(0.45) }
}

/// For / against / abstentions as one bar split in proportion.
private struct VoteBar: View {
    let vote: Seance.Vote
    var onDark = false
    var body: some View {
        GeometryReader { geo in
            let total = max(vote.total, 1)
            let gap: CGFloat = 2
            let width = geo.size.width - gap * 2
            HStack(spacing: gap) {
                Capsule().fill(VoteColor.pour(onDark: onDark)).frame(width: width * CGFloat(vote.pour) / CGFloat(total))
                Capsule().fill(VoteColor.contre(onDark: onDark)).frame(width: width * CGFloat(vote.contre) / CGFloat(total))
                Capsule().fill(VoteColor.abstention(onDark: onDark)).frame(width: width * CGFloat(vote.abstentions) / CGFloat(total))
            }
        }
        .frame(height: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(vote.pour) pour, \(vote.contre) contre, \(vote.abstentions) abstentions")
    }
}

private struct VoteCounts: View {
    let vote: Seance.Vote
    var onDark = false

    var body: some View {
        HStack(spacing: AppSpacing.st) {
            item("Pour", vote.pour, VoteColor.pour(onDark: onDark))
            item("Contre", vote.contre, VoteColor.contre(onDark: onDark))
            item("Abst.", vote.abstentions, VoteColor.abstention(onDark: onDark))
        }
        .typeStyle(.meta)
        .foregroundStyle(onDark ? Color.white.opacity(0.8) : AppColors.Adaptive.textTertiary)
    }

    private func item(_ title: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(title) \(value)").monospacedDigit()
        }
    }
}

// MARK: - Card

struct SeanceCard: View {
    let seance: Seance
    let onOpen: () -> Void

    @State private var pulse = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: AppSpacing.st) {
                HStack(spacing: AppSpacing.s) {
                    badge
                    Spacer(minLength: 0)
                    Text(trailing)
                        .typeStyle(.meta)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                Text(seance.headline)
                    .typeStyle(.headline)
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                detail
                HStack(spacing: 6) {
                    Text(footer).typeStyle(.metaMedium)
                    LucideIcon("chevron-right", size: 14)
                }
                .foregroundStyle(Color.white)
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Dark in both modes, like the Brief card: near-black in light mode, a lifted graphite in dark mode.
            .background(Color(light: "0A0A0A", dark: "1F1F22"), in: RoundedRectangle(cornerRadius: AppRadius.xl))
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.xl))
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(badgeText) : \(seance.headline). \(footer)")
    }

    private var badgeText: String {
        switch seance.state {
        case .upcoming: "Prochaine séance"
        case .live: "En direct"
        case .done: "Séance terminée"
        }
    }

    private var badge: some View {
        HStack(spacing: 6) {
            if seance.state == .live {
                Circle().fill(VoteColor.contre(onDark: true)).frame(width: 7, height: 7)
                    .opacity(pulse ? 0.3 : 1)
                    .onAppear {
                        guard !Motion.isReduced else { return }
                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
                    }
            }
            Text(badgeText).typeStyle(.metaMedium)
        }
        .foregroundStyle(seance.state == .live ? VoteColor.contre(onDark: true) : Color.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(seance.state == .live ? VoteColor.contre(onDark: true).opacity(0.2) : Color.white.opacity(0.16), in: Capsule())
    }

    private var trailing: String {
        switch seance.state {
        case .upcoming: seance.startLabel
        case .live: "Depuis \(Seance.clock(seance.startsAt))"
        case .done: "\(seance.votesCount) vote\(seance.votesCount > 1 ? "s" : "")"
        }
    }

    private var footer: String {
        switch seance.state {
        case .upcoming: "Voir l'ordre du jour"
        case .live: "Suivre la séance en direct"
        case .done: "Voir le fil de la séance"
        }
    }

    @ViewBuilder
    private var detail: some View {
        if seance.state == .upcoming {
            let rest = Array(seance.agenda.dropFirst())
            if !rest.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(rest.prefix(2).enumerated()), id: \.offset) { _, item in
                        Text(item)
                            .typeStyle(.meta)
                            .foregroundStyle(Color.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    if rest.count > 2 {
                        Text("+ \(rest.count - 2) autre\(rest.count - 2 > 1 ? "s" : "")")
                            .typeStyle(.meta)
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
            }
        } else if let vote = seance.votes.first {
            VStack(alignment: .leading, spacing: 6) {
                Text(vote.title)
                    .typeStyle(.meta)
                    .foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(2)
                VoteBar(vote: vote, onDark: true)
                VoteCounts(vote: vote, onDark: true)
            }
        }
    }
}

// MARK: - Channel

struct SeanceChannelView: View {
    let viewModel: LawsViewModel
    @State private var liveURL: URL?

    var body: some View {
        Group {
            if let seance = viewModel.seance {
                VStack(spacing: 0) {
                    messages(seance)
                    footer(seance)
                }
            } else {
                ContentUnavailableView("Aucune séance", lucide: "landmark", description: Text("Le canal se rouvre à la prochaine séance."))
            }
        }
        .background(AppColors.Adaptive.background.ignoresSafeArea())
        .navigationTitle("Assemblée nationale")
        .navigationBarTitleDisplayMode(.inline)
        .appBackButton()
        // The video opens inside the app.
        .navigationDestination(item: $liveURL) { WebPageView(url: $0, title: "Séance en direct") }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Seance.pollSeconds(live: viewModel.seance?.state == .live)))
                await viewModel.loadSeance()
            }
        }
    }

    private func messages(_ seance: Seance) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: AppSpacing.st) {
                    intro(seance)
                    dayChip(seance.startsAt)
                    systemPill(seance.state == .upcoming ? "Séance prévue à \(Seance.clock(seance.startsAt))" : "Séance ouverte à \(Seance.clock(seance.startsAt))")
                    agendaCard(seance)
                    ForEach(seance.votes.reversed()) { vote in
                        VoteMessage(vote: vote)
                            .transition(.message)
                    }
                    if seance.state == .done { systemPill("Séance terminée · \(seance.adoptedCount) adopté\(seance.adoptedCount > 1 ? "s" : ""), \(seance.rejectedCount) rejeté\(seance.rejectedCount > 1 ? "s" : "")") }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, AppSpacing.m)
                .padding(.vertical, AppSpacing.m)
                // A vote that arrives while the canal is open lands like a chat message; the ones already there at
                // opening do not animate.
                .animation(.message, value: seance.votes.first?.id)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: seance.votes.first?.id) { _, _ in
                withAnimation(.layout) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func intro(_ seance: Seance) -> some View {
        VStack(spacing: AppSpacing.s) {
            LucideIcon("landmark", size: 26)
                .foregroundStyle(AppColors.Adaptive.background)
                .frame(width: 64, height: 64)
                .background(AppColors.Adaptive.textPrimary, in: Circle())
            Text("Assemblée nationale").typeStyle(.headline)
            Text("Suivez l'ordre du jour et les votes en direct")
                .typeStyle(.meta)
                .foregroundStyle(AppColors.Adaptive.textMeta)
                .multilineTextAlignment(.center)
            if seance.state == .live {
                StatusTag(text: "En direct", icon: "clock", tone: .danger)
            }
        }
        .padding(.vertical, AppSpacing.l)
        .frame(maxWidth: .infinity)
    }

    private func dayChip(_ date: Date) -> some View {
        Text(Self.dayFormatter.string(from: date).capitalizedFirst)
            .typeStyle(.metaMedium)
            .foregroundStyle(AppColors.Adaptive.textTertiary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(AppColors.Adaptive.surfaceElevated, in: Capsule())
    }

    private func systemPill(_ text: String) -> some View {
        Text(text)
            .typeStyle(.meta)
            .foregroundStyle(AppColors.Adaptive.textMeta)
            .multilineTextAlignment(.center)
            .padding(.vertical, 2)
    }

    private func agendaCard(_ seance: Seance) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.s) {
            Text("À l'ordre du jour").typeStyle(.metaMedium).foregroundStyle(AppColors.Adaptive.textMeta)
            ForEach(Array(seance.agenda.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.s) {
                    Text("\(index + 1)").typeStyle(.metaMedium).foregroundStyle(AppColors.Adaptive.textMeta).frame(width: 14)
                    Text(item).typeStyle(.ui).foregroundStyle(AppColors.Adaptive.textPrimary)
                }
            }
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.Adaptive.cardSurface, in: RoundedRectangle(cornerRadius: AppRadius.xl))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func footer(_ seance: Seance) -> some View {
        VStack(spacing: AppSpacing.xs) {
            if let url = seance.liveUrl {
                Button { liveURL = url } label: {
                    Text(seance.state == .live ? "Regarder en direct" : "Voir la vidéo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.optiquePrimary)
            }
            Text("Canal en lecture seule · mis à jour en continu")
                .typeStyle(.meta)
                .foregroundStyle(AppColors.Adaptive.textMeta)
        }
        .padding(.horizontal, AppSpacing.m)
        .padding(.top, AppSpacing.s)
        .padding(.bottom, AppSpacing.s)
        .background(AppColors.Adaptive.background)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM"
        return f
    }()
}

/// One vote as a poll-style message: what was voted, the three options with their bars, the outcome and the time.
private struct VoteMessage: View {
    let vote: Seance.Vote

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.st) {
            Text(vote.title)
                .typeStyle(.ui)
                .foregroundStyle(AppColors.Adaptive.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: AppSpacing.s) {
                option("Pour", vote.pour, VoteColor.pour())
                option("Contre", vote.contre, VoteColor.contre())
                option("Abstentions", vote.abstentions, VoteColor.abstention())
            }
            HStack {
                if vote.adopted {
                    StatusTag(text: "Adopté", icon: "circle-check", tone: .success)
                } else {
                    StatusTag(text: "Rejeté", icon: "circle-x", tone: .danger)
                }
                Spacer()
                Text(Seance.clock(vote.at)).typeStyle(.meta).foregroundStyle(AppColors.Adaptive.textMeta)
            }
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottomLeading) {
            // The bubble's little tail, at the bottom left.
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 12, topTrailingRadius: 0)
                .fill(AppColors.Adaptive.cardSurface)
                .frame(width: 12, height: 12)
                .offset(y: 7)
        }
        .background(
            AppColors.Adaptive.cardSurface,
            in: UnevenRoundedRectangle(topLeadingRadius: AppRadius.xl, bottomLeadingRadius: 6, bottomTrailingRadius: AppRadius.xl, topTrailingRadius: AppRadius.xl)
        )
        .padding(.bottom, 7)
        .accessibilityElement(children: .combine)
    }

    private func option(_ title: String, _ value: Int, _ color: Color) -> some View {
        let share = vote.total > 0 ? Double(value) / Double(vote.total) : 0
        return VStack(spacing: 4) {
            HStack {
                Text(title).typeStyle(.meta).foregroundStyle(AppColors.Adaptive.textTertiary)
                Spacer()
                Text("\(value)").typeStyle(.metaMedium).monospacedDigit().foregroundStyle(AppColors.Adaptive.textPrimary)
                Text(share, format: .percent.precision(.fractionLength(0)))
                    .typeStyle(.meta).monospacedDigit().foregroundStyle(AppColors.Adaptive.textMeta)
                    .frame(width: 40, alignment: .trailing)
            }
            GeometryReader { geo in
                Capsule().fill(AppColors.Adaptive.surfaceElevated)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: max(geo.size.width * share, value > 0 ? 6 : 0))
                    }
            }
            .frame(height: 6)
        }
    }
}
