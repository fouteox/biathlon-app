import Foundation

/// Where each athlete is along their leg between the timing points the live feed gives, and where
/// they are eight times out of ten: the design lab's « Piste précise », live.
///
/// How long the athlete should take on a stretch is the field's time on it, each of those who
/// skied it scaled by the athlete's pace against theirs on the last stretches and on the same
/// stretch every lap earlier; the stretch to a range ends at the arrival on it. The dot is where the
/// athlete most likely is given that the next point hasn't timed them yet, so it never passes it,
/// and each correction a passing brings is caught up over a few seconds. Along the stretch, the
/// loop's heights slow the dot on a climb and speed it down a descent (`TrackRelief`), read as the
/// race's times tell; without them, the dot goes evenly. The band is as wide as both how far off the
/// same guess was for those who skied the stretch before and how far the reading of the stretch's
/// climbs and descents is off, wider on a flat course.
///
/// Give it each race the server sends, `update(_:)`, then ask where everyone is at
/// any date.
public final class TrackEstimator {
    /// The quantiles of the arrival the band's ends take, slow and fast.
    static let quantiles = (slow: 0.9, fast: 0.1)
    /// How far off a guess may be, as a share of the time, a tenth of the athletes beyond it on each
    /// side, before enough guesses could be checked.
    static let defaultSpread = 0.04
    /// The latest of those who skied a stretch whose errors tell the spread.
    static let spreadSample = 20
    /// Those who skied the stretch a guess is taken from, all of a World Cup's field, and the
    /// stretches before it the athlete's pace is compared on, few, as the weaker tire as they go.
    static let references = 40
    static let recentStretches = 2
    /// Head to head, those who set off on a stretch within this many seconds count as one among the
    /// errors the band is drawn from: a pack's errors move together.
    static let packGap: TimeInterval = 2
    /// How far off a flat reading places an athlete whose time on a stretch is known, eight times
    /// out of ten, in km: this times the root of the stretch's length in km and of the shares skied
    /// and left, as a Brownian bridge's spread grows. Some 55 m at the middle of a 1 km stretch.
    /// Measured on the server's reliefs of Hochfilzen and Östersund under a skier's power balance,
    /// for seven layouts of the splits.
    static let flatSpread = 0.11
    /// The same for the reading of the heights, some 18 m at the middle of a 1 km stretch: 0.034
    /// pooled over the same reliefs and layouts, for skiers each their own weight, push on a climb,
    /// tuck and cornering, as the lab's sample draws them, on snow of 0.025 to 0.045; the lab's 0.035
    /// on its own sample. Wider where the heights are read under the published snow
    /// (`readsTheSnow`): 0.038 on the same draws, the lab's 0.04.
    static let readingSpread = (snowRead: 0.035, published: 0.04)
    /// Metres a second when nothing tells the athlete's pace yet.
    static let defaultSpeed = 6.6
    /// How long after a passing the athlete counts as timed there.
    static let timedFor: TimeInterval = 4
    /// How much faster or slower than the athlete the dot may run to catch a correction up, as a
    /// share of their speed; and the longest it takes, in seconds. The corrections are looked for
    /// twice as far back, those that one under way began from included.
    static let catchUp = 0.7
    static let window = 15

    private typealias Run = TrackTimeline.Run

    private enum Plan: Equatable {
        case waiting
        case stretch(Stretch)
        case done

        var stretch: Stretch? {
            if case .stretch(let stretch) = self { stretch } else { nil }
        }
    }

    /// What the estimator knows of an athlete's stretch at a cutoff.
    private struct Stretch: Equatable {
        let from: Date
        let fromKm: Double
        let toKm: Double
        /// How long the athlete should take, half of them faster.
        let skiing: TimeInterval
        /// How unsure that time is, the scale of a logistic law of it: the dot's, and the band's,
        /// wider when few errors tell it. 0 for the time a replay knows.
        let scale: TimeInterval
        let widened: TimeInterval
        let shooting: Int?
        let reading: Reading

        var speed: Double { max(1, (toKm - fromKm) * 1_000 / skiing) }

        /// Whether the time is the athlete's own, which a replay knows, rather than a guess.
        var isKnown: Bool { scale == 0 }

