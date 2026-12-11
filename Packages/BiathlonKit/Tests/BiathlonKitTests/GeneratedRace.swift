import Foundation
import Testing

@testable import BiathlonKit

/// A race on a real 2.5 km loop, the same on every run: what the live feed tells of it at any date,
/// a second late, and where each athlete really is, which the feed never tells. Each skis the loop's
/// climbs a little their own way, each lap and each 50 m a little off their pace.
struct GeneratedRace {
    /// Seconds each 50 m of a loop takes, against their mean, from one range to the next: the
    /// server's reliefs (`server/src/courses.json`) under a skier's power balance, a lap of some
    /// 360 s at Hochfilzen, checked against the organiser's profile, and 375 s at Östersund, whose
    /// relief climbs too steeply.
    static let hochfilzen = [
        1.25, 1.08, 1.12, 1.12, 1.04, 1.00, 0.81, 0.63, 0.73, 0.85, 1.06, 1.02, 0.77, 0.84, 0.94, 0.99, 1.02, 1.12,
        1.48, 1.09, 0.69, 0.69, 0.78, 0.98, 1.48, 1.27, 0.78, 0.78, 0.74, 0.85, 0.95, 1.07, 0.98, 0.96, 1.01, 1.63,
        1.75, 1.72, 1.25, 1.06, 0.79, 0.57, 0.57, 0.62, 0.65, 0.72, 0.90, 1.13, 1.30, 1.36,
    ]
    static let oestersund = [
        1.20, 1.00, 0.94, 0.90, 1.23, 1.51, 0.93, 0.82, 1.15, 1.95, 1.54, 0.93, 0.74, 1.36, 1.61, 1.10, 0.92, 0.57,
        0.70, 1.24, 1.85, 1.89, 1.36, 0.81, 0.54, 0.71, 1.09, 1.08, 1.02, 0.95, 0.72, 0.54, 0.59, 0.72, 0.61, 0.66,
        1.13, 1.33, 0.96, 0.67, 0.60, 0.96, 1.00, 0.60, 0.65, 0.75, 0.80, 0.86, 0.94, 1.30,
    ]
    /// Östersund's loop as `server/src/courses.json` has it, unverified, its terrain model reading the
    /// forest's canopy in part; the server serves Hochfilzen's, `Fixtures/course.json`.
    static let oestersundRelief: CourseRelief.Loop = {
        let heights = [
            362.3, 362.6, 364.0, 364.3, 364.6, 369.3, 374.4, 369.4, 369.4, 373.2, 380.9, 386.2, 381.9, 377.2, 383.0,
            389.3, 388.6, 387.0, 378.4, 377.2, 382.7, 386.8, 395.9, 400.7, 399.5, 385.8, 383.0, 388.8, 390.4, 393.1,
            393.4, 392.3, 385.1, 377.9, 377.3, 377.5, 370.5, 371.6, 376.9, 380.9, 377.1, 371.6, 367.5, 372.7, 374.6,
            366.2, 365.6, 365.1, 365.2, 365.2, 364.4, 362.3, 362.3,
        ]
        let rises = zip(heights, heights.dropFirst()).map { $1 - $0 }
        return CourseRelief.Loop(
            km: 2.5, length: 2580, step: 50, heights: heights, climbs: rises.map { max($0, 0) },
            descents: rises.map { max(-$0, 0) }, climb: 106, heightDifference: 39, maxClimb: 28, maxGrade: 23,
            verified: false)
    }()
    static let lapKm = 2.5
    static let delay: TimeInterval = 1
    static let scheduled = Date(timeIntervalSince1970: 1_800_000_000)

    struct Runner {
        let bib: String
        let start: Date
        /// Where the athlete is at each date their pace changes.
        var knots: [(date: Date, km: Double)] = []
        var passings: [(point: String, date: Date)] = []
        var shootings: [(arrival: Date, departure: Date, misses: Int)] = []
    }

    let format: RaceFormat
    /// When the race really started.
    let firstStart: Date
    let points: [LiveRace.Point]
    private(set) var runners: [Runner] = []

    /// Each lap timed `splits` km in, 1 unless told, and before each range at its entrance.
    static func points(of format: RaceFormat, splits: [Double] = [1]) -> [LiveRace.Point] {
        let laps = format.laps[0]
        let ranges = format.rangeLaps()
        return (1...laps).flatMap { lap -> [LiveRace.Point] in
            let end = Double(lap) * lapKm
            let timed = splits.enumerated().map { index, km in
                LiveRace.Point(id: index == 0 ? "I\(lap)" : "I\(lap)-\(index + 1)", kind: .split, km: end - lapKm + km)
            }
            guard lap < laps else { return timed + [.init(id: "F", kind: .finish, km: end)] }
            guard ranges.contains(lap) else { return timed }
            return timed + [.init(id: "R\(lap)", kind: .split, km: end - 0.13), .init(id: "S\(lap)", kind: .shooting)]
        }
    }

