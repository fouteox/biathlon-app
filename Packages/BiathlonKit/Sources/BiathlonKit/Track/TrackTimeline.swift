import Foundation

/// A race's course as the track reads it from the race's format: laps of the same length, each
/// shooting's range at the end of the lap it falls after, the timing points along the way. A single
/// leg: a relay's wait for its teams.
struct TrackCourse {
    /// A timing point on an athlete's way, from the start of the leg.
    struct Checkpoint: Equatable {
        let point: String
        let km: Double
        /// The shooting whose way out it is, from 1.
        let shooting: Int?
    }

    /// From the arrival on a range to the way out, about, when the feed doesn't tell the arrival:
    /// the range, each spare round, each 150 m penalty loop.
    static let rangeTime: TimeInterval = 30
    static let spareTime: TimeInterval = 8
    static let loopTime: TimeInterval = 23

    let format: RaceFormat
    let laps: Int
    let lapKm: Double

    init?(format: RaceFormat) {
        guard format.legs == 1, let laps = format.laps.first, laps > 0, let lapKm = format.lapKm, lapKm > 0 else {
            return nil
        }
        self.format = format
        self.laps = laps
        self.lapKm = lapKm
    }

    var totalKm: Double { Double(laps) * lapKm }

    /// The laps the athlete of `bib` shoots after, from 1: a mass start 60's bibs 1 to 30 skiing its
    /// extra lap first (`RaceFormat.rangeLaps`).
    func rangeLaps(bib: String) -> [Int] {
        format.rangeLaps(skippingFirstRange: Int(bib).map { $0 <= 30 } ?? false)
    }

    /// Where the range of shooting `number` is for the athlete of `bib`: at the end of the lap it
    /// falls after.
    func rangeKm(_ number: Int, bib: String) -> Double {
        let laps = rangeLaps(bib: bib)
        return Double(laps.indices.contains(number - 1) ? laps[number - 1] : number) * lapKm
    }

    /// The points the athlete of `bib` passes, in the order they pass them: each split where the feed
    /// puts it, each shooting's way out at its range, the finish at the end.
    func route(of bib: String, in race: LiveRace) -> [Checkpoint] {
        var shootings = 0
        let checkpoints = race.points.compactMap { point -> Checkpoint? in
            switch point.kind {
            case .split: return point.km.map { Checkpoint(point: point.id, km: $0, shooting: nil) }
            case .shooting:
                shootings += 1
                return Checkpoint(point: point.id, km: rangeKm(shootings, bib: bib), shooting: shootings)
            case .finish: return Checkpoint(point: point.id, km: totalKm, shooting: nil)
            }
        }
        return checkpoints.enumerated().sorted { ($0.element.km, $0.offset) < ($1.element.km, $1.offset) }
            .map(\.element)
    }

    /// When the athlete passed `passing`, `shot` shootings into their leg: the feed's race time counts
    /// from their own start in an interval start, from the first start otherwise, an individual's
    /// penalty minutes included, which the athlete didn't ski.
    func date(of passing: LiveRace.Passing, by athlete: LiveRace.Athlete, shot: Int, firstStart: Date?) -> Date? {
        guard let origin = format.start == .interval ? athlete.start : firstStart else { return nil }
        var seconds = passing.time / .seconds(1)
        if case .time(let penalty) = format.penalty {
            let misses = athlete.shootings.prefix(shot).filter(\.done).reduce(0) { $0 + $1.penalties }
            seconds -= TimeInterval(penalty * misses)
        }
        return origin + seconds
    }

    /// When the athlete set off: their own start, or all together the first one. A pursuit's gaps
    /// aren't in the feed: its athletes set off when the race doesn't say.
    func setOff(of athlete: LiveRace.Athlete, firstStart: Date?) -> Date? {
        athlete.start ?? (format.start == .mass ? firstStart : nil)
    }

    /// How long a shooting kept the athlete off the course, exactly: from the arrival on the range
    /// to leaving it, as the feed tells them, with no penalty loop to ski after. `nil` otherwise.
    func measuredStop(at shooting: LiveRace.Shooting) -> TimeInterval? {
        guard let arrival = shooting.arrival, let departure = shooting.departure else { return nil }
        if case .loop = format.penalty, shooting.penalties > 0 { return nil }
        return departure.timeIntervalSince(arrival)
    }

