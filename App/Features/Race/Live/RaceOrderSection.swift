import BiathlonKit
import SwiftUI

/// A pursuit or a mass start as it is run, in race order (`LiveRaceOrder`): the furthest along first,
/// each row ranked by its place among those still ranked, numbered without gaps, and telling the
/// point it last passed with its time and gap there. One card whose rows slide to their new places
/// (`StandingsBoard`): no point to pick, each row standing at its own.
///
/// Those out of the race stay at their last point, unranked, their status where the time was: those
/// who pass on go ahead of them. The lapped keep that place. The others fold in place into a single
/// line as the reader learns they are out, then, once the reader has known it ten seconds
/// (`OutOfRaceLedger`), leave the race order for a card below it, "Out of the race", in race order as
/// the results list them. A row folds or leaves on its own, once the rows an update slides are in
/// their places. VoiceOver hears each batch out of the race once, as the reader learns it, never as
/// the rows move. An update that moves more than the eye follows, the board fades into, and the
/// navigation bar's subtitle says what it did (`LiveSubtitle`). A relay, whose teams' rows are still
/// to come, has none of this.
///
/// The athlete the screen is locked on (`LiveLock`), else the best placed of the reader's favourites, is
/// kept in view: their row tells `sight` where it stands, for the bar that stands in for it while it is
/// off screen. The race order stays as it is for the athlete locked on: their row is only marked.
struct RaceOrderSection: View {
    let race: LiveRace
    let favorites: FavoriteSet
    /// Whose race it is, which a status agrees with in French: « Doublée » in a women's race.
    let category: RaceCategory?
    let sight: FavoriteSight
    /// In a replay, the reader's jumps through the race the race is as of (`ReplaySession.jumps`): at
    /// another, the board shows the race anew, at once, as on its first update, those out of the race
    /// already set aside.
    var jumps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(LiveSubtitle.self) private var subtitle: LiveSubtitle?
    @Environment(\.liveLock) private var lock
    /// The reader's jumps the board shows the race as of: its context, which changes with the rows
    /// taken after a jump, never before them.
    @State private var shownJumps = 0
    /// Since when the reader knows each row is out of the race, by the reader's clock.
    @State private var ledger = OutOfRaceLedger()
    /// The updates told in words a few seconds apart, which the subtitle tells as one.
    @State private var burst = SummaryBurst()
    /// The rows as the board shows them, from the first update on.
    @State private var shown: RaceOrderBoard?
    /// When the next row folded leaves the race order, for the board to update then.
    @State private var nextAside: Date?
    /// Until when the rows the last update moved slide to their places.
    @State private var slidingUntil = Date.distantPast
    /// Since when a row out of the race waits for the others' slide to fold or leave.
    @State private var waitingSince: Date?
    /// The updates so far: one put off plays only if no other came meanwhile.
    @State private var updates = 0

    /// The longest a row waits for the others' slides to fold or leave, should updates follow each
    /// other closely: then it moves with them.
    private static let longestWait: TimeInterval = 2

    private var women: Bool { category == .women }

