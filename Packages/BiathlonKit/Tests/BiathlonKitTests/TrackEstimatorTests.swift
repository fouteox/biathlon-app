import Foundation
import Testing

@testable import BiathlonKit

struct TrackEstimatorTests {
    static let sprint = RaceFormat(
        laps: [3], lapKm: 2.5, positions: [.prone, .standing], spareRounds: 0, penalty: .loop(metres: 150),
        start: .interval)
    static let massStart = RaceFormat(
        laps: [5], lapKm: 2.5, positions: [.prone, .prone, .standing, .standing], spareRounds: 0,
        penalty: .loop(metres: 150), start: .mass)

    /// The race replayed `step` by `step`, the estimator updated whenever the feed tells something
    /// new, and asked every `every` seconds, with whether it was just updated.
    static func replay(
        _ race: GeneratedRace, step: TimeInterval = 1, every: TimeInterval = 5, arrivals: Bool = true,
        _ look: (TrackEstimator, Date, Bool) throws -> Void
    ) throws {
        let estimator = try #require(TrackEstimator(format: race.format, scheduledStart: GeneratedRace.scheduled))
        var told: Date? = .distantPast
        var date = GeneratedRace.scheduled
        while date < race.end + 10 {
            let live = race.race(at: date)
            let updated = live.updatedAt != told
            if updated {
                estimator.update(live, rangeArrivals: arrivals ? race.arrivals(at: date) : [:])
                told = live.updatedAt
            }
            if date.timeIntervalSince(GeneratedRace.scheduled).truncatingRemainder(dividingBy: every) == 0 {
                try look(estimator, date, updated)
            }
            date += step
        }
    }

    /// An athlete `seconds` into the race at each point passed.
    static func athlete(
        _ bib: String, start: Date? = nil, irm: String? = nil, _ passings: [(point: String, seconds: Double)],
        shootings: [LiveRace.Shooting] = []
    ) -> LiveRace.Athlete {
        LiveRace.Athlete(
            bib: bib, athleteID: nil, name: bib, shortName: nil, nation: nil, start: start, irm: irm,
            passings: passings.map { .init(point: $0.point, time: .seconds($0.seconds), rank: 1, behind: .zero) },
            shootings: shootings)
    }

    /// Calibrated on both loops the server has the relief of, the band holds the athlete eight times
    /// out of ten between them: more often on Hochfilzen's, gentler, less on Östersund's.
    @Test func bandHoldsTheAthleteEightTimesOutOfTen() throws {
        var shares: [Double] = []
        for loop in [GeneratedRace.hochfilzen, GeneratedRace.oestersund] {
            for race in [
                GeneratedRace(format: Self.sprint, loop: loop, athletes: 30, interval: 30),
                GeneratedRace(format: Self.massStart, loop: loop, athletes: 30, interval: nil),
            ] {
                var held = 0
                var estimated = 0
                try Self.replay(race) { estimator, date, _ in
                    for (bib, placement) in estimator.placements(at: date) where placement.estimated {
                        let band = try #require(placement.band)
                        estimated += 1
                        if band.contains(race.truth(of: bib, at: date)) { held += 1 }
                        #expect(placement.margin.map { $0 >= 10 && $0 % 10 == 0 } == true)
                    }
                }
                shares.append(Double(held) / Double(estimated))
            }
        }
        #expect(shares.allSatisfy { (0.65...0.95).contains($0) })
        #expect((0.75...0.85).contains(shares.reduce(0, +) / Double(shares.count)))
    }