    /// How long a shooting kept the athlete off the course, about.
    func stop(at shooting: LiveRace.Shooting) -> TimeInterval {
        var seconds = Self.rangeTime + Self.spareTime * TimeInterval(shooting.spares ?? 0)
        if case .loop(let metres) = format.penalty {
            seconds += Self.loopTime * TimeInterval(metres) / 150 * TimeInterval(shooting.penalties)
        }
        return seconds
    }
}

/// When a race whose athletes don't set off one by one really started: the time scheduled, unless
/// the passings tell it started later. A passing that an update shows `time` into the race says the
/// race started `time` before the update at the latest. One that an update shows first, after the
/// race the app found on arriving, was skied a moment before: it tells the start to within the
/// feed's delay.
struct FirstStart {
    /// How long a passing takes to reach the app, about.
    static let feedDelay: TimeInterval = 2

    let scheduled: Date?
    /// The latest the race can have started, by every passing, and by those shown as they came.
    private var latest: Date?
    private var fresh: Date?
    private var seen: Set<String> = []
    private var arrived = false

    init(scheduled: Date?) { self.scheduled = scheduled }

    var date: Date? {
        var date = scheduled
        if let fresh { date = max(date ?? .distantPast, fresh - Self.feedDelay) }
        if let latest { date = min(date ?? latest - Self.feedDelay, latest) }
        return date
    }

    mutating func observe(_ race: LiveRace) {
        defer { arrived = true }
        guard let updatedAt = race.updatedAt else { return }
        for athlete in race.athletes {
            for passing in athlete.passings {
                let bound = updatedAt - passing.time / .seconds(1)
                latest = min(latest ?? bound, bound)
                if seen.insert(athlete.bib + " " + passing.point).inserted, arrived {
                    fresh = min(fresh ?? bound, bound)
                }
            }
        }
    }
}

/// The race's passings as dates along each athlete's way, as the estimator reads them: when they set
/// off and passed each point, and how long they skied each stretch between two, the stretch to a
/// range ending at the arrival on it.
struct TrackTimeline {
    /// A stretch by its ends, in metres from the start of the leg: the same for every athlete who
    /// skis it.
    struct Key: Hashable {
        let from: Int
        let to: Int
    }

    struct Run {
        /// The points the athlete passes, but those they went by untimed.
        let route: [TrackCourse.Checkpoint]
        let setOff: Date?
        /// When they passed each point of `route`, in order, as far as they went.
        let passed: [Date]
        /// How many shootings they are past the way out of, those it didn't time included.
        let shot: Int
        /// How long they skied each stretch they reached the end of, on the course alone, the range
        /// they are on included; 0 when unknown, as a pursuit's first without its gaps.
        let skied: [TimeInterval]
        /// For each stretch, the same stretch of the course a lap earlier.
        let lapBefore: [Int?]
        /// Each stretch's index, by its ends.
        let stretches: [Key: Int]

        init(
            route: [TrackCourse.Checkpoint], setOff: Date?, passed: [Date], shot: Int, skied: [TimeInterval],
            lapKm: Double
        ) {
            self.route = route
            self.setOff = setOff
            self.passed = passed
            self.shot = shot
            self.skied = skied
            let kms = route.map(\.km)
            func from(_ stretch: Int) -> Double { stretch > 0 ? kms[stretch - 1] : 0 }
            lapBefore = kms.indices.map { stretch in
                (0..<stretch).last { earlier in
                    let shift = kms[stretch] - kms[earlier]
                    let laps = (shift / lapKm).rounded()
                    return laps >= 1 && abs(shift - laps * lapKm) < 0.005
                        && abs(from(earlier) + shift - from(stretch)) < 0.005
                }
            }
            let keys = kms.indices.map { (Self.key(from: from($0), to: kms[$0]), $0) }
            stretches = Dictionary(keys) { first, _ in first }
        }

        static func key(from: Double, to: Double) -> Key {
            Key(from: Int((from * 1_000).rounded()), to: Int((to * 1_000).rounded()))
        }

        func fromKm(_ stretch: Int) -> Double { stretch > 0 ? route[stretch - 1].km : 0 }
        func key(_ stretch: Int) -> Key { Self.key(from: fromKm(stretch), to: route[stretch].km) }

