import Foundation

/// How a race runs, which its live feed doesn't tell: its legs and their laps, a lap's length, the
/// shootings, and what a miss costs. From the race's calendar entry (`Competitions?EventId=`), and
/// where a field is missing from what the rules set for its kind.
public struct RaceFormat: Hashable, Sendable {
    public enum Position: Hashable, Sendable {
        case prone
        case standing
    }

    public enum Start: Hashable, Sendable {
        /// One at a time, as in a sprint or an individual.
        case interval
        /// By the gaps of an earlier race.
        case pursuit
        /// All together, as in a mass start or a relay.
        case mass
    }

    public enum Penalty: Hashable, Sendable {
        /// Seconds added to the time for each miss: 60 in an individual, 45 in a short individual.
        case time(seconds: Int)
        /// A loop skied for each miss: 150 m, 75 m in a single mixed relay or a super sprint.
        case loop(metres: Int)
    }

    /// Each leg's laps, a single leg's but in a relay: one more than its shootings, the last one to
    /// the finish or the exchange. A mass start 60 runs six for four shootings (rule 1.4.11 c), and a
    /// single mixed relay's legs but the last hand over right after their last shooting (1.4.11 a).
    public let laps: [Int]
    /// A lap's nominal length, in kilometres; `nil` when the race's fields can't tell it, as for a
    /// single mixed relay, whose calendar gives no distance.
    public let lapKm: Double?
    /// Each shooting of a leg, in order.
    public let positions: [Position]
    /// The rounds an athlete may load by hand at each shooting once the magazine's five are fired.
    public let spareRounds: Int
    public let penalty: Penalty
    public let start: Start

    /// Four in a relay, one otherwise.
    public var legs: Int { laps.count }

    /// The lap of a leg after which each of its shootings falls, from 1: lap n for shooting n. A mass
    /// start 60's extra lap is skied without shooting, by bibs 1 to 30 before their first shooting and
    /// by bibs 31 to 60 after it, unless the organiser swaps the halves: `skippingFirstRange` for the
    /// first.
    public func rangeLaps(skippingFirstRange: Bool = false) -> [Int] {
        let shootings = positions.indices.map { $0 + 1 }
        guard laps.first == positions.count + 2 else { return shootings }
        return shootings.map { $0 == 1 && !skippingFirstRange ? 1 : $0 + 1 }
    }
}

extension RaceFormat {
    /// The format of `race`, each field read from its calendar entry or else from its kind; `nil`
    /// when neither tells it. `course` is the loops as the race states them in the IBU's live feed,
    /// "6 x 2.5km green", which tell a lap's length best.
    public init?(_ race: Competition, course: String? = nil) {
        let rules = race.kind.flatMap(Rules.init(kind:))
        let legs = race.legCount.map { max($0, 1) } ?? rules?.legs
        guard let legs,
            let positions = race.shootingPositions.flatMap(Self.positions(of:)) ?? rules?.positions,
            let start = race.startMode.flatMap(Start.init(code:)) ?? rules?.start,
            let spareRounds = race.spareRounds ?? rules?.spareRounds,
            let penaltySeconds = race.penaltySeconds ?? rules?.penaltySeconds
        else { return nil }
        let discipline = Self.discipline(of: race.id)
        laps = (1...legs).map { leg in
            switch discipline {
            case "M6": positions.count + 2
            case "SR" where leg < legs: positions.count
            default: positions.count + 1
            }
        }
        lapKm = Self.lapKm(raceID: race.id, km: race.km, shootings: race.shootingCount, course: course)
        self.positions = positions
        self.spareRounds = spareRounds
        penalty = penaltySeconds > 0 ? .time(seconds: penaltySeconds) : .loop(metres: rules?.loopMetres ?? 150)
        self.start = start
    }

