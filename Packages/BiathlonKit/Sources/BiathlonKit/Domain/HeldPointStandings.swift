import Foundation

/// An interval start's standings at the point the reader holds, a sprint's or an individual's, as the
/// live screen's board shows them from one update to the next. Only the reader changes the point: once
/// a later one has times, the board offers it.
///
/// Those timed at the point come first, by rank there. Those not yet timed keep their row below them,
/// in start order, until they pass it: a new time lands as a row moving to its place, never as a row
/// coming from nowhere. A row out of the race stays in place, folded, for `OutOfRaceLedger.grace`,
/// then moves aside below the standings; but a row timed at the point, whose time there stands, and a
/// lapped one keep their place.
public struct HeldPointStandings: Hashable, Sendable {
    public struct Row: Hashable, Sendable, Identifiable {
        /// The board's id: the bib, then `#n` once the row has arrived from afar `n` times at the point
        /// held, so that the board takes it for a new row, which fades into its place.
        public let id: String
        /// The athlete, their passing at the point, `nil` until timed there, and their shootings before it.
        public let standing: LiveRace.Standing
        public let state: State

        public var bib: String { standing.athlete.bib }
        /// The rank shown: the rank at the point, `nil` until timed there. Out of the race since, a row
        /// keeps it.
        public var rank: Int? { standing.passing?.rank }
    }

    public enum State: Hashable, Sendable {
        /// Timed at the point, by rank there.
        case timed
        /// Not yet timed at the point, below those who are, in start order. The lapped stay so.
        case untimed
        /// Out of the race and not timed at the point: in place among those not yet timed, for the
        /// ledger's grace.
        case folded
        /// Out of the race, set aside below the standings, in start order.
        case aside
    }

    /// The latest point anyone has passed, when it is past the point held: the board offers to hold it
    /// until the reader does, « nouveaux temps au km 8,9 ». It follows the race to the points further on.
    public struct Offer: Hashable, Sendable {
        public let point: LiveRace.Point
        /// How many are timed there.
        public let count: Int
    }

    /// How the board shows an update.
    public enum Change: Hashable, Sendable {
        /// In place at once: the first update, another point held, the race back in time as a replay
        /// seeks, or no row's place changed.
        case still
        /// Each row moved slides to its place at once, each of `arrivals` fading into its own.
        case slide
        /// The board fades to its new order, `summaries` saying what happened: new times that move more
        /// than the eye follows, after a silence of the feed, or even once the rows from afar arrived.
        case told
    }

    /// What an update did.
    public struct Update: Hashable, Sendable {
        public let change: Change
        /// From the board's ids before to its ids after, the standings without those set aside. Nothing
        /// moves on a jump: the first update, another point held, or the race back in time.
        public let move: StandingsMove
        /// The rows arriving from afar, by their new ids, from the top: newly timed, each lands more than
        /// `StandingsMove.longestSlide` places from its row. Only on `slide`.
        public let arrivals: [String]
        /// The rows newly timed at the point, from the top, for the board to tint a moment.
        public let timed: [String]
        /// New times told in words, rows the reader learns are out of the race, a later point with times.
        public let summaries: [UpdateSummary]
    }

    /// The point held, `nil` while the race has none.
    public private(set) var point: LiveRace.Point?
    /// The standings, then those set aside below them.
    public private(set) var rows: [Row] = []
    public private(set) var offer: Offer?
    /// When the next row folded moves aside, for the board to update then.
    public private(set) var nextAside: Date?

    private var ledger = OutOfRaceLedger()
    /// How many times each row has arrived from afar at the point held, by bib.
    private var arrived: [String: Int] = [:]
    /// The race's `updatedAt` at the last update, and whether there was one.
    private var updatedAt: Date?
    private var started = false

    public init() {}

    /// The standings on the board, those set aside excepted.
    public var main: [Row] { rows.filter { $0.state != .aside } }

