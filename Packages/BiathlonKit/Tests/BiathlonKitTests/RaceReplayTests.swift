import Foundation
import Testing

@testable import BiathlonKit

/// A race the server kept, played back. `Fixtures/stored-sprint.json` is what the server kept of the
/// men's sprint of Le Grand-Bornand on 2026-12-11 (`GET /v1/races/:raceId/race`), trimmed to seven
/// athletes, ranked again among them, their names made up: kept before the server dated anyone out of
/// the race, it has a DNS and a DNF without `outAt`.
struct RaceReplayTests {
    static let sprint = RaceFormat(
        laps: [3], lapKm: 3.3, positions: [.prone, .standing], spareRounds: 0, penalty: .loop(metres: 150),
        start: .interval)

    static func storedSprint() throws -> LiveRace {
        let url = try #require(
            Bundle.module.url(forResource: "stored-sprint", withExtension: "json", subdirectory: "Fixtures"))
        guard case .race(let race) = try JSONDecoder().decode(LiveMessage.self, from: Data(contentsOf: url)) else {
            throw FixtureError.notARace
        }
        return race
    }

    enum FixtureError: Error { case notARace }

    static func replay(_ race: LiveRace, format: RaceFormat? = sprint, scheduled: Date? = nil) throws -> RaceReplay {
        try #require(RaceReplay(race: race, format: format, scheduledStart: scheduled))
    }

    static func ms(_ milliseconds: Int64) -> Date { Date(millisecondsSince1970: milliseconds) }

    static func athlete(_ bib: String, in race: LiveRace) throws -> LiveRace.Athlete {
        try #require(race.athletes.first { $0.bib == bib })
    }

    // MARK: Bounds and chapters

    /// From the first start, bib 1's, to the last finish, bib 105's: the DNF's race stops earlier.
    @Test func boundsRunFromTheFirstStartToTheLastFinish() throws {
        let replay = try Self.replay(Self.storedSprint())
        #expect(replay.firstStart == Self.ms(1_796_994_930_000))
        #expect(replay.bounds == Self.ms(1_796_994_930_000)...Self.ms(1_796_998_050_000 + 1_630_400))
    }

    /// The start, each range as the first athlete reaches it, the first finish.
    @Test func chaptersAreTheStartEachRangeAndTheFirstFinish() throws {
        let replay = try Self.replay(Self.storedSprint())
        #expect(replay.chapters.map(\.kind) == [.start, .shooting(1), .shooting(2), .finish])
        #expect(
            replay.chapters.map(\.date) == [
                Self.ms(1_796_994_930_000), Self.ms(1_796_995_395_879), Self.ms(1_796_995_903_154),
                Self.ms(1_796_994_930_000 + 1_462_600),
            ])
        let tir1 = replay.chapters[1].date
        #expect(replay.chapterIndex(at: replay.bounds.lowerBound - 60) == 0)
        #expect(replay.chapterIndex(at: replay.bounds.lowerBound) == 0)
        #expect(replay.chapterIndex(at: tir1 - 0.001) == 0)
        #expect(replay.chapterIndex(at: tir1) == 1)
        #expect(replay.chapterIndex(at: replay.chapters[2].date + 60) == 2)
        #expect(replay.chapterIndex(at: replay.bounds.upperBound + 60) == 3)
    }

    /// A race known from its results only times no range: its start and first finish only. Nor do a
    /// relay's ranges make chapters, which its exchanges will.
    @Test func untimedRangesAndRelaysHaveNoRangeChapters() throws {
        let race = try LiveRaceTests.fixture().fromResults[0].update
        let individual = try Self.replay(race, format: nil)
        #expect(individual.chapters.map(\.kind) == [.start, .finish])
        let relay = try LiveRaceTests.fixture().fromResults[1].update
        let replay = try Self.replay(relay, format: nil, scheduled: date("2026-12-06T13:15:00Z"))
        #expect(replay.chapters.map(\.kind) == [.start, .finish])
        #expect(replay.bounds.lowerBound == date("2026-12-06T13:15:00Z"))
    }

    /// Nothing to replay: no passing, or a race head to head with no start to time it from.
    @Test func aRaceThatTellsNothingDatedHasNoReplay() throws {
        let started = LiveRace(
            points: [.init(id: "F", kind: .finish)],
            athletes: [
                .init(
                    bib: "1", athleteID: nil, name: "A", shortName: nil, nation: nil, start: nil, passings: [],
                    shootings: [])
            ])
        #expect(RaceReplay(race: started, format: Self.sprint, scheduledStart: .now) == nil)
        let untimed = try LiveRaceTests.fixture().fromResults[1].update
        #expect(RaceReplay(race: untimed, format: nil, scheduledStart: nil) == nil)
    }

    // MARK: A sprint at chosen dates

    /// Before the start, the start list: nobody timed, on a range or out of the race yet.
    @Test func beforeTheStartNothingIsTold() throws {
        let stored = try Self.storedSprint()
        let replay = try Self.replay(stored)
        let date = replay.bounds.lowerBound - 60
        let race = replay.race(at: date)
        #expect(race.updatedAt == date)
        #expect(race.points == stored.points)
        #expect(race.athletes.map(\.bib) == stored.athletes.map(\.bib))
        #expect(race.athletes.map(\.start) == stored.athletes.map(\.start))
        #expect(race.athletes.allSatisfy { $0.passings.isEmpty && $0.shootings.isEmpty && $0.irm == nil })
        #expect(race.latestPoint == nil)
    }

    /// Each passing done by then, ranked among those done at its point, its gap to the first of them.
    @Test func midRaceOnlyThePassingsDoneShow() throws {
        let replay = try Self.replay(Self.storedSprint())
        // Bib 4 at the first split, after bibs 1 and 2, before bib 1 reaches the second.
        let race = replay.race(at: Self.ms(1_796_995_020_000 + 121_800))
        let split = try LiveRaceTests.point("I12N", in: race)
        #expect(race.latestPoint == split)
        let standings = race.standings(at: split)
        #expect(standings.map(\.athlete.bib) == ["1", "4", "2"])
        #expect(standings.map(\.rank) == ["1", "2", "3"])
        #expect(standings.map(\.gap) == [nil, .milliseconds(5_500), .milliseconds(6_500)])
        #expect(
            standings.map { $0.passing?.time } == [
                .milliseconds(116_300), .milliseconds(121_800), .milliseconds(122_800),
            ])
        #expect(race.athletes.allSatisfy { $0.passings.count <= 1 })
    }

    /// On the range from the arrival the feed told to the departure: under way, the shots falling,
    /// the misses so far its penalties; done and as kept once left.
    @Test func aShootingUnderWayShowsUnderWay() throws {
        let stored = try Self.storedSprint()
        let replay = try Self.replay(stored)
        let kept = try #require(Self.athlete("1", in: stored).shootings.first)
        let (arrival, departure) = (try #require(kept.arrival), try #require(kept.departure))
        #expect(try Self.athlete("1", in: replay.race(at: arrival - 0.001)).shootings.isEmpty)
        var fired: [Int] = []
        for second in stride(from: 0.0, to: departure.timeIntervalSince(arrival), by: 1) {
            let race = replay.race(at: arrival + second)
            #expect(race.onRange.map(\.bib) == ["1"])
            let shooting = try #require(Self.athlete("1", in: race).shootings.first)
            #expect(!shooting.done)
            #expect(shooting.arrival == arrival && shooting.departure == nil)
            let shots = try #require(shooting.shots)
            #expect(shooting.penalties == shots.count { !$0 })
            #expect(shooting.targets?.count { $0 } == shots.count { $0 })
            fired.append(shots.count)
        }
        #expect(fired == fired.sorted() && fired.first == 0 && fired.last == 5)
        let left = replay.race(at: departure)
        #expect(try Self.athlete("1", in: left).shootings == [kept])
        #expect(left.onRange.isEmpty)
        // The range entrance, timed before the arrival, shows; the way out, after the departure, not yet.
        #expect(try Self.athlete("1", in: replay.race(at: arrival)).passings.last?.point == "R1SN")
        #expect(try Self.athlete("1", in: left).passings.last?.point == "R1SN")
    }

    /// Kept before the server dated them: the DNS out at their start, the DNF once the race tells no
    /// more of them, past their last passing and their last range.
    @Test func outOfTheRaceWithoutTheServersDate() throws {
        let replay = try Self.replay(Self.storedSprint())
        let dns = Self.ms(1_796_994_990_000)
        #expect(try Self.athlete("3", in: replay.race(at: dns - 0.001)).irm == nil)
        #expect(try Self.athlete("3", in: replay.race(at: dns)).irm == "DNS")
        let lastPassing = Self.ms(1_796_997_570_000 + 1_163_800)
        let before = try Self.athlete("89", in: replay.race(at: lastPassing - 0.001))
        #expect(before.irm == nil)
        #expect(before.passings.count == 7)
        let out = try Self.athlete("89", in: replay.race(at: lastPassing))
        #expect(out.irm == "DNF")
        #expect(out.passings.count == 8)
        #expect(out.outAt == nil)
    }

    /// Out once the server first knew it, `outAt`, and with it; never before the race last tells of
    /// them, and at the end at the latest, for the replay to end on the race as kept.
    @Test func outOfTheRaceFromTheServersDate() throws {
        let fixture = try LiveRaceTests.fixture().race
        let replay = try Self.replay(fixture)
        let outAt = Self.ms(1_796_909_190_000)
        #expect(try Self.athlete("4", in: replay.race(at: outAt - 0.001)).irm == nil)
        let out = try Self.athlete("4", in: replay.race(at: outAt))
        #expect(out.irm == "DNF")
        #expect(out.outAt == outAt)

        func lund(outAt: Date) throws -> LiveRace {
            var race = fixture
            let lund = try Self.athlete("4", in: race)
            race.athletes[3] = lund.replacing(
                irm: "DNF", outAt: outAt, passings: lund.passings, shootings: lund.shootings)
            return race
        }
        // Told out before leaving the range, out once off it.
        let early = try Self.replay(lund(outAt: Self.ms(1_796_909_000_000)))
        let departure = Self.ms(1_796_909_079_600)
        #expect(try Self.athlete("4", in: early.race(at: departure - 0.001)).irm == nil)
        #expect(try Self.athlete("4", in: early.race(at: departure)).irm == "DNF")
        // Told out long after the race, out at its end.
        let late = try Self.replay(lund(outAt: replay.bounds.upperBound + 3_600))
        #expect(try Self.athlete("4", in: late.race(at: late.bounds.upperBound - 0.001)).irm == nil)
        #expect(try Self.athlete("4", in: late.race(at: late.bounds.upperBound)).irm == "DNF")
    }

    /// Without the server's date, an athlete timed at the finish whom the results put out of the
    /// race, DSQ, is out once the race is over.
    @Test func aRulingAfterTheFinishIsToldAtTheEnd() throws {
        var stored = try Self.storedSprint()
        let winner = try Self.athlete("40", in: stored)
        stored.athletes[4] = winner.replacing(
            irm: "DSQ", outAt: nil, passings: winner.passings, shootings: winner.shootings)
        let replay = try Self.replay(stored)
        let finish = Self.ms(1_796_996_100_000 + 1_375_400)
        #expect(try Self.athlete("40", in: replay.race(at: finish)).irm == nil)
        #expect(try Self.athlete("40", in: replay.race(at: replay.bounds.upperBound - 0.001)).irm == nil)
        #expect(try Self.athlete("40", in: replay.race(at: replay.bounds.upperBound)).irm == "DSQ")
    }

    /// From the last finish on, the race as kept.
    @Test func afterTheFinishTheRaceIsAsKept() throws {
        let stored = try Self.storedSprint()
        let replay = try Self.replay(stored)
        for date in [replay.bounds.upperBound, replay.bounds.upperBound + 3_600] {
            var race = replay.race(at: date)
            #expect(race.updatedAt == date)
            race.updatedAt = stored.updatedAt
            #expect(race == stored)
        }
    }

    /// An individual's race times count its penalty minutes, which nobody skis: off its passings' dates.
    @Test func anIndividualsPenaltyMinutesAreNotSkied() throws {
        let individual = RaceFormat(
            laps: [5], lapKm: 4, positions: [.prone, .standing, .prone, .standing], spareRounds: 0,
            penalty: .time(seconds: 60), start: .interval)
        let start = Self.ms(1_796_908_500_000)
        let race = LiveRace(
            points: [.init(id: "S1", kind: .shooting), .init(id: "I2", kind: .split), .init(id: "F", kind: .finish)],
            athletes: [
                .init(
                    bib: "1", athleteID: nil, name: "A", shortName: nil, nation: nil, start: start,
                    passings: [
                        .init(point: "S1", time: .seconds(700), rank: 1, behind: .zero),
                        .init(point: "I2", time: .seconds(1_000), rank: 1, behind: .zero),
                        .init(point: "F", time: .seconds(1_200), rank: 1, behind: .zero),
                    ],
                    shootings: [.init(penalties: 2, done: true)])
            ])
        let replay = try Self.replay(race, format: individual)
        // Two minutes at the first shooting, in every time from its way out.
        #expect(try Self.athlete("1", in: replay.race(at: start + 580)).passings.map(\.point) == ["S1"])
        #expect(try Self.athlete("1", in: replay.race(at: start + 579.999)).passings.isEmpty)
        #expect(replay.bounds.upperBound == start + 1_080)
    }

    // MARK: Consumers

    /// The interval start's board, the standings, takes the replay as it takes the race live: ranks
    /// from 1 at the point held, the DNS and the DNF told out as the race tells them.
    @Test func theHeldPointStandingsTakeTheReplay() throws {
        let replay = try Self.replay(Self.storedSprint())
        var standings = HeldPointStandings()
        var told: [String] = []
        var date = replay.bounds.lowerBound
        while date <= replay.bounds.upperBound + 10 {
            let race = replay.race(at: date)
            let update = standings.update(race, holding: race.latestPoint?.id, at: date)
            for case .out(let rows) in update.summaries { told += rows.map { String($0.prefix { $0 != "#" }) } }
            let ranks = standings.main.compactMap(\.rank)
            #expect(ranks == ranks.sorted() && ranks.first.map { $0 == 1 } ?? true)
            if let point = standings.point {
                let timed = race.standings(at: point).filter { $0.passing != nil }
                #expect(timed.first?.gap == nil)
                #expect(timed.map(\.rank) == timed.map { String($0.passing!.rank) })
            }
            date += 10
        }
        #expect(told == ["3", "89"])
        #expect(standings.point?.kind == .finish)
        #expect(standings.main.filter { $0.state == .timed }.count == 5)
    }

    // MARK: Results laid over the race

    struct ResultsFixture: Decodable {
        struct FromResults: Decodable {
            let results: RaceResults
        }
        let fromResults: [FromResults]
    }

    static func results(_ index: Int) throws -> RaceResults {
        let url = try #require(
            Bundle.module.url(forResource: "live-race", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder.ibu.decode(ResultsFixture.self, from: Data(contentsOf: url)).fromResults[index].results
    }

    /// What the feed told of the individual of `Fixtures/live-race.json`, before its results' final
    /// word: 44 second at the finish, 24 timed nowhere near it, 72 not yet out, 60 out, 99 unknown to
    /// the results.
    static func feedRace() -> LiveRace {
        func athlete(_ bib: String, irm: String? = nil, _ passings: [LiveRace.Passing]) -> LiveRace.Athlete {
            .init(
                bib: bib, athleteID: nil, name: bib, shortName: nil, nation: nil, start: nil, irm: irm,
                outAt: irm == nil ? nil : ms(1_795_708_000_000), passings: passings,
                shootings: [.init(penalties: 0, done: true)])
        }
        return LiveRace(
            points: [.init(id: "I1", kind: .split), .init(id: "FINN", kind: .finish)],
            athletes: [
                athlete(
                    "44",
                    [
                        .init(point: "I1", time: .seconds(400), rank: 1, behind: .zero),
                        .init(point: "FINN", time: .milliseconds(2_789_900), rank: 2, behind: .milliseconds(100)),
                    ]),
                athlete("24", [.init(point: "I1", time: .seconds(410), rank: 2, behind: .seconds(10))]),
                athlete("72", []),
                athlete("60", irm: "DNF", []),
                athlete("99", irm: "DNS", []),
            ],
            updatedAt: ms(1_795_710_000_000))
    }

    /// The results' final word on who is out, ranks and gaps at the finish, the feed's times kept;
    /// the finish whole of one the feed lost; the others as they were.
    @Test func theResultsFinalWordLiesOverTheRace() throws {
        let race = Self.feedRace().withResults(try Self.results(0))
        #expect(race.updatedAt == Self.feedRace().updatedAt)
        #expect(race.points == Self.feedRace().points)
        let roux = try Self.athlete("44", in: race)
        #expect(
            roux.passings.last
                == LiveRace.Passing(point: "FINN", time: .milliseconds(2_789_900), rank: 1, behind: .zero))
        #expect(roux.passings.first == Self.feedRace().athletes[0].passings.first)
        let lie = try Self.athlete("24", in: race)
        #expect(
            lie.passings.last
                == LiveRace.Passing(
                    point: "FINN", time: .milliseconds(2_869_900), rank: 2, behind: .milliseconds(80_100)))
        #expect(race.athletes.map(\.irm) == [nil, nil, "DNF", nil, "DNS"])
        // A ruling cleared keeps the server's date, which means nothing without `irm`.
        #expect(try Self.athlete("60", in: race).outAt == Self.ms(1_795_708_000_000))
        #expect(try Self.athlete("99", in: race) == Self.feedRace().athletes[4])
        #expect(race.athletes.map(\.shootings) == Self.feedRace().athletes.map(\.shootings))
    }

    /// A relay's teams by their bibs; a start list tells no final word.
    @Test func relayTeamsTakeTheirResultsAndAStartListNone() throws {
        let relay = LiveRace(
            points: [.init(id: "finish", kind: .finish)],
            athletes: ["1", "3", "5"].map {
                .init(
                    bib: $0, athleteID: nil, name: $0, shortName: nil, nation: nil, start: nil, passings: [],
                    shootings: [])
            })
        let ranked = relay.withResults(try Self.results(1))
        #expect(ranked.athletes.map { $0.passings.first?.rank } == [1, 2, nil])
        #expect(ranked.athletes.map { $0.passings.first?.behind } == [.zero, .milliseconds(1_800), nil])
        let startList = try JSONDecoder.ibu.decode(
            RaceResults.self,
            from: Data(
                #"{"IsStartList":true,"IsResult":false,"Results":[{"Bib":"44","Name":"ROUX Paul","IRM":null}]}"#.utf8))
        #expect(Self.feedRace().withResults(startList) == Self.feedRace())
    }

    @Test func resultRowsTellTheirBib() throws {
        #expect(try Self.results(0).rows.map(\.bib) == ["44", "24", "72", "60"])
        #expect(try Self.results(1).standings.map(\.bib) == ["1", "3", "5"])
    }

    /// As the IBU writes race times and gaps, and the server reads them.
    @Test func raceTimesReadAsTheIBUWritesThem() {
        #expect(Duration(raceTime: "23:15.6") == .milliseconds(1_395_600))
        #expect(Duration(raceTime: "1:07:49.9") == .milliseconds(4_069_900))
        #expect(Duration(raceTime: "+1:20.1") == .milliseconds(80_100))
        #expect(Duration(raceTime: "+1.8") == .milliseconds(1_800))
        #expect(Duration(raceTime: "0.0") == .zero)
        #expect(Duration(raceTime: "41") == .seconds(41))
        #expect(Duration(raceTime: "DNF") == nil)
        #expect(Duration(raceTime: "") == nil)
        #expect(Duration(raceTime: "1:2:3:4.5") == nil)
    }
}

#if DEBUG
    // MARK: - The sample's races, as run and as replayed

    extension RaceReplayTests {
        /// The sample's race of `kind`, as run, and its replay from the race as the server keeps it.
        static func sample(_ kind: RaceKind, headToHead: Bool = false, scheduled: TimeInterval = 0) throws -> (
            run: SampleLiveRace, replay: RaceReplay
        ) {
            let race = SampleLiveRaceTests.circuitsRace(kind, headToHead: headToHead)
            let run = SampleLiveRace(race)
            let replay = try Self.replay(
                run.race(at: run.end, kept: true), format: race.raceFormat, scheduled: race.start + scheduled)
            return (run, replay)
        }

        /// What the replay tells as the sample tells it live: but the times on the range and the dates
        /// out of the race, which only the race kept tells, and the shots of a shooting under way,
        /// which the sample fires at its own times.
        static func comparable(_ race: LiveRace) -> LiveRace {
            LiveRace(
                points: race.points,
                athletes: race.athletes.map { athlete in
                    athlete.replacing(
                        irm: athlete.irm, outAt: nil, passings: athlete.passings,
                        shootings: athlete.shootings.map {
                            $0.done
                                ? LiveRace.Shooting(
                                    lane: $0.lane, shots: $0.shots, targets: $0.targets, penalties: $0.penalties,
                                    spares: $0.spares, done: true)
                                : LiveRace.Shooting(lane: $0.lane, penalties: 0, done: false)
                        })
                }, updatedAt: race.updatedAt)
        }

        static let sampleRaces: [(RaceKind, Bool)] = [
            (.menSprint, false), (.womenSprint, false), (.menMassStart, true), (.womenPursuit, true),
        ]

        /// Every few seconds from before the start to past the end, the replay of the race kept is
        /// the race as the sample ran it live: the passings and their ranks and gaps, the shootings
        /// begun and done, those out of the race. A sprint, a mass start with its DNF, a pursuit with
        /// its DNF and its lapped athlete.
        @Test(arguments: sampleRaces) func theReplayIsTheRaceAsItWasLive(kind: RaceKind, headToHead: Bool) throws {
            let (run, replay) = try Self.sample(kind, headToHead: headToHead)
            let kept = replay.race
            // A moment the sample and the race kept date a millisecond apart would differ.
            let events = kept.athletes.flatMap { athlete in
                athlete.passings.map { (athlete.start ?? run.start) + $0.time / .seconds(1) }
                    + athlete.shootings.flatMap { [$0.arrival, $0.departure].compactMap(\.self) }
                    + [athlete.outAt].compactMap(\.self)
            }
            var date = replay.bounds.lowerBound - 30
            var compared = 0
            while date <= replay.bounds.upperBound + 30 {
                if !events.contains(where: { abs($0.timeIntervalSince(date)) < 0.002 }) {
                    #expect(Self.comparable(replay.race(at: date)) == Self.comparable(run.race(at: date)), "\(date)")
                    compared += 1
                }
                date += 3
            }
            #expect(compared > 300)
            #expect(replay.bounds.lowerBound == run.start)
            #expect(replay.firstStart == run.start)
        }

        /// A mass start at chosen dates: before the start, mid-race, during a shooting, after the
        /// DNF, after the finish.
        @Test func aMassStartAtChosenDates() throws {
            let (run, replay) = try Self.sample(.menMassStart, headToHead: true)
            let kept = replay.race
            #expect(replay.bounds.lowerBound == run.start)
            #expect(
                replay.chapters.map(\.kind) == [
                    .start, .shooting(1), .shooting(2), .shooting(3), .shooting(4), .finish,
                ])

            let before = replay.race(at: run.start - 1)
            #expect(before.athletes.allSatisfy { $0.passings.isEmpty && $0.shootings.isEmpty && $0.irm == nil })
            #expect(LiveRaceOrder(before).rows.allSatisfy { $0.rank == nil })

            // Halfway to the first range, the first split ranked by the order of passing.
            let firstSplit = try LiveRaceTests.point("I1", in: kept)
            let splitDates = kept.athletes.compactMap { $0.passing(at: firstSplit) }.map {
                run.start + $0.time / .seconds(1)
            }
            let mid = try #require(splitDates.max()) + 1
            let order = LiveRaceOrder(replay.race(at: mid))
            #expect(order.rows.allSatisfy { $0.point == firstSplit })
            #expect(order.rows.compactMap(\.rank) == Array(1...order.rows.count))

            // The first range open: the first there under way.
            let range = replay.chapters[1].date + 5
            let shooting = replay.race(at: range)
            #expect(!shooting.onRange.isEmpty)
            #expect(shooting.onRange.allSatisfy { $0.shootings.count == 1 && $0.shootings[0].done == false })

            // Bib 7 out once told, the race order folding the row.
            let seven = try Self.athlete("7", in: kept)
            let outAt = try #require(seven.outAt)
            #expect(seven.irm == "DNF")
            #expect(try Self.athlete("7", in: replay.race(at: outAt - 1)).irm == nil)
            let out = replay.race(at: outAt)
            #expect(try Self.athlete("7", in: out).irm == "DNF")
            #expect(LiveRaceOrder(out).rows.first { $0.id == "7" }?.isFolded == true)

            var after = replay.race(at: replay.bounds.upperBound + 60)
            after.updatedAt = kept.updatedAt
            #expect(after == kept)
        }

        /// A race head to head that started late is timed from its real start, which its ranges tell:
        /// each athlete left a range before its way out.
        @Test func aLateStartIsTimedFromWhenItReallyWas() throws {
            let (run, replay) = try Self.sample(.menMassStart, headToHead: true, scheduled: -60)
            #expect(replay.firstStart == run.start)
            let (_, unscheduled) = try Self.sample(.menMassStart, headToHead: true)
            let free = try #require(RaceReplay(race: unscheduled.race, format: nil, scheduledStart: nil))
            #expect(abs(free.firstStart.timeIntervalSince(run.start)) < 120)
        }

        /// The sample's calendar replays without the server: a sprint run one at a time, a pursuit
        /// head to head, each read as the app reads it, by its race in the calendar, their results
        /// leaving them as they are, as they tell no bibs.
        @Test func theSamplesRacesReplayWithoutTheServer() async throws {
            let now = date("2026-12-10T12:00:00Z")
            let client = IBUClient.sample(now: now)
            let kept = StoredRaceSource.sample(now: now)
            let event = try #require(
                SampleCircuits.events(of: SeasonID.containing(now), circuit: .worldCup).first?.id)
            for (kind, shootings) in [(RaceKind.menSprint, 2), (.womenPursuit, 4)] {
                let id = event + kind.rawValue
                let race = try await client.race(id: id)
                let stored = try #require(try await kept.race(raceID: id))
                let results = try await client.results(raceID: id)
                #expect(stored.withResults(results) == stored)
                let replay = try #require(
                    RaceReplay(race: stored, format: RaceFormat(race), scheduledStart: race.startTime))
                #expect(replay.bounds.lowerBound == race.startTime)
                #expect(
                    replay.chapters.map(\.kind) == [.start] + (1...shootings).map { .shooting($0) } + [.finish])
                #expect(
                    replay.race(at: replay.bounds.upperBound).athletes.allSatisfy {
                        $0.irm != nil || $0.passings.last?.point == "finish"
                    })
            }
            // A race still to come, and one the calendar doesn't have, as on the server.
            let next = try #require(
                SampleCircuits.events(of: SeasonID.containing(now), circuit: .worldCup).last?.id)
            #expect(try await kept.race(raceID: next + RaceKind.menSprint.rawValue) == nil)
            #expect(try await kept.race(raceID: "BT2627SWRLCP09SMSP") == nil)
            // The last season's races are kept; one older, from before the server kept any, isn't.
            let season = SeasonID.containing(now)
            for (season, isKept) in [(season.previous, true), (season.previous.previous, false)] {
                let event = try #require(SampleCircuits.events(of: season, circuit: .worldCup).first?.id)
                #expect((try await kept.race(raceID: event + RaceKind.menSprint.rawValue) != nil) == isKept)
            }
        }
    }
#endif