        /// How long they skied the stretch of `key`, when known.
        func skied(_ key: Key) -> TimeInterval? {
            stretches[key].flatMap { skied.indices.contains($0) && skied[$0] > 0 ? skied[$0] : nil }
        }

        func passedCount(by cutoff: Date) -> Int {
            var count = passed.count
            while count > 0, passed[count - 1] > cutoff { count -= 1 }
            return count
        }

        /// When they set off on `stretch`.
        func departure(onto stretch: Int) -> Date? {
            stretch == 0 ? setOff : passed.indices.contains(stretch - 1) ? passed[stretch - 1] : nil
        }
    }

    private(set) var runs: [String: Run] = [:]
    /// For each stretch, who reached its end and when, by date.
    private(set) var finishers: [Key: [(date: Date, bib: String)]] = [:]

    init() {}

    /// `arrival`, when the athlete arrived on the range of a shooting, as far as it is known.
    init(race: LiveRace, course: TrackCourse, firstStart: Date?, arrival: (LiveRace.Athlete, Int) -> Date?) {
        let now = race.updatedAt ?? .distantFuture
        for athlete in race.athletes {
            let all = course.route(of: athlete.bib, in: race)
            var route = all
            let setOff = course.setOff(of: athlete, firstStart: firstStart)
            var passed: [Date] = []
            var shot = 0
            var skied: [TimeInterval] = []
            // Skiing from the last point to `end`, but the time `stopped` on the way, unknown when `nil`.
            func reach(_ end: Date?, at stretch: Int, stopped: TimeInterval? = 0) {
                guard let from = passed.last ?? setOff, let end, let stopped else { return skied.append(0) }
                skied.append(max(end.timeIntervalSince(from) - stopped, 1))
                finishers[Run.key(from: stretch > 0 ? route[stretch - 1].km : 0, to: route[stretch].km), default: []]
                    .append((end, athlete.bib))
            }
            for passing in athlete.passings {
                // A point passed untimed leaves the athlete's way.
                guard let index = route[passed.count...].firstIndex(where: { $0.point == passing.point }) else {
                    continue
                }
                // Every shooting up to the point, those whose way out went untimed included.
                let through = all.prefix(through: all.firstIndex(of: route[index]) ?? index).count {
                    $0.shooting != nil
                }
                // The ranges they stopped at on the way, their way out untimed.
                let skipped = route[passed.count..<index].compactMap(\.shooting)
                route.removeSubrange(passed.count..<index)
                guard let date = course.date(of: passing, by: athlete, shot: through, firstStart: firstStart) else {
                    break
                }
                shot = through
                var end: Date? = date
                if let number = route[passed.count].shooting, let from = passed.last ?? setOff {
                    // Off the course from the arrival on the range, told or as long as a shooting takes.
                    let told = arrival(athlete, number).flatMap { $0 > from && $0 <= date ? $0 : nil }
                    let stop =
                        athlete.shootings.indices.contains(number - 1)
                        ? course.stop(at: athlete.shootings[number - 1]) : 0
                    let time = date.timeIntervalSince(from)
                    end = told ?? from + max(time - stop, 0.3 * time)
                }
                // As long as the feed tells they stood on each, failing which the time skied is unknown.
                let stopped = skipped.reduce(0 as TimeInterval?) { total, number in
                    guard let total, athlete.shootings.indices.contains(number - 1) else { return nil }
                    return course.measuredStop(at: athlete.shootings[number - 1]).map { total + $0 }
                }
                reach(end, at: passed.count, stopped: stopped)
                passed.append(date)
            }
            // On a range or its penalty loop, not yet out: the stretch to it skied.
            let stretch = passed.count
            if stretch < route.count, let number = route[stretch].shooting, athlete.shootings.count >= number,
                let arrived = arrival(athlete, number), arrived <= now, arrived > passed.last ?? setOff ?? now
            {
                reach(arrived, at: stretch)
            }
            runs[athlete.bib] = Run(
                route: route, setOff: setOff, passed: passed, shot: shot, skied: skied, lapKm: course.lapKm)
        }
        for key in finishers.keys { finishers[key]?.sort { ($0.date, $0.bib) < ($1.date, $1.bib) } }
    }
}