    /// `interval` between two starters, `nil` all together, `late` after the time scheduled; the
    /// athletes drawn from `seed`, each lap timed `splits` km in.
    init(
        format: RaceFormat, loop: [Double], athletes: Int, interval: TimeInterval?, late: TimeInterval = 0,
        seed: UInt64 = 42, splits: [Double] = [1]
    ) {
        self.format = format
        firstStart = Self.scheduled + late
        points = Self.points(of: format, splits: splits)
        let ranges = format.rangeLaps()
        var random = SplitMix(state: seed)
        for index in 0..<athletes {
            let ability = 1 + 0.06 * random.signed()
            let style = 0.3 * random.signed()
            var runner = Runner(
                bib: String(index + 1), start: interval.map { Self.scheduled + Double(index) * $0 } ?? firstStart)
            var date = runner.start
            runner.knots = [(date, 0)]
            for lap in 1...format.laps[0] {
                let form = 1 + 0.02 * random.signed()
                for (piece, pace) in loop.enumerated() {
                    date += 7.2 * ability * form * (pace + style * (pace - 1)) * (1 + 0.03 * random.signed())
                    runner.knots.append((date, (Double(lap - 1) + Double(piece + 1) / 50) * Self.lapKm))
                }
                guard ranges.contains(lap) else { continue }
                let misses = (0..<5).count { _ in random.unit() < 0.15 }
                let departure = date + 22 + 12 * random.unit()
                runner.shootings.append((date, departure, misses))
                date = departure + 24 * ability * Double(misses) + 4
                runner.knots.append((date, Double(lap) * Self.lapKm))
                runner.passings.append(("S\(lap)", date))
            }
            for point in points where point.kind == .split {
                runner.passings.append((point.id, runner.date(at: point.km ?? 0)))
            }
            runner.passings.append(("F", date))
            runner.passings.sort { $0.date < $1.date }
            runners.append(runner)
        }
    }

    var end: Date { runners.map { $0.knots.last?.date ?? Self.scheduled }.max() ?? Self.scheduled }

    /// The race as the feed tells it at `date`, with when each athlete arrived on the range and
    /// left it unless `rangeTimes` is false.
    func race(at date: Date, rangeTimes: Bool = true) -> LiveRace {
        var changed: Date?
        func told(_ event: Date) -> Bool {
            guard event + Self.delay <= date else { return false }
            changed = max(changed ?? event, event + Self.delay)
            return true
        }
        let athletes = runners.map { runner in
            let origin = format.start == .interval ? runner.start : firstStart
            return LiveRace.Athlete(
                bib: runner.bib, athleteID: nil, name: runner.bib, shortName: nil, nation: nil,
                start: format.start == .interval ? runner.start : nil,
                passings: runner.passings.filter { told($0.date) }.map {
                    LiveRace.Passing(
                        point: $0.point,
                        time: .milliseconds(Int64(($0.date.timeIntervalSince(origin) * 1_000).rounded())),
                        rank: 1, behind: .zero)
                },
                shootings: runner.shootings.filter { told($0.arrival) }.map {
                    let done = told($0.departure)
                    return LiveRace.Shooting(
                        penalties: done ? $0.misses : 0, done: done, arrival: rangeTimes ? $0.arrival : nil,
                        departure: rangeTimes && done ? $0.departure : nil)
                })
        }
        return LiveRace(points: points, athletes: athletes, updatedAt: changed)
    }

    func truth(of bib: String, at date: Date) -> Double {
        runners.first { $0.bib == bib }?.km(at: date) ?? 0
    }
}

extension GeneratedRace: CustomTestStringConvertible {
    var testDescription: String { "\(format.start) start, \(runners.count) athletes" }
}

extension GeneratedRace.Runner {
    func km(at date: Date) -> Double {
        guard let next = knots.firstIndex(where: { $0.date > date }) else { return knots.last?.km ?? 0 }
        guard next > 0 else { return 0 }
        let (from, to) = (knots[next - 1], knots[next])
        return from.km + (to.km - from.km) * date.timeIntervalSince(from.date) / to.date.timeIntervalSince(from.date)
    }

    func date(at km: Double) -> Date {
        guard let next = knots.firstIndex(where: { $0.km >= km - 1e-9 }), next > 0 else { return start }
        let (from, to) = (knots[next - 1], knots[next])
        return from.date + to.date.timeIntervalSince(from.date) * (km - from.km) / (to.km - from.km)
    }
}

/// The generated races draw from `SplitMix`, Steele, Lea and Flood's generator: the same numbers on
/// every run.
extension SplitMix {
    /// In [0, 1).
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// In [-1, 1).
    mutating func signed() -> Double { 2 * unit() - 1 }
}
