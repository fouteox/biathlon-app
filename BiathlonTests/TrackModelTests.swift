import BiathlonKit
import CoreGraphics
import Foundation
import Testing

@testable import Biathlon

/// What the track's words read: the race as its latest update has it, without waiting for a frame drawn.
struct TrackModelTests {
    static let now = Date(timeIntervalSince1970: 1_765_440_000)

    /// The men's sprint of the calendar: three laps of 3.3 km, a shooting after each of the first two.
    static func model() throws -> TrackModel {
        let race = try JSONDecoder.ibu.decode(
            Competition.self,
            from: Data(
                """
                {"RaceId": "BT2627SWRLCP01SMSP", "ShortDescription": "Men 10 km Sprint",
                 "StartTime": "2025-12-11T08:00:00Z", "StatusId": 1, "km": "10", "NrShootings": 2}
                """.utf8))
        return try #require(TrackModel(format: RaceFormat(race), scheduledStart: race.startTime))
    }

    /// One athlete, past the first split and on the way to the range of the first shooting, as the race
    /// tells it at `date`: on that range once `shooting`.
    static func race(shooting: Bool, at date: Date) throws -> LiveRace {
        let start = Int64((now.timeIntervalSince1970 - 400) * 1_000)
        let shootings = shooting ? #"[{"lane": 3, "penalties": 0, "done": false}]"# : "[]"
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 1.65},
                {"id": "ST1", "kind": "shooting"},
                {"id": "I2", "kind": "split", "km": 4.95},
                {"id": "ST2", "kind": "shooting"},
                {"id": "I3", "kind": "split", "km": 8.25},
                {"id": "finish", "kind": "finish"}
              ],
              "athletes": [
                {"bib": "1", "name": "ONE A.", "nation": "NOR", "start": \(start),
                 "passings": [{"point": "I1", "time": 300000, "rank": 1, "behind": 0}], "shootings": \(shootings)}
              ]
            }
            """
        var race = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        race.updatedAt = date
        return race
    }

    /// Once a frame is drawn, a race that puts the athlete on the range is told at once, the count
    /// beside its mark and the words, rather than at the next frame drawn, or never should the feed stop.
    @Test func tellsEachRaceAtOnceWithoutAFrameDrawn() throws {
        let model = try Self.model()
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        model.update(try Self.race(shooting: false, at: Self.now), favorites: favorites, at: Self.now)
        _ = model.frame(at: Self.now, width: 330, selection: nil, glides: false) { _ in CGSize(width: 60, height: 16) }
        #expect(model.shooting(in: model.placements(at: Self.now)).isEmpty)

        let later = Self.now + 0.1
        model.update(try Self.race(shooting: true, at: later), favorites: favorites, at: later)
        let placements = model.placements(at: later)
        #expect(model.shooting(in: placements) == [try #require(model.ranges.first): 1])
        let summary = TrackWords.summary(of: model, placements: placements, selection: nil, women: false)
        #expect(summary.contains(String(localized: "\(1) at shooting \(1)")), "\(summary)")
    }
}