        /// The share of the stretch skied at `date` by the athlete who arrives at quantile `p` of the
        /// times still possible: the next point hasn't timed them, so they arrive after `date`. Of a
        /// time known, the share of it gone by, whatever `p`.
        func share(at date: Date, quantile p: Double) -> Double {
            let elapsed = max(0, date.timeIntervalSince(from))
            guard !isKnown else { return min(elapsed / skiing, 1) }
            let scale = p == 0.5 ? scale : widened
            let z = (elapsed - skiing) / scale
            let logOfSum = z > 0 ? z + log1p(p * exp(-z)) : log(p + exp(z))
            return elapsed / (skiing + scale * (logOfSum - log(1 - p)))
        }
    }

    /// What a guess of a stretch's time rests on.
    private enum Source {
        case field, fewOfTheField, lapBefore, pace, nothing
    }

    private struct Key: Hashable {
        let bib: String
        let value: Int
    }

    /// Which reading of the heights places an athlete: the fit the race had led to
    /// (`TrackRuleLearner`), 0 before any, and the laps the athlete's ranges end, which a mass start
    /// 60 has two of. 0 and none on a flat course.
    private struct Reading: Hashable {
        let version: Int
        let ranges: [Int]
    }

    let course: TrackCourse
    /// The loop's heights along the leg, and what the race tells of how to read them; `nil` on a
    /// flat course.
    let relief: TrackRelief?
    private let learner: TrackRuleLearner?
    /// Each fit's reading of the heights, the first and the last few, for each athlete's ranges.
    private var readings: [Reading: TrackRelief.Table] = [:]
    /// How long each part takes the published skier, in seconds, for each athlete's ranges.
    private var publishedSkiers: [[Int]: TrackRelief.Table] = [:]
    private var start: FirstStart
    private var race = LiveRace()
    /// When an update first showed each shooting under way, by bib and number, and whether the
    /// update before showed the athlete without it. Only then was the dot on the course a moment ago:
    /// it glides onto the range, and the date stands for an arrival the feed doesn't tell. An athlete
    /// already shooting when first seen is on the range at once.
    private var shownShooting: [Key: (date: Date, watched: Bool)] = [:]
    private(set) var timeline = TrackTimeline()
    /// By bib and second.
    private var plans: [Key: Plan] = [:]
    /// By bib and stretch.
    private var residuals: [Key: (error: Double, source: Source)] = [:]

    /// `nil` for a relay, or a race whose lap's length the format doesn't tell. `scheduledStart` is
    /// the race's start in the calendar, which a race head to head is timed from. `relief` is the
    /// loop the race skis, `CourseRelief.loop(km:)` for the format's `lapKm`: without it the course
    /// reads as flat, the band wider for it.
    public init?(format: RaceFormat, scheduledStart: Date? = nil, relief: CourseRelief.Loop? = nil) {
        guard let course = TrackCourse(format: format) else { return nil }
        self.course = course
        start = FirstStart(scheduled: scheduledStart)
        let relief = relief.map { TrackRelief(loop: $0, course: course) }
        self.relief = relief
        learner = relief.map { TrackRuleLearner(relief: $0, course: course) }
    }

    /// Whether the heights are read under the snow the race's times tell. In a mass start, the field
    /// skis in packs whose tactics the times read as slow snow: the published snow placed the lab's
    /// dots better, and the start, a pack setting off easy, goes at the field's usual speed.
    private var readsTheSnow: Bool { course.format.start != .mass }

    /// When the race started, head to head: the time scheduled, as its passings correct it.
    public var firstStart: Date? { start.date }

    /// The race as the feed tells it now. Where it doesn't tell when an athlete arrived on a range,
    /// the arrival is when an update showed the shooting after one that had them on the course. An
    /// athlete already shooting when first seen is on the range from that update on.
    public func update(_ race: LiveRace) {
        if let updatedAt = race.updatedAt {
            let begun = Dictionary(self.race.athletes.map { ($0.bib, $0.shootings.count) }) { first, _ in first }
            for athlete in race.athletes where athlete.shootings.last?.done == false {
                let key = Key(bib: athlete.bib, value: athlete.shootings.count)
                guard shownShooting[key] == nil else { continue }
                shownShooting[key] = (updatedAt, begun[athlete.bib].map { $0 < key.value } ?? false)
            }
        }
        if course.format.start != .interval { start.observe(race) }
        self.race = race
        residuals = [:]
        timeline = TrackTimeline(race: race, course: course, firstStart: start.date, arrival: arrival(of:shooting:))
        // The plans the window still reaches, for the corrections they blend in.
        if let second = race.updatedAt.map({ Int($0.timeIntervalSince1970) }) {
            plans = plans.filter { abs($0.key.value - second) <= 2 * Self.window + 2 }
        }
    }

