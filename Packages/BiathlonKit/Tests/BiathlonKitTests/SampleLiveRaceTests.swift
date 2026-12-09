#if DEBUG
    import Foundation
    import Testing

    @testable import BiathlonKit

    /// The sample's live race (`--sample-live`), which the live screens and their UI tests show.
    struct SampleLiveRaceTests {
        /// The live race when the sample starts, whichever of the sample's kinds of race it is.
        static func races() -> [SampleLiveRace] {
            let now = date("2026-12-03T12:00:00Z")
            let event = SampleCircuits.Event(
                season: .init(rawValue: "2627"), circuit: .worldCup, code: "SWRLCP01", place: "Nordvik",
                nation: "NOR", start: now)
            return [RaceKind.menSprint, .womenSprint, .menPursuit, .womenPursuit].map { kind in
                SampleLiveRace(
                    SampleCircuits.Race(event: event, kind: kind, start: now - 20 * 60, isOver: false, isLive: true))
            }
        }

        /// What the race screen shows as it opens: someone on the range, for the minute after the
        /// sample starts, then again within 20 seconds at any time for two minutes, which the UI
        /// tests wait for.
        @Test(arguments: races()) func someoneIsShootingAsTheSampleStarts(race: SampleLiveRace) {
            let launch = race.start + 20 * 60
            for second in 0...45 {
                #expect(
                    !race.race(at: launch + TimeInterval(second)).onRange.isEmpty, "\(second) s after the sample starts"
                )
            }
            var empty = 0
            for second in 46...180 {
                empty = race.race(at: launch + TimeInterval(second)).onRange.isEmpty ? empty + 1 : 0
                #expect(empty < 20, "\(second) s after the sample starts")
            }
            let live = race.race(at: launch)
            #expect(live.latestPoint != nil)
            #expect(live.onRange.allSatisfy { $0.shootings.last?.hitTargets?.count == 5 })
        }

        @Test(arguments: races()) func everyPointRanksItsAthletes(race: SampleLiveRace) {
            let live = race.race(at: race.start + 20 * 60)
            for point in live.points {
                let standings = live.standings(at: point).filter { $0.passing != nil }
                #expect(standings.map(\.rank) == standings.indices.map { String($0 + 1) })
                #expect(standings.first?.gap == nil)
            }
        }

        @Test(arguments: races()) func everyoneFinishes(race: SampleLiveRace) throws {
            let live = race.race(at: race.start + 2 * 3_600)
            let finish = try #require(live.points.last)
            #expect(live.standings(at: finish).count == race.athletes.count)
            #expect(live.onRange.isEmpty)
            #expect(live.athletes.allSatisfy { $0.shootings.count == race.shootings })
        }

        /// The live race's connection starts with the race as it is; any other race has nothing to tell.
        @Test func theSourceRunsTheLiveRaceOnly() async throws {
            let now = Date.now
            let id = try #require(SampleCircuits(now: now, liveRace: true).liveRace?.id)
            let source = LiveRaceSource.sample(now: now)
            for await race in source.follow(raceID: id, onFailure: { _ in }) {
                #expect(race.athletes.count == 10)
                #expect(race.updatedAt != nil)
                break
            }
            for await race in source.follow(raceID: "BT2627SWRLCP01SMIN", onFailure: { _ in }) {
                #expect(race == LiveRace())
                break
            }
        }
    }

    extension SampleLiveRaceTests {
        /// At 60 times real time, half a minute of the race goes by in about half a second, its
        /// `updatedAt` with it.
        @Test func theSourceRunsTheRaceAtItsSpeed() async throws {
            let now = Date.now
            let id = try #require(SampleCircuits(now: now, liveRace: true).liveRace?.id)
            let clock = ContinuousClock()
            let started = clock.now
            var first: Date?
            for await race in LiveRaceSource.sample(now: now, speed: 60).follow(raceID: id, onFailure: { _ in }) {
                let updatedAt = try #require(race.updatedAt)
                first = first ?? updatedAt
                if let first, updatedAt.timeIntervalSince(first) >= 30 { break }
            }
            #expect(clock.now - started < .seconds(5))
        }
    }

    /// The design lab's race, at any date of a field the size of a World Cup's.
    struct SampleRaceRunTests {
        @Test func aLargerFieldRunsToItsLastFinish() throws {
            let start = date("2026-12-03T12:00:00Z")
            let run = SampleRaceRun(start: start, fieldSize: 40)
            let finished = run.race(at: run.end)
            let finish = try #require(finished.points.last)
            #expect(finished.athletes.count == 40)
            #expect(Set(finished.athletes.map(\.athleteID)).count == 40)
            #expect(finished.standings(at: finish).allSatisfy { $0.passing != nil })
            #expect(run.race(at: run.end - 1).standings(at: finish).contains { $0.passing == nil })
            #expect(run.rangeOpenings.count == 2)
            #expect(run.rangeOpenings == run.rangeOpenings.sorted())
            #expect(run.rangeOpenings.allSatisfy { $0 > start && $0 < run.end })
        }
    }

    extension SampleLiveRace: CustomTestStringConvertible {
        public var testDescription: String { id }
    }
#endif
