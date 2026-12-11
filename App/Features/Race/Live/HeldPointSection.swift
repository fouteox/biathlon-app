import BiathlonKit
import SwiftUI

/// The point an interval start's standings hold, shared by the standings, in the list, and the bar
/// under the list that shows the point and holds another (`HeldPointBar`).
@Observable final class HeldPoint {
    /// The point the reader picked, `nil` until they pick one: the standings hold the latest point
    /// anyone had passed as they first showed.
    var picked: LiveRace.Point.ID?
    /// The standings at the point held, as last taken.
    private(set) var standings = HeldPointStandings()

    /// Takes `race` at `date`, by the reader's clock, at the point picked: the board's rows before, by
    /// their ids, and what the update did.
    func update(_ race: LiveRace, at date: Date, favorites: FavoriteSet) -> (
        before: [String], update: HeldPointStandings.Update
    ) {
        let before = standings.main.map(\.id)
        let update = standings.update(race, holding: picked, at: date, favorites: favorites)
        return (before, update)
    }
}

/// A sprint or an individual as it is run, one at a time from an interval start: the standings at the
/// point the reader holds (`HeldPointStandings`), which the race never changes, only the reader, in the
/// bar under the list (`HeldPointBar`). Those timed there come first, by rank; the others keep their
/// row below, in start order, until they pass it. One card whose rows slide to their new places
/// (`StandingsBoard`), each newly timed tinted a moment: one that lands farther than the rows on screen
/// fades into its place instead, the rows between moving a place each; new times after a silence of the
/// feed that move more than the eye follows fade the card to its new order.
///
/// Those out of the race fold in place into a single line as the reader learns it, then, ten seconds
/// later (`OutOfRaceLedger`), leave for a card below, "Out of the race", as in the race order; but a
/// time at the point stands, and the lapped keep their row.
///
/// VoiceOver hears, once each as it comes: who is out of the race, a later point with times, and new
/// times told in words, no more than once every eight seconds.
struct HeldPointSection: View {
    let race: LiveRace
    let favorites: FavoriteSet
    /// Whose race it is, which a status agrees with in French: « Doublée » in a women's race.
    let category: RaceCategory?
    let held: HeldPoint
    /// How the board plays the last update.
    @State private var plan: StandingsBoardPlan?
    /// The rows newly timed, tinted until then.
    @State private var tints: [String: Date] = [:]
    /// When VoiceOver last heard new times told in words.
    @State private var toldAt = Date.distantPast

    /// How long a row newly timed stays tinted, in seconds of the reader's.
    private static let tint: TimeInterval = 2
    /// The least time between two updates VoiceOver hears told in words, in seconds of the reader's.
    private static let toldEvery: TimeInterval = 8

    private var women: Bool { category == .women }

    var body: some View {
        let board = HeldPointBoard(
            held.standings.rows.isEmpty ? Self.first(race, held: held, favorites: favorites) : held.standings,
            race: race, favorites: favorites)
        Section {
            if !board.main.isEmpty {
                StandingsBoard(
                    items: board.main, context: AnyHashable(board.point?.id), timed: board.timed,
                    folded: board.folded, tinted: Set(tints.keys), plan: plan
                ) { entry in
                    BoardAthleteLink(id: entry.athlete.athleteID, name: entry.athlete.name) {
                        // The form of the entry the board shows: under the reader's finger, it keeps its
                        // rows, and their forms with them, until it lifts.
                        if entry.isFolded {
                            folded(entry)
                        } else {
                            HeldPointLine(entry: entry, women: women)
                        }
                    }
                    .accessibilityIdentifier("standing")
                }
                .modifier(updating(while: true))
            }
        } header: {
            // The point held is in the bar under the list: the header names it too, where the rows are.
            if let point = board.point {
                Text(
                    "Standings · \(Text(timingPoint: point.kind, number: race.number(of: point), km: point.km))",
                    comment:
                        "Header of an interval start's standings being run, at the point the reader holds. The argument is the point: Shooting 2, 7.5 km, Finish."
                )
                .accessibilityIdentifier("held-point")
            }
        } footer: {
            if let updatedAt = race.updatedAt {
                Text("Updated at \(updatedAt, format: .dateTime.hour().minute().second())")
            }
        }
        if !board.aside.isEmpty {
            Section {
                StandingsBoard(
                    items: board.aside, context: "held-point-aside", folded: Set(board.aside.map(\.id))
                ) { entry in
                    BoardAthleteLink(id: entry.athlete.athleteID, name: entry.athlete.name) {
                        folded(entry)
                    }
                    .accessibilityIdentifier("out-of-race")
                }
                // No row on the board, everyone set aside: the standings still follow the race and the
                // point the reader picks, where their times may stand.
                .modifier(updating(while: board.main.isEmpty))
            } header: {
                Text(
                    "Out of the race",
                    comment: "Header of those out of a race being run, below the race order or the standings.")
            } footer: {
                Text(
                    "Unranked, as in the results.",
                    comment: "Under those out of a race being run: why they have no rank.")
            }
        }
    }