    /// Where each athlete is at `date`, by bib. The estimator answers for the race from its latest
    /// update on: a `date` before that update is taken as the update's own. For any moment of a race
    /// the server kept, `TrackReplay` places them.
    public func placements(at date: Date) -> [String: TrackPlacement] {
        Dictionary(race.athletes.map { ($0.bib, placement(of: $0, at: date)) }) { first, _ in first }
    }

    /// Where the athlete of `bib` is at `date`, as `placements(at:)` has it.
    public func placement(of bib: String, at date: Date) -> TrackPlacement? {
        race.athletes.first { $0.bib == bib }.map { placement(of: $0, at: date) }
    }

    /// When the athlete of `bib` arrived on the range of shooting `number`: as the feed tells it, or
    /// failing that when an update showed it, if the update before still had them on the course.
    private func arrival(of athlete: LiveRace.Athlete, shooting number: Int) -> Date? {
        let told = athlete.shootings.indices.contains(number - 1) ? athlete.shootings[number - 1].arrival : nil
        return told ?? shownShooting[Key(bib: athlete.bib, value: number)].flatMap { $0.watched ? $0.date : nil }
    }

    private func held(_ state: TrackPlacement.State, km: Double) -> TrackPlacement {
        TrackPlacement(state: state, km: km, course: course)
    }

    private func placement(of athlete: LiveRace.Athlete, at date: Date) -> TrackPlacement {
        let date = max(date, race.updatedAt ?? date)
        guard let run = timeline.runs[athlete.bib] else { return held(.waiting, km: 0) }
        if athlete.irm != nil { return held(.out, km: run.passed.isEmpty ? 0 : run.route[run.passed.count - 1].km) }
        guard let origin = run.setOff ?? run.passed.first, date >= origin else { return held(.waiting, km: 0) }
        let number = athlete.shootings.count
        let done = run.passed.count == run.route.count
        // On the range, or off it but not yet past its way out.
        if let shooting = athlete.shootings.last, !shooting.done || !done && number > run.shot {
            // Not before an arrival the feed tells for after its update, the clocks apart.
            if let arrival = arrival(of: athlete, shooting: number), date < arrival {
                return blended(athlete.bib, run: run, at: date, done: false, reached: number - 1)
            }
            let km = course.rangeKm(number, bib: athlete.bib)
            if !shooting.done {
                return glideOntoRange(of: athlete, run: run, at: date) ?? held(.range(number: number), km: km)
            }
            guard case .loop = course.format.penalty, shooting.penalties > 0 else { return held(.course, km: km) }
            return held(.penaltyLoop(laps: shooting.penalties), km: km)
        }
        return blended(athlete.bib, run: run, at: date, done: done, reached: number)
    }

    // MARK: Plans

    /// What the race told of the athlete of `bib` by `second`, kept for the updates after; past the
    /// update's second, which a later update may tell more of, drawn afresh each time.
    private func plan(of run: Run, _ bib: String, by second: Int) -> Plan {
        let key = Key(bib: bib, value: second)
        let kept = race.updatedAt.map { second <= Int($0.timeIntervalSince1970.rounded(.down)) } ?? true
        if kept, let plan = plans[key] { return plan }
        let cutoff = Date(timeIntervalSince1970: TimeInterval(second))
        let passed = run.passedCount(by: cutoff)
        let plan: Plan
        if passed == run.route.count, passed > 0 {
            plan = .done
        } else if passed < run.route.count, let from = run.departure(onto: passed), from <= cutoff {
            let guess = predicted(of: run, bib, stretch: passed, by: cutoff)
            let spread = scale(of: run, bib, stretch: passed, by: cutoff, source: guess.source)
            plan = .stretch(
                Stretch(
                    from: from, fromKm: run.fromKm(passed), toKm: run.route[passed].km, skiing: guess.time,
                    scale: spread.plain * guess.time, widened: spread.widened * guess.time,
                    shooting: run.route[passed].shooting, reading: reading(of: bib, by: cutoff)))
        } else {
            plan = .waiting
        }
        if kept { plans[key] = plan }
        return plan
    }