    var body: some View {
        let board = shown ?? RaceOrderBoard(race: race, favorites: favorites)
        let favorite = Self.kept(in: board.rows, race: race, favorites: favorites, locked: lock?.bib)
        Section {
            if !board.main.isEmpty {
                StandingsBoard(items: board.main, context: "race-order-\(shownJumps)", folded: board.folded, told: tell)
                {
                    entry in
                    BoardAthleteLink(bib: entry.id, id: entry.athleteID, name: entry.name) {
                        if entry.row.isFolded {
                            RaceOrderFoldedLine(entry: entry, women: women)
                        } else {
                            RaceOrderLine(entry: entry, women: women)
                        }
                    }
                    .accessibilityIdentifier("race-order")
                    .favoriteRow(tracked: entry.id == favorite, sight: sight)
                }
                .onChange(of: Trigger(race: race, favorites: favorites, locked: lock?.bib, jumps: jumps), initial: true)
                {
                    update(at: .now)
                }
                .task(id: nextAside) { await setAside() }
                .id(FavoritePin.Board.main.id)
            }
        } header: {
            Text(
                "Race order",
                comment: "Header of a pursuit or a mass start being run, everyone in the order they race in.")
        } footer: {
            if let updatedAt = race.updatedAt {
                Text("Updated at \(updatedAt, format: .dateTime.hour().minute().second())")
            }
        }
        if !board.aside.isEmpty {
            Section {
                StandingsBoard(
                    items: board.aside, context: "race-order-aside-\(shownJumps)", folded: Set(board.aside.map(\.id))
                ) { entry in
                    BoardAthleteLink(bib: entry.id, id: entry.athleteID, name: entry.name) {
                        RaceOrderFoldedLine(entry: entry, women: women)
                    }
                    .accessibilityIdentifier("out-of-race")
                    .favoriteRow(tracked: entry.id == favorite, sight: sight)
                }
                .id(FavoritePin.Board.aside.id)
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

    /// Takes the race as it is at `now`, by the reader's clock: notes who the reader learns is out of
    /// the race and tells it, then shows the rows. A row that folds or leaves while others slide keeps
    /// its place and its look until they are in theirs.
    private func update(at now: Date) {
        updates += 1
        if jumps != shownJumps {
            // A jump of the reader's: the race anew, as the reader first sees it.
            shownJumps = jumps
            ledger = OutOfRaceLedger()
            burst = SummaryBurst()
            shown = nil
            slidingUntil = .distantPast
            waitingSince = nil
        }
        let order = LiveRaceOrder(race, relay: false)
        let told = ledger.note(order, at: now)
        var board = order.board(ledger, at: now)
        if let shown {
            let outs = board.outChanges(from: shown.rows)
            let others = StandingsMove(
                from: shown.rows.main.map(\.id).filter { !outs.contains($0) },
                to: board.main.map(\.id).filter { !outs.contains($0) })
            // Told in words, the board fades whole: nothing slides.
            if !others.moved.isEmpty, !others.isToldInWords {
                slidingUntil = now + StandingsBoardSlide.duration
            }
            let waited = waitingSince.map { now.timeIntervalSince($0) } ?? 0
            if !outs.isEmpty, !reduceMotion, now < slidingUntil, waited < Self.longestWait {
                waitingSince = waitingSince ?? now
                board = board.keeping(outs, as: shown.rows)
                let update = updates
                let wait = slidingUntil.timeIntervalSince(now)
                Task {
                    try? await Task.sleep(for: .seconds(wait))
                    guard updates == update else { return }
                    self.update(at: .now)
                }
            } else {
                waitingSince = nil
            }
        }
        shown = RaceOrderBoard(board, race: race, favorites: favorites)
        sight.keep(FavoritePin.best(in: board, of: race, favorites: favorites, locked: lock?.bib, women: women))
        nextAside =
            order.rows.filter { $0.isFolded && !ledger.graceIsOver(for: $0.id, at: now) }
            .compactMap { ledger.seen[$0.id] }.min()
            .map { $0 + OutOfRaceLedger.grace }
        announce(told, in: order)
    }

    /// Once the reader has known a row out of the race ten seconds, sets it aside.
    private func setAside() async {
        guard let nextAside else { return }
        try? await Task.sleep(for: .seconds(max(0, nextAside.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        update(at: max(.now, nextAside))
    }

    /// The board faded to its new order rather than slid: the subtitle says what changed, since the
    /// first of the updates told a few seconds apart (`SummaryBurst`). Passing a row out of the race
    /// gains no place.
    private func tell(_ told: StandingsBoardTold) {
        guard let subtitle, let shown else { return }
        let rows = shown.rows.main
        let out = Set(rows.filter { $0.irm != nil }.map(\.id))
        let move = burst.tell(
            from: told.from.filter { !out.contains($0) }, to: told.to.filter { !out.contains($0) }, at: .now)
        let points = Dictionary(rows.compactMap { row in row.point.map { (row.id, $0.id) } }) { first, _ in first }
        let summary = UpdateSummary(
            told: move, lastPoints: points, favorite: shown.main.first(where: \.highlighted)?.id,
            silence: subtitle.silence)
        let names = Dictionary(shown.main.map { ($0.id, $0.shortName ?? $0.name) }) { first, _ in first }
        if let words = LiveSubtitle.Words(summary, in: race, names: names) {
            subtitle.tell(words, at: .now)
        }
    }

    /// Tells VoiceOver who the reader learns is out of the race, once for the batch: "DUVERNAY L. did
    /// not finish", or "2 athletes out of the race".
    private func announce(_ told: [String], in order: LiveRaceOrder) {
        guard let first = told.first else { return }
        let athlete = race.athletes.first { $0.bib == first }
        let irm = order.rows.first { $0.id == first }?.irm
        let words: LocalizedStringResource =
            if told.count == 1, let athlete, let irm {
                .outOfRaceNews(irm, name: athlete.shortName ?? athlete.name, women: women)
            } else {
                .outOfRaceCount(told.count, women: women)
            }
        var announcement = AttributedString(localized: words)
        // It cuts what VoiceOver is saying, and a later announcement may cut it in turn.
        announcement.accessibilitySpeechAnnouncementPriority = .default
        AccessibilityNotification.Announcement(announcement).post()
    }

    /// The row kept in view on `board`, by its id: the athlete `locked` on's, else the best placed
    /// favourite's.
    private static func kept(
        in board: LiveRaceOrder.Board, race: LiveRace, favorites: FavoriteSet, locked: String?
    ) -> String? {
        if let locked, (board.main + board.aside).contains(where: { $0.id == locked }) { return locked }
        return board.favorite(in: race, favorites: favorites)?.id
    }

    private struct Trigger: Equatable {
        let race: LiveRace
        let favorites: FavoriteSet
        let locked: String?
        let jumps: Int
    }
}

/// The race order as the board shows it: the rows in the race and those out of it still in place,
/// then, below, those set aside.
struct RaceOrderBoard: Equatable {
    let rows: LiveRaceOrder.Board
    let main: [RaceOrderEntry]
    let aside: [RaceOrderEntry]

    /// `rows`, as `race` tells them.
    init(_ rows: LiveRaceOrder.Board, race: LiveRace, favorites: FavoriteSet) {
        self.rows = rows
        main = RaceOrderEntry.entries(rows.main, of: race, favorites: favorites)
        aside = RaceOrderEntry.entries(rows.aside, of: race, favorites: favorites)
    }

    /// The board as the reader first sees `race`: those out of the race already are set aside, but the
    /// lapped, who keep their place.
    init(race: LiveRace, favorites: FavoriteSet) {
        let order = LiveRaceOrder(race, relay: false)
        var ledger = OutOfRaceLedger()
        ledger.note(order, at: .now)
        self.init(order.board(ledger, at: .now), race: race, favorites: favorites)
    }

    /// The rows folded in the race order.
    var folded: Set<String> { Set(rows.main.filter(\.isFolded).map(\.id)) }
}

/// A row of the race order, everything it shows in one value: its words change in the same update as
/// its place.
struct RaceOrderEntry: Identifiable, Equatable {
    let row: LiveRaceOrder.Row
    let athleteID: String?
    /// The athlete's full name, the athlete's screen's title until it loads.
    let name: String
    let shortName: String?
    let nation: String?
    /// The point's number among the race's points of its kind: "Shooting 3".
    let number: Int?
    /// The shootings before the point, as the results write them: "0+1+0".
    let shootings: String?
    /// The athlete's latest shooting, which the row shows while they are on the range.
    let shooting: RowShooting?
    let highlighted: Bool

    var id: String { row.id }

    /// The athletes of `rows`, in their order, as `race` tells them.
    static func entries(_ rows: [LiveRaceOrder.Row], of race: LiveRace, favorites: FavoriteSet) -> [RaceOrderEntry] {
        let athletes = Dictionary(race.athletes.map { ($0.bib, $0) }) { first, _ in first }
        return rows.compactMap { row in
            guard let athlete = athletes[row.id] else { return nil }
            return RaceOrderEntry(
                row: row, athleteID: athlete.athleteID, name: athlete.name, shortName: athlete.shortName,
                nation: athlete.nation, number: row.point.map(race.number(of:)),
                shootings: row.point.flatMap { race.shootingSummary(of: athlete, at: $0) },
                shooting: RowShooting(athlete: athlete), highlighted: favorites.contains(athlete))
        }
    }
}

/// An athlete's row in the race order, in three lines each with its trailing part: the name and the
/// time at the last point passed; that point and the gap there; the shootings so far, which give way to
/// the shooting under way while the athlete is on the range, the shots as they fall
/// (`RowShootingDetail`). Out of the race, dimmed and unranked, the status where the time was. The rows
/// keep their three lines whatever they tell, so that a row never changes height as the athlete races
/// on.
struct RaceOrderLine: View {
    let entry: RaceOrderEntry
    /// Whether the athlete is a woman, whom a status agrees with in French.
    let women: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    var body: some View {
        let row = entry.row
        let out = row.irm
        RowStack(spacing: 12) { _ in
            HStack(spacing: 12) {
                // Empty rather than absent without a rank, so that the flag and the name stay in their
                // column.
                Text(verbatim: row.rank.map(String.init) ?? "")
                    .font(.headline.monospacedDigit())
                    .frame(width: rankWidth, alignment: .leading)
                    .accessibilityHidden(row.rank == nil)
                NationMark(code: entry.nation)
                    .opacity(out == nil ? 1 : 0.45)
            }
            VStack(alignment: .leading, spacing: 2) {
                line {
                    RowName(name: entry.shortName ?? entry.name, highlighted: entry.highlighted)
                        .foregroundStyle(out == nil ? .primary : .secondary)
                } trailing: {
                    if let out {
                        OutOfRaceBadge(irm: out, women: women)
                    } else if let passing = row.passing {
                        Text(passing.time.raceTime)
                            .font(.subheadline.monospacedDigit())
                    }
                }
                Group {
                    line {
                        place
                    } trailing: {
                        if let gap {
                            Text(gap)
                        }
                    }
                    RowShootingDetail(shooting: entry.shooting) {
                        if let shootings = entry.shootings {
                            Text(shootings)
                        } else {
                            // Holds the line's room, which the first shooting takes.
                            Text(verbatim: " ")
                                .accessibilityHidden(true)
                        }
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The point last passed, "Shooting 3", "7.5 km", "Finish"; before the first, none yet.
    @ViewBuilder private var place: some View {
        if let point = entry.row.point, let number = entry.number {
            Text(timingPoint: point.kind, number: number, km: point.km)
        } else if entry.row.irm == nil {
            Text("No time yet", comment: "In a race being run, an athlete not yet timed at any point.")
        } else {
            Text(verbatim: " ")
                .accessibilityHidden(true)
        }
    }

    /// The gap to the first at the point; out of the race, the time there for the first, the status
    /// taking the time's place.
    private var gap: String? {
        guard let passing = entry.row.passing else { return nil }
        if passing.behind > .zero { return passing.behind.raceGap }
        return entry.row.irm == nil ? nil : passing.time.raceTime
    }

    /// A line of the row, its trailing part at its end; at the accessibility sizes, under it, within
    /// the row's width.
    private func line(@ViewBuilder _ leading: () -> some View, @ViewBuilder trailing: () -> some View)
        -> some View
    {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout =
            stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            leading()
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize(horizontal: !stacked, vertical: true)
        }
    }
}

/// An athlete out of the race folded into a single line: the flag and the name, past a rank's room so
/// that they stay in their column, then the status and the point last passed. The name whole rather
/// than the point, which only VoiceOver then tells. At the accessibility sizes, the flag at the row's
/// edge, the name on as many lines as it needs, the status and the point under it. In the race order,
/// or at an interval start's point held.
struct RaceOrderFoldedLine: View {
    let nation: String?
    let name: String
    let highlighted: Bool
    /// Why the athlete is out of the race, as the IBU codes it: "DNF".
    let irm: String
    /// The point last passed, "Shooting 3"; none before the first.
    let place: Text?
    /// Whether the athlete is a woman, whom a status agrees with in French.
    let women: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    init(nation: String?, name: String, highlighted: Bool, irm: String, place: Text?, women: Bool) {
        self.nation = nation
        self.name = name
        self.highlighted = highlighted
        self.irm = irm
        self.place = place
        self.women = women
    }

    /// A row of the race order.
    init(entry: RaceOrderEntry, women: Bool) {
        let point = entry.row.point
        self.init(
            nation: entry.nation, name: entry.shortName ?? entry.name, highlighted: entry.highlighted,
            irm: entry.row.irm ?? "",
            place: point.flatMap { point in
                entry.number.map { Text(timingPoint: point.kind, number: $0, km: point.km) }
            }, women: women)
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            line(.stacked, place: true)
        } else {
            // The first whose name shows whole, on one line.
            ViewThatFits(in: .horizontal) {
                line(.sideBySide, place: true)
                line(.sideBySide, place: false)
                    .accessibilityLabel { label in
                        label
                        if let place { place }
                    }
            }
        }
    }

    private func line(_ columns: RowColumns, place shown: Bool) -> some View {
        let layout = columns.layout(spacing: 12)
        return layout {
            HStack(spacing: 12) {
                if columns == .sideBySide {
                    Color.clear
                        .frame(width: rankWidth, height: 1)
                        .accessibilityHidden(true)
                }
                NationMark(code: nation)
                    .opacity(0.45)
                RowName(name: name, highlighted: highlighted)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(columns == .sideBySide ? 1 : nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                OutOfRaceBadge(irm: irm, women: women)
                if shown, let place {
                    place
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Why an athlete is out of the race, in a capsule tinted red, orange for the lapped, whose race simply
/// ended there: the words tell it, the tint only adds to it.
struct OutOfRaceBadge: View {
    let irm: String
    let women: Bool

    var body: some View {
        Group {
            if let status = LocalizedStringResource.outOfRace(irm, women: women) {
                Text(status)
            } else {
                Text(verbatim: irm)
            }
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background((irm == "LAP" ? Color.orange : .red).opacity(0.2), in: .capsule)
    }
}

extension LocalizedStringResource {
    /// Why an athlete is out of the race, as the IBU codes it (DNF, LAP…), in words: "Did not finish",
    /// "Lapped", agreeing with a woman where the language needs it, as « Doublée » in French. `nil` for
    /// a code the IBU rarely gives, which reads as is.
    static func outOfRace(_ irm: String, women: Bool) -> LocalizedStringResource? {
        switch irm {
        case "DNF":
            LocalizedStringResource(
                "Did not finish", comment: "The status of an athlete who gave up during a race being run.")
        case "LAP" where women:
            LocalizedStringResource(
                "lapped.woman", defaultValue: "Lapped",
                comment: "The status of a woman lapped by the leader, and so out of a pursuit being run.")
        case "LAP":
            LocalizedStringResource(
                "Lapped", comment: "The status of an athlete lapped by the leader, and so out of a pursuit being run.")
        case "DSQ" where women:
            LocalizedStringResource(
                "disqualified.woman", defaultValue: "Disqualified",
                comment: "The status of a woman disqualified from a race being run.")
        case "DSQ":
            LocalizedStringResource(
                "Disqualified", comment: "The status of an athlete disqualified from a race being run.")
        case "DNS" where women:
            LocalizedStringResource(
                "didNotStart.woman", defaultValue: "Did not start",
                comment: "The status of a woman on the start list of a race being run who didn't start.")
        case "DNS":
            LocalizedStringResource(
                "Did not start",
                comment: "The status of an athlete on the start list of a race being run who didn't start.")
        default: nil
        }
    }

    /// What VoiceOver says as the reader learns `name` is out of the race for `irm`: "DUVERNAY L. did
    /// not finish", agreeing with a woman where the language needs it, as « est doublée » in French.
    static func outOfRaceNews(_ irm: String, name: String, women: Bool) -> LocalizedStringResource {
        switch irm {
        case "DNF":
            LocalizedStringResource(
                "\(name) did not finish",
                comment: "VoiceOver, as an athlete gives up during a race being run. The argument is the athlete.")
        case "LAP" where women:
            LocalizedStringResource(
                "isLapped.woman", defaultValue: "\(name) is lapped",
                comment: "VoiceOver, as the leader laps a woman, out of a pursuit being run. The argument is her name.")
        case "LAP":
            LocalizedStringResource(
                "\(name) is lapped",
                comment:
                    "VoiceOver, as the leader laps an athlete, out of a pursuit being run. The argument is the athlete."
            )
        case "DSQ" where women:
            LocalizedStringResource(
                "isDisqualified.woman", defaultValue: "\(name) is disqualified",
                comment: "VoiceOver, as a woman is disqualified from a race being run. The argument is her name.")
        case "DSQ":
            LocalizedStringResource(
                "\(name) is disqualified",
                comment: "VoiceOver, as an athlete is disqualified from a race being run. The argument is the athlete.")
        case "DNS":
            LocalizedStringResource(
                "\(name) did not start",
                comment:
                    "VoiceOver, as an athlete on the start list of a race being run is told not to have started. The argument is the athlete."
            )
        default:
            LocalizedStringResource(
                "\(name) is out of the race",
                comment:
                    "VoiceOver, as an athlete leaves a race being run for a reason the app doesn't name. The argument is the athlete."
            )
        }
    }

    /// What VoiceOver says as the reader learns `count` athletes are out of the race at once: "2
    /// athletes out of the race", « Athletinnen » in a German women's race.
    static func outOfRaceCount(_ count: Int, women: Bool) -> LocalizedStringResource {
        if women {
            LocalizedStringResource(
                "athletesOut.women", defaultValue: "\(count) athletes out of the race",
                comment: "VoiceOver, as several women leave a race being run at once. The argument is how many.")
        } else {
            LocalizedStringResource(
                "\(count) athletes out of the race",
                comment: "VoiceOver, as several athletes leave a race being run at once. The argument is how many.")
        }
    }
}