    /// What keeps the standings up to date while `active`: the race, the reader's favorites and the
    /// point held taken as they change, the next row folded set aside, the tints taken off. On one board
    /// at a time, the standings' or, with no row there, the one of those set aside: a list keeps a
    /// row's modifiers only while the row is there.
    private func updating(while active: Bool) -> Updating {
        Updating(
            trigger: active ? Trigger(race: race, favorites: favorites, picked: held.picked) : nil,
            asideAt: active ? held.standings.nextAside : nil, untintAt: active ? tints.values.min() : nil,
            update: { update(at: .now) }, setAside: setAside, untint: untint)
    }

    /// A row out of the race in a single line, with the point the athlete last passed.
    private func folded(_ entry: HeldPointEntry) -> RaceOrderFoldedLine {
        let athlete = entry.athlete
        return RaceOrderFoldedLine(
            nation: athlete.nation, name: athlete.shortName ?? athlete.name, highlighted: entry.highlighted,
            irm: athlete.irm ?? "", place: entry.last.map(\.text), women: women)
    }

    /// The standings as the reader first sees `race`, until the first update takes them.
    private static func first(_ race: LiveRace, held: HeldPoint, favorites: FavoriteSet) -> HeldPointStandings {
        var standings = HeldPointStandings()
        standings.update(race, holding: held.picked, at: .now, favorites: favorites)
        return standings
    }

    /// Takes the race as it is at `now`, by the reader's clock: the board plays the update as the kit
    /// has it, tints the rows newly timed, and VoiceOver hears what it tells.
    private func update(at now: Date) {
        let point = held.standings.point?.id
        let (before, update) = held.update(race, at: now, favorites: favorites)
        let after = held.standings.main.map(\.id)
        plan = StandingsBoardPlan(
            from: before, to: after, change: StandingsBoardPlan.Change(update.change), arrivals: update.arrivals)
        if held.standings.point?.id != point { tints = [:] }
        for id in update.timed { tints[id] = now + Self.tint }
        announce(update.summaries, at: now)
    }

    /// Once the reader has known a row out of the race ten seconds, sets it aside.
    private func setAside() async {
        guard let next = held.standings.nextAside else { return }
        try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        update(at: max(.now, next))
    }