    /// How long the athlete of `bib` should take on `stretch`, by `cutoff`: as long as those who
    /// skied it took, each scaled by how the athlete compares with them; failing them, as on the
    /// same stretch a lap earlier, or at their pace so far, the heights weighed in; failing all, as
    /// long as the published skier takes, or at the usual speed. With what it rests on.
    private func predicted(of run: Run, _ bib: String, stretch: Int, by cutoff: Date) -> (
        time: TimeInterval, source: Source
    ) {
        var laps: [Int] = []
        var earlier = run.lapBefore[stretch]
        while let lap = earlier {
            laps.append(lap)
            earlier = run.lapBefore[lap]
        }
        var guesses: [Double] = []
        for finisher in (timeline.finishers[run.key(stretch)] ?? []).reversed()
        where finisher.date <= cutoff && finisher.bib != bib {
            guard let other = timeline.runs[finisher.bib], let theirs = other.skied(run.key(stretch)) else { continue }
            var pace = ratio(run, other, on: max(0, stretch - Self.recentStretches)..<stretch) ?? 1
            // Half of it against theirs on the same stretch every lap earlier: the same climbs.
            let terrain = laps.compactMap { ratio(run, other, on: $0..<$0 + 1) }
            if !terrain.isEmpty {
                pace = (pace * exp(terrain.reduce(0) { $0 + log($1) } / Double(terrain.count))).squareRoot()
            }
            guesses.append(theirs * pace)
            if guesses.count == Self.references { break }
        }
        if !guesses.isEmpty { return (max(1, median(guesses)), guesses.count >= 3 ? .field : .fewOfTheField) }
        if let before = run.lapBefore[stretch], run.skied[before] > 0 { return (run.skied[before], .lapBefore) }
        // Metres along a flat course, metres of flat along the heights.
        let read = relief == nil ? nil : reading(of: bib, by: cutoff)
        let table = read.flatMap { reading($0) }
        func length(_ stretch: Int) -> Double {
            let (from, to) = (run.fromKm(stretch), run.route[stretch].km)
            return table.map { $0.cost(at: to) - $0.cost(at: from) } ?? (to - from) * 1_000
        }
        let known = (0..<stretch).filter { run.skied[$0] > 0 }
        let skied = known.reduce(0) { $0 + run.skied[$1] }
        let lengths = known.reduce(0) { $0 + length($1) }
        if lengths > 0 { return (max(1, length(stretch) * skied / lengths), .pace) }
        if let skier = read.flatMap({ publishedSkier($0.ranges) }) {
            return (max(1, skier.cost(at: run.route[stretch].km) - skier.cost(at: run.fromKm(stretch))), .nothing)
        }
        return (max(1, length(stretch) / Self.defaultSpeed), .nothing)
    }

    /// The athlete's time against `other`'s on the stretches of `stretches` both skied.
    private func ratio(_ run: Run, _ other: Run, on stretches: Range<Int>) -> Double? {
        var own = 0.0
        var theirs = 0.0
        for stretch in stretches where run.skied[stretch] > 0 {
            guard let time = other.skied(run.key(stretch)) else { continue }
            own += run.skied[stretch]
            theirs += time
        }
        return own > 0 && theirs > 0 ? own / theirs : nil
    }

    /// How unsure a guess from `source` is, as a share of the time: from how far off the same kind of
    /// guess was for those who skied the stretch last, each made as they set off on it, the band that
    /// held eight of ten of them; failing five of them, on the stretches before; failing those, any
    /// kind of guess; failing all, `defaultSpread`. For the band, the error of rank ⌈(n + 1) × 0.8⌉
    /// among n, packs counting once head to head, as split conformal prediction has it (Vovk et al.
    /// 2005, Angelopoulos and Bates 2021): drawn from few errors, it still holds the next athlete
    /// eight times out of ten. Short of four errors, or four packs, that rank isn't among them: the
    /// band falls back to `defaultSpread`, or to the largest error seen if wider.
    private func scale(of run: Run, _ bib: String, stretch: Int, by cutoff: Date, source: Source) -> (
        plain: Double, widened: Double
    ) {
        var setOffs: [(stretch: Int, date: Date)] = []
        func errors(alike: Bool) -> [Double] {
            var errors: [Double] = []
            setOffs = []
            for earlier in [stretch] + (0..<stretch).reversed() {
                for finisher in (timeline.finishers[run.key(earlier)] ?? []).reversed()
                where finisher.date <= cutoff && finisher.bib != bib {
                    guard let other = timeline.runs[finisher.bib], let index = other.stretches[run.key(earlier)],
                        let residual = residual(of: other, finisher.bib, stretch: index),
                        !alike || residual.source == source
                    else { continue }
                    errors.append(abs(residual.error))
                    setOffs.append((earlier, other.departure(onto: index) ?? .distantPast))
                    if errors.count == Self.spreadSample { break }
                }
                if errors.count >= (earlier == stretch ? 5 : Self.spreadSample) { break }
            }
            return errors
        }
        var found = errors(alike: true)
        if found.count < 5 { found = errors(alike: false) }
        let plain = found.count < 5 ? Self.defaultSpread : max(quantile(found, 0.8), 0.004)
        let packGap = course.format.start == .mass ? Self.packGap : nil
        // Too few to tell: no narrower than the errors at hand show.
        let band =
            Self.conformal(found, setOffs: setOffs, packGap: packGap).map { max($0, 0.004) }
            ?? max(Self.defaultSpread, found.max() ?? 0)
        return (plain / log(9), band / log(9))
    }

