import BiathlonKit
import Foundation
import SwiftUI

/// How a race as it is run reads, on the race's screen and in its Live Activity.
extension Text {
    /// A timing point: a split by its distance, a shooting or a split without one by its number in
    /// the race, or the finish.
    init(timingPoint kind: LiveRace.Point.Kind, number: Int, km: Double?) {
        switch kind {
        case .split:
            if let km {
                self.init(
                    Measurement(value: km, unit: UnitLength.kilometers),
                    format: .measurement(
                        width: .abbreviated, usage: .asProvided,
                        numberFormatStyle: .number.precision(.fractionLength(0...1))
                    ))
            } else {
                self.init("Split \(number)")
            }
        case .shooting:
            self.init("Shooting \(number)")
        case .finish:
            self.init("Finish")
        }
    }
}

/// A shooting's shots in the order fired, as TV graphics show them: a filled circle for a hit, a red
/// cross for a miss, an empty circle for a shot to fire. A relay's spare rounds follow the five,
/// smaller, in room kept for all three from the first shot so that the line keeps its width. Without the shots, the five
/// targets from left to right, filled once hit. Either way as tall as one line of text, so that a row
/// keeps its height.
struct Targets: View {
    let shooting: LiveRace.Shooting
    /// Whether the race is a relay, as the caller knows from its format or its bibs: the IBU's live
    /// feed doesn't tell a shooting's spare rounds before they are fired (`LiveRace.Shooting.marks(relay:)`).
    var relay = false
    /// The marks' size, a line of text's: a row's detail line has them in its caption.
    var font: Font = .subheadline
    @Environment(\.locale) private var locale

    var body: some View {
        content
            .font(font)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    @ViewBuilder private var content: some View {
        if let marks = shooting.marks(relay: relay) {
            HStack(spacing: 4) {
                ForEach(marks.five.indices, id: \.self) { index in
                    ShotMark(mark: marks.five[index])
                }
                if marks.relay {
                    HStack(spacing: 2) {
                        ForEach(0..<LiveRace.Shooting.spareRounds, id: \.self) { index in
                            ShotMark(mark: index < marks.spares.count ? marks.spares[index] : nil)
                        }
                    }
                    .imageScale(.small)
                    .padding(.leading, 2)
                }
            }
        } else if let hits = shooting.hitTargets {
            HStack(spacing: 4) {
                ForEach(hits.indices, id: \.self) { index in
                    ShotMark(mark: hits[index] ? .hit : .toFire)
                }
            }
        }
    }

    private var label: Text {
        if let marks = shooting.marks(relay: relay) { return Text(verbatim: Self.words(marks, locale: locale)) }
        return Text("\(shooting.hitTargets?.count { $0 } ?? 0) of 5 targets hit")
    }

    /// "3 hits, 1 miss, 1 to shoot", then a relay's spare rounds: "1 spare round hit", in `locale`'s
    /// words, each count said only when there is one.
    static func words(_ marks: LiveRace.Shooting.Marks, locale: Locale = .current) -> String {
        let parts: [(Int, LocalizedStringResource)] = [
            (
                marks.hits,
                LocalizedStringResource(
                    "\(marks.hits) hits", locale: locale,
                    comment: "VoiceOver, a shooting being run or done: how many of its five shots hit.")
            ),
            (
                marks.misses,
                LocalizedStringResource(
                    "\(marks.misses) misses", locale: locale,
                    comment: "VoiceOver, a shooting being run or done: how many of its five shots missed.")
            ),
            (
                marks.toFire,
                LocalizedStringResource(
                    "\(marks.toFire) to shoot", locale: locale,
                    comment: "VoiceOver, a shooting being run: how many of its five shots are still to fire.")
            ),
            (
                marks.spareHits,
                LocalizedStringResource(
                    "\(marks.spareHits) spare rounds hit", locale: locale,
                    comment: "VoiceOver, a relay's shooting: how many of the spare rounds fired hit.")
            ),
            (
                marks.spareMisses,
                LocalizedStringResource(
                    "\(marks.spareMisses) spare rounds missed", locale: locale,
                    comment: "VoiceOver, a relay's shooting: how many of the spare rounds fired missed.")
            ),
        ]
        return parts.filter { $0.0 > 0 }.map { String(localized: $0.1) }.joined(separator: ", ")
    }
}

/// One shot, in the room of an empty circle whatever its mark, so that the marks line up; nothing in
/// that room for a spare round not fired.
private struct ShotMark: View {
    let mark: LiveRace.Shooting.Mark?

    var body: some View {
        Image(systemName: "circle")
            .hidden()
            .overlay {
                switch mark {
                case .hit:
                    Image(systemName: "circle.fill").foregroundStyle(.tint)
                case .miss:
                    Image(systemName: "xmark").fontWeight(.bold).foregroundStyle(.red)
                case .toFire:
                    // Primary rather than secondary: a ring that thin fades on glass in dark mode.
                    Image(systemName: "circle").foregroundStyle(.primary)
                case nil:
                    EmptyView()
                }
            }
    }
}
