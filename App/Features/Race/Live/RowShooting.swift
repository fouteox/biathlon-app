import BiathlonKit
import SwiftUI

/// An athlete's latest shooting, as their row of the standings or the race order shows it: on the
/// range, the shots as they are fired; just left, the result a moment. Only the athlete's own data:
/// nothing about the others, so that a row's content changes with its athlete alone.
struct RowShooting: Equatable {
    /// The shooting's number in the athlete's race, from 1.
    let number: Int
    let shooting: LiveRace.Shooting

    /// `athlete`'s latest shooting, `nil` before their first, or out of the race: the range is no
    /// longer theirs.
    init?(athlete: LiveRace.Athlete) {
        guard athlete.irm == nil, let shooting = athlete.shootings.last else { return nil }
        number = athlete.shootings.count
        self.shooting = shooting
    }

    init(number: Int, shooting: LiveRace.Shooting) {
        self.number = number
        self.shooting = shooting
    }

    /// Whether the athlete is on the range now.
    var onRange: Bool { !shooting.done }

    /// The lane, while the athlete is on the range: once they have left it, it tells nothing more.
    var lane: Int? { onRange ? shooting.lane : nil }

    /// How many of the five targets are down: "3" in "Shooting 2 · 3/5".
    var hits: Int? {
        shooting.marks().map(\.hits) ?? shooting.hitTargets.map { $0.count { $0 } }
    }

    /// What VoiceOver says of the shooting in the row's label, in `locale`'s words: on the range, "at
    /// shooting 2, lane 4, 3 hits, 1 miss, 1 to shoot"; just left, "Shooting 2, 4 hits, 1 miss".
    func spoken(locale: Locale = .current) -> String {
        var place: LocalizedStringResource =
            if !onRange {
                LocalizedStringResource("Shooting \(number)")
            } else if let lane {
                LocalizedStringResource(
                    "at shooting \(number), lane \(lane)",
                    comment:
                        "VoiceOver, in an athlete's row of a race being run, while they shoot: which shooting of their race, and on which lane. Lower case: it follows the row's other words."
                )
            } else {
                LocalizedStringResource(
                    "at shooting \(number)",
                    comment:
                        "VoiceOver, in an athlete's row of a race being run, while they shoot, the lane unknown: which shooting of their race. Lower case: it follows the row's other words."
                )
            }
        place.locale = locale
        var parts = [String(localized: place)]
        if let marks = shooting.marks() {
            let words = Targets.words(marks, locale: locale)
            if !words.isEmpty { parts.append(words) }
        } else if let hits {
            var targets = LocalizedStringResource("\(hits) of 5 targets hit")
            targets.locale = locale
            parts.append(String(localized: targets))
        }
        return parts.joined(separator: ", ")
    }
}

/// A row's detail line, which gives way to the athlete's shooting while they are on the range, then a
/// few seconds once they leave it, the result showing (`RowShootingLine`). In the same room: the
/// shooting lies over the line rather than in it, a single line whatever the text size, so that the
/// row never changes height, nor the rows below it their place. The one fades out as the other fades
/// in, nothing sliding nor growing; under Reduce Motion, at once.
struct RowShootingDetail<Detail: View>: View {
    let shooting: RowShooting?
    @ViewBuilder let detail: Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The shooting whose result shows, by its number, the athlete having just left the range.
    @State private var result: Int?

    /// How long the result shows once the athlete leaves the range, in seconds of the reader's.
    static var linger: TimeInterval { 4 }

    /// The shooting the line shows: on the range, or just left.
    private var shown: RowShooting? {
        guard let shooting, shooting.onRange || result == shooting.number else { return nil }
        return shooting
    }

    var body: some View {
        let shown = self.shown
        detail
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(shown == nil ? 1 : 0)
            .accessibilityHidden(shown != nil)
            .overlay(alignment: .leading) {
                if let shown {
                    RowShootingLine(shooting: shown)
                        .transition(.opacity)
                }
            }
            // Opacity only, in this line alone: nothing of the row's layout changes.
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: shown != nil)
            .onChange(of: shooting) { old, new in
                if let old, old.onRange, let new, !new.onRange, new.number == old.number {
                    result = new.number
                }
            }
            .task(id: result) {
                guard result != nil else { return }
                try? await Task.sleep(for: .seconds(Self.linger))
                guard !Task.isCancelled else { return }
                result = nil
            }
    }
}

/// A shooting on a row's detail line: the five marks as they fall, then which shooting and, on the
/// range, which lane, the lane alone if both don't fit. Whatever fits on the line, the marks first:
/// "Shooting 2 · 3/5" in words once even the marks alone would not, at the largest text sizes. VoiceOver reads it in words
/// (`RowShooting.spoken`).
struct RowShootingLine: View {
    let shooting: RowShooting

    var body: some View {
        let number = Text("Shooting \(shooting.number)")
        ViewThatFits(in: .horizontal) {
            if let lane = shooting.lane {
                marked(Text("\(number) · \(Text("Lane \(lane)"))"))
                // The lane rather than the shooting: it tells the athlete on the range, not just left it.
                marked(Text("Lane \(lane)"))
            }
            marked(number)
            if hasMarks {
                Targets(shooting: shooting.shooting, font: .caption)
                    .fixedSize()
            }
            compact
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: shooting.spoken()))
    }

    private var hasMarks: Bool { shooting.shooting.hitTargets != nil }

    private func marked(_ text: Text) -> some View {
        HStack(spacing: 6) {
            if hasMarks {
                Targets(shooting: shooting.shooting, font: .caption)
            }
            text
        }
        .fixedSize()
    }

    /// "Shooting 2 · 3/5": the targets down of five.
    private var compact: Text {
        let number = Text("Shooting \(shooting.number)")
        guard let hits = shooting.hits else { return number }
        return Text("\(number) · \(Text(verbatim: "\(hits)/5"))")
    }
}