    /// Takes the tint off the rows timed a moment ago.
    private func untint() async {
        guard let first = tints.values.min() else { return }
        try? await Task.sleep(for: .seconds(max(0, first.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        tints = tints.filter { $0.value > .now }
    }

    /// Tells VoiceOver what an update tells, each once and in turn: who the reader learns is out of the
    /// race, a later point with times, new times told in words.
    private func announce(_ summaries: [UpdateSummary], at now: Date) {
        var words: [AttributedString] = []
        for summary in summaries {
            switch summary {
            case .out(let ids):
                let rows = held.standings.rows.filter { ids.contains($0.id) }
                if let row = rows.first, let irm = row.standing.athlete.irm, rows.count == 1 {
                    let athlete = row.standing.athlete
                    words.append(
                        AttributedString(
                            localized: .outOfRaceNews(irm, name: athlete.shortName ?? athlete.name, women: women)))
                } else if !rows.isEmpty {
                    words.append(AttributedString(localized: .outOfRaceCount(rows.count, women: women)))
                }
            case .newPoint(let id):
                guard let point = race.points.first(where: { $0.id == id }) else { continue }
                words.append(AttributedString(localized: .newTimes(at: race.name(of: point))))
            case .timed(let count, let id, let silence, let standout):
                guard now.timeIntervalSince(toldAt) >= Self.toldEvery,
                    let point = race.points.first(where: { $0.id == id })
                else { continue }
                toldAt = now
                var told = AttributedString(
                    localized: .newTimes(count, at: race.name(of: point), after: silence))
                let row = standout.flatMap { standout in held.standings.rows.first { $0.id == standout.id } }
                if let row, let rank = row.rank {
                    let athlete = row.standing.athlete
                    told += AttributedString(". ")
                    told += AttributedString(localized: .ranked(athlete.shortName ?? athlete.name, rank: rank))
                }
                words.append(told)
            case .reordered:
                break
            }
        }
        for (index, var announcement) in words.enumerated() {
            // The first cuts what VoiceOver is saying, and a later announcement may cut it in turn; the
            // others wait for it.
            announcement.accessibilitySpeechAnnouncementPriority = index == 0 ? .default : .low
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    private struct Trigger: Equatable {
        let race: LiveRace
        let favorites: FavoriteSet
        let picked: LiveRace.Point.ID?
    }

    /// See `updating(while:)`: inactive, its values `nil`, it does nothing.
    private struct Updating: ViewModifier {
        let trigger: Trigger?
        let asideAt: Date?
        let untintAt: Date?
        let update: () -> Void
        let setAside: () async -> Void
        let untint: () async -> Void

        func body(content: Content) -> some View {
            content
                .onChange(of: trigger, initial: true) {
                    if trigger != nil { update() }
                }
                .task(id: asideAt) {
                    if asideAt != nil { await setAside() }
                }
                .task(id: untintAt) {
                    if untintAt != nil { await untint() }
                }
        }
    }
}

extension StandingsBoardPlan.Change {
    init(_ change: HeldPointStandings.Change) {
        switch change {
        case .still: self = .still
        case .slide: self = .slide
        case .told: self = .told
        }
    }
}

/// The standings at the point held as the board shows them: the rows in place, then below, those set
/// aside.
struct HeldPointBoard {
    let point: LiveRace.Point?
    let main: [HeldPointEntry]
    let aside: [HeldPointEntry]

    init(_ standings: HeldPointStandings, race: LiveRace, favorites: FavoriteSet) {
        point = standings.point
        let entries = standings.rows.map { HeldPointEntry($0, race: race, favorites: favorites) }
        main = entries.filter { $0.row.state != .aside }
        aside = entries.filter { $0.row.state == .aside }
    }

    /// The rows timed at the point.
    var timed: Set<String> { Set(main.filter { $0.row.state == .timed }.map(\.id)) }
    /// The rows out of the race folded in place.
    var folded: Set<String> { Set(main.filter(\.isFolded).map(\.id)) }
}

/// A row at the point held, everything it shows in one value: its words change in the same update as
/// its place.
struct HeldPointEntry: Identifiable, Equatable {
    /// The point an athlete last passed, as a row names it: "Shooting 2".
    struct Place: Equatable {
        let point: LiveRace.Point
        /// Its number among the race's points of its kind.
        let number: Int

        var text: Text { Text(timingPoint: point.kind, number: number, km: point.km) }
    }

    let row: HeldPointStandings.Row
    /// The point the athlete last passed, for a row not yet timed at the point held, or out of the race.
    let last: Place?
    /// The athlete's shootings so far, as the results write them, for a row not yet timed at the point
    /// held: "0+1".
    let shootings: String?
    /// When the athlete starts, while they have yet to.
    let starts: Date?
    let highlighted: Bool

    var id: String { row.id }
    var athlete: LiveRace.Athlete { row.standing.athlete }
    /// Whether the row shows folded into a single line, out of the race, as this entry has it.
    var isFolded: Bool { row.state == .folded }

    init(_ row: HeldPointStandings.Row, race: LiveRace, favorites: FavoriteSet) {
        self.row = row
        let athlete = row.standing.athlete
        let point = athlete.passings.last.flatMap { passing in race.points.first { $0.id == passing.point } }
        last = point.map { Place(point: $0, number: race.number(of: $0)) }
        shootings = point.flatMap { race.shootingSummary(of: athlete, at: $0) }
        starts =
            if let start = athlete.start, athlete.passings.isEmpty, start > race.updatedAt ?? .distantPast {
                start
            } else {
                nil
            }
        highlighted = favorites.contains(athlete)
    }
}

/// An athlete's row at the point held, in two lines each with its trailing part: the name and the time
/// there; the shootings before it and the gap. Not yet timed there, dimmed and unranked: the point last
/// passed with the shootings so far, or when the athlete starts. Out of the race but in place, the
/// status under the name. The rows keep their two lines whatever they tell, so that a row never changes
/// height as the athlete races on.
struct HeldPointLine: View {
    let entry: HeldPointEntry
    /// Whether the athlete is a woman, whom a status agrees with in French.
    let women: Bool
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    var body: some View {
        let athlete = entry.athlete
        let passing = entry.row.standing.passing
        let strong = passing != nil && athlete.irm == nil
        RowStack(spacing: 12) { columns in
            HStack(spacing: 12) {
                // Empty rather than absent without a rank, so that the flag and the name stay in their
                // column.
                Text(verbatim: entry.row.rank.map(String.init) ?? "")
                    .font(.headline.monospacedDigit())
                    .frame(width: rankWidth, alignment: .leading)
                    .accessibilityHidden(entry.row.rank == nil)
                NationMark(code: athlete.nation)
                    .opacity(strong ? 1 : 0.45)
            }
            VStack(alignment: .leading, spacing: 2) {
                RowName(name: athlete.shortName ?? athlete.name, highlighted: entry.highlighted)
                    .foregroundStyle(strong ? .primary : .secondary)
                detail
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: columns.trailingAlignment, spacing: 2) {
                blank(passing.map { Text($0.time.raceTime) })
                    .font(.subheadline.monospacedDigit())
                blank(entry.row.standing.gap.map { Text($0.raceGap) })
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Under the name: timed at the point, the shootings before it; else the point last passed and the
    /// shootings so far, "No time yet", or when the athlete starts. Out of the race, the status first.
    @ViewBuilder private var detail: some View {
        let shootings = entry.row.standing.passing == nil ? entry.shootings : entry.row.standing.shootings
        HStack(spacing: 6) {
            if let irm = entry.athlete.irm {
                OutOfRaceBadge(irm: irm, women: women)
            }
            if entry.row.standing.passing != nil {
                blank(shootings.map { Text($0) })
            } else if let last = entry.last {
                if let shootings {
                    Text("\(last.text) · \(shootings)")
                } else {
                    last.text
                }
            } else if let starts = entry.starts {
                Text(
                    "Starts at \(starts, format: .dateTime.hour().minute().second())",
                    comment: "In an interval start being run, when an athlete not yet started starts.")
            } else if entry.athlete.irm == nil {
                Text("No time yet", comment: "In a race being run, an athlete not yet timed at any point.")
            }
        }
    }

    /// `text`, or a line's room VoiceOver skips.
    @ViewBuilder private func blank(_ text: Text?) -> some View {
        if let text {
            text
        } else {
            Text(verbatim: " ")
                .accessibilityHidden(true)
        }
    }
}

extension LiveRace {
    /// A point's name in words, as `Text(timingPoint:number:km:)` shows it: "Shooting 2", "7.5 km",
    /// "Finish".
    func name(of point: Point) -> String {
        switch point.kind {
        case .split:
            if let km = point.km {
                Measurement(value: km, unit: UnitLength.kilometers).formatted(
                    .measurement(
                        width: .abbreviated, usage: .asProvided,
                        numberFormatStyle: .number.precision(.fractionLength(0...1))))
            } else {
                String(localized: "Split \(number(of: point))")
            }
        case .shooting:
            String(localized: "Shooting \(number(of: point))")
        case .finish:
            String(localized: "Finish")
        }
    }
}

extension LocalizedStringResource {
    /// What VoiceOver says as a point later than the one held gets its first times: "New times:
    /// Shooting 2".
    static func newTimes(at point: String) -> LocalizedStringResource {
        LocalizedStringResource(
            "New times: \(point)",
            comment:
                "VoiceOver, as a point later than the one an interval start's standings hold gets its first times. The argument is the point: Shooting 2, 7.5 km, Finish."
        )
    }

    /// What VoiceOver says of new times at the point held told in words: "Shooting 2: 4 new times", "in
    /// 30 seconds" after a silence of the feed. In `locale`'s language.
    static func newTimes(_ count: Int, at point: String, after silence: TimeInterval?, locale: Locale = .current)
        -> LocalizedStringResource
    {
        var times = LocalizedStringResource(
            "\(count) new times",
            comment: "VoiceOver, as new times at the point held move more rows than the eye follows: how many.")
        times.locale = locale
        let counted = String(localized: times)
        var resource: LocalizedStringResource
        if let silence {
            let spoken = Duration.seconds(silence.rounded()).formatted(
                .units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
            resource = LocalizedStringResource(
                "\(point): \(counted) in \(spoken)",
                comment:
                    "VoiceOver, as new times at the point held move more rows than the eye follows, after the feed said nothing a while. The arguments are the point, how many new times, and how long the feed said nothing: Shooting 2, 4 new times, 30 seconds."
            )
        } else {
            resource = LocalizedStringResource(
                "\(point): \(counted)",
                comment:
                    "VoiceOver, as new times at the point held move more rows than the eye follows. The arguments are the point and how many new times: Shooting 2, 4 new times."
            )
        }
        resource.locale = locale
        return resource
    }

    /// Who VoiceOver names after new times told in words, and their rank at the point: "BØ J., rank 1".
    static func ranked(_ name: String, rank: Int) -> LocalizedStringResource {
        LocalizedStringResource(
            "\(name), rank \(rank)",
            comment:
                "VoiceOver, after new times told in words: the favourite among them, else the best placed, and their rank at the point."
        )
    }
}
