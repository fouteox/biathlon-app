import Foundation
import Testing

@testable import BiathlonKit

/// A race built by hand over points "P1"…"P`points`", the last the finish.
func liveRace(_ points: Int, _ athletes: LiveRace.Athlete...) -> LiveRace {
    LiveRace(
        points: (1...points).map { LiveRace.Point(id: "P\($0)", kind: $0 == points ? .finish : .split) },
        athletes: athletes)
}

/// An athlete timed at each point given, at the rank given there: a second per rank behind the first.
func liveAthlete(_ bib: String, _ passings: (point: Int, rank: Int)..., irm: String? = nil) -> LiveRace.Athlete {
    LiveRace.Athlete(
        bib: bib, athleteID: nil, name: "ATHLETE \(bib)", shortName: nil, nation: nil, start: nil, irm: irm,
        passings: passings.map { point, rank in
            LiveRace.Passing(
                point: "P\(point)", time: .seconds(point * 600 + rank), rank: rank, behind: .seconds(rank - 1))
        },
        shootings: [])
}

/// The race order head to head, and the ranks it shows, on races built by hand.
struct LiveRaceOrderTests {
    /// The ranks shown run from 1 without gaps: each one more than the one above, or the same for a
    /// row tied with it at the same point.
    static func runsWithoutGaps(_ order: LiveRaceOrder) -> Bool {
        let ranked = order.rows.filter { $0.rank != nil }
        return ranked.indices.allSatisfy { place in
            let row = ranked[place]
            if row.rank == place + 1 { return true }
            guard place > 0 else { return false }
            let above = ranked[place - 1]
            return row.rank == above.rank && row.point == above.point && row.passing?.rank == above.passing?.rank
        }
    }

    /// The furthest point first, then the rank there, those not yet timed by bib. The rank shown is
    /// the place: at their own last point, 4 and 2 would show 2 under 3.
    @Test func theFurthestPointFirstThenTheRankThere() {
        let order = LiveRaceOrder(
            liveRace(
                4, liveAthlete("1", (1, 1), (2, 3)), liveAthlete("2", (1, 2)),
                liveAthlete("3", (1, 3), (2, 1), (3, 1)), liveAthlete("4", (1, 4), (2, 2)), liveAthlete("10"),
                liveAthlete("9")))
        #expect(order.rows.map(\.id) == ["3", "4", "1", "2", "9", "10"])
        #expect(order.rows.map(\.point?.id) == ["P3", "P2", "P2", "P1", nil, nil])
        #expect(order.rows.map(\.rank) == [1, 2, 3, 4, nil, nil])
        #expect(!order.isRelay)
    }

