import Foundation
import Testing

@testable import BiathlonKit

struct TrackReplayTests {
    static let sprint = TrackEstimatorTests.sprint
    static let massStart = TrackEstimatorTests.massStart

    /// `race` as the server kept it once over, and its replay on the track.
    static func replay(_ race: GeneratedRace, relief: CourseRelief.Loop? = nil, kept: LiveRace? = nil) throws -> (
        replay: RaceReplay, track: TrackReplay
    ) {
        let replay = try #require(
            RaceReplay(
                race: kept ?? race.race(at: race.end + 10), format: race.format,
                scheduledStart: GeneratedRace.scheduled))
        return (replay, try #require(TrackReplay(replay: replay, format: race.format, relief: relief)))
    }

    static func race(massStart: Bool, loop: [Double] = GeneratedRace.hochfilzen) -> GeneratedRace {
        massStart
            ? GeneratedRace(format: Self.massStart, loop: loop, athletes: 30, interval: nil)
            : GeneratedRace(format: Self.sprint, loop: loop, athletes: 30, interval: 30)
    }

    /// Where each of `race`'s points is along the leg, by its id.
    static func kms(of race: GeneratedRace) -> [String: Double] {
        Dictionary(
            uniqueKeysWithValues: race.points.map { point in
                (point.id, point.km ?? Double(point.id.dropFirst()).map { $0 * GeneratedRace.lapKm } ?? 0)
            })
    }

    /// How a track places the athletes of a race against where they really are, while estimated:
    /// how often the band holds them, the median margin, and the median error in metres.
    struct Tally {
        var held = 0
        var margins: [Int] = []
        var errors: [Double] = []

        mutating func add(_ placement: TrackPlacement, truth: Double) throws {
            guard placement.estimated else { return }
            if try #require(placement.band).contains(truth) { held += 1 }
            margins.append(try #require(placement.margin))
            errors.append(abs(placement.km - truth) * 1_000)
        }

        var coverage: Double { Double(held) / Double(margins.count) }
        var margin: Int { margins.sorted()[margins.count / 2] }
        var error: Double { errors.sorted()[errors.count / 2] }
    }

    /// The replay of `race` asked every `every` seconds.
    static func tally(_ race: GeneratedRace, relief: CourseRelief.Loop?, every: TimeInterval = 5) throws -> Tally {
        let track = try replay(race, relief: relief).track
        var tally = Tally()
        var date = GeneratedRace.scheduled
        while date < race.end + 10 {
            for (bib, placement) in track.placements(at: date) {
                try tally.add(placement, truth: race.truth(of: bib, at: date))
            }
            date += every
        }
        return tally
    }

    // MARK: Between two passings

    /// Never past the point the athlete passes next before the race times them there, nor short of
    /// the one they passed last: from a hair short of each passing, the dot is there a hair after. On
    /// another draw of the field than the other tests', each lap timed twice.
    @Test(arguments: [false, true], [false, true])
    func goesFromEachPassingToTheNext(heights: Bool, massStart: Bool) throws {
        let race = GeneratedRace(
            format: massStart ? Self.massStart : Self.sprint, loop: GeneratedRace.hochfilzen, athletes: 30,
            interval: massStart ? nil : 30, seed: 7, splits: [0.8, 1.7])
        let (replay, track) = try Self.replay(race, relief: heights ? try CourseReliefTests.loop() : nil)
        let kms = Self.kms(of: race)
        let whole = Dictionary(uniqueKeysWithValues: replay.race.athletes.map { ($0.bib, $0.passings) })
        var date = GeneratedRace.scheduled
        var checked = 0
        while date < race.end + 10 {
            let placements = track.placements(at: date)
            for athlete in replay.race(at: date).athletes {
                let placement = try #require(placements[athlete.bib])
                let all = try #require(whole[athlete.bib])
                if let last = athlete.passings.last {
                    #expect(placement.km >= kms[last.point] ?? 0)
                    #expect((placement.band?.lowerBound ?? .infinity) >= kms[last.point] ?? 0)
                }
                guard all.count > athlete.passings.count else { continue }
                // Both passings known: drawn between them, never guessed.
                #expect(placement.interpolated == placement.estimated)
                let next = all[athlete.passings.count]
                #expect(placement.km <= kms[next.point] ?? 0)
                #expect((placement.band?.upperBound ?? 0) <= kms[next.point] ?? 0)
                checked += 1
            }
            date += 1
        }
        #expect(checked > 10_000)
        for runner in race.runners {
            for passing in runner.passings {
                let km = try #require(kms[passing.point])
                let before = try #require(track.placement(of: runner.bib, at: passing.date - 0.01))
                let after = try #require(track.placement(of: runner.bib, at: passing.date + 0.01))
                #expect(before.km <= km && km - before.km < 0.001)
                #expect(after.km >= km)
            }
        }
    }

