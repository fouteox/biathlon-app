import Foundation

/// The point an interval start's standings hold, as it follows the athlete the reader locks the live
/// screen on: each time they pass a timing point further on, the point held moves to it, so that their
/// row shows the standings at their latest point; once they finish, it holds the finish.
///
/// The reader may still hold another point by hand: the lock stays, and the point held stays theirs
/// until the athlete passes their next point, which it moves to then. Picking a point to look at
/// never lets the athlete go: only the reader's own release does.
///
/// A replay that goes back in time takes the athlete back with it: their latest point then is an
/// earlier one, which the point held moves to.
public struct HeldPointFollow: Hashable, Sendable {
    /// The athlete locked on, by bib, as of the last race noted.
    public private(set) var bib: String?
    /// Their latest point as the point held last moved with them: `nil` before their first.
    private var reached: LiveRace.Point.ID?

    public init() {}

    /// The point to hold as `race` comes, the reader locked on `locked`, by bib: their latest point
    /// once it changes, else `nil`, the point held staying as it is. Locked on anew, at once their
    /// latest point, if they passed one. Let go, `nil`: the point held stays where it was.
    public mutating func point(in race: LiveRace, locked: String?) -> LiveRace.Point.ID? {
        guard let locked else {
            bib = nil
            reached = nil
            return nil
        }
        let latest = Self.latest(of: locked, in: race)
        defer {
            bib = locked
            reached = latest
        }
        guard locked == bib else { return latest }
        return latest == reached ? nil : latest
    }

    /// The furthest point along the race the athlete of `bib` has passed, `nil` before their first or
    /// once the race no longer has them.
    static func latest(of bib: String, in race: LiveRace) -> LiveRace.Point.ID? {
        guard let athlete = race.athletes.first(where: { $0.bib == bib }) else { return nil }
        let passed = Set(athlete.passings.map(\.point))
        return race.points.last { passed.contains($0.id) }?.id
    }
}
