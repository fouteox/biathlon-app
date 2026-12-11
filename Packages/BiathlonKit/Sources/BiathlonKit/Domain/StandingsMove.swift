import Foundation

/// One update of a board, from the order of rows it showed to the next: the rows it takes out of
/// their place and puts back elsewhere, those that make room, and how far each travels. Rows are ids,
/// so that a race order and the standings at a point held feed it alike. Leave out the rows out of the
/// race: passing one gains no place.
public struct StandingsMove: Hashable, Sendable {
    public enum Direction: Hashable, Sendable {
        case up, down
    }

    /// The rows taken out of their place and put back elsewhere, from the top of the new order: those
    /// out of the longest run that keeps its order. Of the runs as long, the one that leaves most rows
    /// where they were, then the one whose rows travel least, so that the rows said to move are those
    /// that travel. A row new to the board, or at the place it had, is none of them.
    public let moved: [String]
    /// The places each row moved gained, positive, or lost, negative: one for each.
    public let places: [String: Int]
    /// The places every row whose place changed gained or lost, those passed included.
    public let shifts: [String: Int]
    /// The rows new to the board, from the top of the new order: with no place to slide from, each
    /// comes in at its own. At a point held whose list has only the rows timed there, as
    /// `LiveRace.standings(at:)` gives it, a row newly timed is one of them.
    public let added: [String]
    /// The first row after the update, when another was first before.
    public let leader: String?
    /// The new order, for `arrivals(timed:)`.
    private let order: [String]

    /// The most rows an update sets sliding: under the four or so objects the eye tracks at once, since
    /// the rows look alike and pass close and fast (Pylyshyn & Storm 1988; Alvarez & Franconeri 2007).
    public static let mostMoved = 3
    /// The farthest a row slides, the rows an iPhone shows under the folded track: a row that travels
    /// farther leaves the screen on one side and comes in on the other.
    public static let longestSlide = 5

    public init(from old: [String], to new: [String]) {
        let before = Self.positions(old)
        let after = Self.positions(new)
        let kept = Self.longestRun(old.enumerated().compactMap { from, id in after[id].map { (from, $0) } })
        var moved: [String] = []
        var places: [String: Int] = [:]
        var shifts: [String: Int] = [:]
        var added: [String] = []
        for (index, id) in new.enumerated() {
            guard let from = before[id] else {
                added.append(id)
                continue
            }
            guard from != index else { continue }
            shifts[id] = from - index
            guard !kept.contains(index) else { continue }
            moved.append(id)
            places[id] = from - index
        }
        self.moved = moved
        self.places = places
        self.shifts = shifts
        self.added = added
        order = new
        leader = old.isEmpty || new.first == old.first ? nil : new.first
    }

    /// The rows whose place changes: those moved and those that make room for them.
    public var sliding: Set<String> { Set(shifts.keys) }

    /// The farthest a row slides, in places: one moved, or one making room, as when rows new to the
    /// board come in above it.
    public var farthest: Int { shifts.values.map(abs).max() ?? 0 }

    /// Which way `id` moved, for its ▲▼ mark; `nil` for a row that only made room, or stayed.
    public func direction(of id: String) -> Direction? {
        places[id].map { $0 > 0 ? .up : .down }
    }

    /// Whether the update moves more than the eye follows: more than `mostMoved` rows moved, or any row
    /// sliding farther than `longestSlide` places, moved or making room. Then no row slides: the board
    /// fades into its new order, and the subtitle says what happened.
    public var isToldInWords: Bool {
        moved.count > Self.mostMoved || farthest > Self.longestSlide
    }

    /// At a point held, the rows of `timed`, those timed there, that fade into their place: those the
    /// update takes farther than `longestSlide`, which fade out of their row rather than travel past
    /// every row between, those between sliding a place each, as a list inserts a row; and those new to
    /// the board, which have no row to come from. A time once given stands, so only a row newly timed
    /// travels so far. From the top of the new order.
    public func arrivals(timed: Set<String>) -> [String] {
        let added = Set(self.added)
        return order.filter { id in
            timed.contains(id) && (added.contains(id) || abs(places[id] ?? 0) > Self.longestSlide)
        }
    }

    private static func positions(_ ids: [String]) -> [String: Int] {
        Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The new places of a longest run of `rows`, each its place before and after, that keeps its order:
    /// of those as long, the one with most rows in place, then the one whose rows travel least.
    private static func longestRun(_ rows: [(from: Int, to: Int)]) -> Set<Int> {
        guard !rows.isEmpty else { return [] }
        // The best run ending at each row, compared as (length, rows in place, -places travelled), and
        // the row before it there. Each adds up along a run, so the best ends the best before it.
        var runs = rows.map { (1, $0.from == $0.to ? 1 : 0, -abs($0.from - $0.to)) }
        var previous = Array(repeating: -1, count: rows.count)
        for i in rows.indices {
            let own = runs[i]
            for j in 0..<i where rows[j].to < rows[i].to {
                let run = (runs[j].0 + own.0, runs[j].1 + own.1, runs[j].2 + own.2)
                if run > runs[i] {
                    runs[i] = run
                    previous[i] = j
                }
            }
        }
        var index = runs.indices.max { runs[$0] < runs[$1] } ?? 0
        var kept: Set<Int> = []
        while index >= 0 {
            kept.insert(rows[index].to)
            index = previous[index]
        }
        return kept
    }
}

/// The ▲▼ marks of the rows updates moved, each kept `lifetime` beside the row's rank.
public struct MoveMarks: Hashable, Sendable {
    /// A row's move a moment ago.
    public struct Mark: Hashable, Sendable {
        /// The places it gained, positive, or lost.
        public let places: Int
        /// When it moved.
        public let date: Date

        public var direction: StandingsMove.Direction { places > 0 ? .up : .down }
    }

    /// How long a row keeps the mark of its move.
    public static let lifetime: TimeInterval = 3

    /// The marks still young at the last `record` or `prune`, by row.
    public private(set) var marks: [String: Mark] = [:]

    public init() {}

    /// Marks each row `move` took out and put back elsewhere, as of `date`, over any mark it had.
    public mutating func record(_ move: StandingsMove, at date: Date) {
        prune(at: date)
        for (id, places) in move.places {
            marks[id] = Mark(places: places, date: date)
        }
    }

    /// Takes off the marks `lifetime` old at `date`.
    public mutating func prune(at date: Date) {
        marks = marks.filter { date.timeIntervalSince($0.value.date) < Self.lifetime }
    }

    /// When the oldest mark comes off, for the board to prune then.
    public var nextExpiry: Date? {
        marks.values.map(\.date).min()?.addingTimeInterval(Self.lifetime)
    }
}

/// A run of updates told in words a few seconds apart, as a range's exit lets out one or two athletes
/// at a time: one summary, which grows, rather than one each that the next replaces.
public struct SummaryBurst: Hashable, Sendable {
    /// How long after one update told the next still joins it.
    public static let joins: TimeInterval = 6

    /// The order before the run's first update.
    private var start: [String] = []
    /// When the run's last update was told.
    private var last: Date?

    public init() {}

    /// The move to tell for an update told in words at `date`, from `old` to `new`: since the run
    /// began if the last update told is under `joins` old, else this update's, which begins a run.
    public mutating func tell(from old: [String], to new: [String], at date: Date) -> StandingsMove {
        if let last, date.timeIntervalSince(last) < Self.joins {
            self.last = date
            return StandingsMove(from: start, to: new)
        }
        start = old
        last = date
        return StandingsMove(from: old, to: new)
    }
}
