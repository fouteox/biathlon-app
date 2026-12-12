import BiathlonKit
import Foundation
import SwiftUI

/// A race as it is run, shot by shot. From an interval start, the standings at the point the reader
/// holds, in the bar under the list (`HeldPointSection`, `HeldPointBar`); head to head, the race order
/// (`RaceOrderSection`): everyone has a row there, which shows their shooting while they are on the
/// range (`RowShootingDetail`). A relay, or a race whose format can't be told: at a timing point, the
/// last one anyone passed until the reader picks another, in one card whose rows slide to their new
/// places (`StandingsBoard`). Those rows are only the athletes timed at the point, so who is on the
/// range shows apart, on demand from the standings' header (`RangeSection`).
struct LiveRaceSections: View {
    let race: LiveRace
    let favorites: FavoriteSet
    /// How the race runs, from its calendar entry: `nil` when it can't be told.
    var format: RaceFormat? = nil
    /// Whose race it is, which the race order's words agree with.
    var category: RaceCategory? = nil
    /// The point an interval start's standings hold, which the bar under the list shows and changes.
    let held: HeldPoint
    @Environment(LiveSubtitle.self) private var subtitle: LiveSubtitle?
    /// Where the favourite's row stands, for the bar that keeps them in view: in the race order or the
    /// standings at the point held.
    let sight: FavoriteSight
    /// In a replay, the reader's jumps through the race the race is as of (`ReplaySession.jumps`): at
    /// each, the standings show the race anew, at once, as on the screen's first update.
    var jumps = 0
    /// The point the reader picked, `nil` to follow the race.
    @State private var pickedPointID: LiveRace.Point.ID?
    /// Whether the reader opened the range, from the standings' header of a relay, or a race whose
    /// format can't be told.
    @State private var rangeOpen = false
    /// What the range's button's two headers share: VoiceOver's focus, and the room for their titles.
    @State private var rangeHeaders = RangeHeaders()

    /// The point picked, as long as the race has it.
    private var point: LiveRace.Point? {
        race.points.first { $0.id == pickedPointID } ?? race.latestPoint
    }

    /// Whether the race shows in race order: a pursuit or a mass start, where a point to pick would
    /// rank some at a point long passed and leave out those yet to reach it. Not a relay, whose
    /// teams' rows are still to come, nor a race whose format can't be told: the standings at a
    /// point, as before.
    private var showsRaceOrder: Bool { Self.showsRaceOrder(race, format: format) }

    /// Whether `race` shows in race order: a pursuit or a mass start, not a relay.
    static func showsRaceOrder(_ race: LiveRace, format: RaceFormat?) -> Bool {
        guard let format, format.start != .interval, format.legs == 1 else { return false }
        return !LiveRaceOrder.isRelay(race)
    }

    /// Whether `race` shows the standings at a point held, with the bar under the list: a sprint or an
    /// individual, one at a time from an interval start. Not a relay, nor a race whose format can't be
    /// told.
    static func holdsPoint(_ race: LiveRace, format: RaceFormat?) -> Bool {
        guard let format, format.start == .interval, format.legs == 1 else { return false }
        return !LiveRaceOrder.isRelay(race) && !race.points.isEmpty
    }

    /// Whether the race is a relay, as its format tells, or its bibs ("3-2").
    private var isRelay: Bool { (format?.legs ?? 1) > 1 || LiveRaceOrder.isRelay(race) }

    var body: some View {
        sections.environment(rangeHeaders)
    }

    @ViewBuilder private var sections: some View {
        if showsRaceOrder {
            RaceOrderSection(
                race: race, favorites: favorites, category: category, sight: sight, jumps: jumps)
        } else if Self.holdsPoint(race, format: format) {
            HeldPointSection(
                race: race, favorites: favorites, category: category, held: held, sight: sight, jumps: jumps)
        } else {
            standings
        }
    }

