import Foundation

/// A head-to-head race, a pursuit, a mass start or a relay, in race order as the IBU ranks a race
/// stopped on the way (ECR 9.2.8): the furthest point reached first, then the rank there, those not
/// yet timed last, by bib. A relay team's legs make a single row.
///
/// Those out of the race stand at their last point like the others: the lapped keep that place
/// (`keepsPlace(_:)`), and the board sets the others aside once the reader has seen them out
/// (`OutOfRaceLedger`). Where `standings(at:)` ranks everyone at one point, this ranks each row at
/// its own furthest one, the order on the course. An interval start has no such order.
public struct LiveRaceOrder: Hashable, Sendable {
    /// Whether the race is a relay: as the caller knows it from the race's format, or else as the race
    /// tells it (`isRelay(_:)`).
    public let isRelay: Bool
    /// Everyone, in race order.
    public let rows: [Row]

    public struct Row: Hashable, Sendable, Identifiable {
        /// The bib: a relay team's for all its legs ("3"), an athlete's otherwise.
        public let id: String
        /// The furthest point reached, `nil` before the first.
        public let point: LiveRace.Point?
        /// The passing there: the rank, the time and the gap at the point.
        public let passing: LiveRace.Passing?
        /// Why the row is out of the race, DNF, DNS, DSQ, LAP…: a relay team's first leg out's.
        public let irm: String?
        /// The rank shown: the row's place among those ranked, in race order. Numbered without gaps,
        /// but for rows tied at the same point, which share theirs as the feed does. `nil` for a row
        /// not yet timed, or out of the race without keeping its rank. A row stopped but not yet told
        /// out sinks as the others pass further, and its rank with it: the rank at its own last point
        /// would stay, a « 14 » between 20 and 22.
        public let rank: Int?

        /// Whether the row folds into a single line: out of the race without keeping its place. It
        /// stays in place for the ledger's grace, then moves aside.
        public var isFolded: Bool { irm.map { !LiveRaceOrder.keepsPlace($0) } ?? false }
    }

    /// `relay` is whether the race is a relay, as its format tells; `nil` reads it from the race itself.
    public init(_ race: LiveRace, relay: Bool? = nil) {
        let indices = Dictionary(race.points.enumerated().map { ($1.id, $0) }) { first, _ in first }
        var furthest: [String: (index: Int, passing: LiveRace.Passing)] = [:]
        var out: [String: (leg: Int, irm: String)] = [:]
        for athlete in race.athletes {
            let bib = LiveRace.Bib(athlete.bib)
            for passing in athlete.passings {
                guard let index = indices[passing.point], index > furthest[bib.team]?.index ?? -1 else { continue }
                furthest[bib.team] = (index, passing)
            }
            let leg = bib.leg ?? 1
            if let irm = athlete.irm, out[bib.team].map({ leg < $0.leg }) ?? true {
                out[bib.team] = (leg, irm)
            }
        }
        let relay = relay ?? Self.isRelay(race)
        func key(_ team: String) -> (Int, Int, Int, String) {
            (-(furthest[team]?.index ?? -1), furthest[team]?.passing.rank ?? .max, Int(team) ?? .max, team)
        }
        let teams = Set(race.athletes.map { LiveRace.Bib($0.bib).team }).sorted { key($0) < key($1) }
        var ranked = 0
        var previous: (index: Int, rank: Int, shown: Int)?
        rows = teams.map { team in
            let last = furthest[team]
            let irm = out[team]?.irm
            var rank: Int?
            if let last, irm.map({ Self.keepsRank($0, relay: relay) }) ?? true {
                ranked += 1
                let tied = previous.map { $0.index == last.index && $0.rank == last.passing.rank } ?? false
                let shown = tied ? previous?.shown ?? ranked : ranked
                rank = shown
                previous = (last.index, last.passing.rank, shown)
            }
            return Row(
                id: team, point: last.map { race.points[$0.index] }, passing: last?.passing, irm: irm, rank: rank)
        }
        isRelay = relay
    }

    /// Whether `race` is a relay, as it tells it: a leg in a bib ("3-2"), or a team's row as the results
    /// give it, whose shootings count the spare rounds, which only a relay loads by hand.
    public static func isRelay(_ race: LiveRace) -> Bool {
        race.athletes.contains { athlete in
            LiveRace.Bib(athlete.bib).leg != nil || athlete.shootings.contains { $0.spares != nil }
        }
    }

    /// Whether a row out of the race for `irm` keeps its place in the race order: the lapped, whose
    /// race simply stops there (ECR 9.2.3), and whom the results list after those who finish, by how
    /// far they went.
    public static func keepsPlace(_ irm: String) -> Bool { irm == "LAP" }

    /// Whether it keeps its rank as well: a relay team lapped, ranked where it was lapped (ECR
    /// 9.2.4.1.1). An athlete lapped in a pursuit or a mass start has none in the IBU's results.
    public static func keepsRank(_ irm: String, relay: Bool) -> Bool { relay && irm == "LAP" }
}

extension LiveRace {
    /// A bib as the live race writes it. A relay leg's tells its team and its leg: "3-2" is team 3's
    /// second leg. An athlete's, or a relay team's, tells no leg: "12".
    public struct Bib: Hashable, Sendable {
        /// The relay team's bib, "3" for "3-2"; the whole bib when it tells no leg.
        public let team: String
        /// The relay leg, from 1; `nil` when the bib tells none.
        public let leg: Int?

        public init(_ bib: String) {
            let parts = bib.split(separator: "-", omittingEmptySubsequences: false)
            if parts.count == 2, !parts[0].isEmpty, let leg = Int(parts[1]), leg > 0 {
                team = String(parts[0])
                self.leg = leg
            } else {
                team = bib
                leg = nil
            }
        }
    }
}
