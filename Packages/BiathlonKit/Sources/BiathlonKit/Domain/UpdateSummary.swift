import Foundation

/// What an update did, for the app to tell in its own words, in the navigation bar's subtitle and once
/// to VoiceOver. Rows are the board's ids, points `LiveRace.Point.ID`s.
public enum UpdateSummary: Hashable, Sendable {
    /// Head to head, an update that moved more than the eye follows: `count` rows moved, most of them
    /// last timed at `point`. Those are the rows `StandingsMove.moved` lists and the board marks ▲▼,
    /// not those that only made room, whose rank changed too. `silence`, once `silent` or longer, is
    /// how long the feed said nothing before: the update brings all it missed, and how long tells more
    /// than where.
    case reordered(count: Int, point: String?, silence: TimeInterval?, standout: Standout?)
    /// At the point held, `count` rows newly timed there, after `silence` once `silent` or longer.
    case timed(count: Int, point: String, silence: TimeInterval?, standout: Standout?)
    /// Rows out of the race, as the reader learns it, in the board's order.
    case out([String])
    /// Times at a point later than the one held, which the reader may take.
    case newPoint(String)

    /// The row an update names.
    public struct Standout: Hashable, Sendable {
        public enum Role: Hashable, Sendable {
            /// The reader's favourite, whose place changed, passing or passed.
            case favorite
            /// First after the update, and not before.
            case leader
            /// Neither: head to head, the moved row that gained most; at a point held, the best placed
            /// of those newly timed.
            case mover
        }

        public let id: String
        public let role: Role
        /// Head to head, the places it gained, positive, or lost; `nil` for a leader new to the board.
        /// `nil` at a point held, where its time says more than the rows it passed on the board.
        public let places: Int?
    }

    /// From this silence of the feed on, the summary says how long it was.
    public static let silent: TimeInterval = 5
}

extension UpdateSummary {
    /// Head to head, an update told in words, or the run of them `SummaryBurst` joined. `lastPoints`
    /// gives each row's last point, `favorite` the favourite's row, and `silence` how long it is since
    /// the update before.
    ///
    /// The favourite is named whenever their place changed, passing or passed: the board fades rather
    /// than show their row move. Else the new leader, else whoever gained most.
    public init(told move: StandingsMove, lastPoints: [String: String], favorite: String?, silence: TimeInterval) {
        let mover = move.moved.compactMap { id in move.places[id].map { (id: id, places: $0) } }
            .max { $0.places < $1.places }
        let standout: Standout? =
            if let favorite, let places = move.shifts[favorite] {
                Standout(id: favorite, role: .favorite, places: places)
            } else if let leader = move.leader {
                Standout(id: leader, role: .leader, places: move.shifts[leader])
            } else if let mover {
                Standout(id: mover.id, role: .mover, places: mover.places)
            } else {
                nil
            }
        self = .reordered(
            count: move.moved.count, point: Self.commonest(move.moved.compactMap { lastPoints[$0] }),
            silence: silence >= Self.silent ? silence : nil, standout: standout)
    }

    /// At `point`, the point held, the rows of `timed` an update newly timed there: `order` is the
    /// standings there after it, `favorite` the favourite's row, and `silence` how long it is since
    /// the update before. The favourite is named if among them, else the best placed.
    public init(timed: Set<String>, at point: String, order: [String], favorite: String?, silence: TimeInterval) {
        let rows = order.filter(timed.contains)
        let standout: Standout? =
            if let favorite, rows.contains(favorite) {
                Standout(id: favorite, role: .favorite, places: nil)
            } else if let best = rows.first {
                Standout(id: best, role: best == order.first ? .leader : .mover, places: nil)
            } else {
                nil
            }
        self = .timed(
            count: rows.count, point: point, silence: silence >= Self.silent ? silence : nil, standout: standout)
    }

    /// The point most rows were last timed at; of those as common, the first row's.
    private static func commonest(_ points: [String]) -> String? {
        var counts: [String: Int] = [:]
        for point in points { counts[point, default: 0] += 1 }
        return points.max { counts[$0, default: 0] < counts[$1, default: 0] }
    }
}
