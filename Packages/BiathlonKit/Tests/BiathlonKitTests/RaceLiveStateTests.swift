import Foundation
import Testing

@testable import BiathlonKit

/// `Fixtures/live-activity.json` is shared with the server (`server/test`): the server
/// builds each state from its results and sends it as the Live Activity's
/// `content-state`, which ActivityKit decodes with a plain `JSONDecoder`, with its
/// `relevance-score`, which the app's local updates give as well.
struct RaceLiveStateTests {
    struct Case: Decodable, CustomTestStringConvertible {
        let name: String
        let state: RaceLiveState?
        let relevanceScore: Double?
        var testDescription: String { name }
    }

    /// As ActivityKit reads a `content-state`: default decoding strategies.
    static func cases() throws -> [Case] {
        let url = try #require(
            Bundle.module.url(forResource: "live-activity", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    @Test(arguments: try cases())
    func decodesTheServersState(_ example: Case) {
        #expect(example.state?.relevanceScore == example.relevanceScore)
    }

    @Test func roundTripsThroughDefaultCoding() throws {
        let state = try #require(Self.cases().compactMap(\.state).first)
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(RaceLiveState.self, from: data) == state)
    }

    /// Each `activity` of `Fixtures/live-race.json`, what the server shows of a race as it is run,
    /// in the state of a live race, as ActivityKit decodes it.
    static func activities() throws -> [RaceLiveState] {
        let url = try #require(
            Bundle.module.url(forResource: "live-race", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let activities = try #require(fixture["activities"] as? [[String: Any]])
        return try activities.map { activity in
            var state = try #require(activity["activity"] as? [String: Any])
            state["phase"] = "live"
            state["startTime"] = 0
            return try JSONDecoder().decode(RaceLiveState.self, from: JSONSerialization.data(withJSONObject: state))
        }
    }

    @Test func decodesTheRaceAsItIsRun() throws {
        let states = try Self.activities()
        #expect(
            states.map(\.point) == [.init(kind: .split, number: 2, km: 5), .init(kind: .split, number: 1, km: 6), nil])
        let exit = try #require(states.first?.rangeExit)
        #expect(exit.number == 1)
        #expect(Nation.titled(exit.name, nation: exit.nation) == "🇳🇴 HAUGEN I.")
        #expect(exit.shooting.hitTargets == [true, true, true, true, true])
        #expect((exit.rank, exit.behind) == (3, "+17.2"))
        #expect(states[1].rangeExit?.shooting.spares == 2)
        #expect(states[2].rangeExit?.shooting.hitTargets == nil)
        #expect(states[2].rangeExit?.behind == "+3.1")
        for state in states {
            #expect(try JSONDecoder().decode(RaceLiveState.self, from: JSONEncoder().encode(state)) == state)
        }
    }

    @Test func activitiesOfLaterRacesStartShortlyBeforeTheStart() {
        let start = date("2026-11-26T15:15:00Z")
        #expect(
            RaceLiveState.activityStart(raceStart: start, now: date("2026-11-24T09:00:00Z"))
                == date("2026-11-26T14:45:00Z"))
        #expect(RaceLiveState.activityStart(raceStart: start, now: date("2026-11-26T15:00:00Z")) == nil)
        #expect(RaceLiveState.activityStart(raceStart: start, now: date("2026-11-26T15:30:00Z")) == nil)
    }
}
