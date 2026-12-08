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
    /// The five targets from left to right, `true` once hit. When the source only tells the shots,
    /// the hits fill the targets from the left, the order athletes shoot them in; `nil` when it
    /// tells neither.
    public var hitTargets: [Bool]? {
        if let targets { return targets }
        guard let shots else { return nil }
        let hits = min(shots.count { $0 }, 5)
        return Array(repeating: true, count: hits) + Array(repeating: false, count: 5 - hits)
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
