import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// What an athlete's sheet over a race being run tells: their points passed and the places won or lost
/// between them, their shootings, their rank, and where they are now.
@MainActor struct AthleteRaceSheetTests {
    /// Each point passed in race order, with its number among its kind, the time, the rank and the gap
    /// there, and the places won or lost since the point before: none at the first.
    @Test func passingsTellThePlacesWonOrLost() throws {
        let detail = try #require(AthleteRaceDetail(bib: "1", in: try Self.race(), headToHead: false, women: false))
        #expect(detail.passings.map(\.id) == ["I1", "ST1", "I2", "ST2"])
        #expect(detail.passings.map(\.number) == [1, 1, 2, 2])
        #expect(detail.passings.map(\.rank) == [5, 2, 3, 1])
        #expect(detail.passings.map(\.gained) == [nil, 3, -1, 2])
        #expect(detail.passings.map(\.gap) == [.seconds(8), .milliseconds(1_500), .seconds(3), nil])
        #expect(detail.passings[2].time == .milliseconds(1_045_300))
    }

    /// Each shooting numbered from 1, its time on the range once the feed tells its entry and exit, and
    /// its penalties once the athlete has left the range: not while they shoot.
    @Test func shootingsTellTheirRangeTimeAndPenalties() throws {
        let detail = try #require(AthleteRaceDetail(bib: "1", in: try Self.race(), headToHead: false, women: false))
        #expect(detail.shootings.map(\.number) == [1, 2, 3])
        #expect(detail.shootings.map(\.shooting.lane) == [4, 9, 2])
        #expect(detail.shootings[0].rangeTime == .milliseconds(28_400))
        #expect(detail.shootings[1].rangeTime == nil)
        #expect(detail.shootings.map(\.penalties) == [1, 0, nil])
    }

    /// While they shoot, where they are is the shooting under way, on its lane, its targets as they fall;
    /// their rank, the one at the furthest point they passed.
    @Test func whereaboutsWhileShooting() throws {
        let detail = try #require(AthleteRaceDetail(bib: "1", in: try Self.race(), headToHead: false, women: false))
        #expect(detail.pin.whereabouts == .shooting(3, lane: 2, targets: [true, true, false, false, false]))
        #expect(detail.pin.shooting?.lane == 2)
        #expect(detail.pin.rank == 1)
        #expect(detail.pin.name == "ONE A.")
        #expect(detail.pin.fullName == "ONE Anna")
        #expect(detail.pin.athleteID == "BTNOR1")
    }

    /// Past a point, where they are is that point, with the gap there; at the finish, the finish.
    @Test func whereaboutsPastAPoint() throws {
        let race = try Self.race()
        let racing = try #require(AthleteRaceDetail(bib: "2", in: race, headToHead: false, women: false))
        #expect(racing.pin.whereabouts == .passed(try #require(race.points.first { $0.id == "I1" })))
        #expect(racing.pin.number == 1)
        #expect(racing.pin.gap == nil)
        #expect(racing.pin.rank == 1)
        let finished = try #require(AthleteRaceDetail(bib: "3", in: race, headToHead: false, women: false))
        #expect(finished.pin.whereabouts == .passed(try #require(race.points.first { $0.id == "finish" })))
        #expect(finished.pin.gap == .milliseconds(12_400))
        #expect(finished.pin.rank == 4)
    }

    /// Out of the race, where they are is their status, and they have no rank; head to head, the rank is
    /// their row's in the race order, without gaps.
    @Test func outOfTheRaceAndHeadToHead() throws {
        let race = try Self.race()
        let out = try #require(AthleteRaceDetail(bib: "4", in: race, headToHead: false, women: false))
        #expect(out.pin.whereabouts == .out(irm: "DNF"))
        #expect(out.pin.rank == nil)
        #expect(out.passings.map(\.id) == ["I1"])
        let order = LiveRaceOrder(race, relay: false)
        let headToHead = try #require(AthleteRaceDetail(bib: "3", in: race, headToHead: true, women: false))
        #expect(headToHead.pin.rank == order.rows.first { $0.id == "3" }?.rank)
        #expect(headToHead.pin.rank == 1)
    }

    /// An athlete the race no longer lists has no sheet's content.
    @Test func anAthleteNotInTheRaceHasNone() throws {
        #expect(AthleteRaceDetail(bib: "99", in: try Self.race(), headToHead: false, women: false) == nil)
    }

    /// Four athletes: one on the range at their third shooting after four points, one past the first split
    /// alone, one at the finish, one out of the race.
    private static func race() throws -> LiveRace {
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 2.5},
                {"id": "ST1", "kind": "shooting", "km": 3.3},
                {"id": "I2", "kind": "split", "km": 5.8},
                {"id": "ST2", "kind": "shooting", "km": 6.6},
                {"id": "finish", "kind": "finish", "km": 10}
              ],
              "athletes": [
                {"bib": "1", "ibuId": "BTNOR1", "name": "ONE Anna", "shortName": "ONE A.", "nation": "NOR",
                 "start": 1765440000000,
                 "passings": [
                   {"point": "I1", "time": 402000, "rank": 5, "behind": 8000},
                   {"point": "ST1", "time": 640000, "rank": 2, "behind": 1500},
                   {"point": "I2", "time": 1045300, "rank": 3, "behind": 3000},
                   {"point": "ST2", "time": 1290000, "rank": 1, "behind": 0}
                 ],
                 "shootings": [
                   {"lane": 4, "targets": [true, true, true, false, true], "penalties": 1, "done": true,
                    "arrival": 1765440600000, "departure": 1765440628400},
                   {"lane": 9, "targets": [true, true, true, true, true], "penalties": 0, "done": true},
                   {"lane": 2, "targets": [true, true, false, false, false], "penalties": 3, "done": false,
                    "arrival": 1765441700000}
                 ]},
                {"bib": "2", "ibuId": "BTFRA2", "name": "TWO Berit", "shortName": "TWO B.", "nation": "FRA",
                 "start": 1765440030000,
                 "passings": [{"point": "I1", "time": 394000, "rank": 1, "behind": 0}], "shootings": []},
                {"bib": "3", "ibuId": "BTGER3", "name": "THREE Clara", "nation": "GER", "start": 1765439970000,
                 "passings": [
                   {"point": "I1", "time": 398000, "rank": 3, "behind": 4000},
                   {"point": "finish", "time": 1800000, "rank": 4, "behind": 12400}
                 ],
                 "shootings": []},
                {"bib": "4", "ibuId": "BTSWE4", "name": "FOUR Dana", "nation": "SWE", "start": 1765440060000,
                 "irm": "DNF",
                 "passings": [{"point": "I1", "time": 410000, "rank": 6, "behind": 16000}], "shootings": []}
              ]
            }
            """
        return try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
    }
}