    /// The error of rank ⌈(n + 1) × 0.8⌉ among n, `nil` when n is under four and the rank past
    /// them. With `packGap`, those who set off on a stretch within it of the one before make a pack,
    /// whose errors move together: n counts the packs, and each weighs one among the errors, its
    /// members sharing that weight, as Dunn, Wasserman and Ramdas pool groups (2023). A large pack
    /// then tells the spread no more than an athlete alone.
    static func conformal(_ errors: [Double], setOffs: [(stretch: Int, date: Date)], packGap: TimeInterval?)
        -> Double?
    {
        var weights = Array(repeating: 1.0, count: errors.count)
        var count = errors.count
        if let packGap {
            let order = errors.indices.sorted {
                (setOffs[$0].stretch, setOffs[$0].date) < (setOffs[$1].stretch, setOffs[$1].date)
            }
            var packs: [[Int]] = []
            for index in order {
                if let last = packs.last?.last, setOffs[last].stretch == setOffs[index].stretch,
                    setOffs[index].date.timeIntervalSince(setOffs[last].date) <= packGap
                {
                    packs[packs.count - 1].append(index)
                } else {
                    packs.append([index])
                }
            }
            for pack in packs { for index in pack { weights[index] = 1 / Double(pack.count) } }
            count = packs.count
        }
        let rank = (Double(count + 1) * 0.8).rounded(.up)
        guard rank <= Double(count) else { return nil }
        var reached = 0.0
        for index in errors.indices.sorted(by: { errors[$0] < errors[$1] }) {
            reached += weights[index]
            if reached >= rank - 1e-9 { return errors[index] }
        }
        return errors.max() ?? 0
    }

    /// How far off the guess for the athlete of `bib` on `stretch` was, made as they set off on it,
    /// as a share of the guess, with what it rested on: `nil` until they reach its end.
    private func residual(of run: Run, _ bib: String, stretch: Int) -> (error: Double, source: Source)? {
        let key = Key(bib: bib, value: stretch)
        if let known = residuals[key] { return known }
        guard run.skied.indices.contains(stretch), run.skied[stretch] > 0, let departure = run.departure(onto: stretch)
        else { return nil }
        let guess = predicted(of: run, bib, stretch: stretch, by: departure)
        let residual = (run.skied[stretch] / guess.time - 1, guess.source)
        residuals[key] = residual
        return residual
    }

    // MARK: Heights

    /// The fit of the heights' reading the race had led to by `cutoff`.
    private func version(by cutoff: Date) -> Int {
        learner?.version(in: timeline, by: cutoff) ?? 0
    }

    /// The reading that places the athlete of `bib` by `cutoff`.
    private func reading(of bib: String, by cutoff: Date) -> Reading {
        Reading(version: version(by: cutoff), ranges: relief == nil ? [] : course.rangeLaps(bib: bib))
    }

    /// The snow the skier's power is read under at `date`: as the race's times tell it by then, or
    /// the published one in a mass start. `nil` on a flat course.
    func snow(at date: Date) -> TrackRelief.Snow? {
        learner.map { readsTheSnow ? $0.snow(version: version(by: date), in: timeline) : .published }
    }

    /// How long each part of the leg takes the athlete of `bib` at `date`, as `reading(_:)` has it.
    func table(of bib: String, at date: Date) -> TrackRelief.Table? { reading(reading(of: bib, by: date)) }

