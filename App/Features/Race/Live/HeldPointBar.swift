import BiathlonKit
import SwiftUI

/// Under the list of an interval start being run, in glass as the system's bars: the point its standings
/// hold, a menu to hold another, and once a later point has times, a button that holds it, "Shooting 2
/// · 12 timed"; until then, "Up to date". Always there while the standings show, so that nothing comes
/// and goes over the rows: only the reader changes the point (`HeldPointSection`).
struct HeldPointBar: View {
    let race: LiveRace
    let held: HeldPoint

    var body: some View {
        let point = held.standings.point ?? race.latestPoint ?? race.points.first
        let offer = held.standings.offer
        GlassEffectContainer {
            HStack(spacing: 12) {
                if let point {
                    menu(point)
                }
                Spacer(minLength: 0)
                next(offer)
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .glassEffect(.regular, in: .capsule)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        // A bar of one line: at the largest sizes, its words would leave no room for the rows.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// The point held, "Shooting 2", as a menu of the race's points.
    private func menu(_ point: LiveRace.Point) -> some View {
        Menu {
            Picker(
                "Timing point",
                selection: Binding {
                    point.id
                } set: {
                    held.picked = $0
                }
            ) {
                ForEach(race.points) { option in
                    Text(timingPoint: option.kind, number: race.number(of: option), km: option.km).tag(option.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(timingPoint: point.kind, number: race.number(of: point), km: point.km)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(Text("Timing point"))
        .accessibilityValue(Text(timingPoint: point.kind, number: race.number(of: point), km: point.km))
        .accessibilityIdentifier("timing-point")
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

extension View {
    /// Under the list, while `shown`, the bar of the point `held`, if `race`'s standings hold a point
    /// (`LiveRaceSections.holdsPoint(_:format:)`).
    func heldPointBar(_ held: HeldPoint, race: LiveRace, format: RaceFormat?, shown: Bool) -> some View {
        safeAreaBar(edge: .bottom) {
            if shown, LiveRaceSections.holdsPoint(race, format: format) {
                HeldPointBar(race: race, held: held)
            }
        }
    }
}
