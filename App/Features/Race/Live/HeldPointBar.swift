import BiathlonKit
import SwiftUI

/// Under the list of an interval start being run, in glass as the system's bars: the point its standings
/// hold, a menu to hold another, and once a later point has times, a button that holds it, "Shooting 2
/// · 12 timed"; until then, "Up to date". Always there while the standings show, so that nothing comes
/// and goes over the rows: only the reader changes the point (`HeldPointSection`).
///
/// While the favourite's row is below the screen, their line comes over the point, in the same glass:
/// one bar under the list rather than two floating one over the other; while a favourite's highlight
/// shows, the highlight does (`LiveLine`). The glass grows to take it, at once under Reduce Motion.
struct HeldPointBar: View {
    let race: LiveRace
    let held: HeldPoint
    /// A favourite's highlight, or the favourite while their row is below the screen (`FavoriteSight`).
    var line: LiveBarLine = .none
    /// Brings the favourite's row, at a tap on their line.
    var bring: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer {
            VStack(spacing: 0) {
                if line != .none {
                    LiveLine(line: line, bring: bring)
                        .padding(.top, 2)
                        .transition(.opacity)
                    Divider()
                }
                HeldPointControls(race: race, held: held)
                    .frame(minHeight: line == .none ? 48 : 44)
            }
            .padding(.horizontal, 20)
            // A capsule while alone, its corners the same once the favourite's line is over it.
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: line == .none)
        // A bar of one line, two with the favourite's: at the largest sizes, its words would leave no
        // room for the rows.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The point an interval start's standings hold, a menu to hold another, and once a later point has
/// times, a button that holds it: the line of the bar under the list (`HeldPointBar`), or of a replay's
/// player.
struct HeldPointControls: View {
    let race: LiveRace
    let held: HeldPoint

    var body: some View {
        let point = held.standings.point ?? race.latestPoint ?? race.points.first
        HStack(spacing: 12) {
            if let point {
                HeldPointMenu(options: race.points.map(option), shown: option(point), held: held)
                    .equatable()
            }
            Spacer(minLength: 0)
            next(held.standings.offer)
        }
    }

    private func option(_ point: LiveRace.Point) -> HeldPointMenu.Option {
        .init(point: point, number: race.number(of: point))
    }

    /// The later point with times, which a tap holds; else, the point held is the latest.
    private func next(_ offer: HeldPointStandings.Offer?) -> some View {
        Button {
            if let offer { held.picked = offer.point.id }
        } label: {
            Label {
                if let offer {
                    let point = Text(
                        timingPoint: offer.point.kind, number: race.number(of: offer.point), km: offer.point.km)
                    Text("\(point) · \(timed(offer.count))")
                } else {
                    upToDate
                }
            } icon: {
                Image(systemName: offer == nil ? "checkmark" : "arrow.up.arrow.down")
            }
            .font(.subheadline.weight(offer == nil ? .regular : .semibold))
            .monospacedDigit()
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .disabled(offer == nil)
        .accessibilityLabel(offer.map(label) ?? upToDate)
        .accessibilityIdentifier("next-point")
    }

    private var upToDate: Text {
        Text(
            "Up to date",
            comment: "In the bar under an interval start's standings, while no point later than the one held has times."
        )
    }

    /// "Show the standings: Shooting 2, 12 timed".
    private func label(_ offer: HeldPointStandings.Offer) -> Text {
        let point = race.name(of: offer.point)
        return Text(
            "Show the standings: \(point), \(timed(offer.count))",
            comment:
                "VoiceOver, the button under an interval start's standings that holds a later point. The arguments are the point and how many are timed there: Shooting 2, 12 timed."
        )
    }

    /// "12 timed", at the later point.
    private func timed(_ count: Int) -> Text {
        Text(
            "\(count) timed",
            comment:
                "In the bar under an interval start's standings: how many are timed at a later point than the one held."
        )
    }
}

/// The point held, "Shooting 2", as a menu of the race's points.
///
/// A view of its own, drawn again only once its points or the one held change: the bar around it draws
/// again at each update of the race, and the menu, open, would have its items built anew each time,
/// under VoiceOver's cursor or before a tap reaches the one it found.
private struct HeldPointMenu: View, Equatable {
    struct Option: Equatable, Identifiable {
        let point: LiveRace.Point
        /// Its number among the race's points of its kind (`LiveRace.number(of:)`).
        let number: Int

        var id: LiveRace.Point.ID { point.id }
        var name: Text { Text(timingPoint: point.kind, number: number, km: point.km) }
    }

    let options: [Option]
    /// The point held.
    let shown: Option
    let held: HeldPoint

    static func == (one: Self, other: Self) -> Bool {
        one.options == other.options && one.shown == other.shown && one.held === other.held
    }

    var body: some View {
        Menu {
            Picker(
                "Timing point",
                selection: Binding {
                    shown.id
                } set: {
                    held.picked = $0
                }
            ) {
                ForEach(options) { option in
                    option.name.tag(option.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                shown.name
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(Text("Timing point"))
        .accessibilityValue(shown.name)
        .accessibilityIdentifier("timing-point")
    }
}