    /// Rows tied at a point share their rank, and the next one counts them both, as the feed does.
    @Test func rowsTiedAtAPointShareTheirRank() {
        let order = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 1), (2, 1)), liveAthlete("2", (1, 3), (2, 2)),
                liveAthlete("3", (1, 2), (2, 2)), liveAthlete("4", (1, 4), (2, 4))))
        #expect(order.rows.map(\.id) == ["1", "2", "3", "4"])
        #expect(order.rows.map(\.rank) == [1, 2, 2, 4])
        #expect(Self.runsWithoutGaps(order))
    }

    /// A row out of the race stands at its last point. Without a rank, it leaves no gap: those
    /// behind it move up.
    @Test func aRowOutStandsAtItsLastPointWithoutARank() {
        let order = LiveRaceOrder(
            liveRace(
                4, liveAthlete("1", (1, 1), (2, 1), irm: "DNF"), liveAthlete("2", (1, 2), (2, 2), (3, 1)),
                liveAthlete("3", (1, 3), (2, 3))))
        #expect(order.rows.map(\.id) == ["2", "1", "3"])
        #expect(order.rows.map(\.rank) == [1, nil, 2])
        #expect(order.rows.map(\.isFolded) == [false, true, false])
        #expect(Self.runsWithoutGaps(order))
    }

    /// Once over, those who finish rank as the feed ranks them there, ties included; then the lapped,
    /// without a rank outside a relay, those who gave up, and those who never started.
    @Test func finishersRankAsTheFeedDoes() {
        let order = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 2), (2, 1), (3, 3)), liveAthlete("2", (1, 1), (2, 2), (3, 1)),
                liveAthlete("3", (1, 4), (2, 3), (3, 3)), liveAthlete("4", (1, 3), (2, 4), (3, 2)),
                liveAthlete("5", (1, 6), (2, 5), (3, 5)), liveAthlete("6", (1, 5), (2, 6), irm: "LAP"),
                liveAthlete("7", (1, 7), irm: "DNF"), liveAthlete("8", irm: "DNS")))
        let finishers = order.rows.filter { $0.point?.kind == .finish }
        #expect(finishers.map(\.id) == ["2", "4", "1", "3", "5"])
        #expect(finishers.map(\.rank) == [1, 2, 3, 3, 5])
        #expect(finishers.allSatisfy { $0.rank == $0.passing?.rank })
        #expect(order.rows.map(\.id).suffix(3) == ["6", "7", "8"])
        #expect(order.rows.suffix(3).allSatisfy { $0.rank == nil })
        #expect(order.rows.map(\.isFolded).suffix(3) == [false, true, true])
        #expect(Self.runsWithoutGaps(order))
    }

    /// A relay team's legs make one row, at the furthest point any reached, out of the race for its
    /// first leg out. Lapped, it keeps its rank, where an athlete lapped has none.
    @Test func aLappedRelayTeamKeepsItsRank() {
        let order = LiveRaceOrder(
            liveRace(
                4, liveAthlete("1-1", (1, 1), (2, 1)), liveAthlete("1-2", (3, 1), (4, 1)),
                liveAthlete("2-1", (1, 2), (2, 2)), liveAthlete("2-2", (3, 2), (4, 2)),
                liveAthlete("3-1", (1, 3), (2, 3)), liveAthlete("3-2", (3, 3), irm: "LAP"),
                liveAthlete("4-1", (1, 4), irm: "DNF"), liveAthlete("4-2", irm: "DNS")))
        #expect(order.isRelay)
        #expect(order.rows.map(\.id) == ["1", "2", "3", "4"])
        #expect(order.rows.map(\.point?.id) == ["P4", "P4", "P3", "P1"])
        #expect(order.rows.map(\.irm) == [nil, nil, "LAP", "DNF"])
        #expect(order.rows.map(\.rank) == [1, 2, 3, nil])
        #expect(order.rows.map(\.isFolded) == [false, false, false, true])
        #expect(Self.runsWithoutGaps(order))
    }

    /// A relay's teams as one row each, with a team's bib ("3"), are a relay too: by their spare
    /// rounds, as the results give them, or as the caller knows it from the race's format.
    @Test func aRelayOfTeamRowsIsARelay() {
        func team(_ bib: String, _ passings: (point: Int, rank: Int)..., irm: String? = nil) -> LiveRace.Athlete {
            LiveRace.Athlete(
                bib: bib, athleteID: nil, name: "TEAM \(bib)", shortName: nil, nation: nil, start: nil, irm: irm,
                passings: passings.map { point, rank in
                    LiveRace.Passing(
                        point: "P\(point)", time: .seconds(point * 600 + rank), rank: rank, behind: .seconds(rank - 1))
                },
                shootings: [LiveRace.Shooting(penalties: 0, spares: 1, done: true)])
        }
        let teams = liveRace(4, team("1", (4, 1)), team("3", (3, 2), irm: "LAP"), team("5", irm: "DNF"))
        let order = LiveRaceOrder(teams)
        #expect(order.isRelay)
        #expect(order.rows.map(\.rank) == [1, 2, nil])

        let told = LiveRaceOrder(
            liveRace(4, liveAthlete("1", (4, 1)), liveAthlete("3", (3, 2), irm: "LAP")), relay: true)
        #expect(told.isRelay)
        #expect(told.rows.map(\.rank) == [1, 2])
        let notTold = LiveRaceOrder(liveRace(4, liveAthlete("1", (4, 1)), liveAthlete("3", (3, 2), irm: "LAP")))
        #expect(!notTold.isRelay)
        #expect(notTold.rows.map(\.rank) == [1, nil])
    }

    @Test func onlyTheLappedKeepTheirPlaceAndOnlyARelayTeamItsRank() {
        #expect(LiveRaceOrder.keepsPlace("LAP"))
        #expect(LiveRaceOrder.keepsRank("LAP", relay: true))
        #expect(!LiveRaceOrder.keepsRank("LAP", relay: false))
        for irm in ["DNF", "DNS", "DSQ"] {
            #expect(!LiveRaceOrder.keepsPlace(irm))
            #expect(!LiveRaceOrder.keepsRank(irm, relay: true))
        }
    }

    /// "3-2" is team 3's second leg; any other bib is a team's or an athlete's, whole.
    @Test func aBibTellsARelayTeamAndLeg() {
        let leg = LiveRace.Bib("3-2")
        #expect((leg.team, leg.leg) == ("3", 2))
        let relayLeg = LiveRace.Bib("12-4")
        #expect((relayLeg.team, relayLeg.leg) == ("12", 4))
        for whole in ["12", "3-", "-2", "3-0", "3-x", "3-2-1", ""] {
            let bib = LiveRace.Bib(whole)
            #expect((bib.team, bib.leg) == (whole, nil), "\(whole)")
        }
    }
}
