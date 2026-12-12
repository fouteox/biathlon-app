import Foundation

/// A moment of an athlete's race the live screen's bar tells, in the app's own words: a shooting
/// once fired, clean or with its misses, or the finish, with the place there. Only these two.
public struct RaceHighlight: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// Shooting `number`, from 1, of the athlete's race, of their leg for a relay leg: `misses`
        /// the targets left standing, each a penalty, after the spare rounds in a relay; `spares` the
        /// spare rounds used, `nil` outside a relay.
        case shooting(number: Int, misses: Int, spares: Int?)
        /// The finish, at `rank` in the standings there as the athlete crosses the line, `gap` behind
        /// the first, `nil` for the first.
        case finish(rank: Int, gap: Duration?)
    }

    /// The athlete's bib and what it tells: one highlight per shooting, one per finish.
    public let id: String
    /// The bib: a relay leg's ("3-2"), a relay team's or an athlete's ("12").
    public let bib: String
    public let athleteID: String?
    /// Family name first, as the IBU writes it ("MARTIN Lou"), or a relay team's nation.
    public let name: String
    public let shortName: String?
    public let nation: String?
    /// The relay leg, from 1, for a relay leg's bib; `nil` otherwise.
    public let leg: Int?
    public let kind: Kind
    /// When it happened, as the race tells it: the athlete leaving the range, or crossing the line
    /// from their own start in an interval start; failing that, when the race told it (`updatedAt`).
    public let date: Date?
    /// The athlete's race time then, when the race tells it: at the way out of the range, or the
    /// finish. Of highlights as dated, the earlier happened first.
    let raceTime: Duration?

    /// Whether it is a shooting with no target left standing.
    public var isClean: Bool {
        if case .shooting(_, let misses, _) = kind { misses == 0 } else { false }
    }

    /// Whether it is the highlight of `bib`, as the reader locks on it: the athlete's, or a relay team's
    /// for each of its legs.
    public func isOf(_ bib: String) -> Bool {
        self.bib == bib || LiveRace.Bib(self.bib).team == bib
    }
}

extension LiveRace {
    /// Everything the race tells so far that makes a highlight, in the order it happened: each
    /// shooting fired, each finish. `relay` is whether the race is a relay, as its format tells; `nil`
    /// reads it from the race itself (`LiveRaceOrder.isRelay(_:)`).
    public func highlights(relay: Bool? = nil) -> [RaceHighlight] {
        let relay = relay ?? LiveRaceOrder.isRelay(self)
        let finishes = points.filter { $0.kind == .finish }.map { point in
            (point: point, gaps: Dictionary(standings(at: point).map { ($0.id, $0.gap) }) { first, _ in first })
        }
        let shootingPoints = points.filter { $0.kind == .shooting }
        var found: [(highlight: RaceHighlight, order: Int)] = []
        for (order, athlete) in athletes.enumerated() {
            let leg = LiveRace.Bib(athlete.bib).leg
            // A leg's ways out of the range, as its shootings count them: from 1 in their leg.
            let wayOuts = leg.map { leg in shootingPoints.filter { $0.leg == leg } } ?? shootingPoints
            func highlight(_ kind: RaceHighlight.Kind, id: String, date: Date?, time: Duration?) -> RaceHighlight {
                RaceHighlight(
                    id: "\(athlete.bib)/\(id)", bib: athlete.bib, athleteID: athlete.athleteID, name: athlete.name,
                    shortName: athlete.shortName, nation: athlete.nation, leg: leg, kind: kind,
                    date: date ?? updatedAt, raceTime: time)
            }
            for (index, shooting) in athlete.shootings.enumerated() {
                guard let result = shooting.result(relay: relay) else { continue }
                let wayOut = wayOuts.indices.contains(index) ? athlete.passing(at: wayOuts[index]) : nil
                found.append(
                    (
                        highlight(
                            .shooting(number: index + 1, misses: result.misses, spares: result.spares),
                            id: "shooting\(index + 1)", date: shooting.done ? shooting.departure : nil,
                            time: wayOut?.time), order
                    ))
            }
            for finish in finishes {
                guard let passing = athlete.passing(at: finish.point) else { continue }
                found.append(
                    (
                        highlight(
                            .finish(rank: passing.rank, gap: finish.gaps[athlete.bib] ?? nil),
                            id: "finish/\(finish.point.id)",
                            date: athlete.start.map { $0 + TimeInterval(passing.time.milliseconds) / 1_000 },
                            time: passing.time), order
                    ))
            }
        }
        return found.sorted { a, b in
            let left = (a.highlight.date ?? .distantFuture, a.highlight.raceTime ?? .seconds(Int64.max), a.order)
            let right = (b.highlight.date ?? .distantFuture, b.highlight.raceTime ?? .seconds(Int64.max), b.order)
            return left < right
        }.map(\.highlight)
    }

    /// The highlights the race tells that `old`, the race before an update, didn't: in the order they
    /// happened.
    public func highlights(since old: LiveRace, relay: Bool? = nil) -> [RaceHighlight] {
        let told = Set(old.highlights(relay: relay).map(\.id))
        return highlights(relay: relay).filter { !told.contains($0.id) }
    }
}

extension LiveRace.Shooting {
    /// Its result once fired, which a highlight tells: the misses and the spare rounds used, `nil`
    /// outside a relay. Fired once the athlete leaves the range, its penalties final, or once every
    /// shot is, whichever the feed tells first: five; in a relay, five hits, or the five and the three
    /// spare rounds. `nil` while under way.
    func result(relay: Bool) -> (misses: Int, spares: Int?)? {
        if done { return (penalties, relay ? spares ?? 0 : spares) }
        guard let shots, shots.count >= 5, let hits = hitTargets?.count(where: \.self) else { return nil }
        guard relay else { return (5 - hits, spares) }
        guard hits == 5 || shots.count >= 8 else { return nil }
        return (5 - hits, shots.count - 5)
    }
}