    /// The track keeps nothing from one date to the next: after any seek, back as forward, it places
    /// everyone as a replay just made would, and one athlete as it places them all.
    @Test(arguments: [false, true])
    func aSeekPlacesAsAFreshReplay(massStart: Bool) throws {
        let race = Self.race(massStart: massStart)
        let relief = try CourseReliefTests.loop()
        let track = try Self.replay(race, relief: relief).track
        let length = race.end.timeIntervalSince(GeneratedRace.scheduled)
        let forward = stride(from: 0, to: length, by: 97.0)
        let back = stride(from: length, to: 0, by: -131.0)
        for seconds in Array(forward) + Array(back) + [length / 3, length / 4] {
            let date = GeneratedRace.scheduled + seconds
            let placements = track.placements(at: date)
            #expect(placements == (try Self.replay(race, relief: relief).track.placements(at: date)))
            for bib in ["1", "17", "30"] { #expect(track.placement(of: bib, at: date) == placements[bib]) }
        }
    }

    /// An athlete who stopped skis on past their last passing as the live estimator guessed as they
    /// set off on the stretch, never reaching the next point, until the race tells them out there.
    @Test func goesOnPastTheLastPassingOfOneWhoStopped() throws {
        let race = Self.race(massStart: false)
        let full = race.race(at: race.end + 10)
        let runner = try #require(race.runners.first { $0.bib == "7" })
        let split = try #require(runner.passings.first { $0.point == "I2" }).date
        let out = split + 150
        let stopped = full.athletes.map { athlete in
            guard athlete.bib == "7" else { return athlete }
            return athlete.replacing(
                irm: "DNF", outAt: out, passings: Array(athlete.passings.prefix { $0.point != "R2" }),
                shootings: Array(athlete.shootings.prefix(1)))
        }
        let track = try Self.replay(race, kept: LiveRace(points: full.points, athletes: stopped)).track
        // I2 at 3.5 km, R2 at 4.87.
        var last = 0.0
        for seconds in stride(from: 5.0, to: 150, by: 5) {
            let placement = try #require(track.placement(of: "7", at: split + seconds))
            #expect(placement.state == .course && placement.estimated && !placement.interpolated)
            #expect(placement.km > 3.5 && placement.km < 4.87 && placement.km >= last)
            #expect((placement.band?.upperBound ?? 5) <= 4.87)
            last = placement.km
        }
        let course = try #require(TrackCourse(format: Self.sprint))
        #expect(track.placement(of: "7", at: out) == TrackPlacement(state: .out, km: 3.5, course: course))
    }

    // MARK: What the race kept

    /// On the range from the arrival the race kept to leaving it, then on the penalty loop until its
    /// way out times the athlete, or on the course there without a miss; at the start, out of the
    /// race, past the line. `Fixtures/stored-sprint.json`, a real sprint the server kept.
    @Test func holdsTheRangeAndThePenaltyLoopAsTheRaceKeptThem() throws {
        let replay = try RaceReplayTests.replay(RaceReplayTests.storedSprint())
        let track = try #require(TrackReplay(replay: replay, format: RaceReplayTests.sprint))
        let course = try #require(TrackCourse(format: RaceReplayTests.sprint))
        func at(_ bib: String, _ milliseconds: Int64) -> TrackPlacement? {
            track.placement(of: bib, at: RaceReplayTests.ms(milliseconds))
        }
        func held(_ state: TrackPlacement.State, _ km: Double) -> TrackPlacement {
            TrackPlacement(state: state, km: km, course: course)
        }
        // Bib 4: clean on its first range, at 3.3 km, three misses on its second, at 6.6; its race
        // times from 1_796_995_020_000.
        let start: Int64 = 1_796_995_020_000
        let toRange = try #require(at("4", 1_796_995_486_602 - 2_000))
        #expect(toRange.state == .course && toRange.estimated && (3.28..<3.3).contains(toRange.km))
        #expect(at("4", 1_796_995_486_602) == held(.range(number: 1), 3.3))
        #expect(at("4", 1_796_995_513_186 - 1) == held(.range(number: 1), 3.3))
        #expect(at("4", 1_796_995_513_186) == held(.course, 3.3))
        let wayOut = try #require(at("4", start + 500_800 + 10_000))
        #expect(wayOut.state == .course && wayOut.km > 3.3)
        #expect(at("4", 1_796_995_989_114 + 1_000) == held(.range(number: 2), 6.6))
        #expect(at("4", 1_796_996_012_820 + 1_000) == held(.penaltyLoop(laps: 3), 6.6))
        #expect(at("4", start + 1_073_100 - 1_000) == held(.penaltyLoop(laps: 3), 6.6))
        #expect(at("4", start + 1_073_100 + 10_000).map { $0.state == .course && $0.km > 6.6 } == true)
        // Bib 3 never set off; bib 89 is out at its last way out, once the race tells no more of it.
        #expect(at("3", 1_796_994_990_000 - 1_000) == held(.waiting, 0))
        #expect(at("3", 1_796_994_990_000) == held(.out, 0))
        #expect(at("89", 1_796_997_570_000 + 1_163_800) == held(.out, 6.6))
        #expect(at("1", 1_796_994_930_000 + 1_462_600) == held(.finished, course.totalKm))
    }

    /// Bib 89 of the kept sprint gave up after their last passing, the way out of their second range
    /// at 6.6 km; dated out five minutes later, as the server now dates them. Between two of their
    /// passings the dot is drawn from the times at both; past the last, it is the live estimator's
    /// guess, estimated but not drawn between two passings, until the race tells them out.
    @Test func drawsBetweenTwoPassingsOnlyWhereBothAreKnown() throws {
        let kept = try RaceReplayTests.storedSprint()
        let start: Int64 = 1_796_997_570_000
        let last = start + 1_163_800
        let athletes = kept.athletes.map { athlete in
            guard athlete.bib == "89" else { return athlete }
            return athlete.replacing(
                irm: athlete.irm, outAt: RaceReplayTests.ms(last + 300_000), passings: athlete.passings,
                shootings: athlete.shootings)
        }
        let replay = try RaceReplayTests.replay(LiveRace(points: kept.points, athletes: athletes))
        let track = try #require(TrackReplay(replay: replay, format: RaceReplayTests.sprint))
        // Between I24N, at 4.833 km, and R2SN, at 6.536.
        let between = try #require(track.placement(of: "89", at: RaceReplayTests.ms(start + 950_000)))
        #expect(between.state == .course && between.estimated && between.interpolated)
        #expect((4.833..<6.536).contains(between.km))
        // Past the way out of the second range, the race tells no more of them.
        let past = try #require(track.placement(of: "89", at: RaceReplayTests.ms(last + 60_000)))
        #expect(past.state == .course && past.estimated && !past.interpolated)
        #expect(past.km > 6.6)
        #expect(track.placement(of: "89", at: RaceReplayTests.ms(last + 300_000))?.state == .out)
    }

    /// A race whose athletes set off together starts when the replay has it start, which the ranges
    /// correct when it started late: everyone waits until then, then skis.
    @Test func setsOffAtTheReplaysFirstStart() throws {
        let race = GeneratedRace(
            format: Self.massStart, loop: GeneratedRace.hochfilzen, athletes: 10, interval: nil, late: 40)
        let (replay, track) = try Self.replay(race)
        #expect(replay.firstStart > GeneratedRace.scheduled + 30)
        #expect(track.placements(at: replay.firstStart - 1).values.allSatisfy { $0.state == .waiting })
        #expect(
            track.placements(at: replay.firstStart + 10).values.allSatisfy {
                $0.state == .course && $0.estimated && $0.km > 0
            })
    }

