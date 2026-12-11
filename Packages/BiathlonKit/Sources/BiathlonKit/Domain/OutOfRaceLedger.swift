import Foundation

/// Since when the reader knows each row of a race order, or of an interval start's standings, is out
/// of the race. The feed doesn't date an IRM, so the ledger dates it when the app first sees it, by
/// the clock it is given: the row stays in place, folded, for `grace`, then moves aside, never at
/// once. Rows already out when the app first sees the race are aside from the start.
public struct OutOfRaceLedger: Hashable, Sendable {
    /// Ten seconds of the reader's, whatever the speed the race is played at.
    public static let grace: TimeInterval = 10

    /// When the app first saw each row out of the race, by row: `distantPast` for those out already
    /// when it first saw the race.
    public private(set) var seen: [String: Date] = [:]
    /// Whether the app has seen the race yet: those out before then were out before the reader looked.
    private var watching = false

    public init() {}

    /// Notes the rows `order` tells out of the race at `now`, and returns those the reader learns are,
    /// in race order: one batch to announce. A row back in the race is forgotten.
    @discardableResult
    public mutating func note(_ order: LiveRaceOrder, at now: Date) -> [String] {
        guard !order.rows.isEmpty else {
            seen = [:]
            return []
        }
        return note(out: order.rows.filter { $0.irm != nil }.map(\.id), at: now)
    }

    /// Notes `out`, the rows out of the race at `now` of a race that has rows, as an interval start's
    /// athletes by bib, and returns those the reader learns are, in `out`'s order.
    @discardableResult
    public mutating func note(out: [String], at now: Date) -> [String] {
        let outIDs = Set(out)
        seen = seen.filter { outIDs.contains($0.key) }
        let fresh = out.filter { seen[$0] == nil }
        for id in fresh {
            seen[id] = watching ? now : .distantPast
        }
        let told = watching ? fresh : []
        watching = true
        return told
    }

    /// Whether the reader has known the row `id` out of the race for `grace` or more at `now`. A row
    /// the ledger never noted counts as out from before.
    public func graceIsOver(for id: String, at now: Date) -> Bool {
        now >= (seen[id] ?? .distantPast) + Self.grace
    }

    /// Whether `row` is set aside at `now`: folded, and seen out `grace` ago or more.
    public func isAside(_ row: LiveRaceOrder.Row, at now: Date) -> Bool {
        row.isFolded && graceIsOver(for: row.id, at: now)
    }
}

extension LiveRaceOrder {
    /// The rows as a screen shows them: the race order, then those set aside below it.
    public struct Board: Hashable, Sendable {
        /// The race order, the rows out of the race still in place among the others: the lapped, and
        /// the rest for the ledger's grace.
        public var main: [Row] = []
        /// Out of the race and set aside, in race order: as the results list them, after the others.
        public var aside: [Row] = []
    }

    /// The order as a screen shows it at `now`, by when `ledger` saw each row out of the race.
    public func board(_ ledger: OutOfRaceLedger, at now: Date) -> Board {
        var board = Board()
        for row in rows {
            if ledger.isAside(row, at: now) {
                board.aside.append(row)
            } else {
                board.main.append(row)
            }
        }
        return board
    }
}

extension LiveRaceOrder.Board {
    /// The rows of the race order `old` showed that fold or unfold in `self`, and those set aside
    /// since: what a screen shows changing on its own, once the rows the update slides are in their
    /// places.
    public func outChanges(from old: Self) -> Set<String> {
        let wasFolded = Dictionary(old.main.map { ($0.id, $0.isFolded) }) { first, _ in first }
        let folds = main.filter { row in wasFolded[row.id].map { $0 != row.isFolded } ?? false }
        let leaves = aside.filter { wasFolded[$0.id] != nil }
        return Set((folds + leaves).map(\.id))
    }

    /// `self` but the rows of `ids` as `old` showed them in its race order, out of the race or not: in
    /// place, after the row they followed there, if they were set aside since. The others take their
    /// new places.
    public func keeping(_ ids: Set<String>, as old: Self) -> Self {
        var kept = self
        let before = Dictionary(old.main.map { ($0.id, $0) }) { first, _ in first }
        kept.main = main.map { row in ids.contains(row.id) ? before[row.id] ?? row : row }
        for (index, row) in old.main.enumerated() where ids.contains(row.id) {
            guard !kept.main.contains(where: { $0.id == row.id }) else { continue }
            kept.aside.removeAll { $0.id == row.id }
            let after = old.main[..<index].last { above in kept.main.contains { $0.id == above.id } }
            let place = after.flatMap { above in kept.main.firstIndex { $0.id == above.id } }.map { $0 + 1 } ?? 0
            kept.main.insert(row, at: place)
        }
        return kept
    }
}