    /// A relay's standings, or a race's whose format can't be told, at the point picked, and the range
    /// above them, on demand from their header.
    @ViewBuilder private var standings: some View {
        let shooting = race.onRange
        // Without a header to open it from, the range shows whenever someone shoots.
        if point != nil ? rangeOpen : !shooting.isEmpty {
            RangeSection(
                athletes: shooting, favorites: favorites, relay: isRelay, open: point != nil ? $rangeOpen : nil)
        }
        if let point {
            let standings = race.standings(at: point)
            Section {
                Picker(
                    "Timing point",
                    selection: Binding {
                        point.id
                    } set: {
                        pickedPointID = $0
                    }
                ) {
                    ForEach(race.points) { option in
                        Text(timingPoint: option.kind, number: race.number(of: option), km: option.km).tag(option.id)
                    }
                }
                .accessibilityIdentifier("timing-point")
                if !standings.isEmpty {
                    StandingsBoard(
                        items: standings, context: [point.id, String(jumps)],
                        timed: Set(standings.filter { $0.passing != nil }.map(\.id)),
                        told: { tell($0, at: point, standings: standings) }
                    ) { standing in
                        BoardAthleteLink(
                            bib: standing.athlete.bib, id: standing.athlete.athleteID, name: standing.athlete.name
                        ) {
                            ResultLine(standing: standing, highlighted: favorites.contains(standing.athlete))
                        }
                        .accessibilityIdentifier("standing")
                    }
                }
            } header: {
                RangeHeader(shooting: shooting.count, open: $rangeOpen) {
                    Text("Live")
                }
            } footer: {
                if let updatedAt = race.updatedAt {
                    Text("Updated at \(updatedAt, format: .dateTime.hour().minute().second())")
                }
            }
        }
    }

    /// The board faded to new times at `point` rather than slid, as many came at once: the subtitle
    /// says how many. The board lists only those timed there, so the rows it brings count as moved.
    private func tell(_ told: StandingsBoardTold, at point: LiveRace.Point, standings: [LiveRace.Standing]) {
        guard let subtitle else { return }
        let summary = UpdateSummary(
            timed: told.timed, at: point.id, order: told.to,
            favorite: standings.first { favorites.contains($0.athlete) }?.id, silence: subtitle.silence)
        let names = Dictionary(standings.map { ($0.id, $0.athlete.shortName ?? $0.athlete.name) }) { first, _ in first }
        let ranks = Dictionary(standings.compactMap { standing in standing.passing.map { (standing.id, $0.rank) } }) {
            first, _ in first
        }
        if let words = LiveSubtitle.Words(summary, in: race, names: names, ranks: ranks) {
            subtitle.tell(words, at: .now)
        }
    }
}

extension ResultLine {
    /// An athlete's line in the standings at a point of a race being run.
    init(standing: LiveRace.Standing, highlighted: Bool) {
        self.init(
            rank: standing.rank, nation: standing.athlete.nation,
            name: standing.athlete.shortName ?? standing.athlete.name, shootings: standing.shootings,
            time: standing.passing?.time.raceTime, behind: standing.gap?.raceGap, highlighted: highlighted)
    }
}

/// A row of a standings board that opens the athlete's sheet over the race (`openAthleteRace`), as a
/// list row leads on: a chevron at its end, grey while pressed. VoiceOver reads the row as one element,
/// whose actions open the sheet or the athlete's profile. Outside a race's screen, where no sheet opens,
/// it leads to the athlete `id`'s profile, when there is one. The row of the athlete the screen is
/// locked on is marked (`lockedRowMark`, `lockedRow`).
///
/// A button, not a navigation link: the board is one row of the list, which takes every link in a row
/// for the row's own and follows them all on a tap, whatever their style. A button with a style of its
/// own takes only its own taps.
struct BoardAthleteLink<Label: View>: View {
    let bib: String
    let id: String?
    /// The athlete's full name: the profile's title until it loads.
    let name: String
    @ViewBuilder let label: Label
    @Environment(\.openAthleteRace) private var open
    @Environment(\.pushRoute) private var push
    @Environment(\.liveLock) private var lock

    var body: some View {
        link.lockedRow(locked, name: name)
    }

    @ViewBuilder private var link: some View {
        if let open {
            button { open(bib) }
                .athleteRaceActions(name: name, athleteID: id) { open(bib) }
        } else if let id, let push {
            button { push(.athlete(id: id, name: name)) }
        } else {
            label.standingsBoardCell().lockedRowMark(locked)
        }
    }

    private var locked: Bool { lock?.bib == bib }

    private func button(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .standingsBoardCell()
            .lockedRowMark(locked)
        }
        .buttonStyle(StandingsBoardPress())
    }
}
