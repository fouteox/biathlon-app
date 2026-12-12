import Foundation
import Testing

@testable import BiathlonKit

/// `Fixtures/live-race.json` is shared with the server (`server/test/liveRace.test.ts`): its `race`
/// is what the server sends, and each `update` what it makes of a race's results.
struct LiveRaceTests {
    struct Fixture: Decodable {
        struct FromResults: Decodable {
            let name: String
            let update: LiveRace
        }

        struct Activity: Decodable {
            let name: String
            let race: LiveRace
        }

        let fromResults: [FromResults]
        let race: LiveRace
        let activities: [Activity]
    }

    static func fixture() throws -> Fixture {
        let url = try #require(
            Bundle.module.url(forResource: "live-race", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func point(_ id: String, in race: LiveRace) throws -> LiveRace.Point {
        try #require(race.points.first { $0.id == id })
    }

    @Test func decodesTheServersRace() throws {
        let race = try Self.fixture().race
        #expect(race.points.map(\.kind) == [.split, .shooting, .split, .shooting, .finish])
        #expect(race.points.map(\.km) == [2.5, 2.6, 5, 5.1, 7.5])
        let martin = try #require(race.athletes.first)
        #expect(martin.athleteID == "BTFRA00000000011")
        #expect(martin.start == Date(timeIntervalSince1970: 1_796_908_500))
        #expect(
            martin.passings.first
                == LiveRace.Passing(point: "I1", time: .milliseconds(395_400), rank: 1, behind: .zero))
        let weber = race.athletes[1].shootings.last
        // Still on the range: no departure yet.
        #expect(
            weber
                == LiveRace.Shooting(
                    lane: 9, shots: [true, true, false], targets: [true, true, false, false, false], penalties: 0,
                    done: false, arrival: Date(timeIntervalSince1970: 1_796_909_513.9)))
        #expect(race.athletes.map(\.irm) == [nil, nil, nil, "DNF"])
        #expect(race.updatedAt == nil)
    }

    /// When the server first knew an athlete out of the race, in milliseconds since 1970; absent
    /// otherwise, and from a race the server kept before it dated them.
    @Test func anAthleteOutOfTheRaceTellsSinceWhen() throws {
        let fixture = try Self.fixture()
        #expect(fixture.race.athletes.map(\.outAt) == [nil, nil, nil, Date(timeIntervalSince1970: 1_796_909_190)])
        #expect(fixture.fromResults.flatMap(\.update.athletes).allSatisfy { $0.outAt == nil })
        let athlete = try JSONDecoder().decode(
            LiveRace.Athlete.self,
            from: Data(
                #"{"bib":"7","name":"X","irm":"DNF","outAt":1796909190500,"passings":[],"shootings":[]}"#.utf8))
        #expect(athlete.outAt == Date(timeIntervalSince1970: 1_796_909_190.5))
    }

    /// The live feed times each shooting from the range's entry to its exit, in milliseconds since 1970.
    @Test func shootingsTellTheirTimesOnTheRange() throws {
        let martin = try Self.fixture().race.athletes[0]
        #expect(
            martin.shootings.map(\.arrival)
                == [Date(timeIntervalSince1970: 1_796_908_920.6), Date(timeIntervalSince1970: 1_796_909_477.3)])
        #expect(
            martin.shootings.map(\.departure)
                == [Date(timeIntervalSince1970: 1_796_908_949.9), Date(timeIntervalSince1970: 1_796_909_506.1)])
        let first = try #require(martin.shootings.first)
        let seconds = try #require(first.departure).timeIntervalSince(try #require(first.arrival))
        #expect(abs(seconds - 29.3) < 0.001)
    }

    /// The results tell no time on the range.
    @Test func shootingsFromTheResultsHaveNoTimes() throws {
        let shootings = try Self.fixture().fromResults.flatMap(\.update.athletes).flatMap(\.shootings)
        #expect(!shootings.isEmpty)
        #expect(shootings.allSatisfy { $0.arrival == nil && $0.departure == nil })
    }