    /// How long each part of the leg takes as `reading` reads the heights: under the rule the race's
    /// times tell, averaged with the skier's power under the snow, as `snow(at:)` has it, easing
    /// into the athlete's ranges and off them. `nil` on a flat course.
    private func reading(_ reading: Reading) -> TrackRelief.Table? {
        guard let relief, let learner else { return nil }
        if let known = readings[reading] { return known }
        if readings.count > 24 {
            readings = readings.filter { $0.key.version == 0 || abs($0.key.version - reading.version) <= 4 }
        }
        let (version, ranges) = (reading.version, reading.ranges)
        let snow = readsTheSnow ? learner.snow(version: version, in: timeline) : .published
        let made = relief.averaged(
            relief.table(learner.rule(version: version, in: timeline), ranges: ranges),
            relief.powerTable(snow, ranges: ranges))
        readings[reading] = made
        return made
    }

    /// How long each part of the leg takes the published skier whose ranges end the laps of
    /// `ranges`, in seconds, for a stretch nobody has skied yet in a race whose athletes set off one
    /// by one. `nil` on a flat course and in a mass start.
    private func publishedSkier(_ ranges: [Int]) -> TrackRelief.Table? {
        guard readsTheSnow, let relief else { return nil }
        if let known = publishedSkiers[ranges] { return known }
        let made = relief.powerTable(.published, ranges: ranges)
        publishedSkiers[ranges] = made
        return made
    }

    // MARK: Placing

    /// The plan's places at `date`, slowest tenth, dot, fastest tenth, in km of the leg: at the range
    /// once the athlete is on it, whatever the plan said. A share of the stretch's time skied is as
    /// far along it as the same share of its reading's cost, of its length on a flat course. As far
    /// as the arrival's spread and the reading's error take the athlete together, neither past the
    /// stretch's ends.
    private func places(_ plan: Plan, at date: Date, reached: Int) -> [Double] {
        switch plan {
        case .waiting: return [0, 0, 0]
        case .done: return Array(repeating: course.totalKm, count: 3)
        case .stretch(let stretch):
            if let shooting = stretch.shooting, reached >= shooting { return Array(repeating: stretch.toKm, count: 3) }
            let length = stretch.toKm - stretch.fromKm
            let table = reading(stretch.reading)
            func km(atShare share: Double) -> Double {
                guard let table else { return stretch.fromKm + length * share }
                let (from, to) = (table.cost(at: stretch.fromKm), table.cost(at: stretch.toKm))
                return min(max(table.km(atCost: from + share * (to - from)), stretch.fromKm), stretch.toKm)
            }
            func place(_ p: Double) -> Double { km(atShare: stretch.share(at: date, quantile: p)) }
            let middle = stretch.share(at: date, quantile: 0.5)
            let dot = km(atShare: middle)
            let spread =
                stretch.isKnown
                ? table == nil ? Self.knownSpread.flat : Self.knownSpread.heights
                : table == nil
                    ? Self.flatSpread : readsTheSnow ? Self.readingSpread.snowRead : Self.readingSpread.published
            let reading = spread * (length * middle * (1 - middle)).squareRoot()
            return [
                max(stretch.fromKm, dot - hypot(dot - place(Self.quantiles.slow), reading)), dot,
                min(stretch.toKm, dot + hypot(place(Self.quantiles.fast) - dot, reading)),
            ]
        }
    }

    /// Where along the leg a correction is caught up: along the reading of the heights, in metres of
    /// flat, so that the dot catches up at the athlete's pace on a climb as down a descent; along
    /// the course, in km, on a flat course.
    private struct Along {
        let table: TrackRelief.Table?

        /// The metres in one unit: a km's thousand on a flat course.
        var metres: Double { table == nil ? 1_000 : 1 }

        func position(_ km: Double) -> Double { table?.cost(at: km) ?? km }
        func km(_ position: Double) -> Double { table?.km(atCost: position) ?? position }

        /// How fast the athlete skis `stretch`, in metres of the unit a second.
        func speed(_ stretch: Stretch) -> Double {
            guard let table else { return stretch.speed }
            return max(1, (table.cost(at: stretch.toKm) - table.cost(at: stretch.fromKm)) / stretch.skiing)
        }
    }

