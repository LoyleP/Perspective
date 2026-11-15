import SwiftUI

/// The entry to the Brief at the top of À la une: a dark card with the edition's name, its size and a play button.
struct EditionCard: View {
    let edition: Edition
    let onOpen: () -> Void

    @AppStorage("lastSeenEdition") private var lastSeen = ""

    private var isNew: Bool { lastSeen != edition.id.uuidString }

    var body: some View {
        Button(action: onOpen) {
            ZStack(alignment: .leading) {
                HStack(alignment: .center, spacing: AppSpacing.m) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(edition.dateLabel.lowercased().prefix(1).uppercased() + edition.dateLabel.lowercased().dropFirst())
                            .typeStyle(.meta)
                            .foregroundStyle(Color.white.opacity(0.7))
                            .lineLimit(1)
                        HStack(spacing: AppSpacing.s) {
                            Text(edition.slot.title)
                                .typeStyle(.headline)
                                .foregroundStyle(Color.white)
                            if !isNew {
                                Text("Lu")
                                    .typeStyle(.metaMedium)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.2), in: Capsule())
                                    // The headline font sits low in its line, so centre on the capitals, not the line.
                                    .offset(y: 2)
                            }
                        }
                        Text("\(edition.stories.count) sujets · \(edition.readingMinutes) min de lecture")
                            .typeStyle(.meta)
                            .foregroundStyle(Color.white.opacity(0.7))
                    }
                    Spacer(minLength: 0)
                    PlayGlyph()
                        .fill(Color.black)
                        .frame(width: 14, height: 16)
                        .offset(x: 1)
                        .frame(width: 48, height: 48)
                        .background(Color.white, in: Circle())
                        .accessibilityHidden(true)
                }
                .padding(AppSpacing.m)
            }
            .frame(maxWidth: .infinity)
            .background { ZStack { Color(hex: "0A0A0A"); bloom } }
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl))
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.xl))
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(edition.slot.title), \(edition.stories.count) sujets. Regarder")
    }

    /// The spectrum colours, blurred into the corners: the same bloom as the launch screen and the paywall.
    private var bloom: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: Motion.isReduced)) { context in
            let t = Motion.isReduced ? 0 : context.date.timeIntervalSinceReferenceDate * 1.6
            ZStack {
                RadialGradient(colors: [PoliticalLean.gauche.spectrumColor.opacity(0.5), .clear], center: UnitPoint(x: 0.1 + 0.25 * sin(t / 3.1), y: 0.1 + 0.4 * cos(t / 4.3)), startRadius: 0, endRadius: 190)
                RadialGradient(colors: [PoliticalLean.droite.spectrumColor.opacity(0.5), .clear], center: UnitPoint(x: 0.9 + 0.25 * cos(t / 3.7), y: 0.9 + 0.4 * sin(t / 2.9)), startRadius: 0, endRadius: 200)
                RadialGradient(colors: [PoliticalLean.centre.spectrumColor.opacity(0.3), .clear], center: UnitPoint(x: 0.5 + 0.4 * sin(t / 3.4), y: 1.0 + 0.3 * cos(t / 2.6)), startRadius: 0, endRadius: 140)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A play triangle.
private struct PlayGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
