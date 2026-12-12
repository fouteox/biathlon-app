import Foundation

extension LiveRace {
    /// One athlete's line in the standings at a point.
    public struct Standing: Hashable, Sendable, Identifiable {
        public var id: String { athlete.bib }

        public let athlete: Athlete
        /// The athlete's passing at the point, `nil` for one still racing or out of the race before it.
        public let passing: Passing?
        /// The shootings before the point, as the results write them (`shootingSummary(of:)`).
        public let shootings: String?

        /// The rank at the point, or why the athlete is out of the race (DNF…).
        public var rank: String? { passing.map { String($0.rank) } ?? athlete.irm }

        /// The gap to the first at the point, `nil` for the first.
        public var gap: Duration? {
            guard let behind = passing?.behind, behind > .zero else { return nil }
            return behind
        }
    }

    /// Whether the race tells more than its results do: someone on the range, or someone past a point
    /// before the finish. Until then, as for a race the server only knows from its results, the
    /// results say as much, with a relay's legs and the start list.
    public var tellsMoreThanResults: Bool {
        !onRange.isEmpty
            || points.contains { point in point.kind != .finish && athletes.contains { $0.passing(at: point) != nil } }
    }

    /// The last point anyone has passed, where the race is at: what its standings show first.
    public var latestPoint: Point? {
        points.last { point in athletes.contains { $0.passing(at: point) != nil } }
    }

    /// The athletes timed at `point`, by rank there. At the finish, as in the results, everyone:
    /// then those still racing, then those out of the race.
    public func standings(at point: Point) -> [Standing] {
        let timed = athletes.compactMap { athlete in
            athlete.passing(at: point).map { (athlete: athlete, passing: $0) }
        }
        .sorted { ($0.passing.rank, $0.passing.time) < ($1.passing.rank, $1.passing.time) }
        .map {
            Standing(athlete: $0.athlete, passing: $0.passing, shootings: shootingSummary(of: $0.athlete, at: point))
        }
        guard point.kind == .finish else { return timed }
        let untimed = athletes.filter { $0.passing(at: point) == nil }
        let racing = untimed.filter { $0.irm == nil }
        let out = untimed.filter { $0.irm != nil }
        return timed
            + (racing + out).map { Standing(athlete: $0, passing: nil, shootings: shootingSummary(of: $0, at: point)) }
    }

    /// The athletes shooting now, by lane.
    public var onRange: [Athlete] {
        athletes.filter { $0.irm == nil && $0.shootings.last?.done == false }
            .sorted { ($0.shootings.last?.lane ?? .max) < ($1.shootings.last?.lane ?? .max) }
    }

    /// The point's number among the race's points of its kind, from 1: "Shooting 5" names a relay's
    /// fifth, the third leg's first.
    public func number(of point: Point) -> Int {
        points.prefix { $0 != point }.count { $0.kind == point.kind } + 1
    }

    /// The athlete's shootings before `point`, as the results write them: each one's penalties
    /// ("0+1+0"), or in a relay each one's penalties and spare rounds ("0+2 0+1"). At the finish,
    /// all those over, which tells them for a race timed only there; not one under way, whose
    /// penalties can still change. `nil` before the first.
    public func shootingSummary(of athlete: Athlete, at point: Point) -> String? {
        let passed = points.firstIndex(of: point).map { points[...$0] } ?? points[...]
        let count = point.kind == .finish ? athlete.shootings.count : passed.count { $0.kind == .shooting }
        let shootings = athlete.shootings.prefix(count).filter(\.done)
        guard !shootings.isEmpty else { return nil }
        if shootings.contains(where: { $0.spares != nil }) {
            return shootings.map { "\($0.penalties)+\($0.spares ?? 0)" }.joined(separator: " ")
        }
        return shootings.map { String($0.penalties) }.joined(separator: "+")
    }
}

extension LiveRace.Athlete {
    public func passing(at point: LiveRace.Point) -> LiveRace.Passing? {
        passings.first { $0.point == point.id }
    }
}

