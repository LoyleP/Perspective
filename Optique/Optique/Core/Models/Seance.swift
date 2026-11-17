import Foundation

/// A public sitting of the Assemblée nationale, as the Lois tab shows it: the next one, the one under way (its votes
/// come in as they happen) or the one that just ended.
nonisolated struct Seance: Decodable, Equatable {
    enum State: String, Decodable { case upcoming, live, done }

    struct Current: Decodable, Equatable {
        let uid: String
        let title: String
    }

    struct Vote: Decodable, Equatable, Identifiable {
        let id: String
        let number: Int
        let title: String
        let at: Date
        let pour: Int
        let contre: Int
        let abstentions: Int
        let adopted: Bool

        var total: Int { pour + contre + abstentions }
    }

    let state: State
    let title: String
    let startsAt: Date
    /// The texts on the agenda, in order.
    let agenda: [String]
    let current: Current?
    /// Newest first.
    let votes: [Vote]
    let votesCount: Int
    let adoptedCount: Int
    let rejectedCount: Int
    let liveUrl: URL?
    let updatedAt: Date

    /// What the sitting is about, in one line: the text under discussion, else the first on the agenda.
    var headline: String {
        let text = current?.title ?? agenda.first ?? title
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// How often the card and the canal ask again: 30 s while a sitting is live, a few minutes otherwise (a few seconds
    /// for the debug menu's test sittings).
    static func pollSeconds(live: Bool) -> Double {
#if DEBUG
        if !debugMode.isEmpty { return 4 }
#endif
        return live ? 30 : 180
    }

    /// "Aujourd'hui · 21h30", "Demain · 15h00" or "Jeudi 19 nov. · 09h00".
    var startLabel: String {
        let calendar = Calendar.current
        let time = Self.timeFormatter.string(from: startsAt).replacingOccurrences(of: ":", with: "h")
        if calendar.isDateInToday(startsAt) { return "Aujourd'hui · \(time)" }
        if calendar.isDateInTomorrow(startsAt) { return "Demain · \(time)" }
        if calendar.isDateInYesterday(startsAt) { return "Hier · \(time)" }
        return "\(Self.dayFormatter.string(from: startsAt).capitalizedFirst) · \(time)"
    }

    static func clock(_ date: Date) -> String {
        timeFormatter.string(from: date).replacingOccurrences(of: ":", with: "h")
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMM"
        return f
    }()
}

nonisolated struct SeanceResponse: Decodable {
    let seance: Seance?
}