    // MARK: Against the live estimator

    /// Knowing when the athlete reaches the next point, the replay places them closer than the live
    /// estimator did on the same race, at Hochfilzen, its margin no wider, its band still holding
    /// them about eight times out of ten.
    @Test(arguments: [false, true], [false, true])
    func placesCloserThanLive(heights: Bool, massStart: Bool) throws {
        let race = Self.race(massStart: massStart)
        let relief = heights ? try CourseReliefTests.loop() : nil
        var live = Tally()
        try TrackEstimatorTests.replay(race, relief: relief) { estimator, date, _ in
            for (bib, placement) in estimator.placements(at: date) {
                try live.add(placement, truth: race.truth(of: bib, at: date))
            }
        }
        let replayed = try Self.tally(race, relief: relief)
        #expect(replayed.error < live.error)
        #expect(replayed.margin <= live.margin)
        #expect((0.75...0.95).contains(replayed.coverage))
    }

    /// The replay's band, calibrated on other draws of the field and other layouts of the splits,
    /// holds the athlete eight times out of ten between Hochfilzen's loop and Östersund's, steeper,
    /// on a flat course as along the heights.
    @Test(arguments: [false, true])
    func bandHoldsTheAthleteEightTimesOutOfTen(heights: Bool) throws {
        var shares: [Double] = []
        for (loop, relief) in [
            (GeneratedRace.hochfilzen, try CourseReliefTests.loop()),
            (GeneratedRace.oestersund, GeneratedRace.oestersundRelief),
        ] {
            for massStart in [false, true] {
                let race = Self.race(massStart: massStart, loop: loop)
                shares.append(try Self.tally(race, relief: heights ? relief : nil).coverage)
            }
        }
        #expect(shares.allSatisfy { (0.65...0.95).contains($0) })
        #expect((0.75...0.85).contains(shares.reduce(0, +) / Double(shares.count)))
    }

    // MARK: Live or replayed

    /// The screen's track takes either through `TrackPlacing`: the replay when there is one, the live
    /// estimator otherwise.
    @Test func eitherPlacesTheTrack() throws {
        let race = Self.race(massStart: false)
        let format = Self.sprint
        let start = GeneratedRace.scheduled
        for kept in [RaceReplay(race: race.race(at: race.end + 10), format: format, scheduledStart: nil), nil] {
            let replay: (any TrackPlacing)? = kept.flatMap { TrackReplay(replay: $0, format: format) }
            let estimator = try #require(replay ?? TrackEstimator(format: format, scheduledStart: start))
            #expect((estimator is TrackReplay) == (kept != nil))
            let date = GeneratedRace.scheduled + 600
            estimator.update(race.race(at: date))
            #expect(estimator.placements(at: date).count == 30)
        }
    }
}
