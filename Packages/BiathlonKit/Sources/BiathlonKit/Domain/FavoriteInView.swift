import Foundation

/// The reader's favourite kept in view on a race being run: while the row of the best placed of the
/// athletes they follow is off screen, a bar at the edge it left by stands in for it, and a tap brings
/// the row back to the middle of the screen. Which edge, and how far to scroll, from the row's frame
/// and what the list shows uncovered, in the same coordinates, y growing down the screen. The screen
/// draws the bar; the race order and the standings at a point held say which row
/// (`LiveRaceOrder.Board.favorite(in:favorites:)`, `HeldPointStandings.favorite(in:)`).
public enum FavoriteInView {
    /// Where the favourite's row stands against what the list shows uncovered.
    public enum Side: Hashable, Sendable {
        case onScreen
        /// Above it, or under the bars over the list: the bar stands at the top.
        case above
        /// Below it, or under the bars under the list: the bar stands at the foot.
        case below
    }

    /// The least of a row that shows it, in points: under this, a sliver no one reads.
    public static let sliver = 8.0

    /// Where a row spanning `row`, from its top to its foot, stands against `visible`, the part of the
    /// screen the list shows uncovered: on screen while at least a sliver of it shows there, so that
    /// the bar never shows while the row does; else on the side of the middle its own middle is on.
    public static func side(of row: ClosedRange<Double>, in visible: ClosedRange<Double>) -> Side {
        let shown = min(row.upperBound, visible.upperBound) - max(row.lowerBound, visible.lowerBound)
        if row.upperBound > row.lowerBound, shown >= sliver { return .onScreen }
        let middle = (row.lowerBound + row.upperBound) / 2
        return middle < (visible.lowerBound + visible.upperBound) / 2 ? .above : .below
    }

    /// How far to scroll the list's content for a row spanning `row` to stand in the middle of
    /// `visible`, its neighbours above and below it: positive down the content. The list's ends may
    /// stop it nearer an edge.
    public static func scroll(centering row: ClosedRange<Double>, in visible: ClosedRange<Double>) -> Double {
        (row.lowerBound + row.upperBound) / 2 - (visible.lowerBound + visible.upperBound) / 2
    }

    /// The favourite's row as the views that draw it report its frame. Two may draw it at once, a
    /// moment: as a row fades out of its place and into its new one, the one leaving still moves, and
    /// goes last. The one that came last speaks for the row; a frame the other tells is kept for when
    /// it speaks, should it come before its first frame did.
    public struct Reports<View: Hashable & Sendable, Frame: Equatable & Sendable>: Equatable, Sendable {
        /// The row's frame as the view that speaks for it last told it, `nil` while no view draws it.
        public private(set) var frame: Frame?
        /// The view that came last, which speaks for the row.
        private var speaker: View?
        /// The last frame each other view told while another spoke.
        private var unheard: [View: Frame] = [:]

        public init() {}

        /// A view of the row came: it speaks for it from now on, with the frame it told before, if it
        /// did. Whether the frame changed.
        @discardableResult
        public mutating func appeared(_ view: View) -> Bool {
            speaker = view
            guard let frame = unheard.removeValue(forKey: view), frame != self.frame else { return false }
            self.frame = frame
            return true
        }

        /// `view` tells the row's frame: heard if it speaks for the row, or none does. Whether the frame
        /// changed.
        @discardableResult
        public mutating func report(_ frame: Frame, by view: View) -> Bool {
            if let speaker, speaker != view {
                unheard[view] = frame
                return false
            }
            guard frame != self.frame else { return false }
            self.frame = frame
            return true
        }

        /// `view` left: the row with it, off screen, if it spoke for it or none did. Whether the row is
        /// gone.
        @discardableResult
        public mutating func lost(_ view: View) -> Bool {
            unheard[view] = nil
            guard speaker == nil || speaker == view else { return false }
            speaker = nil
            frame = nil
            return true
        }
    }
}

extension LiveRaceOrder.Board {
    /// The row a screen keeps in view: the best placed of the athletes `favorites` holds, their first in
    /// the race order, else their first set aside below it. `nil` without one in `race`. A relay team's
    /// row is no athlete's: a favourite nation's team is the relays' to keep.
    public func favorite(in race: LiveRace, favorites: FavoriteSet) -> LiveRaceOrder.Row? {
        let theirs = Set(race.athletes.filter(favorites.contains).map(\.bib))
        return (main + aside).first { theirs.contains($0.id) }
    }
}

extension HeldPointStandings {
    /// The row a screen keeps in view: the best placed of the athletes `favorites` holds, their first
    /// on the board, those timed at the point by rank there before those not yet timed; else their
    /// first set aside below it. `nil` without one.
    public func favorite(in favorites: FavoriteSet) -> Row? {
        rows.first { favorites.contains($0.standing.athlete) }
    }
}

extension LiveRace {
    /// Where an athlete is in the race, as a line that stands in for their row says it.
    public enum Whereabouts: Hashable, Sendable {
        /// Out of the race, for `irm` as the IBU codes it: DNF, LAP…
        case out(irm: String)
        /// On the range: the shooting, from 1, its lane, and the five targets from left to right,
        /// `true` once hit, as they fall.
        case shooting(Int, lane: Int?, targets: [Bool]?)
        /// Past `point`, the furthest they have reached: the finish once there.
        case passed(Point)
        /// Not yet past any point, and starting at `starts`, while an interval start's athlete has yet
        /// to start.
        case notTimed(starts: Date?)
    }

    /// Where `athlete` is in the race now.
    public func whereabouts(of athlete: Athlete) -> Whereabouts {
        if let irm = athlete.irm { return .out(irm: irm) }
        if let shooting = athlete.shootings.last, !shooting.done {
            return .shooting(athlete.shootings.count, lane: shooting.lane, targets: shooting.hitTargets)
        }
        let indices = Dictionary(points.enumerated().map { ($1.id, $0) }) { first, _ in first }
        if let furthest = athlete.passings.compactMap({ indices[$0.point] }).max() {
            return .passed(points[furthest])
        }
        let starts = athlete.start.flatMap { start in start > updatedAt ?? .distantPast ? start : nil }
        return .notTimed(starts: starts)
    }
}