    /// As the race does, whatever the coder's date strategy: ActivityKit's for a Live Activity.
    @Test func aShootingEncodesItsTimesAsTheServerSendsThem() throws {
        struct Times: Decodable, Equatable {
            let arrival: Int64
            let departure: Int64
        }
        let shooting = try #require(Self.fixture().race.athletes[0].shootings.first)
        let data = try JSONEncoder().encode(shooting)
        #expect(
            try JSONDecoder().decode(Times.self, from: data)
                == Times(arrival: 1_796_908_920_600, departure: 1_796_908_949_900))
        #expect(try JSONDecoder().decode(LiveRace.Shooting.self, from: data) == shooting)
        let untimed = LiveRace.Shooting(penalties: 1, done: false)
        let keys = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(untimed)) as? [String: Any])
        #expect(Set(keys.keys) == ["penalties", "done"])
    }

    /// A relay's points tell their leg.
    @Test func relayPointsTellTheirLeg() throws {
        let fixture = try Self.fixture()
        let relay = try #require(fixture.activities.first { $0.name.hasPrefix("a relay") }?.race)
        #expect(relay.points.map(\.leg) == [1, 1, 2])
        #expect(fixture.race.points.allSatisfy { $0.leg == nil })
    }

    /// The server's race made of results, before the IBU's live feed tells more.
    @Test func decodesTheRacesTheServerMakesOfResults() throws {
        let cases = try Self.fixture().fromResults
        #expect(cases.map { $0.update.athletes.count } == [4, 3])
        let relay = try #require(cases.last?.update)
        let finish = try Self.point("finish", in: relay)
        // Italy, still racing, follows the teams timed.
        #expect(relay.standings(at: finish).map(\.shootings) == ["0+2 0+1", "0+5 0+3", "1+3"])
        #expect(relay.standings(at: finish).map(\.rank) == ["1", "2", nil])
    }

    @Test func messagesCarryTheirTimeOfChange() throws {
        let race = try JSONDecoder().decode(
            LiveMessage.self,
            from: Data(#"{"type":"race","race":{"points":[],"athletes":[]},"updatedAt":1796908800000}"#.utf8))
        #expect(race == .race(LiveRace(updatedAt: Date(timeIntervalSince1970: 1_796_908_800))))
        let empty = try JSONDecoder().decode(
            LiveMessage.self, from: Data(#"{"type":"race","race":{"points":[],"athletes":[]}}"#.utf8))
        #expect(empty == .race(LiveRace()))
        let athletes = try JSONDecoder().decode(
            LiveMessage.self, from: Data(#"{"type":"athletes","athletes":[],"updatedAt":1796908800500}"#.utf8))
        #expect(athletes == .athletes([], updatedAt: Date(timeIntervalSince1970: 1_796_908_800.5)))
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(LiveMessage.self, from: Data(#"{"type":"news"}"#.utf8))
        }
    }

    @Test func changedAthletesReplaceTheirsAndNewOnesFollow() throws {
        var race = LiveRace()
        let fixture = try Self.fixture().race
        race.apply(.race(LiveRace(points: fixture.points, athletes: Array(fixture.athletes.prefix(2)))))
        let changedAt = Date(timeIntervalSince1970: 1_796_909_000)
        race.apply(.athletes([fixture.athletes[3], fixture.athletes[0]], updatedAt: changedAt))
        #expect(race.athletes.map(\.bib) == ["1", "2", "4"])
        #expect(race.athletes[0] == fixture.athletes[0])
        #expect(race.updatedAt == changedAt)
        race.apply(.race(LiveRace()))
        #expect(race == LiveRace())
    }

    @Test func standingsRankTheAthletesTimedAtAPoint() throws {
        let race = try Self.fixture().race
        #expect(race.latestPoint?.id == "finish")
        let split = try race.standings(at: Self.point("I1", in: race))
        // An athlete out of the race keeps the passings before.
        #expect(split.map(\.rank) == ["1", "2", "3", "4"])
        #expect(split.map(\.shootings) == [nil, nil, nil, nil])
        let range = try race.standings(at: Self.point("ST1", in: race))
        #expect(range.map(\.athlete.bib) == ["2", "1"])
        #expect(range.map(\.gap) == [nil, .milliseconds(2_300)])
        #expect(range.map(\.shootings) == ["0", "0"])
        // Everyone at the finish, as in the results: those still racing, then those out of it.
        let finish = try race.standings(at: Self.point("finish", in: race))
        #expect(finish.map(\.athlete.bib) == ["1", "2", "3", "4"])
        #expect(finish.map(\.rank) == ["1", nil, nil, "DNF"])
        // Not the shooting under way, whose penalties can still change.
        #expect(finish.map(\.shootings) == ["0+1", "0", nil, "3"])
    }

    @Test func shootingsCountUpToThePoint() throws {
        let race = try Self.fixture().race
        let martin = race.athletes[0]
        #expect(try race.shootingSummary(of: martin, at: Self.point("I2", in: race)) == "0")
        #expect(try race.shootingSummary(of: martin, at: Self.point("ST2", in: race)) == "0+1")
        #expect(try race.number(of: Self.point("ST2", in: race)) == 2)
        #expect(try race.number(of: Self.point("I2", in: race)) == 2)
        #expect(try race.number(of: Self.point("finish", in: race)) == 1)
    }

    @Test func theRangeShowsWhoIsShootingByLane() throws {
        let race = try Self.fixture().race
        #expect(race.onRange.map(\.bib) == ["2"])
        #expect(race.onRange.first?.shootings.last?.hitTargets == [true, true, false, false, false])
    }

    /// The first five shots at the targets in order, the spare rounds at those still standing.
    @Test func targetsFollowTheShotsWhenOnlyTheyAreKnown() {
        #expect(
            LiveRace.Shooting(shots: [false, true], penalties: 4, done: false).hitTargets
                == [false, true, false, false, false])
        #expect(
            LiveRace.Shooting(shots: [true, false, true, false, true, false, true], penalties: 1, done: false)
                .hitTargets == [true, true, true, false, true])
        #expect(LiveRace.Shooting(penalties: 1, done: true).hitTargets == nil)
    }

    /// Five marks in the order fired, those not fired yet to fire, until the athlete leaves the range.
    @Test func marksFollowTheShotsInOrder() throws {
        let shooting = try #require(LiveRace.Shooting(shots: [true, false, true], penalties: 1, done: false).marks())
        #expect(shooting.five == [.hit, .miss, .hit, .toFire, .toFire])
        #expect(shooting.spares.isEmpty)
        #expect(!shooting.relay)
        #expect(shooting.hits == 2 && shooting.misses == 1 && shooting.toFire == 2)

        let none = try #require(LiveRace.Shooting(shots: [], penalties: 0, done: false).marks())
        #expect(none.five == [LiveRace.Shooting.Mark](repeating: .toFire, count: 5))
        // Gone with shots untold: the targets they leave standing are misses.
        let left = try #require(LiveRace.Shooting(shots: [true, true, true, true], penalties: 1, done: true).marks())
        #expect(left.five == [.hit, .hit, .hit, .hit, .miss])

        #expect(
            LiveRace.Shooting(targets: [true, true, false, false, false], penalties: 3, done: false).marks() == nil)
        #expect(LiveRace.Shooting(penalties: 1, done: true).marks() == nil)
    }

    /// A relay's spare rounds follow the five, at most three.
    @Test func marksTellARelaysSpareRounds() throws {
        let relay = try #require(
            LiveRace.Shooting(
                shots: [true, false, true, false, true, false, true], penalties: 1, spares: 2, done: false
            )
            .marks())
        #expect(relay.five == [.hit, .miss, .hit, .miss, .hit])
        #expect(relay.spares == [.miss, .hit])
        #expect(relay.relay)
        #expect(relay.spareHits == 1 && relay.spareMisses == 1)

        let clean = try #require(LiveRace.Shooting(shots: [true, true], penalties: 0, spares: 0, done: false).marks())
        #expect(clean.relay)
        #expect(clean.spares.isEmpty)
        let many = try #require(
            LiveRace.Shooting(shots: Array(repeating: false, count: 9), penalties: 5, done: true).marks())
        #expect(many.spares.count == 3)
        #expect(many.relay)
    }

    /// A relay keeps room for its spare rounds from the first shot, the IBU's live feed telling none
    /// (`spares`), clean shooting or not; any other race keeps none.
    @Test func marksKeepARelaysRoomFromTheFirstShot() throws {
        let fromTheFeed = LiveRace.Shooting(shots: [true], penalties: 0, done: false)
        #expect(try #require(fromTheFeed.marks(relay: true)).relay)
        #expect(try #require(fromTheFeed.marks()).relay == false)
        let clean = LiveRace.Shooting(shots: Array(repeating: true, count: 5), penalties: 0, done: true)
        let marks = try #require(clean.marks(relay: true))
        #expect(marks.relay)
        #expect(marks.spares.isEmpty)
    }

    /// Targets told win over shots that lag behind them: no shots yet, or fewer hits than the targets
    /// show, and the targets show instead.
    @Test func targetsWinOverShotsThatLag() throws {
        let noShots = LiveRace.Shooting(
            shots: [], targets: [true, true, false, true, true], penalties: 1, done: true)
        #expect(noShots.marks() == nil)
        #expect(noShots.hitTargets == [true, true, false, true, true])
        let lagging = LiveRace.Shooting(
            shots: [true, false], targets: [true, true, true, false, false], penalties: 1, done: false)
        #expect(lagging.marks() == nil)
        // Shots that agree with the targets keep their order.
        let agreeing = LiveRace.Shooting(
            shots: [false, true, true], targets: [false, true, true, false, false], penalties: 1, done: false)
        #expect(try #require(agreeing.marks()).five == [.miss, .hit, .hit, .toFire, .toFire])
        // Shots alone, none fired yet: five to fire.
        #expect(try #require(LiveRace.Shooting(shots: [], penalties: 0, done: false).marks()).toFire == 5)
    }

    /// The results tell as much as a race known only at the finish, or before anyone reaches a point.
    @Test func aRaceTellsMoreThanItsResultsOncePastAPointBeforeTheFinish() throws {
        let fixture = try Self.fixture()
        #expect(fixture.race.tellsMoreThanResults)
        #expect(fixture.fromResults.allSatisfy { !$0.update.tellsMoreThanResults })
        let started = LiveRace(
            points: fixture.race.points,
            athletes: fixture.race.athletes.map {
                LiveRace.Athlete(
                    bib: $0.bib, athleteID: $0.athleteID, name: $0.name, shortName: $0.shortName, nation: $0.nation,
                    start: $0.start, passings: [], shootings: [])
            })
        #expect(!started.tellsMoreThanResults)
    }

    @Test func favoritesAreTheAthletesOrTheirNations() throws {
        let martin = try Self.fixture().race.athletes[0]
        #expect(FavoriteSet(athleteIDs: ["BTFRA00000000011"], nations: []).contains(martin))
        #expect(FavoriteSet(athleteIDs: [], nations: ["FRA"]).contains(martin))
        #expect(!FavoriteSet(athleteIDs: ["BTGER00000000012"], nations: ["NOR"]).contains(martin))
    }

    @Test func timesReadAsTheIBUWritesThem() {
        #expect(Duration.milliseconds(41_250).raceTime == "41.2")
        #expect(Duration.milliseconds(1_395_699).raceTime == "23:15.6")
        #expect(Duration.milliseconds(4_069_900).raceTime == "1:07:49.9")
        #expect(Duration.milliseconds(3_605_000).raceTime == "1:00:05.0")
        #expect(Duration.zero.raceTime == "0.0")
        #expect(Duration.milliseconds(1_800).raceGap == "+1.8")
        #expect(Duration.milliseconds(80_100).raceGap == "+1:20.1")
    }
}
