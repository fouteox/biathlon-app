#if DEBUG
    import Foundation
    import Testing

    @testable import BiathlonKit

    /// The sample's live race (`--sample-live`), which the live screens and their UI tests show.
    struct SampleLiveRaceTests {
        /// The live race when the sample starts, whichever of the sample's kinds of race it is.
        static func races() -> [SampleLiveRace] {
            [RaceKind.menSprint, .womenSprint, .menPursuit, .womenPursuit].map { race($0) }
        }

        /// The live race head to head (`--sample-format`), as a mass start or a pursuit.
        static func headToHeadRaces() -> [SampleLiveRace] {
            [RaceKind.menMassStart, .womenMassStart, .menPursuit, .womenPursuit].map { race($0, headToHead: true) }
        }

        static func race(_ kind: RaceKind, headToHead: Bool = false) -> SampleLiveRace {
            SampleLiveRace(circuitsRace(kind, headToHead: headToHead))
        }

        /// The race as the sample's calendar has it.
        static func circuitsRace(_ kind: RaceKind, headToHead: Bool = false) -> SampleCircuits.Race {
            let now = date("2026-12-03T12:00:00Z")
            let event = SampleCircuits.Event(
                season: .init(rawValue: "2627"), circuit: .worldCup, code: "SWRLCP01", place: "Nordvik",
                nation: "NOR", start: now)
            var race = SampleCircuits.Race(event: event, kind: kind, start: now - 20 * 60, isOver: false, isLive: true)
            race.headToHead = headToHead
            return race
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

        @Test(arguments: races() + headToHeadRaces()) func everyPointRanksItsAthletes(race: SampleLiveRace) {
            for minutes in [20.0, 120] {
                let live = race.race(at: race.start + minutes * 60)
                for point in live.points {
                    let standings = live.standings(at: point).filter { $0.passing != nil }
                    #expect(standings.map(\.rank) == standings.indices.map { String($0 + 1) })
                    #expect(standings.first?.gap == nil)
                }
            }
        }

        @Test(arguments: races()) func everyoneFinishes(race: SampleLiveRace) throws {
            let live = race.race(at: race.start + 2 * 3_600)
            let finish = try #require(live.points.last)
            #expect(live.standings(at: finish).count == race.athletes.count)
            #expect(live.onRange.isEmpty)
            #expect(live.athletes.allSatisfy { $0.shootings.count == race.shootings })
        }

        /// One at a time too, a split halfway round each lap as the race's format has the laps, so
        /// that the track places the athletes on the race's course: none past the finish, nor a lap
        /// short of it, a mass start 60's six laps for four shootings.
        @Test(arguments: [RaceKind.menSprint, .womenSprint, .menPursuit, .womenPursuit, .menMassStart60])
        func eachSplitIsHalfwayRoundItsLap(kind: RaceKind) throws {
            let race = Self.race(kind)
            let format = try #require(Self.circuitsRace(kind).raceFormat)
            let lapKm = try #require(format.lapKm)
            let laps = try #require(format.laps.first)
            let splits = race.race(at: race.start).points.filter { $0.kind == .split }.compactMap(\.km)
            #expect(splits == (1...laps).map { (Double($0) - 0.5) * lapKm })
            #expect(splits.allSatisfy { $0 < Double(laps) * lapKm })
        }

        /// One at a time, a mass start 60 runs its six laps, its first range after the second for the
        /// sample's bibs, as the track has them: each athlete passes the points in the order the track
        /// lays them along the course, the finish last, after the sixth lap's split.
        @Test(arguments: [RaceKind.menMassStart60, .womenMassStart60])
        func aMassStart60RunsTheLapsTheTrackHas(kind: RaceKind) throws {
            let race = Self.race(kind)
            let course = try #require(Self.circuitsRace(kind).raceFormat.flatMap(TrackCourse.init(format:)))
            #expect(course.laps == 6)
            let live = race.race(at: race.start + 3 * 3_600)
            for athlete in live.athletes {
                let passed = athlete.passings.sorted { $0.time < $1.time }.map(\.point)
                #expect(passed == course.route(of: athlete.bib, in: live).map(\.point), "\(athlete.bib)")
                #expect(passed.suffix(2) == ["I6", "finish"], "\(athlete.bib)")
                #expect(athlete.shootings.count == 4)
            }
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
        /// At 10 times real time, half a minute of the race goes by in about 3 seconds, its
        /// `updatedAt` with it, where real time would take 30.
        ///
        /// The race's clock runs from `now` whether anyone follows it or not, and once the race is
        /// over nothing changes and the source says nothing more. On a busy machine, as the Linux CI
        /// with the track's tests beside it, this test can wait half a minute for a thread before
        /// its first message: at 60 times, the race was then over, and the test waited forever. At
        /// 10 times the race has minutes left, the time is counted from the first message, and
        /// the time limit turns any other wait into a failure that names this test.
        @Test(.timeLimit(.minutes(1))) func theSourceRunsTheRaceAtItsSpeed() async throws {
            let now = Date.now
            let id = try #require(SampleCircuits(now: now, liveRace: true).liveRace?.id)
            let clock = ContinuousClock()
            var started: ContinuousClock.Instant?
            var first: Date?
            for await race in LiveRaceSource.sample(now: now, speed: 10).follow(raceID: id, onFailure: { _ in }) {
                let updatedAt = try #require(race.updatedAt)
                started = started ?? clock.now
                first = first ?? updatedAt
                if let first, updatedAt.timeIntervalSince(first) >= 30 { break }
            }
            let elapsed = try #require(started).duration(to: clock.now)
            #expect(elapsed < .seconds(15))
        }
    }

    /// Head to head (`--sample-format`), for the race order to be seen and tested.
    extension SampleLiveRaceTests {
        /// Everyone still in the race reaches every point, each at its distance, as the live feed gives
        /// it; bib 7 gives up past the third shooting, and in a pursuit the leader laps bib 10.
        @Test(arguments: headToHeadRaces()) func everyoneInTheRaceReachesEveryPoint(race: SampleLiveRace) {
            let live = race.race(at: race.start + 2 * 3_600)
            let points = live.points.map(\.id)
            #expect(points == ["I1", "ST1", "I2", "ST2", "I3", "ST3", "I4", "ST4", "I5", "finish"])
            #expect(live.points.count { $0.kind == .shooting } == 4)
            #expect(live.points.compactMap(\.km).count == points.count)
            #expect(live.points.compactMap(\.km) == live.points.compactMap(\.km).sorted())
            let pursuit = race.id.hasSuffix("PU")
            #expect(live.athletes.filter { $0.irm != nil }.map(\.bib) == (pursuit ? ["7", "10"] : ["7"]))
            for athlete in live.athletes {
                let passed = athlete.passings.map(\.point)
                #expect(passed == Array(points.prefix(passed.count)), "bib \(athlete.bib)")
                switch athlete.irm {
                case nil: #expect(passed == points, "bib \(athlete.bib)")
                case "DNF": #expect(athlete.bib == "7" && passed.last == "ST3")
                case let irm: #expect(irm == "LAP" && athlete.bib == "10" && passed.count < points.count - 2)
                }
            }
            let finish = live.standings(at: live.points[live.points.count - 1])
            #expect(finish.suffix(pursuit ? 2 : 1).map(\.rank) == (pursuit ? ["DNF", "LAP"] : ["DNF"]))
            #expect(live.athletes.allSatisfy { $0.start == nil })
        }

        /// A mass start sets off together, a pursuit at the gaps of the sprint; packs form, and each
        /// range reshuffles them.
        @Test(arguments: headToHeadRaces()) func packsReshuffleAtEachRange(race: SampleLiveRace) throws {
            let live = race.race(at: race.start + 2 * 3_600)
            func order(at id: String) -> [String] {
                live.standings(at: live.points.first { $0.id == id }!).filter { $0.passing != nil }.map(\.athlete.bib)
            }
            let first = live.standings(at: live.points[0]).compactMap(\.passing)
            if race.id.hasSuffix("PU") {
                #expect(order(at: "I1") == race.athletes.indices.map { String($0 + 1) })
                #expect(try #require(first.last).behind > .seconds(120))
            } else {
                #expect(try #require(first.last).behind < .seconds(15))
            }
            #expect(zip(first.dropFirst(), first).contains { $0.time - $1.time < .seconds(1) })
            for shooting in 1...race.shootings {
                let out = order(at: "ST\(shooting)")
                #expect(out != order(at: "I\(shooting)").filter(out.contains), "shooting \(shooting)")
            }
        }

        /// The same race on every run, for the UI tests: nothing in it is drawn at random.
        @Test(arguments: [RaceKind.menMassStart, .womenPursuit]) func isTheSameOnEveryRun(kind: RaceKind) {
            let (one, other) = (Self.race(kind, headToHead: true), Self.race(kind, headToHead: true))
            for minutes in stride(from: 0.0, through: 60, by: 0.75) {
                #expect(one.race(at: one.start + minutes * 60) == other.race(at: other.start + minutes * 60))
            }
        }

        /// `--sample-format` makes the World Cup's first pursuit to come live, run as a pursuit or as
        /// a mass start, as its calendar entry tells; without it, the race to come is, one at a time.
        @Test func theCalendarTellsTheFormat() async throws {
            let now = date("2026-12-11T12:00:00Z")
            for start in [RaceFormat.Start.pursuit, .mass] {
                let feed = try await IBUClient.sample(now: now, liveRace: true, start: start).homeFeed(
                    of: .worldCup, now: now)
                #expect(feed.live.flatMap { RaceFormat($0) }?.start == start)
                #expect(SampleCircuits(now: now, liveRace: true, start: start).liveRace?.headToHead == true)
            }
            let calm = try #require(SampleCircuits(now: now, liveRace: true).liveRace)
            #expect(calm.kind == .menSprint && !calm.headToHead)
        }
    }

    extension SampleLiveRace: CustomTestStringConvertible {
        public var testDescription: String { id }
    }
#endif