    /// Takes `race` at `date`, by the reader's clock, which dates the rows out of the race. `point` is
    /// the point the reader holds; `nil` keeps the one held before, at first the latest point anyone
    /// has passed. A summary names the best placed of `favorites` among the new times. The feed's
    /// silence is the race's own, from one `updatedAt` to the next.
    @discardableResult
    public mutating func update(
        _ race: LiveRace, holding point: LiveRace.Point.ID? = nil, at date: Date,
        favorites: FavoriteSet = FavoriteSet(athleteIDs: [], nations: [])
    ) -> Update {
        let id = point ?? self.point?.id
        let held = race.points.first { $0.id == id } ?? race.latestPoint ?? race.points.first
        let back = race.updatedAt.flatMap { new in updatedAt.map { new < $0 } } ?? false
        let jumped = !started || held?.id != self.point?.id || back
        let silence = race.updatedAt.flatMap { new in updatedAt.map { new.timeIntervalSince($0) } } ?? 0
        let out = race.athletes.filter { $0.irm != nil }.map(\.bib)
        let outs = race.athletes.isEmpty ? [] : Set(ledger.note(out: out, at: date))
        if jumped { arrived = [:] }
        let entries = Self.entries(race, at: held, ledger: ledger, date: date)
        func board(_ arrived: [String: Int]) -> [Row] {
            entries.map { Row(id: Self.id(of: $0.bib, arrived), standing: $0.standing, state: $0.state) }
        }
        let before = main.map(\.id)
        var rows = board(arrived)
        var after = rows.filter { $0.state != .aside }.map(\.id)
        let wasTimed = Set(self.rows.filter { $0.state == .timed }.map(\.bib))
        let newly = jumped ? [] : Set(rows.filter { $0.state == .timed && !wasTimed.contains($0.bib) }.map(\.bib))
        var move = StandingsMove(from: jumped ? after : before, to: after)
        var change: Change = jumped || before == after ? .still : .slide
        var arrivals: [String] = []
        var summaries: [UpdateSummary] = []
        if change == .slide, let held {
            // Only a row newly timed arrives from afar: a time once given stands. Its arrivals counted,
            // the rows from afar fading into their places, an update that still moves more than the eye
            // follows, as a batch of new times pushing a row farther than the rows on screen, is told in
            // words; so is one after a silence of the feed. Told, the board fades whole: no row arrives.
            var landing = arrived
            let far = Set(move.arrivals(timed: Set(rows.filter { newly.contains($0.bib) }.map(\.id))))
            let bibs = Set(rows.filter { far.contains($0.id) }.map(\.bib))
            for bib in bibs { landing[bib, default: 0] += 1 }
            let landed = board(landing)
            let slide = StandingsMove(from: before, to: landed.filter { $0.state != .aside }.map(\.id))
            let silent = silence >= UpdateSummary.silent && move.isToldInWords
            if !newly.isEmpty, silent || slide.isToldInWords {
                change = .told
                let timed = rows.filter { newly.contains($0.bib) }
                let favorite = timed.first { favorites.contains($0.standing.athlete) }
                summaries.append(
                    UpdateSummary(
                        timed: Set(timed.map(\.id)), at: held.id, order: after, favorite: favorite?.id,
                        silence: silence))
            } else {
                arrived = landing
                rows = landed
                after = rows.filter { $0.state != .aside }.map(\.id)
                arrivals = rows.filter { bibs.contains($0.bib) }.map(\.id)
                move = slide
            }
        }
        if !outs.isEmpty {
            summaries.append(.out(rows.filter { outs.contains($0.bib) }.map(\.id)))
        }
        let offer = held.flatMap { Self.offer(in: race, past: $0) }
        if !jumped, let offer, offer.point.id != self.offer?.point.id {
            summaries.append(.newPoint(offer.point.id))
        }
        self.point = held
        self.rows = rows
        self.offer = offer
        nextAside = rows.filter { $0.state == .folded }.compactMap { ledger.seen[$0.bib] }.min()
            .map { $0 + OutOfRaceLedger.grace }
        updatedAt = race.updatedAt
        started = true
        let timed = rows.filter { newly.contains($0.bib) }.map(\.id)
        return Update(change: change, move: move, arrivals: arrivals, timed: timed, summaries: summaries)
    }

    /// Everyone at `point`, by bib, in the board's order: those timed there by rank, then time; then the
    /// others in start order; then those set aside, in start order. Start order is by start time, which
    /// every athlete of an interval start has, then by bib: never the order of `race.athletes`, which is
    /// the results' when they told the race first.
    private static func entries(_ race: LiveRace, at point: LiveRace.Point?, ledger: OutOfRaceLedger, date: Date)
        -> [Row]
    {
        let keyed = race.athletes.map { athlete in
            let passing = point.flatMap { athlete.passing(at: $0) }
            let state: State =
                if passing != nil {
                    .timed
                } else if let irm = athlete.irm, !LiveRaceOrder.keepsPlace(irm) {
                    ledger.graceIsOver(for: athlete.bib, at: date) ? .aside : .folded
                } else {
                    .untimed
                }
            let group = state == .timed ? 0 : state == .aside ? 2 : 1
            let shootings = point.flatMap { race.shootingSummary(of: athlete, at: $0) }
            let standing = LiveRace.Standing(athlete: athlete, passing: passing, shootings: shootings)
            let row = Row(id: athlete.bib, standing: standing, state: state)
            let start = athlete.start ?? .distantFuture
            let key = (group, passing?.rank ?? 0, passing?.time ?? .zero, start, Int(athlete.bib) ?? .max, athlete.bib)
            return (key: key, row: row)
        }
        return keyed.sorted { $0.key < $1.key }.map(\.row)
    }

    private static func id(of bib: String, _ arrived: [String: Int]) -> String {
        arrived[bib].map { "\(bib)#\($0)" } ?? bib
    }

    /// The latest point anyone has passed, if past `held`, and how many are timed there.
    private static func offer(in race: LiveRace, past held: LiveRace.Point) -> Offer? {
        guard let latest = race.latestPoint, let latestIndex = race.points.firstIndex(of: latest),
            let heldIndex = race.points.firstIndex(of: held), latestIndex > heldIndex
        else { return nil }
        return Offer(point: latest, count: race.athletes.count { $0.passing(at: latest) != nil })
    }
}