    /// Neither the dot nor its band passes the next point the athlete hasn't been timed at.
    @Test func neverPassesTheNextPoint() throws {
        let race = GeneratedRace(format: Self.sprint, loop: GeneratedRace.oestersund, athletes: 20, interval: 30)
        let kms = race.points.map { point in
            point.km ?? Double(point.id.dropFirst()).map { $0 * GeneratedRace.lapKm } ?? 0
        }
        try Self.replay(race, every: 1) { estimator, date, _ in
            for athlete in race.race(at: date).athletes {
                let placement = try #require(estimator.placement(of: athlete.bib, at: date))
                let passed = Set(athlete.passings.map(\.point))
                guard placement.state == .course,
                    let next = race.points.indices.first(where: { !passed.contains(race.points[$0].id) })
                else { continue }
                #expect(placement.km <= kms[next])
                #expect((placement.band?.upperBound ?? 0) <= kms[next])
            }
        }
    }

    /// From a moment before each arrival on the range to a moment after, the dot glides onto it
    /// rather than jumping, whether the feed tells the arrival or only that the shooting began.
    @Test(arguments: [true, false])
    func glidesOntoTheRange(told: Bool) throws {
        let race = GeneratedRace(format: Self.sprint, loop: GeneratedRace.hochfilzen, athletes: 20, interval: 30)
        var last: [String: Double] = [:]
        var largest = 0.0
        try Self.replay(race, step: 0.25, every: 0.25, arrivals: told) { estimator, date, _ in
            for runner in race.runners {
                guard runner.shootings.contains(where: { abs(date.timeIntervalSince($0.arrival)) < 10 }) else {
                    last[runner.bib] = nil
                    continue
                }
                let km = try #require(estimator.placement(of: runner.bib, at: date)).km
                if let before = last[runner.bib] { largest = max(largest, abs(km - before) * 1_000) }
                last[runner.bib] = km
            }
        }
        // 10 m/s at the most, against some 6 for the athletes as they near the range.
        #expect(largest < 2.5)
    }

    /// Between two updates the dot only moves on; the correction an update brings may take it back,
    /// but only a few metres.
    @Test func movesOnBetweenUpdates() throws {
        let race = GeneratedRace(format: Self.massStart, loop: GeneratedRace.oestersund, athletes: 30, interval: nil)
        var last: [String: Double] = [:]
        var back = (quiet: 0.0, updated: 0.0)
        try Self.replay(race, every: 1) { estimator, date, updated in
            for (bib, placement) in estimator.placements(at: date) {
                defer { last[bib] = placement.state == .course ? placement.km : nil }
                guard placement.state == .course, let before = last[bib], placement.km < before else { continue }
                let metres = (before - placement.km) * 1_000
                if updated { back.updated = max(back.updated, metres) } else { back.quiet = max(back.quiet, metres) }
            }
        }
        #expect(back.quiet == 0)
        #expect(back.updated < 5)
    }

    /// What the race tells of each athlete holds them there: off the range after misses on the
    /// penalty loop until its way out times them, but where a miss costs a minute; on the range; at
    /// the start; out of the race; past the line.
    @Test func holdsWhatTheRaceTells() throws {
        let start = GeneratedRace.scheduled
        let now = start + 600
        let missed = LiveRace.Shooting(penalties: 2, done: true)
        let clean = LiveRace.Shooting(penalties: 0, done: true)
        let toRange: [(point: String, seconds: Double)] = [("I1", 150), ("R1", 340)]
        let athletes = [
            Self.athlete("1", start: start, toRange, shootings: [missed]),
            Self.athlete("2", start: start, toRange, shootings: [clean]),
            Self.athlete("3", start: start, toRange, shootings: [.init(penalties: 0, done: false)]),
            Self.athlete("4", start: start, irm: "DNF", [("I1", 150)]),
            Self.athlete("5", start: now + 60, []),
            Self.athlete(
                "6", start: start - 1_200,
                toRange + [("S1", 420), ("I2", 560), ("R2", 740), ("S2", 800), ("I3", 950), ("F", 1_150)],
                shootings: [clean, clean]),
        ]
        func placed(_ format: RaceFormat) throws -> [String: TrackPlacement] {
            let estimator = try #require(TrackEstimator(format: format, scheduledStart: start))
            estimator.update(LiveRace(points: GeneratedRace.points(of: format), athletes: athletes, updatedAt: now))
            return estimator.placements(at: now)
        }
        let course = try #require(TrackCourse(format: Self.sprint))
        let placements = try placed(Self.sprint)
        #expect(placements["1"] == TrackPlacement(state: .penaltyLoop(laps: 2), km: 2.5, course: course))
        #expect(placements["1"]?.lap == 1)
        #expect(placements["2"] == TrackPlacement(state: .course, km: 2.5, course: course))
        #expect(placements["3"] == TrackPlacement(state: .range(number: 1), km: 2.5, course: course))
        #expect(placements["4"] == TrackPlacement(state: .out, km: 1, course: course))
        #expect(placements["5"] == TrackPlacement(state: .waiting, km: 0, course: course))
        #expect(placements["6"] == TrackPlacement(state: .finished, km: 7.5, course: course))
        #expect(placements["6"]?.lap == 3)

        let individual = RaceFormat(
            laps: [3], lapKm: 2.5, positions: [.prone, .standing], spareRounds: 0, penalty: .time(seconds: 60),
            start: .interval)
        #expect(try placed(individual)["1"]?.state == .course)
    }