    /// The latest plan's place, each correction of the last seconds caught up rather than jumped to:
    /// from where the dot was, it heads for where the newer plan will be once the correction is
    /// caught up at `catchUp` of the athlete's speed, or within `window` seconds, and meets it there
    /// or sooner. It never moves back but for a correction too large to catch up so, or of a plan
    /// that nears a point the athlete is late at, and then slowly.
    private func blended(_ bib: String, run: Run, at date: Date, done: Bool, reached: Int) -> TrackPlacement {
        let updated = Int(min(date, race.updatedAt ?? date).timeIntervalSince1970.rounded(.down))
        // A plan counts the passings by its whole second: one the update tells within its last second,
        // or for after it, the clocks apart, counts from the next, and the plans run on to the latest
        // such second `date` has reached, the dot moving on from where it was. Else the race's last
        // finish, which no update follows, leaves the dot short of the line.
        var latest = updated
        for passing in run.passed {
            let second = Int(passing.timeIntervalSince1970.rounded(.up))
            if second > latest, TimeInterval(second) <= date.timeIntervalSince1970 { latest = second }
        }
        var changes: [(second: Int, plan: Plan)] = []
        for second in (updated - 2 * Self.window)...latest {
            let plan = plan(of: run, bib, by: second)
            if changes.last?.plan != plan { changes.append((second, plan)) }
        }
        let along = Along(table: changes[changes.count - 1].plan.stretch.flatMap { reading($0.reading) })
        // The correction under way: from where and when, to where the newer plan is when it ends.
        var catching: (at: Date, from: Double, until: Date, to: Double, back: Bool)?
        func dot(_ plan: Plan, at date: Date) -> Double {
            let target = along.position(places(plan, at: date, reached: reached)[1])
            guard let catching, date < catching.until else { return target }
            let share = date.timeIntervalSince(catching.at) / catching.until.timeIntervalSince(catching.at)
            let line = catching.from + (catching.to - catching.from) * share
            return catching.back ? max(target, line) : min(target, line)
        }
        for (previous, change) in zip(changes, changes.dropFirst()) {
            let at = Date(timeIntervalSince1970: TimeInterval(change.second))
            let from = dot(previous.plan, at: at)
            let gap = (along.position(places(change.plan, at: at, reached: reached)[1]) - from) * along.metres
            // Not from before the set-off, where the race didn't place them.
            guard previous.plan != .waiting, gap != 0 else {
                catching = nil
                continue
            }
            let speed = (change.plan.stretch ?? previous.plan.stretch).map(along.speed) ?? Self.defaultSpeed
            let until = at + min(TimeInterval(Self.window), abs(gap) / (Self.catchUp * speed))
            catching = (at, from, until, along.position(places(change.plan, at: until, reached: reached)[1]), gap < 0)
        }
        let plan = changes[changes.count - 1].plan
        let km = along.km(dot(plan, at: date))
        if plan == .waiting { return held(.waiting, km: 0) }
        if done, km >= course.totalKm { return held(.finished, km: course.totalKm) }
        guard let stretch = plan.stretch else { return held(.course, km: km) }
        // Never past the next point, which hasn't timed them yet.
        let dot = min(km, stretch.toKm)
        guard date.timeIntervalSince(stretch.from) >= Self.timedFor else { return held(.course, km: dot) }
        let band = places(plan, at: date, reached: reached)
        return TrackPlacement(
            state: .course, km: dot, course: course, estimated: true, band: min(band[0], dot)...max(band[2], dot))
    }

    /// Shown on the range a moment ago, by an update after one that had them on the course, but the
    /// dot still behind it: it glides there rather than jumping, no faster than a correction catches
    /// up, slowing to a stop as the athlete did; `nil` once there, or when there was no dot to glide
    /// from.
    private func glideOntoRange(of athlete: LiveRace.Athlete, run: Run, at date: Date) -> TrackPlacement? {
        let number = athlete.shootings.count
        // From where the dot was when the race showed the athlete there, or an arrival told for later.
        guard let (seen, watched) = shownShooting[Key(bib: athlete.bib, value: number)], watched else { return nil }
        let shown = max(seen, arrival(of: athlete, shooting: number) ?? seen)
        guard let stretch = plan(of: run, athlete.bib, by: Int(shown.timeIntervalSince1970.rounded(.down))).stretch
        else { return nil }
        let before = blended(athlete.bib, run: run, at: shown, done: false, reached: number - 1)
        let along = Along(table: reading(stretch.reading))
        let range = along.position(course.rangeKm(number, bib: athlete.bib))
        let gap = (range - along.position(before.km)) * along.metres
        guard before.state == .course, gap > 0.01 else { return nil }
        let length = min(TimeInterval(Self.window), max(1, 2 * gap / ((1 + Self.catchUp) * along.speed(stretch))))
        let share = date.timeIntervalSince(shown) / length
        guard share < 1 else { return nil }
        let eased = 1 - (1 - share) * (1 - share)
        return TrackPlacement(
            state: .range(number: number), km: along.km(range - (1 - eased) * gap / along.metres), course: course)
    }
}

