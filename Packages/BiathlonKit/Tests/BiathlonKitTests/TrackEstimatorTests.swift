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
        _ race: GeneratedRace, relief: CourseRelief.Loop? = nil, step: TimeInterval = 1, every: TimeInterval = 5,
        rangeTimes: Bool = true, _ look: (TrackEstimator, Date, Bool) throws -> Void
    ) throws {
        let estimator = try #require(
            TrackEstimator(format: race.format, scheduledStart: GeneratedRace.scheduled, relief: relief))
        var told: Date? = .distantPast
        var date = GeneratedRace.scheduled
        while date < race.end + 10 {
            let live = race.race(at: date, rangeTimes: rangeTimes)
            let updated = live.updatedAt != told
            if updated {
                estimator.update(live)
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

    /// With the loop's heights the dot reads the climbs: the band still holds the athlete about eight
    /// times out of ten, at half its width on a flat course, a median 60 m there.
    @Test(arguments: [false, true], [false, true])
    func bandNarrowsWithTheHeights(oestersund: Bool, massStart: Bool) throws {
        let loop = oestersund ? GeneratedRace.oestersund : GeneratedRace.hochfilzen
        let race =
            massStart
            ? GeneratedRace(format: Self.massStart, loop: loop, athletes: 30, interval: nil)
            : GeneratedRace(format: Self.sprint, loop: loop, athletes: 30, interval: 30)
        var held = 0
        var margins: [Int] = []
        let relief = oestersund ? GeneratedRace.oestersundRelief : try CourseReliefTests.loop()
        try Self.replay(race, relief: relief) { estimator, date, _ in
            for (bib, placement) in estimator.placements(at: date) where placement.estimated {
                if try #require(placement.band).contains(race.truth(of: bib, at: date)) { held += 1 }
                margins.append(try #require(placement.margin))
            }
        }
        #expect((0.75...0.95).contains(Double(held) / Double(margins.count)))
        #expect(margins.sorted()[margins.count / 2] <= 30)
    }

    /// Neither the dot nor its band passes the next point the athlete hasn't been timed at.
    @Test(arguments: [false, true])
    func neverPassesTheNextPoint(heights: Bool) throws {
        let race = GeneratedRace(format: Self.sprint, loop: GeneratedRace.oestersund, athletes: 20, interval: 30)
        let kms = race.points.map { point in
            point.km ?? Double(point.id.dropFirst()).map { $0 * GeneratedRace.lapKm } ?? 0
        }
        try Self.replay(race, relief: heights ? GeneratedRace.oestersundRelief : nil, every: 1) { estimator, date, _ in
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
    @Test(arguments: [true, false], [false, true])
    func glidesOntoTheRange(told: Bool, heights: Bool) throws {
        let race = GeneratedRace(format: Self.sprint, loop: GeneratedRace.hochfilzen, athletes: 20, interval: 30)
        var last: [String: Double] = [:]
        var largest = 0.0
        let relief = heights ? try CourseReliefTests.loop() : nil
        try Self.replay(race, relief: relief, step: 0.25, every: 0.25, rangeTimes: told) { estimator, date, _ in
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
        // 10 m/s at the most, against some 6 for the athletes as they near the range. With the
        // heights, a correction is caught up at the pace they read where the athlete is, 7 % above
        // the stretch's at the fastest step.
        #expect(largest < (heights ? 2.75 : 2.5))
    }

    /// Between two updates the dot only moves on; the correction an update brings may take it back,
    /// but only a few metres.
    @Test(arguments: [false, true])
    func movesOnBetweenUpdates(heights: Bool) throws {
        let race = GeneratedRace(format: Self.massStart, loop: GeneratedRace.oestersund, athletes: 30, interval: nil)
        var last: [String: Double] = [:]
        var back = (quiet: 0.0, updated: 0.0)
        try Self.replay(race, relief: heights ? GeneratedRace.oestersundRelief : nil, every: 1) {
            estimator, date, updated in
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

    /// Already shooting when the estimator first sees them, the athlete is on the range at once: no
    /// dot was ever shown anywhere else. Seen on the course before, they glide onto it.
    @Test(arguments: [true, false])
    func glidesOntoTheRangeOnlyFromTheCourse(told: Bool) throws {
        let start = GeneratedRace.scheduled
        let points = GeneratedRace.points(of: Self.sprint)
        let toRange: [(point: String, seconds: Double)] = [("I1", 150), ("R1", 340)]
        let onCourse = LiveRace(
            points: points, athletes: [Self.athlete("1", start: start, toRange)], updatedAt: start + 341)
        let shooting = LiveRace.Shooting(penalties: 0, done: false, arrival: told ? start + 349 : nil)
        let onRange = LiveRace(
            points: points, athletes: [Self.athlete("1", start: start, toRange, shootings: [shooting])],
            updatedAt: start + 350)
        let course = try #require(TrackCourse(format: Self.sprint))
        let range = TrackPlacement(state: .range(number: 1), km: 2.5, course: course)

        let arriving = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        arriving.update(onRange)
        #expect(arriving.placement(of: "1", at: start + 350) == range)

        let watching = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        watching.update(onCourse)
        watching.update(onRange)
        let first = try #require(watching.placement(of: "1", at: start + 350))
        let next = try #require(watching.placement(of: "1", at: start + 352))
        #expect(first.state == .range(number: 1) && (2.37..<2.5).contains(first.km))
        #expect(next.state == .range(number: 1) && first.km < next.km && next.km < 2.5)
        #expect(watching.placement(of: "1", at: start + 366) == range)
    }

    /// The estimator answers for the race from its latest update on: asked about an earlier moment,
    /// it answers as at the update, though the athlete was then short of their first range, or still
    /// in the race. For history, the race is rewound first. Only an arrival the feed tells for after
    /// its update, the clocks apart, keeps the athlete on the course until then.
    @Test func answersFromTheLatestUpdateOn() throws {
        let start = GeneratedRace.scheduled
        let now = start + 900
        let toRange: [(point: String, seconds: Double)] = [("I1", 150), ("R1", 340)]
        let race = LiveRace(
            points: GeneratedRace.points(of: Self.sprint),
            athletes: [
                Self.athlete(
                    "1", start: start, toRange + [("S1", 400), ("I2", 540), ("R2", 730)],
                    shootings: [.init(penalties: 0, done: true), .init(penalties: 0, done: false)]),
                Self.athlete(
                    "2", start: start, irm: "DNF", toRange + [("S1", 400)], shootings: [.init(penalties: 0, done: true)]
                ),
                Self.athlete(
                    "3", start: start + 540, toRange, shootings: [.init(penalties: 0, done: false, arrival: now + 5)]),
            ], updatedAt: now)
        let estimator = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        estimator.update(race)
        let earlier = start + 200
        #expect(estimator.placements(at: earlier) == estimator.placements(at: now))
        #expect(estimator.placement(of: "1", at: earlier)?.state == .range(number: 2))
        #expect(estimator.placement(of: "2", at: earlier)?.state == .out)
        let early = try #require(estimator.placement(of: "3", at: now + 4))
        #expect(early.state == .course && (2.37..<2.5).contains(early.km))
        #expect(estimator.placement(of: "3", at: now + 5)?.state == .range(number: 1))
    }

    /// A passing that an update tells within its last second counts from the next second on: the dot
    /// moves on past the split, and the race's last finisher, whose finish its last update tells,
    /// crosses the line rather than stopping a hair short of it.
    @Test(arguments: [false, true])
    func countsAPassingWithinTheUpdatesLastSecond(heights: Bool) throws {
        let start = GeneratedRace.scheduled
        let clean = LiveRace.Shooting(penalties: 0, done: true)
        let passings: [(point: String, seconds: Double)] = [
            ("I1", 150), ("R1", 340), ("S1", 400), ("I2", 560), ("R2", 740), ("S2", 800), ("I3", 950.4),
            ("F", 1_150.4),
        ]
        let relief = heights ? try CourseReliefTests.loop() : nil
        func told(through point: Int, at seconds: TimeInterval) throws -> TrackEstimator {
            let estimator = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start, relief: relief))
            let athlete = Self.athlete("1", start: start, Array(passings.prefix(point)), shootings: [clean, clean])
            let points = GeneratedRace.points(of: Self.sprint)
            estimator.update(LiveRace(points: points, athletes: [athlete], updatedAt: start + seconds))
            return estimator
        }
        // I3, 1 km into the last lap, at 6 km.
        let split = try #require(try told(through: 7, at: 950.7).placement(of: "1", at: start + 980))
        #expect(split.state == .course && split.km > 6)
        let course = try #require(TrackCourse(format: Self.sprint))
        let finished = try told(through: 8, at: 1_150.7)
        for later in [60, 86_400] as [TimeInterval] {
            #expect(
                finished.placement(of: "1", at: start + 1_150.7 + later)
                    == TrackPlacement(state: .finished, km: course.totalKm, course: course))
        }
    }

    /// Passings the feed tells for after its update, the clocks apart, each count once the date
    /// reaches them: between two, the athlete is past the first and short of the second.
    @Test func countsEachPassingToldForAfterTheUpdateAsTheDateReachesIt() throws {
        let start = GeneratedRace.scheduled
        let passings: [(point: String, seconds: Double)] = [
            ("I1", 150), ("R1", 340), ("S1", 400), ("I2", 560.4), ("R2", 740.4),
        ]
        let athlete = Self.athlete("1", start: start, passings, shootings: [.init(penalties: 0, done: true)])
        let estimator = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        estimator.update(
            LiveRace(points: GeneratedRace.points(of: Self.sprint), athletes: [athlete], updatedAt: start + 555))
        // I2 at 3.5 km, R2 at 4.87.
        let between = try #require(estimator.placement(of: "1", at: start + 650))
        #expect(between.state == .course && between.km > 3.5 && between.km <= 4.87)
        let past = try #require(estimator.placement(of: "1", at: start + 760))
        #expect(past.state == .course && past.km > 4.87)
    }

    /// A plan for a second past the update, as the glide onto a range whose arrival the feed tells
    /// for after its update draws one, isn't kept: once a later update tells more of that second,
    /// the athlete is where they would be had the estimator not been asked in between.
    @Test func drawsAPlanPastTheUpdateAfreshAtTheNextUpdate() throws {
        let start = GeneratedRace.scheduled
        let toRange: [(point: String, seconds: Double)] = [("I1", 150), ("R1", 320)]
        let arriving = LiveRace.Shooting(penalties: 0, done: false, arrival: start + 340.5)
        func race(at seconds: TimeInterval, shooting: Bool, ahead: Bool) -> LiveRace {
            // The athlete ahead reaches the range at 335, which only the last update tells.
            let other = LiveRace.Shooting(penalties: 0, done: false, arrival: start + 335)
            return LiveRace(
                points: GeneratedRace.points(of: Self.sprint),
                athletes: [
                    Self.athlete("1", start: start, toRange, shootings: shooting ? [arriving] : []),
                    Self.athlete("2", start: start - 20, toRange, shootings: ahead ? [other] : []),
                ], updatedAt: start + seconds)
        }
        let updates = [
            race(at: 300, shooting: false, ahead: false), race(at: 330, shooting: true, ahead: false),
            race(at: 336, shooting: true, ahead: true),
        ]
        let asked = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        let fresh = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        for update in updates.dropLast() {
            asked.update(update)
            fresh.update(update)
        }
        // On the range under the update at 330, the glide's plan by 340 drawn without the athlete ahead.
        #expect(asked.placement(of: "1", at: start + 341.5)?.state == .range(number: 1))
        asked.update(updates[2])
        fresh.update(updates[2])
        let answer = try #require(fresh.placement(of: "1", at: start + 341.5))
        #expect(answer.state == .range(number: 1) && answer.km < 2.5)
        #expect(asked.placement(of: "1", at: start + 341.5) == answer)
    }

    /// A shooting whose way out the feed didn't time still counts: in an individual, its penalty
    /// minutes come off every passing after it, and the athlete is past it, on the course.
    @Test func countsAShootingWhoseWayOutWentUntimed() throws {
        let format = RaceFormat(
            laps: [3], lapKm: 2.5, positions: [.prone, .standing], spareRounds: 0, penalty: .time(seconds: 60),
            start: .interval)
        let start = GeneratedRace.scheduled
        // A miss, a minute on the race time from the first shooting on; S1 untimed.
        let race = LiveRace(
            points: GeneratedRace.points(of: format),
            athletes: [
                Self.athlete(
                    "1", start: start, [("I1", 150), ("R1", 340), ("I2", 620)],
                    shootings: [.init(penalties: 1, done: true)])
            ], updatedAt: start + 600)
        let course = try #require(TrackCourse(format: format))
        let timeline = TrackTimeline(race: race, course: course, firstStart: nil) { _, _ in nil }
        let run = try #require(timeline.runs["1"])
        #expect(run.passed == [start + 150, start + 340, start + 560])
        #expect(run.shot == 1)
        let estimator = try #require(TrackEstimator(format: format, scheduledStart: start))
        estimator.update(race)
        let placement = try #require(estimator.placement(of: "1", at: start + 600))
        #expect(placement.state == .course && placement.km > 3.5)
    }

    /// Each stretch to a range ends at the arrival the race's shootings tell; failing it, at the way
    /// out, less about as long as a shooting takes.
    @Test func endsTheStretchToTheRangeAtTheArrival() throws {
        let start = GeneratedRace.scheduled
        let passings: [(point: String, seconds: Double)] = [("I1", 150), ("R1", 340), ("S1", 400)]
        let told = LiveRace.Shooting(penalties: 0, done: true, arrival: start + 358, departure: start + 390)
        let race = LiveRace(
            points: GeneratedRace.points(of: Self.sprint),
            athletes: [
                Self.athlete("1", start: start, passings, shootings: [told]),
                Self.athlete("2", start: start, passings, shootings: [.init(penalties: 0, done: true)]),
            ], updatedAt: start + 420)
        let estimator = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        estimator.update(race)
        // 18 s from R1 to the range, told; 60 s to the way out less 30 on the range, about.
        #expect(estimator.timeline.runs["1"]?.skied[2] == 18)
        #expect(estimator.timeline.runs["2"]?.skied[2] == 30)
    }

    /// Past a range whose way out went untimed, the time to the next point counts as skied only less
    /// the time on the range, which the feed tells exactly only with no penalty loop after. Failing
    /// that, the stretch tells nothing of the athlete's pace.
    @Test func leavesTheRangeOutOfTheTimeSkied() throws {
        let start = GeneratedRace.scheduled
        let passings: [(point: String, seconds: Double)] = [("I1", 150), ("R1", 340), ("I2", 540)]
        func shootings(penalties: Int, departure: Date?) -> [LiveRace.Shooting] {
            [.init(penalties: penalties, done: true, arrival: start + 358, departure: departure)]
        }
        let race = LiveRace(
            points: GeneratedRace.points(of: Self.sprint),
            athletes: [
                Self.athlete("1", start: start, passings, shootings: shootings(penalties: 0, departure: start + 390)),
                Self.athlete("2", start: start, passings, shootings: shootings(penalties: 0, departure: nil)),
                Self.athlete("3", start: start, passings, shootings: shootings(penalties: 1, departure: start + 390)),
            ], updatedAt: start + 560)
        let estimator = try #require(TrackEstimator(format: Self.sprint, scheduledStart: start))
        estimator.update(race)
        let timeline = estimator.timeline
        // 200 s from R1 to I2, 32 of them on the range.
        #expect(timeline.runs["1"]?.skied[2] == 168)
        #expect(timeline.runs["2"]?.skied[2] == 0)
        #expect(timeline.runs["3"]?.skied[2] == 0)
        #expect(timeline.finishers[TrackTimeline.Run.key(from: 2.37, to: 3.5)]?.map(\.bib) == ["1"])
    }

    /// Head to head, a large pack whose errors moved together weighs no more in the band than an
    /// athlete alone, however small its errors.
    @Test func aPackWeighsOneInTheBand() {
        let start = GeneratedRace.scheduled
        let pack = (0..<12).map { (error: 0.01, setOff: (stretch: 3, date: start + 0.5 * Double($0))) }
        let alone = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8].enumerated().map {
            (error: $0.element, setOff: (stretch: 3, date: start + 30 * Double($0.offset + 1)))
        }
        let errors = (pack + alone).map(\.error)
        let setOffs = (pack + alone).map(\.setOff)
        // Rank ⌈21 × 0.8⌉ = 17 among 20 athletes; ⌈10 × 0.8⌉ = 8 among 9 packs, where the pack's
        // twelve errors used to weigh twelve, and gave 0.5625.
        #expect(TrackEstimator.conformal(errors, setOffs: setOffs, packGap: nil) == 0.5)
        #expect(TrackEstimator.conformal(errors, setOffs: setOffs, packGap: 2) == 0.7)
    }

    /// The band's rank ⌈(n + 1) × 0.8⌉ is among the errors only from four on, packs counting once
    /// head to head: short of it, the band falls back to the default spread.
    @Test func takesTheBandFromFourPacksOn() {
        let start = GeneratedRace.scheduled
        let errors = [0.005, 0.01, 0.015, 0.02, 0.025, 0.03]
        func setOffs(_ seconds: [Double]) -> [(stretch: Int, date: Date)] { seconds.map { (3, start + $0) } }
        // Two packs of three; four packs, two of two and two alone.
        let two = setOffs([0, 1, 2, 30, 31, 32])
        let four = setOffs([0, 1, 30, 31, 60, 90])
        #expect(TrackEstimator.conformal(errors, setOffs: two, packGap: 2) == nil)
        #expect(TrackEstimator.conformal(errors, setOffs: four, packGap: 2) == 0.03)
        // One by one, six athletes have it, ⌈7 × 0.8⌉ = 6, three don't.
        #expect(TrackEstimator.conformal(errors, setOffs: two, packGap: nil) == 0.03)
        #expect(TrackEstimator.conformal(Array(errors.prefix(3)), setOffs: Array(two.prefix(3)), packGap: nil) == nil)
    }

    /// The heights read by the rule and by the skier's power both take a climb's metres longer than
    /// a descent's, and find a place back from its cost, lap after lap.
    @Test func readsTheClimbsSlowerThanTheDescents() throws {
        let relief = TrackRelief(
            loop: try CourseReliefTests.loop(), course: try #require(TrackCourse(format: Self.sprint)))
        let ranges = Self.sprint.rangeLaps()
        for table in [relief.table(.published, ranges: ranges), relief.powerTable(.published, ranges: ranges)] {
            // Hochfilzen's last climb, 18 m up from 1.75 km, and 17 m down after its top.
            #expect(table.cost(at: 1.9) - table.cost(at: 1.75) > 1.5 * (table.cost(at: 2.15) - table.cost(at: 2)))
            for km in [0, 0.42, 2.5, 3.333, 7.5] { #expect(abs(table.km(atCost: table.cost(at: km)) - km) < 1e-9) }
        }
    }

    /// In a mass start, the heights are read under the published snow, the packs' tactics reading as
    /// slow snow in the times, and a pack sets off at the field's usual speed; one by one, under the
    /// snow the times tell.
    @Test func aMassStartReadsThePublishedSnow() throws {
        let relief = try CourseReliefTests.loop()
        let start = GeneratedRace.scheduled
        var snows: [RaceFormat.Start: TrackRelief.Snow] = [:]
        for (format, interval) in [(Self.sprint, 30 as TimeInterval?), (Self.massStart, nil)] {
            let race = GeneratedRace(format: format, loop: GeneratedRace.hochfilzen, athletes: 10, interval: interval)
            let estimator = try #require(TrackEstimator(format: format, scheduledStart: start, relief: relief))
            estimator.update(race.race(at: race.end))
            snows[format.start] = estimator.snow(at: race.end)
        }
        #expect(snows[.mass] == .published)
        let told = try #require(snows[.interval])
        #expect(told != .published && (0.02...0.055).contains(told.friction))

        let estimator = try #require(TrackEstimator(format: Self.massStart, scheduledStart: start, relief: relief))
        estimator.update(
            LiveRace(
                points: GeneratedRace.points(of: Self.massStart), athletes: [Self.athlete("1", [])], updatedAt: start))
        let reading = try #require(estimator.relief)
        let ranges = Self.massStart.rangeLaps()
        let table = reading.averaged(
            reading.table(.published, ranges: ranges), reading.powerTable(.published, ranges: ranges))
        let km = try #require(estimator.placement(of: "1", at: start + 60)).km
        #expect(abs(km - table.km(atCost: 60 * TrackEstimator.defaultSpeed)) < 0.001)
    }

    /// A mass start 60's bibs 1 to 30 ski its extra lap first: read off no range after the first
    /// lap, but after the second, and the other bibs the other way round.
    @Test func aMassStart60ReadsEachHalfsRanges() throws {
        let format = RaceFormat(
            laps: [6], lapKm: 2.5, positions: [.prone, .prone, .standing, .standing], spareRounds: 0,
            penalty: .loop(metres: 150), start: .mass)
        let estimator = try #require(
            TrackEstimator(
                format: format, scheduledStart: GeneratedRace.scheduled, relief: GeneratedRace.oestersundRelief))
        let first = try #require(estimator.table(of: "12", at: GeneratedRace.scheduled))
        let second = try #require(estimator.table(of: "42", at: GeneratedRace.scheduled))
        // The last 150 m of `lap` and the first 50 m after: some 19 % longer where a range ends it.
        func across(_ table: TrackRelief.Table, lap: Int) -> Double {
            table.cost(at: 2.5 * Double(lap) + 0.05) - table.cost(at: 2.5 * Double(lap) - 0.15)
        }
        #expect(across(second, lap: 1) > 1.1 * across(first, lap: 1))
        #expect(across(first, lap: 2) > 1.1 * across(second, lap: 2))
        for lap in 3...5 { #expect(abs(across(first, lap: lap) / across(second, lap: lap) - 1) < 0.01) }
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