extension LiveRace.Shooting {
    /// The five targets from left to right, `true` once hit; `nil` when the source tells neither
    /// them nor the shots. From the shots alone, in the order athletes usually shoot: the first five
    /// at the targets from left to right, a relay's spare rounds at those still standing, from the left.
    public var hitTargets: [Bool]? {
        if let targets { return targets }
        guard let shots else { return nil }
        var targets = Array(shots.prefix(5)) + Array(repeating: false, count: max(0, 5 - shots.count))
        for hit in shots.dropFirst(5) where hit {
            if let standing = targets.firstIndex(of: false) { targets[standing] = true }
        }
        return targets
    }

    /// The spare rounds a relay's athlete may load at a shooting.
    public static let spareRounds = 3

    /// A shot as a mark shows it.
    public enum Mark: Hashable, Sendable {
        case hit
        case miss
        /// Not fired yet.
        case toFire
    }

    /// The shots in the order fired, as TV graphics show them: five marks, then a relay's spare rounds.
    public struct Marks: Hashable, Sendable {
        /// The first five shots: hits and misses as fired, then those to fire. Once the athlete has
        /// left the range, a shot the source never told is a miss: a target left standing.
        public let five: [Mark]
        /// The spare rounds fired, in order, only hits and misses.
        public let spares: [Mark]
        /// Whether spare rounds may follow the five: a relay, or shots past the fifth.
        public let relay: Bool

        public var hits: Int { five.count { $0 == .hit } }
        public var misses: Int { five.count { $0 == .miss } }
        public var toFire: Int { five.count { $0 == .toFire } }
        public var spareHits: Int { spares.count { $0 == .hit } }
        public var spareMisses: Int { spares.count { $0 == .miss } }
    }

    /// The shots in the order fired; `nil` when the source tells only the targets or the totals.
    ///
    /// `relay` is whether the race is a relay, as its caller knows from its format or its bibs: room
    /// for the spare rounds is kept from the first shot, since the IBU's live feed doesn't tell them
    /// (`spares`). A shooting with spare rounds, or more than five shots, is a relay's anyway.
    ///
    /// The targets win over shots that lag behind them: with targets told, shots that hit fewer than
    /// they do, an empty list included, are `nil`, and the targets show instead (`hitTargets`).
    public func marks(relay: Bool = false) -> Marks? {
        guard let shots else { return nil }
        if let targets, shots.isEmpty || shots.count(where: { $0 }) < targets.count(where: { $0 }) { return nil }
        let fired = shots.prefix(5).map { $0 ? Mark.hit : .miss }
        let five = fired + Array(repeating: done ? .miss : .toFire, count: 5 - fired.count)
        let spares = shots.dropFirst(5).prefix(Self.spareRounds).map { $0 ? Mark.hit : .miss }
        return Marks(five: five, spares: Array(spares), relay: relay || self.spares != nil || shots.count > 5)
    }
}

extension FavoriteSet {
    /// An athlete is a favorite as a result row is: the athlete, or anyone of a favorite nation.
    public func contains(_ athlete: LiveRace.Athlete) -> Bool {
        if let id = athlete.athleteID, athleteIDs.contains(id) { return true }
        if let nation = athlete.nation, nations.contains(nation) { return true }
        return false
    }
}

extension Duration {
    /// A race time as the IBU writes it, to the tenth (the rest dropped): "41.2", "23:15.6", "1:07:49.9".
    public var raceTime: String {
        let tenths = max(0, components.seconds * 10 + components.attoseconds / 100_000_000_000_000_000)
        let (hours, minutes, seconds, tenth) = (tenths / 36_000, tenths / 600 % 60, tenths / 10 % 60, tenths % 10)
        func twoDigits(_ value: Int64) -> String { value < 10 ? "0\(value)" : "\(value)" }
        if hours > 0 { return "\(hours):\(twoDigits(minutes)):\(twoDigits(seconds)).\(tenth)" }
        if minutes > 0 { return "\(minutes):\(twoDigits(seconds)).\(tenth)" }
        return "\(seconds).\(tenth)"
    }

    /// A gap to the first as the IBU writes it: "+1.8", "+1:20.1".
    public var raceGap: String { "+" + raceTime }
}
