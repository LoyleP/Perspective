#if DEBUG
import Foundation

/// Test sittings for the debug menu ("Séance (Lois)"): the card and the canal in each state without waiting for a real
/// sitting. The live one keeps adding votes every few seconds, so the canal can be watched filling up.
extension Seance {
    static let debugKey = "debugSeanceMode"
    static let debugChanged = Notification.Name("DEBUG_SEANCE_CHANGED")

    /// "" (the real server), "none", "upcoming", "live" or "done".
    static var debugMode: String { UserDefaults.standard.string(forKey: debugKey) ?? "" }

    private static let launch = Date()

    private static let agenda = [
        "Suite de la discussion du projet de loi de finances pour 2027 (seconde partie)",
        "Questions au Gouvernement",
        "Explications de vote sur la proposition de loi visant à renforcer la sécurité dans les transports",
    ]

    // title, pour, contre, abstentions
    private static let votes: [(String, Int, Int, Int)] = [
        ("l'amendement n° 652 de Mme Le Meur à l'article premier du projet de loi de finances pour 2027", 76, 82, 9),
        ("l'amendement n° 758 de M. Piquemal après l'article premier", 58, 80, 0),
        ("l'amendement n° 814 de M. Fournier après l'article premier", 56, 77, 0),
        ("l'amendement n° 901 de Mme Rousseau à l'article 2", 112, 64, 3),
        ("l'amendement n° 913 du Gouvernement à l'article 2", 140, 38, 12),
        ("l'article 2 du projet de loi de finances pour 2027", 151, 37, 5),
        ("l'amendement n° 1004 de M. Ruffin après l'article 3", 49, 101, 2),
        ("l'amendement n° 1022 de Mme Panot à l'article 3", 52, 99, 4),
        ("l'amendement n° 1090 de M. Coquerel à l'article 4", 61, 95, 1),
        ("l'amendement n° 1130 de M. Bompard à l'article 4", 47, 102, 6),
        ("l'article 4 du projet de loi de finances pour 2027", 133, 52, 9),
        ("l'amendement n° 1201 de Mme Tondelier après l'article 5", 88, 70, 14),
        ("l'amendement n° 1244 de M. Hetzel à l'article 5", 120, 41, 7),
        ("l'ensemble de la première partie du projet de loi de finances pour 2027", 168, 132, 20),
    ]

    static func mock(_ mode: String, now: Date = Date()) -> Seance? {
        func make(_ state: State, start: Date, count: Int, spacing: TimeInterval) -> Seance {
            let list = (0..<count).map { index -> Vote in
                let template = votes[index]
                return Vote(
                    id: "mock-\(index)", number: 9900 + index, title: template.0,
                    at: now.addingTimeInterval(-Double(count - 1 - index) * spacing - 8),
                    pour: template.1, contre: template.2, abstentions: template.3, adopted: template.1 > template.2
                )
            }
            return Seance(
                state: state, title: "Deuxième séance du mardi 17 novembre 2026", startsAt: start, agenda: agenda,
                current: state == .upcoming ? nil : Current(uid: "mock", title: "Projet de loi de finances pour 2027"),
                votes: list.reversed(), votesCount: list.count,
                adoptedCount: list.filter(\.adopted).count, rejectedCount: list.filter { !$0.adopted }.count,
                liveUrl: URL(string: "https://videos.assemblee-nationale.fr/direct.php"), updatedAt: now
            )
        }
        switch mode {
        case "upcoming": return make(.upcoming, start: now.addingTimeInterval(95 * 60), count: 0, spacing: 0)
        case "live":
            let elapsed = Int(now.timeIntervalSince(launch) / 6)
            return make(.live, start: now.addingTimeInterval(-47 * 60), count: min(2 + elapsed, votes.count), spacing: 150)
        case "done": return make(.done, start: now.addingTimeInterval(-3 * 3600), count: votes.count, spacing: 420)
        default: return nil
        }
    }
}
#endif