    /// A mass start 60's bibs 1 to 30 ski its extra lap before their first shooting, the others after
    /// it: each half's ranges where `RaceFormat.rangeLaps` puts them.
    @Test func massStart60SkisItsExtraLap() throws {
        let format = RaceFormat(
            laps: [6], lapKm: 2.5, positions: [.prone, .prone, .standing, .standing], spareRounds: 0,
            penalty: .loop(metres: 150), start: .mass)
        let points =
            [LiveRace.Point(id: "I1", kind: .split, km: 1), .init(id: "I2", kind: .split, km: 3.5)]
            + (1...4).map { LiveRace.Point(id: "S\($0)", kind: .shooting) } + [.init(id: "F", kind: .finish, km: 15)]
        let start = GeneratedRace.scheduled
        let now = start + 600
        let shooting = LiveRace.Shooting(penalties: 0, done: false)
        let race = LiveRace(
            points: points,
            athletes: [
                Self.athlete("5", [("I1", 150), ("I2", 520)]),
                Self.athlete("6", [("I1", 150), ("I2", 520)], shootings: [shooting]),
                Self.athlete("45", [("I1", 150)], shootings: [shooting]),
            ], updatedAt: now)
        let estimator = try #require(TrackEstimator(format: format, scheduledStart: start))
        estimator.update(race)
        let course = try #require(TrackCourse(format: format))
        #expect(
            estimator.placement(of: "45", at: now) == TrackPlacement(state: .range(number: 1), km: 2.5, course: course))
        #expect(
            estimator.placement(of: "6", at: now) == TrackPlacement(state: .range(number: 1), km: 5, course: course))
        // On through the lap the others shoot at the end of, to their own range at the end of the next.
        let skiing = try #require(estimator.placement(of: "5", at: now))
        #expect(skiing.state == .course && skiing.estimated && skiing.lap == 2)
        #expect((3.5..<5).contains(skiing.km))
    }

    /// Head to head, the race starts when scheduled until the passings, as they come, tell it
    /// started later.
    @Test(arguments: [0.0, 40.0])
    func firstStartFollowsThePassings(late: TimeInterval) throws {
        let race = GeneratedRace(
            format: Self.massStart, loop: GeneratedRace.hochfilzen, athletes: 10, interval: nil, late: late)
        let firstPassing = try #require(race.runners.flatMap(\.passings).map(\.date).min())
        try Self.replay(race, every: 1) { estimator, date, _ in
            let start = try #require(estimator.firstStart)
            if date < firstPassing + GeneratedRace.delay {
                #expect(start == GeneratedRace.scheduled)
            } else {
                #expect(abs(start.timeIntervalSince(race.firstStart)) <= FirstStart.feedDelay)
            }
        }
    }
}