// MARK: - Replay

extension TrackEstimator {
    /// How far off the reading places an athlete whose time on a stretch a replay knows, eight times
    /// out of ten, in km, measured as `flatSpread` and `readingSpread` were: on a flat course, and
    /// along the heights whichever the snow. The 80 % quantile pooled over generated races on
    /// Hochfilzen's and Östersund's loops, one by one and all together, for three draws of the field
    /// other than the tests' and seven layouts of the splits: 0.109 on a flat course; along the
    /// heights, 0.041 under the snow the race's times tell and 0.039 under the published one.
    static let knownSpread = (flat: 0.11, heights: 0.04)

    /// The whole of a race the server kept, read once for `TrackReplay`: timed from `firstStart`, the
    /// replay's, each stretch to a range ending at the arrival on it `arrival` tells, and the heights
    /// read under the rule and the snow the whole race tells.
    convenience init?(
        whole race: LiveRace, format: RaceFormat, firstStart: Date, relief: CourseRelief.Loop?,
        arrival: (LiveRace.Athlete, Int) -> Date?
    ) {
        self.init(format: format, scheduledStart: firstStart, relief: relief)
        // To its end: no update follows.
        let whole = LiveRace(points: race.points, athletes: race.athletes)
        self.race = whole
        timeline = TrackTimeline(race: whole, course: course, firstStart: firstStart, arrival: arrival)
    }

    /// Where the athlete of `bib` is on the course at `date`, `passed` points along their way and
    /// `reached` shootings begun, in the whole race: from the passing behind them towards the next,
    /// which the race tells, as far as the share of the time between them gone by takes them along
    /// the heights' reading, evenly on a flat course; the band as wide as that reading may be off,
    /// narrowing to nothing at either end. Past the last passing of an athlete who stopped, as the
    /// live estimator guessed as they set off on the stretch, short of its end.
    func replayed(_ bib: String, passed: Int, reached: Int, at date: Date) -> TrackPlacement {
        guard let run = timeline.runs[bib], run.route.indices.contains(passed), let from = run.departure(onto: passed)
        else { return held(.waiting, km: 0) }
        let read = reading(of: bib, by: .distantFuture)
        let (fromKm, toKm, shooting) = (run.fromKm(passed), run.route[passed].km, run.route[passed].shooting)
        let stretch: Stretch
        // The time to the passing ahead known, or past the last passing of one who stopped, guessed.
        let interpolated = run.skied.indices.contains(passed) && run.skied[passed] > 0
        if interpolated {
            stretch = Stretch(
                from: from, fromKm: fromKm, toKm: toKm, skiing: run.skied[passed], scale: 0, widened: 0,
                shooting: shooting, reading: read)
        } else {
            let guess = predicted(of: run, bib, stretch: passed, by: from)
            let spread = scale(of: run, bib, stretch: passed, by: from, source: guess.source)
            stretch = Stretch(
                from: from, fromKm: fromKm, toKm: toKm, skiing: guess.time, scale: spread.plain * guess.time,
                widened: spread.widened * guess.time, shooting: shooting, reading: read)
        }
        let shown = places(.stretch(stretch), at: date, reached: reached)
        let dot = shown[1]
        guard date.timeIntervalSince(from) >= Self.timedFor else { return held(.course, km: dot) }
        return TrackPlacement(
            state: .course, km: dot, course: course, estimated: true, interpolated: interpolated,
            band: min(shown[0], dot)...max(shown[2], dot))
    }
}

/// The middle value of `values`, not empty.
private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

/// The value below which `share` of `values` are, not empty.
private func quantile(_ values: [Double], _ share: Double) -> Double {
    let sorted = values.sorted()
    let position = share * Double(sorted.count - 1)
    let low = Int(position.rounded(.down))
    let high = min(low + 1, sorted.count - 1)
    return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
}