    /// A lap's nominal length, by the rule of `loopKm` in `server/src/courses.ts`, which the server
    /// finds the lap's relief by:
    /// - the loops the race states, "6 x 2.5km green", unless they are of several lengths;
    /// - otherwise a leg's distance over its laps, one more than its shootings (table 1.4.10.4);
    /// - six for a mass start 60, "M6" in its `RaceId` (rule 1.4.11 c);
    /// - none without a `RaceId` for four shootings, a mass start of 5 laps or a mass start 60 of 6,
    ///   nor without the shootings, which count the laps.
    static func lapKm(raceID: String?, km: String?, shootings: Int?, course: String? = nil) -> Double? {
        let stated = (course ?? "").matches(of: /(\d+)\s*x\s*(\d+(?:\.\d+)?)\s*km/.ignoresCase())
        if stated.count == 1 { return Double(stated[0].output.2) }
        if stated.count > 1 { return nil }

        let distance = km?.lowercased().split(separator: "x", omittingEmptySubsequences: false).last ?? ""
        guard let number = distance.prefixMatch(of: /\s*(\d+(?:\.\d+)?)/)?.output.1, let leg = Double(number),
            leg > 0
        else { return nil }
        let discipline = raceID.flatMap(discipline(of:))
        if discipline == "M6" { return tenths(leg / 6) }
        guard let shootings, discipline != nil || shootings != 4 else { return nil }
        return tenths(leg / Double(shootings + 1))
    }

    private static func tenths(_ km: Double) -> Double { (km * 10).rounded() / 10 }

    /// After its event's 14 characters and its category's two: "M6" in `BT2526SIBUCP03SMM6`.
    private static func discipline(of raceID: String) -> String? {
        raceID.count >= 18 ? String(raceID.dropFirst(16).prefix(2)) : nil
    }

    /// "PPSS"; `nil` for a letter of neither.
    private static func positions(of code: String) -> [Position]? {
        let positions = code.compactMap { $0 == "P" ? Position.prone : $0 == "S" ? .standing : nil }
        return positions.isEmpty || positions.count != code.count ? nil : positions
    }

    /// What the Event and Competition Rules set for a kind of race (table 1.4.10.4 and rule 1.4.11).
    private struct Rules {
        let start: Start
        let positions: [Position]
        let legs: Int
        /// Three in a relay.
        let spareRounds: Int
        let penaltySeconds: Int
        let loopMetres: Int

        init(start: Start, positions: String, legs: Int = 1, penaltySeconds: Int = 0, loopMetres: Int = 150) {
            self.start = start
            self.positions = RaceFormat.positions(of: positions) ?? []
            self.legs = legs
            spareRounds = legs > 1 ? 3 : 0
            self.penaltySeconds = penaltySeconds
            self.loopMetres = loopMetres
        }

        /// `nil` for the super sprint's kind of its own, of whose format nothing is known.
        init?(kind: RaceKind) {
            switch kind {
            case .menSprint, .womenSprint: self.init(start: .interval, positions: "PS")
            case .menPursuit, .womenPursuit: self.init(start: .pursuit, positions: "PPSS")
            case .menIndividual, .womenIndividual: self.init(start: .interval, positions: "PSPS", penaltySeconds: 60)
            case .menShortIndividual, .womenShortIndividual:
                self.init(start: .interval, positions: "PSPS", penaltySeconds: 45)
            case .menMassStart, .womenMassStart, .menMassStart60, .womenMassStart60:
                self.init(start: .mass, positions: "PPSS")
            case .menSuperSprintQualification, .womenSuperSprintQualification:
                self.init(start: .interval, positions: "PS", loopMetres: 75)
            case .menSuperSprintFinal, .womenSuperSprintFinal:
                self.init(start: .mass, positions: "PPSS", loopMetres: 75)
            case .menRelay, .womenRelay, .mixedRelay: self.init(start: .mass, positions: "PS", legs: 4)
            case .singleMixedRelay: self.init(start: .mass, positions: "PS", legs: 4, loopMetres: 75)
            case .menSuperSprint, .womenSuperSprint: return nil
            }
        }
    }
}

extension RaceFormat.Start {
    /// `StartMode` in the calendar: "I", "P" or "M".
    init?(code: String) {
        switch code {
        case "I": self = .interval
        case "P": self = .pursuit
        case "M": self = .mass
        default: return nil
        }
    }
}
