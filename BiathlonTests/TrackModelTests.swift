import BiathlonKit
import CoreGraphics
import Foundation
import Observation
import Testing

@testable import Biathlon

/// What the track's words read: the race as its latest update has it, without waiting for a frame drawn.
struct TrackModelTests {
    static let now = Date(timeIntervalSince1970: 1_765_440_000)

    /// The men's sprint of the calendar: three laps of 3.3 km, a shooting after each of the first two.
    static func model() throws -> TrackModel {
        let race = try sprint()
        return try #require(TrackModel(format: RaceFormat(race), scheduledStart: race.startTime))
    }

    static func sprint() throws -> Competition {
        try JSONDecoder.ibu.decode(
            Competition.self,
            from: Data(
                """
                {"RaceId": "BT2627SWRLCP01SMSP", "ShortDescription": "Men 10 km Sprint",
                 "StartTime": "2025-12-11T08:00:00Z", "StatusId": 1, "km": "10", "NrShootings": 2}
                """.utf8))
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

    /// The same athlete as the race tells it at `date` after it said nothing a while: through the range
    /// and timed at the second split already, kilometres further on than estimated.
    static func raceTimedFarOn(at date: Date) throws -> LiveRace {
        let start = Int64((now.timeIntervalSince1970 - 400) * 1_000)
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
                 "passings": [
                   {"point": "I1", "time": 300000, "rank": 1, "behind": 0},
                   {"point": "ST1", "time": 350000, "rank": 1, "behind": 0},
                   {"point": "I2", "time": 395000, "rank": 1, "behind": 0}
                 ],
                 "shootings": [{"lane": 3, "penalties": 0, "done": true}]}
              ]
            }
            """
        var race = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        race.updatedAt = date
        return race
    }

    /// A tap finds a dot where it is drawn: as it glides on after a race that moved it far, at the place
    /// it still is rather than the one it is going to.
    @Test func findsTheDotTappedWhereItIsDrawn() throws {
        let model = try Self.model()
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        let measure: (TrackLabelText) -> CGSize = { _ in CGSize(width: 60, height: 16) }
        model.update(try Self.race(shooting: false, at: Self.now), favorites: favorites, at: Self.now)
        let before = model.frame(at: Self.now, width: 330, selection: nil, glides: true, measure: measure)
        let was = try #require(before.dots.first { $0.id == "1" }).point

        let later = Self.now + 0.6
        model.update(try Self.raceTimedFarOn(at: later), favorites: favorites, at: later)
        let drawn = model.frame(at: later, width: 330, selection: nil, glides: true, measure: measure)
        let shown = try #require(drawn.dots.first { $0.id == "1" }).point
        let going = try #require(model.current(.folded)?.dots.first { $0.id == "1" }).point
        #expect(shown == was)
        #expect(going.x - shown.x > 22)
        // The estimate it glides to would miss it.
        #expect(model.current(.folded)?.athlete(near: shown) == nil)
        #expect(model.drawn(.folded)?.athlete(near: shown) == "1")
        #expect(model.drawn(.folded)?.athlete(near: going) == nil)
    }

    /// Unfolded, each athlete is on their lap's line: on the first lap's line before the range, in a
    /// block past its mark while shooting, clear of its penalty loop, on the second lap's line past it, faded there rather than
    /// glided back across the card. The folded line keeps its own frame: a tap on either finds the dot
    /// where that form draws it.
    @Test func drawsEachAthleteOnTheirLapUnfolded() throws {
        let model = try Self.model()
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        let measure: (TrackLabelText) -> CGSize = { _ in CGSize(width: 60, height: 16) }
        let geometry = model.lapsGeometry(width: 330, lead: 40)
        #expect((geometry.laps, geometry.lapKm) == (3, 3.3))
        #expect(model.rangeLaps == [1, 2])

        // A split halfway round each lap: the same mark across each line.
        model.update(try Self.race(shooting: false, at: Self.now), favorites: favorites, at: Self.now)
        #expect(model.splits == [1.65])
        func unfolded(at date: Date) -> TrackDot? {
            model.frame(.unfolded, at: date, width: 330, lead: 40, selection: nil, glides: false, measure: measure)
                .dots.first { $0.id == "1" }
        }
        let onCourse = try #require(unfolded(at: Self.now))
        #expect(onCourse.line == 1)
        #expect(onCourse.point.y == geometry.baseline(1))
        #expect((geometry.left...geometry.right).contains(onCourse.point.x))
        #expect(onCourse.radius == TrackLapsGeometry.radius)
        let folded = model.frame(at: Self.now, width: 330, selection: nil, glides: false, measure: measure)
        let line = try #require(folded.dots.first { $0.id == "1" }).point
        #expect(model.drawn(.folded)?.athlete(near: line) == "1")
        #expect(model.drawn(.unfolded)?.athlete(near: onCourse.point) == "1")

        let shooting = Self.now + 0.6
        model.update(try Self.race(shooting: true, at: shooting), favorites: favorites, at: shooting)
        let onRange = try #require(unfolded(at: shooting))
        // Clear of the dots riding the penalty loop beneath.
        #expect(
            onRange.point
                == CGPoint(
                    x: geometry.range(1).x + 14, y: geometry.penaltyLoop(1).minY - 2 * TrackLapsGeometry.radius - 1))

        let later = Self.now + 1.2
        model.update(try Self.raceTimedFarOn(at: later), favorites: favorites, at: later)
        let next = try #require(unfolded(at: later))
        #expect(next.line == 2)
        #expect(next.point.y == geometry.baseline(2))
    }

    /// The relief loaded for one venue places the dots there only: once the screen is on another venue,
    /// or on none, neither its loop nor its sources go on, whether the other's relief loads or not.
    @Test func usesTheReliefOfTheVenueItWasLoadedForOnly() throws {
        let format = try #require(RaceFormat(try Self.sprint()))
        let relief = TrackRelief(venue: "Lac-Blanc", course: CourseRelief.sample(venue: "Lac-Blanc"))
        #expect(relief.loop(at: "Lac-Blanc", for: format)?.km == 3.3)
        #expect(relief.attribution(at: "Lac-Blanc", for: format) == ["Fictional relief, for the sample data"])
        for venue in ["Hochfilzen", nil] as [String?] {
            #expect(relief.course(at: venue) == nil)
            #expect(relief.loop(at: venue, for: format) == nil)
            #expect(relief.attribution(at: venue, for: format) == nil)
        }
    }

    /// Seven athletes side by side on the second lap, more than a line's rows show apart: a pack,
    /// folded or unfolded.
    static func denseGroup() throws -> LiveRace {
        let start = Int64((Self.now.timeIntervalSince1970 - 400) * 1_000)
        let athletes = (1...7).map { bib in
            """
            {"bib": "\(bib)", "name": "ATHLETE \(bib).", "nation": "\(bib == 4 ? "FRA" : "NOR")", "start": \(start),
             "passings": [
               {"point": "I1", "time": 300000, "rank": \(bib), "behind": 0},
               {"point": "ST1", "time": 350000, "rank": \(bib), "behind": 0},
               {"point": "I2", "time": 395000, "rank": \(bib), "behind": 0}
             ],
             "shootings": [{"lane": \(bib), "penalties": 0, "done": true}]}
            """
        }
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
              "athletes": [\(athletes.joined(separator: ","))]
            }
            """
        var race = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        race.updatedAt = Self.now
        return race
    }

    /// Unfolded, more skiing together than a lap's rows show apart make a pack on that lap's line, as on
    /// the folded one: a pill on the second lap's line, the leader, the favourite and the athlete tapped
    /// still dots on its top row, their names clear of it, the others hidden in it, where a tap still
    /// finds one.
    @Test func packsADenseGroupOnItsLapsLine() throws {
        let model = try Self.model()
        let race = try Self.denseGroup()
        model.update(race, favorites: FavoriteSet(athleteIDs: [], nations: ["FRA"]), at: Self.now)
        let frame = model.frame(.unfolded, at: Self.now, width: 330, lead: 40, selection: "6", glides: false) { _ in
            CGSize(width: 60, height: 16)
        }
        let geometry = model.lapsGeometry(width: 330, lead: 40)
        let pack = try #require(frame.packs.first)
        #expect(frame.packs.count == 1)
        #expect(pack.line == geometry.line(2))
        #expect(pack.members == Set((1...7).map(String.init)))
        #expect(pack.hidden == ["2", "3", "5", "7"])
        let dots = Dictionary(frame.dots.map { ($0.id, $0) }) { first, _ in first }
        let shown = try ["1", "4", "6"].map { try #require(dots[$0]) }
        #expect(shown.allSatisfy { $0.opacity == 1 && $0.point.y == geometry.line(2).y(row: geometry.maxRow) })
        #expect(Set(shown.map(\.point.x)).count == 3)
        #expect(pack.hidden.allSatisfy { dots[$0]?.opacity == 0 })
        // Their names clear of the pill, whose count they would hide.
        #expect(frame.labels.count == 3)
        #expect(!frame.labels.contains { $0.frame.intersects(pack.frame(least: 24, within: 330)) }, "\(frame.labels)")
        // A tap on the pill's foot finds one it stands for.
        let tapped = model.drawn(.unfolded)?.athlete(
            near: CGPoint(x: (pack.minX + pack.maxX) / 2, y: geometry.baseline(2)))
        #expect(tapped.map(pack.hidden.contains) == true)
    }

    /// Unfolded, VoiceOver hears how many are on each lap, every lap told, as the lines show them;
    /// folded, none.
    @Test func tellsEveryLapUnfolded() throws {
        let model = try Self.model()
        model.update(
            try Self.race(shooting: false, at: Self.now), favorites: FavoriteSet(athleteIDs: [], nations: []),
            at: Self.now)
        let placements = model.placements(at: Self.now)
        #expect(model.racing(byLap: placements) == [1, 0, 0])
        let unfolded = TrackWords.summary(
            of: model, placements: placements, selection: nil, women: false, form: .unfolded)
        for (lap, count) in [(1, 1), (2, 0), (3, 0)] {
            #expect(unfolded.contains(String(localized: "\(count) on lap \(lap)")), "\(unfolded)")
        }
        let folded = TrackWords.summary(of: model, placements: placements, selection: nil, women: false)
        #expect(!folded.contains(String(localized: "\(1) on lap \(1)")), "\(folded)")
    }

    /// Folded, VoiceOver hears how many each pill stands for as soon as the track draws it: words read
    /// before, as the card's are after a jump through a paused replay, are read anew then, since
    /// nothing else would draw the card again while the track stands still.
    @Test func tellsAPackOnceDrawnToWordsReadBefore() throws {
        let model = try Self.model()
        model.update(
            try Self.denseGroup(), favorites: FavoriteSet(athleteIDs: [], nations: ["FRA"]), jumps: 1, at: Self.now)
        let placements = model.placements(at: Self.now)
        let told = Told()
        let before = withObservationTracking {
            TrackWords.summary(of: model, placements: placements, selection: nil, women: false)
        } onChange: {
            told.raise()
        }
        #expect(model.packs.counts.isEmpty, "\(before)")

        _ = model.frame(at: Self.now, width: 330, selection: nil, glides: false) { _ in CGSize(width: 60, height: 16) }
        let count = try #require(model.packs.counts.first)
        #expect(model.packs.counts == model.current(.folded)?.packs.map(\.members.count))
        #expect(told.raised, "The words read before the pack was drawn weren't read anew")
        let after = TrackWords.summary(of: model, placements: placements, selection: nil, women: false)
        #expect(after.contains(String(localized: "\(count) in a pack")), "\(after)")

        // Drawn again, the same pill: nothing to read anew.
        let again = Told()
        _ = withObservationTracking {
            model.packs.counts
        } onChange: {
            again.raise()
        }
        _ = model.frame(at: Self.now + 1, width: 330, selection: nil, glides: false) { _ in
            CGSize(width: 60, height: 16)
        }
        #expect(!again.raised, "The words read anew for the same pill")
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

    /// A mass start 60's five ranges are four shootings: the first at the end of the first lap for
    /// bibs 31 to 60, of the second for bibs 1 to 30, then one each. Bib 40 on the third lap's range
    /// is at the second shooting, and VoiceOver says so, not the third.
    @Test func saysEachRangeForTheShootingItsAthletesAreAt() throws {
        let race = try JSONDecoder.ibu.decode(
            Competition.self,
            from: Data(
                """
                {"RaceId": "BT2627SWRLCP01SMM6", "ShortDescription": "Men 15 km Mass Start 60",
                 "StartTime": "2025-12-11T07:45:00Z", "StatusId": 1, "km": "15", "NrShootings": 4, "NrLegs": 1,
                 "StartMode": "M", "ShootingPositions": "PPSS", "NrSpareRounds": 3, "PenaltySeconds": 0}
                """.utf8))
        let model = try #require(TrackModel(format: RaceFormat(race), scheduledStart: race.startTime))
        #expect(model.ranges == [2.5, 5, 7.5, 10, 12.5])
        #expect(model.shootings == [2.5: 1, 5: 1, 7.5: 2, 10: 3, 12.5: 4])

        let json = """
            {
              "points": [
                {"id": "ST1", "kind": "shooting"}, {"id": "ST2", "kind": "shooting"},
                {"id": "ST3", "kind": "shooting"}, {"id": "ST4", "kind": "shooting"},
                {"id": "finish", "kind": "finish"}
              ],
              "athletes": [
                {"bib": "40", "name": "FORTY A.", "nation": "NOR",
                 "passings": [{"point": "ST1", "time": 330000, "rank": 1, "behind": 0}],
                 "shootings": [{"lane": 3, "penalties": 0, "done": true}, {"lane": 3, "penalties": 0, "done": false}]}
              ]
            }
            """
        var live = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        live.updatedAt = Self.now
        model.update(live, favorites: FavoriteSet(athleteIDs: [], nations: []), at: Self.now)
        let placements = model.placements(at: Self.now)
        #expect(model.shooting(in: placements) == [7.5: 1])
        let summary = TrackWords.summary(of: model, placements: placements, selection: nil, women: false)
        #expect(summary.contains(String(localized: "\(1) at shooting \(2)")), "\(summary)")
        #expect(!summary.contains(String(localized: "\(1) at shooting \(3)")), "\(summary)")
    }

    /// The athlete the screen is locked on is named on the track, as one tapped is, wherever they ski;
    /// let go, only the leader is.
    @Test func namesTheAthleteLockedOn() throws {
        let model = try Self.model()
        func start(_ seconds: Double) -> Int64 { Int64((Self.now.timeIntervalSince1970 + seconds) * 1_000) }
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 1.65}, {"id": "ST1", "kind": "shooting"},
                {"id": "I2", "kind": "split", "km": 4.95}, {"id": "ST2", "kind": "shooting"},
                {"id": "I3", "kind": "split", "km": 8.25}, {"id": "finish", "kind": "finish"}
              ],
              "athletes": [
                {"bib": "1", "name": "ONE A.", "nation": "NOR", "start": \(start(-400)),
                 "passings": [{"point": "I1", "time": 300000, "rank": 1, "behind": 0}], "shootings": []},
                {"bib": "2", "name": "TWO B.", "nation": "FRA", "start": \(start(-200)),
                 "passings": [], "shootings": []}
              ]
            }
            """
        var live = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        live.updatedAt = Self.now
        model.update(live, favorites: FavoriteSet(athleteIDs: [], nations: []), at: Self.now)
        let measure: (TrackLabelText) -> CGSize = { _ in CGSize(width: 50, height: 16) }
        let free = model.frame(at: Self.now, width: 330, selection: nil, glides: false, measure: measure)
        #expect(free.dots.map(\.id).sorted() == ["1", "2"])
        #expect(free.labels.map(\.id) == ["1"])
        let locked = model.frame(at: Self.now, width: 330, selection: nil, locked: "2", glides: false, measure: measure)
        #expect(Set(locked.labels.map(\.id)) == ["1", "2"])
        let released = model.frame(at: Self.now, width: 330, selection: nil, glides: false, measure: measure)
        #expect(released.labels.map(\.id) == ["1"])
    }

    /// Without seeing the dots, VoiceOver picks the athletes in the order the field skis, from the
    /// front: a swipe up from no one the first, then each behind, no further than the last; a swipe down
    /// from no one the last. Those yet to start aren't on the track to pick. The athlete picked is told
    /// first.
    @Test func picksTheAthletesDownTheFieldFromTheFront() throws {
        let model = try Self.model()
        func start(_ seconds: Double) -> Int64 { Int64((Self.now.timeIntervalSince1970 + seconds) * 1_000) }
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 1.65}, {"id": "ST1", "kind": "shooting"},
                {"id": "I2", "kind": "split", "km": 4.95}, {"id": "ST2", "kind": "shooting"},
                {"id": "I3", "kind": "split", "km": 8.25}, {"id": "finish", "kind": "finish"}
              ],
              "athletes": [
                {"bib": "1", "name": "ONE A.", "nation": "NOR", "start": \(start(-400)),
                 "passings": [{"point": "I1", "time": 300000, "rank": 1, "behind": 0}], "shootings": []},
                {"bib": "2", "name": "TWO B.", "nation": "FRA", "start": \(start(-370)),
                 "passings": [{"point": "I1", "time": 300000, "rank": 1, "behind": 0}], "shootings": []},
                {"bib": "3", "name": "THREE C.", "nation": "GER", "start": \(start(60)),
                 "passings": [], "shootings": []}
              ]
            }
            """
        var live = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        live.updatedAt = Self.now
        model.update(live, favorites: FavoriteSet(athleteIDs: [], nations: []), at: Self.now)
        let placements = model.placements(at: Self.now)
        #expect(model.courseOrder(in: placements) == ["1", "2"])

        let first = model.selection(1, from: nil, in: placements)
        #expect(first == "1")
        #expect(model.selection(1, from: first, in: placements) == "2")
        #expect(model.selection(1, from: "2", in: placements) == "2")
        #expect(model.selection(-1, from: "2", in: placements) == "1")
        #expect(model.selection(-1, from: nil, in: placements) == "2")

        let summary = TrackWords.summary(of: model, placements: placements, selection: "2", women: false)
        #expect(summary.hasPrefix("TWO B., "), "\(summary)")
    }
}

/// Whether an observation saw a change, from whichever thread it tells it on.
private nonisolated final class Told: @unchecked Sendable {
    private let lock = NSLock()
    private var seen = false

    var raised: Bool { lock.withLock { seen } }

    func raise() { lock.withLock { seen = true } }
}
