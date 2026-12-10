#if DEBUG
    import BiathlonKit
    import Foundation

    // The « Piste juste » estimators: as « Piste fluide »'s `approach`, the field's time on each
    // stretch scaled by the athlete's pace, each correction blended in; but the stretch to a range
    // ends at the arrival on it, which the feed's range entrance tells; the dot is where the athlete
    // most likely is given that the next point hasn't timed them yet, by how wrong the same guess was
    // for those who skied the stretch before; and, with the course's heights, a climb's metres take
    // longer than a descent's, by a rule the server would serve with them.

    /// Anything that places a dot along the track: the « Piste fluide » estimators and « Piste juste »'s.
    protocol LabPlacing: AnyObject {
        func estimate(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabEstimate
    }

    extension LabEstimator: LabPlacing {}

    /// A dot's place, and where the athlete is eight times out of ten, in km of their leg.
    struct LabPlacement {
        var estimate: LabEstimate
        /// From the slowest tenth's place to the fastest's, while estimated on the course.
        var band: ClosedRange<Double>?
        /// The point the athlete skis to and when it should time them, while estimated on the course.
        var next: LabNextPoint?
    }

    /// The point ending the stretch an athlete skis, and when it should time them eight times out of
    /// ten: from the fastest tenth of the arrivals still possible to the slowest.
    struct LabNextPoint {
        /// The stretch it ends, in the athlete's leg.
        let stretch: Int
        /// The shooting whose range it is, if it is one.
        let shooting: Int?
        let window: ClosedRange<Date>
    }

    // MARK: - Course profile

    /// The course's height every 100 m of a lap, as the server would serve it, read as how long each
    /// metre takes to ski: as Naismith's rule has it for walkers, a metre takes longer for each metre
    /// it climbs, and less long for each it descends.
    struct LabCourseProfile {
        /// How many metres of flat a metre of rise costs, and a metre of drop saves.
        struct Rule: Equatable {
            var climb: Double
            var descent: Double

            /// What the server would serve with the heights, calibrated once on past races rather
            /// than fitted on the race under way. A quarter off the climbs of the sample it was
            /// first set against, 4 and 2.6, as such a calibration might be; « Piste réaliste »
            /// starts from published race speeds instead, `LabTerrainReading.published`.
            static let served = Rule(climb: 5, descent: 2.5)
            /// How far off the rule served may be, each rate: the band holds what that changes.
            static let uncertainty = 0.15

            /// This rule, then each rate a little higher or lower, alone or together.
            var variants: [Rule] {
                let low = 1 - Self.uncertainty
                let high = 1 + Self.uncertainty
                return [self]
                    + [(low, low), (high, high), (low, high), (high, low)].map {
                        Rule(climb: climb * $0.0, descent: descent * $0.1)
                    }
            }
        }

        /// How long each part of a lap takes under a rule, in metres of flat.
        struct Table {
            let lapKm: Double
            let step: Double
            let lengths: [Double]
            let costs: [Double]
            /// From the lap's start to each part's, then to its end.
            let cumulative: [Double]

            var lapCost: Double { cumulative.last ?? 0 }

            /// From the leg's start to `km`.
            func cost(at km: Double) -> Double {
                let lapMetres = lapKm * 1_000
                let metres = max(0, km * 1_000)
                let lap = (metres / lapMetres).rounded(.down)
                let within = metres - lap * lapMetres
                let index = min(Int(within / step), costs.count - 1)
                let into = min(max((within - Double(index) * step) / lengths[index], 0), 1)
                return lap * lapCost + cumulative[index] + into * costs[index]
            }

            /// Where along the leg the cost from its start reaches `cost`.
            func km(atCost cost: Double) -> Double {
                guard lapCost > 0 else { return 0 }
                let lap = (max(0, cost) / lapCost).rounded(.down)
                let rest = max(0, cost) - lap * lapCost
                // The last part whose start the cost reaches.
                var low = 0
                var high = costs.count - 1
                while low < high {
                    let middle = (low + high + 1) / 2
                    if cumulative[middle] <= rest { low = middle } else { high = middle - 1 }
                }
                let into = min(max((rest - cumulative[low]) / costs[low], 0), 1)
                return (lap * lapKm * 1_000 + Double(low) * step + into * lengths[low]) / 1_000
            }
        }

        let lapKm: Double
        let step: Double
        /// Each part's rise, negative going down.
        let rises: [Double]
        let lengths: [Double]

        init(lapKm: Double, heights: [Double], step: Double = 100) {
            self.lapKm = lapKm
            self.step = step
            rises = zip(heights, heights.dropFirst()).map { $1 - $0 }
            let lapMetres = lapKm * 1_000
            lengths = rises.indices.map { min(step, max(1, lapMetres - Double($0) * step)) }
        }

        func table(_ rule: Rule) -> Table {
            let costs = zip(rises, lengths).map { rise, length in
                max(0.3 * length, length + rule.climb * max(rise, 0) + rule.descent * min(rise, 0))
            }
            var cumulative = [0.0]
            for cost in costs { cumulative.append(cumulative[cumulative.count - 1] + cost) }
            return Table(lapKm: lapKm, step: step, lengths: lengths, costs: costs, cumulative: cumulative)
        }
    }

    // MARK: - Timeline

    /// The race's passings as `LabTimeline` reads them, but each stretch to a range ending at the
    /// arrival on it when the feed tells it, so that it is timed as any other.
    struct LabTrueTimeline {
        struct Run {
            let leg: Int
            let setOff: Date?
            /// When they left each point of their leg they passed: past a shooting, its way out.
            let passed: [Date]
            /// When they reached the end of each stretch they skied: the passing, or the arrival on a
            /// range, one more than `passed` while on it.
            let reached: [Date]
            /// How long they skied each stretch they reached, on the course alone.
            let skied: [TimeInterval]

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

        let checkpoints: [Double]
        let shootings: [Int?]
        let lapBefore: [Int?]
        let runs: [Run]
        let index: [String: Int]
        /// For each stretch, who reached its end and when, by date.
        let finishers: [[(date: Date, run: Int)]]

        /// `arrival`, when the athlete of a bib arrived on the range of a shooting of their leg, if the
        /// feed told it by the race's date; `nil` to estimate it from the way out, as `LabTimeline` does.
        init(race: LiveRace, course: LabCourse, arrival: ((String, Int) -> Date?)?) {
            let base = LabTimeline(race: race, course: course)
            checkpoints = base.checkpoints
            shootings = base.shootings
            lapBefore = base.lapBefore
            index = base.index
            let now = race.updatedAt ?? .distantFuture
            var finishers = Array(repeating: [(date: Date, run: Int)](), count: checkpoints.count)
            var runs: [Run] = []
            for (number, athlete) in race.athletes.enumerated() {
                let old = base.runs[number]
                var reached: [Date] = []
                var skied: [TimeInterval] = []
                if let setOff = old.setOff {
                    for (stretch, date) in old.passed.enumerated() {
                        let from = stretch > 0 ? old.passed[stretch - 1] : setOff
                        var end = from + old.skied[stretch]
                        if let shooting = shootings[stretch], let arrived = arrival?(athlete.bib, shooting),
                            arrived <= date
                        {
                            end = arrived
                        }
                        reached.append(end)
                        skied.append(max(end.timeIntervalSince(from), 1))
                        finishers[stretch].append((end, number))
                    }
                    // On a range or its penalty loop, not yet out: the stretch to it skied.
                    let stretch = old.passed.count
                    if stretch < checkpoints.count, let shooting = shootings[stretch],
                        athlete.shootings.count >= shooting, let arrived = arrival?(athlete.bib, shooting),
                        arrived <= now
                    {
                        let from = stretch > 0 ? old.passed[stretch - 1] : setOff
                        reached.append(arrived)
                        skied.append(max(arrived.timeIntervalSince(from), 1))
                        finishers[stretch].append((arrived, number))
                    }
                }
                runs.append(Run(leg: old.leg, setOff: old.setOff, passed: old.passed, reached: reached, skied: skied))
            }
            self.runs = runs
            self.finishers = finishers.map { $0.sorted { ($0.date, $0.run) < ($1.date, $1.run) } }
        }
    }

    // MARK: - Estimator

    /// Where each athlete is at a date, from the race alone, as `LabEstimator` works it out again at
    /// each date rather than remembering it.
    final class LabTrueEstimator: LabPlacing {
        struct Options: Equatable {
            /// The course's heights, read as how long each metre takes.
            var profile: Bool
            /// The arrival on each range, which the feed's range entrance tells.
            var rangeArrivals = true
            /// In a replay: from each passing to the next, which the finished race knows.
            var replay = false
            /// « Piste réaliste »'s reading of the heights and what it learns from the race; `nil`
            /// for « Piste juste »'s.
            var realism: LabRealism?
        }

        /// What an estimator knows of an athlete at a cutoff.
        enum Plan: Equatable {
            case waiting
            case stretch(Stretch)
            case done

            var stretch: Stretch? {
                if case .stretch(let stretch) = self { stretch } else { nil }
            }
        }

        struct Stretch: Equatable {
            let index: Int
            let from: Date
            let fromKm: Double
            let toKm: Double
            /// How long the athlete should take, half of them faster.
            let skiing: TimeInterval
            /// How unsure that time is, the scale of a logistic law of it: 0 when known, in a replay.
            let scale: TimeInterval
            let shooting: Int?
            /// The rule the stretch is skied under: the one the race had led to, as the estimator learns it.
            var rule = 0
            /// « Piste précise »: the scale the band and the window are drawn under, wider than the
            /// dot's when few errors tell it; `nil` for `scale`.
            var widened: TimeInterval?

            var speed: Double { (toKm - fromKm) * 1_000 / skiing }

            /// The share of the stretch skied at `date` by the athlete who arrives at quantile `p` of
            /// the times still possible: the next point hasn't timed them, so they arrive after `date`.
            /// Half of those still on the stretch arrive before the median's, which nears the point
            /// once the athlete is late without reaching it.
            func share(at date: Date, quantile p: Double) -> Double {
                let elapsed = max(0, date.timeIntervalSince(from))
                guard scale > 0 else { return min(elapsed / skiing, 1) }
                return elapsed / arrival(at: date, quantile: p)
            }

            /// How long after `from` the athlete who arrives at quantile `p` of the times still
            /// possible at `date` reaches the stretch's end: always after `date`.
            func arrival(at date: Date, quantile p: Double) -> TimeInterval {
                guard scale > 0 else { return skiing }
                // The dot under the plain law, so that it neither lags nor jumps for the band's sake.
                let scale = p == 0.5 ? self.scale : widened ?? self.scale
                let z = (max(0, date.timeIntervalSince(from)) - skiing) / scale
                let logOfSum = z > 0 ? z + log1p(p * exp(-z)) : log(p + exp(z))
                return skiing + scale * (logOfSum - log(1 - p))
            }

            /// When the stretch's end should time the athlete, as `date` stands; unknown when known.
            func next(at date: Date) -> LabNextPoint? {
                guard scale > 0 else { return nil }
                let quantiles = LabTrueEstimator.quantiles
                return LabNextPoint(
                    stretch: index, shooting: shooting,
                    window: from + arrival(at: date, quantile: quantiles.fast)...from
                        + arrival(at: date, quantile: quantiles.slow))
            }
        }

        /// What a guess of a stretch's time rests on.
        private enum Source {
            /// At least three athletes who skied it, each scaled by the athlete's pace against theirs.
            case field
            /// One or two of them.
            case fewOfTheField
            /// The athlete's own time on it a lap earlier.
            case lapBefore
            /// The athlete's pace so far.
            case pace
            /// Nothing yet: `LabEstimator.defaultSpeed`, or under « Piste précise » the time the
            /// published skier takes.
            case nothing
        }

        private struct Key: Hashable {
            let run: Int
            let value: Int
        }

        /// The quantiles of the arrival the band's ends and the next point's window take, slow and fast.
        nonisolated static let quantiles = (slow: 0.9, fast: 0.1)
        /// How far off a guess may be, as a share of the time, beyond which a tenth of the athletes are
        /// on each side: the band's half-width before five guesses of its kind could be checked.
        nonisolated static let defaultSpread = 0.04
        /// The latest of those who skied a stretch whose error tells the spread.
        nonisolated static let spreadSample = 20
        /// « Piste précise »: those who skied the stretch an estimate is taken from, all of them in a
        /// World Cup's field, and the stretches before it the athlete's pace is compared on, few, as
        /// the weaker ones tire as the race goes on.
        nonisolated static let wholeFieldReferences = 40
        nonisolated static let wholeFieldStretches = 2
        /// « Piste précise »: how far off the reading of the heights places an athlete whose time on
        /// the stretch is known, eight times out of ten, in km: this times the root of the stretch's
        /// length in km and of the shares skied and left, as a Brownian bridge's spread grows, nil at
        /// the ends; some 18 m at the middle of a 1 km stretch, 25 m of a 2 km one. Set on four draws
        /// of the lab's sample, checked on four others (`--lab-seeds`), heights every 100 m.
        nonisolated static let readingSpread = 0.035
        /// How much wider than its two spreads together the band is drawn, so that it holds the
        /// athlete eight times out of ten.
        nonisolated static let bandScale = bandOverride?.scale ?? 1.0
        /// `--lab-band <spread>,<scale>`: another band than « Piste précise »'s, to see what it holds.
        nonisolated static let bandOverride: (spread: Double, scale: Double)? = labLaunchArgument(after: "--lab-band")
            .flatMap {
                let values = $0.split(separator: ",").compactMap { Double($0) }
                return values.count == 2 ? (values[0], values[1]) : nil
            }
        /// `--lab-rule <climb>,<descent>`: another rule than the one served, to see what the rule is worth.
        nonisolated static let ruleOverride: LabCourseProfile.Rule? = labLaunchArgument(after: "--lab-rule").flatMap {
            let rates = $0.split(separator: ",").compactMap { Double($0) }
            return rates.count == 2 ? LabCourseProfile.Rule(climb: rates[0], descent: rates[1]) : nil
        }

        let options: Options
        let course: LabCourse
        private let arrival: ((String, Int) -> Date?)?
        private let full: LabTrueTimeline?
        private var timeline: LabTrueTimeline?
        private var timelineDate: Date?
        private var plans: [Key: Plan] = [:]
        private var residuals: [Key: (error: Double, source: Source)] = [:]
        /// How long each part of a lap, or of a leg as « Piste réaliste » reads it, takes under each
        /// rule the race has led to: the rule first, then the rates a little off it that the band
        /// holds; none without heights. The rule served or published is the first, 0.
        private var tableSets: [Int: [LabCourseProfile.Table]]
        private let reading: LabTerrainReading?
        private let learner: LabRuleLearner?
        /// « Piste précise »: how long each part takes the published skier, in seconds, for a
        /// stretch nobody has skied yet.
        private let publishedSkier: LabCourseProfile.Table?

        init(options: Options, run: SampleRaceRun, course: LabCourse) {
            self.options = options
            self.course = course
            let survey = LabSurvey.launched
            let heights = options.profile ? run.lapHeights(step: survey.step, noise: survey.noise) : nil
            if let heights, let realism = options.realism {
                let reading = LabTerrainReading(course: course, heights: heights, survey: survey)
                let prior = Self.ruleOverride ?? LabTerrainReading.published
                self.reading = reading
                learner = realism.learnsRule ? LabRuleLearner(reading: reading, prior: prior) : nil
                let published = LabRuleLearner.Power(
                    friction: LabTerrainReading.Skier.friction, flatSpeed: LabTerrainReading.Skier.flatSpeed)
                tableSets = [0: Self.readings(reading, rule: prior, power: published, realism: realism)]
                publishedSkier =
                    realism.power && !realism.ruleStart
                    ? reading.powerTable(
                        friction: published.friction, flatSpeed: published.flatSpeed) : nil
            } else {
                reading = nil
                learner = nil
                publishedSkier = nil
                let profile = heights.map { LabCourseProfile(lapKm: course.lapKm, heights: $0, step: survey.step) }
                tableSets = [
                    0: profile.map { profile in (Self.ruleOverride ?? .served).variants.map(profile.table) } ?? []
                ]
            }
            let arrival: ((String, Int) -> Date?)? =
                options.rangeArrivals ? { run.rangeVisit(of: $0, shooting: $1)?.lowerBound } : nil
            self.arrival = arrival
            full =
                options.replay
                ? LabTrueTimeline(race: run.race(at: run.end), course: course, arrival: arrival) : nil
        }

        func estimate(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabEstimate {
            placement(of: athlete, in: race, at: date).estimate
        }

        /// The last rule learned from the race, while learning it.
        var learnedRule: LabCourseProfile.Rule? { learner?.latest }
        /// The skier's snow and flat last learned from the race, under « Piste précise ».
        var learnedPower: LabRuleLearner.Power? { learner?.latestPower }

        /// Where `athlete` is at `date`, in `race`, the race as the feed tells it at `date`, to the
        /// second; with the band where they are eight times out of ten.
        func placement(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabPlacement {
            let timeline = timeline(of: race)
            let leg = course.leg(of: athlete)
            func held(_ state: LabPosition.State, km: Double, timed: Bool = true) -> LabPlacement {
                LabPlacement(
                    estimate: LabEstimate(
                        position: LabPosition(state: state, km: km, estimated: !timed, leg: leg), timed: timed,
                        certainty: 1))
            }
            guard let runIndex = timeline.index[athlete.bib] else { return held(.waiting, km: 0) }
            let run = timeline.runs[runIndex]
            if athlete.irm != nil {
                return held(.out, km: run.passed.isEmpty ? 0 : timeline.checkpoints[run.passed.count - 1])
            }
            guard let setOff = run.setOff, date >= setOff else { return held(.waiting, km: 0) }
            if let shooting = athlete.shootings.last, !shooting.done {
                if options.realism?.rangeGuard == true, !options.replay,
                    let glide = glideOntoRange(of: athlete, run: runIndex, in: timeline, at: date)
                {
                    return glide
                }
                return held(.range(number: athlete.shootings.count), km: course.rangeKm(athlete.shootings.count))
            }
            let done = run.passed.count == timeline.checkpoints.count
            let ways = timeline.shootings.prefix(run.passed.count).count { $0 != nil }
            if !done, let shooting = athlete.shootings.last, athlete.shootings.count > ways {
                let km = course.rangeKm(athlete.shootings.count)
                return !course.penaltyMinute && shooting.penalties > 0
                    ? held(.penaltyLoop(laps: shooting.penalties), km: km) : held(.course, km: km)
            }
            if options.replay, let full, let index = full.index[athlete.bib] {
                if done { return held(.finished, km: course.totalKm) }
                return replayPlacement(of: athlete, run: index, in: full, at: date)
            }
            return blendedPlacement(of: athlete, run: runIndex, in: timeline, at: date, done: done)
        }

        // MARK: Timeline and plans

        private func timeline(of race: LiveRace) -> LabTrueTimeline {
            if let timeline, timelineDate == race.updatedAt { return timeline }
            let built = LabTrueTimeline(race: race, course: course, arrival: arrival)
            timeline = built
            timelineDate = race.updatedAt
            if let second = race.updatedAt.map({ Int($0.timeIntervalSince1970) }) {
                plans = plans.filter { abs($0.key.value - second) <= LabEstimator.window + 2 }
            }
            return built
        }

        /// What the race told of run `index` by `second`.
        private func plan(of index: Int, in timeline: LabTrueTimeline, by second: Int) -> Plan {
            let key = Key(run: index, value: second)
            if let plan = plans[key] { return plan }
            let cutoff = Date(timeIntervalSince1970: TimeInterval(second))
            let run = timeline.runs[index]
            let plan: Plan
            if let setOff = run.setOff, setOff <= cutoff {
                let passed = run.passedCount(by: cutoff)
                if passed == timeline.checkpoints.count {
                    plan = .done
                } else {
                    let guess = predicted(of: index, stretch: passed, in: timeline, by: cutoff)
                    let spread = scale(of: index, stretch: passed, in: timeline, by: cutoff, source: guess.source)
                    plan = .stretch(
                        Stretch(
                            index: passed, from: passed > 0 ? run.passed[passed - 1] : setOff,
                            fromKm: passed > 0 ? timeline.checkpoints[passed - 1] : 0,
                            toKm: timeline.checkpoints[passed], skiing: guess.time, scale: spread.plain * guess.time,
                            shooting: timeline.shootings[passed], rule: ruleVersion(in: timeline, by: cutoff),
                            widened: spread.widened.map { $0 * guess.time }))
                }
            } else {
                plan = .waiting
            }
            plans[key] = plan
            return plan
        }

        /// How long run `index` should take on `stretch`, by `cutoff`, as `LabEstimator` works it out:
        /// as long as the last athletes who skied it took, each scaled by how this athlete's last
        /// stretches compare with theirs; failing them, as on the same stretch a lap earlier, or at
        /// their pace so far, the course's heights weighed in. With what it rests on.
        private func predicted(
            of index: Int, stretch: Int, in timeline: LabTrueTimeline, by cutoff: Date
        ) -> (time: TimeInterval, source: Source) {
            let run = timeline.runs[index]
            let wholeField = options.realism?.wholeField == true
            let recent =
                max(0, stretch - (wholeField ? Self.wholeFieldStretches : LabEstimator.recentStretches))..<stretch
            let own = recent.reduce(0) { $0 + run.skied[$1] }
            let before = timeline.lapBefore[stretch]
            // « Piste précise »: the same stretch every earlier lap, not only the last.
            var laps: [Int] = []
            var earlier = before
            while let lap = earlier {
                laps.append(lap)
                earlier = wholeField ? timeline.lapBefore[lap] : nil
            }
            var guesses: [Double] = []
            for finisher in timeline.finishers[stretch].reversed() where finisher.date <= cutoff {
                guard finisher.run != index else { continue }
                let other = timeline.runs[finisher.run]
                let theirs = recent.reduce(0) { $0 + other.skied[$1] }
                var pace = recent.isEmpty || theirs <= 0 ? 1 : own / theirs
                // « Piste réaliste »: half of it against theirs on the same stretch a lap earlier,
                // the same climbs and descents; « Piste précise », every lap earlier.
                let alike = laps.filter { other.skied.indices.contains($0) && other.skied[$0] > 0 }
                if options.realism?.athleteTerrain == true, let last = alike.first {
                    let terrain =
                        alike.count == 1
                        ? run.skied[last] / other.skied[last]
                        : exp(alike.reduce(0) { $0 + log(run.skied[$1] / other.skied[$1]) } / Double(alike.count))
                    pace = (pace * terrain).squareRoot()
                }
                guesses.append(other.skied[stretch] * pace)
                if guesses.count == (wholeField ? Self.wholeFieldReferences : LabEstimator.references) { break }
            }
            if !guesses.isEmpty { return (median(guesses), guesses.count >= 3 ? .field : .fewOfTheField) }
            if let before { return (run.skied[before], .lapBefore) }
            let from = stretch > 0 ? timeline.checkpoints[stretch - 1] : 0
            let table = tables(ruleVersion(in: timeline, by: cutoff), in: timeline).first
            let cost = { (from: Double, to: Double) -> Double in
                guard let table else { return (to - from) * 1_000 }
                return table.cost(at: to) - table.cost(at: from)
            }
            let length = cost(from, timeline.checkpoints[stretch])
            if stretch > 0 {
                let skied = run.skied.prefix(stretch).reduce(0, +)
                return (length * skied / cost(0, from), .pace)
            }
            // « Piste précise »: as long as the published skier takes, by the power balance.
            if let skier = publishedSkier {
                return (skier.cost(at: timeline.checkpoints[stretch]) - skier.cost(at: from), .nothing)
            }
            return (length / LabEstimator.defaultSpeed, .nothing)
        }

        /// How unsure a guess from `source` for run `index` on `stretch` is, as a share of the time:
        /// from how far off the same kind of guess was for those who skied it last, each made as they
        /// set off on it, the band that held eight of ten of them; failing enough of them, on any
        /// stretch; failing those, any kind of guess; failing all, `defaultSpread`. Under « Piste
        /// précise », also the error of rank ⌈(n + 1) × 0.8⌉ among n, as split conformal prediction
        /// has it (Vovk et al. 2005, Angelopoulos and Bates 2021), for the band and the window: drawn
        /// from few errors, they still hold the next athlete eight times out of ten.
        private func scale(
            of index: Int, stretch: Int, in timeline: LabTrueTimeline, by cutoff: Date, source: Source
        ) -> (plain: Double, widened: Double?) {
            // With each error, the stretch it was made on and when its athlete set off on it.
            var setOffs: [(stretch: Int, date: Date)] = []
            func errors(alike: Bool) -> [Double] {
                var errors: [Double] = []
                setOffs = []
                for earlier in [stretch] + (0..<stretch).reversed() {
                    for finisher in timeline.finishers[earlier].reversed() where finisher.date <= cutoff {
                        guard finisher.run != index,
                            let residual = residual(of: finisher.run, stretch: earlier, in: timeline),
                            !alike || residual.source == source
                        else { continue }
                        errors.append(abs(residual.error))
                        setOffs.append((earlier, timeline.runs[finisher.run].departure(onto: earlier) ?? .distantPast))
                        if errors.count == Self.spreadSample { break }
                    }
                    if errors.count >= (earlier == stretch ? 5 : Self.spreadSample) { break }
                }
                return errors
            }
            var found = errors(alike: true)
            if found.count < 5 { found = errors(alike: false) }
            guard found.count >= 5 else {
                let spread = Self.defaultSpread / log(9)
                return (spread, options.realism?.calibratedBand == true ? spread : nil)
            }
            let plain = max(quantile(found, 0.8), 0.004) / log(9)
            guard options.realism?.calibratedBand == true else { return (plain, nil) }
            // Under `LabRealism.packGap`, those who set off on a stretch together count as one: their
            // errors move together, so that they tell the spread no more than one would.
            var count = found.count
            if let gap = options.realism?.packGap {
                let sorted = setOffs.sorted { $0.stretch != $1.stretch ? $0.stretch < $1.stretch : $0.date < $1.date }
                let breaks = zip(sorted, sorted.dropFirst()).count {
                    $0.stretch != $1.stretch || $1.date.timeIntervalSince($0.date) > gap
                }
                count = breaks + 1
            }
            let rank = (Double(count + 1) * 0.8).rounded(.up)
            let level = count < 2 ? 1 : min(1, (rank - 1) / Double(count - 1))
            return (plain, max(quantile(found, level), 0.004) / log(9))
        }

        /// How far off the guess for run `index` on `stretch` was, made as they set off on it, as a
        /// share of the guess, with what it rested on: `nil` until they reach its end. The same
        /// whatever the date once known, as passings never change.
        private func residual(
            of index: Int, stretch: Int, in timeline: LabTrueTimeline
        ) -> (error: Double, source: Source)? {
            let key = Key(run: index, value: stretch)
            if let known = residuals[key] { return known }
            let run = timeline.runs[index]
            guard run.skied.indices.contains(stretch), let departure = run.departure(onto: stretch) else {
                return nil
            }
            let guess = predicted(of: index, stretch: stretch, in: timeline, by: departure)
            let residual = (run.skied[stretch] / guess.time - 1, guess.source)
            residuals[key] = residual
            return residual
        }

        // MARK: Rule

        /// The rule the race had led to by `cutoff`, as `LabRuleLearner` counts it: always the first
        /// but while learning it.
        private func ruleVersion(in timeline: LabTrueTimeline, by cutoff: Date) -> Int {
            learner?.version(in: timeline, by: cutoff) ?? 0
        }

        /// How long each part takes under the rule of `version`, then under the rates a little off
        /// it; `timeline` holding the stretches skied it was learned from.
        private func tables(_ version: Int, in timeline: LabTrueTimeline) -> [LabCourseProfile.Table] {
            if let known = tableSets[version] { return known }
            guard let learner, let reading else { return tableSets[0] ?? [] }
            // A replay's seeks come back to the rules they left: the first and the last few kept.
            if tableSets.count > 12 {
                tableSets = tableSets.filter { $0.key == 0 || abs($0.key - version) <= 4 }
            }
            let made = Self.readings(
                reading, rule: learner.rule(version: version, in: timeline),
                power: options.realism?.power == true
                    ? learner.power(version: options.realism?.publishedSnow == true ? 0 : version, in: timeline) : nil,
                realism: options.realism ?? LabRealism())
            tableSets[version] = made
            return made
        }

        /// How long each part of the leg takes as « Piste réaliste » reads the heights under `rule`,
        /// then, for its band, under the rates a little off it; each averaged with the skier's power
        /// under `power` as « Piste précise » reads them, the band then needing none.
        private static func readings(
            _ reading: LabTerrainReading, rule: LabCourseProfile.Rule, power: LabRuleLearner.Power?,
            realism: LabRealism
        ) -> [LabCourseProfile.Table] {
            let rules = realism.calibratedBand ? [rule] : rule.variants(uncertainty: LabTerrainReading.uncertainty)
            guard realism.power, let power else { return rules.map(reading.table) }
            let skier = reading.powerTable(friction: power.friction, flatSpeed: power.flatSpeed)
            return rules.map { reading.averaged(reading.table($0), skier) }
        }

        /// The place at `share` of the stretch from `fromKm` to `toKm` under `table`: along its cost,
        /// a climb's metres longer; along its length without heights.
        private func km(
            atShare share: Double, from fromKm: Double, to toKm: Double, under table: LabCourseProfile.Table?
        ) -> Double {
            guard let table else { return fromKm + (toKm - fromKm) * share }
            let start = table.cost(at: fromKm)
            let end = table.cost(at: toKm)
            return min(max(table.km(atCost: start + share * (end - start)), fromKm), toKm)
        }

        // MARK: Placing

        /// The plan's places at `date`, slowest tenth, dot, fastest tenth, in km of the leg: at the
        /// range once the athlete is on it, whatever the plan said.
        private func places(_ plan: Plan, at date: Date, reached: Int, in timeline: LabTrueTimeline) -> [Double] {
            switch plan {
            case .waiting: return [0, 0, 0]
            case .done: return Array(repeating: course.totalKm, count: 3)
            case .stretch(let stretch):
                if let shooting = stretch.shooting, reached >= shooting {
                    return Array(repeating: stretch.toKm, count: 3)
                }
                // The dot under the rule served; the band's ends as far as any rate a little off takes them.
                let slow = stretch.share(at: date, quantile: Self.quantiles.slow)
                let fast = stretch.share(at: date, quantile: Self.quantiles.fast)
                let middle = stretch.share(at: date, quantile: 0.5)
                let chosen = tables(stretch.rule, in: timeline)
                let rules = chosen.isEmpty ? [nil] : chosen.map(Optional.some)
                if options.realism?.calibratedBand == true {
                    // « Piste précise »: as far as the arrival's spread and the reading's error take
                    // the athlete together, neither past the stretch's ends.
                    func place(_ share: Double) -> Double {
                        km(atShare: share, from: stretch.fromKm, to: stretch.toKm, under: rules[0])
                    }
                    let dot = place(middle)
                    let spread = Self.bandOverride?.spread ?? options.realism?.readingSpread ?? Self.readingSpread
                    let reading = spread * ((stretch.toKm - stretch.fromKm) * middle * (1 - middle)).squareRoot()
                    return [
                        max(stretch.fromKm, dot - Self.bandScale * hypot(dot - place(slow), reading)),
                        dot,
                        min(stretch.toKm, dot + Self.bandScale * hypot(place(fast) - dot, reading)),
                    ]
                }
                return [
                    rules.map { km(atShare: slow, from: stretch.fromKm, to: stretch.toKm, under: $0) }.min() ?? 0,
                    km(atShare: middle, from: stretch.fromKm, to: stretch.toKm, under: rules[0]),
                    rules.map { km(atShare: fast, from: stretch.fromKm, to: stretch.toKm, under: $0) }.max() ?? 0,
                ]
            }
        }

        /// The latest plan's places, each correction of the last seconds blended in from the places
        /// the plan before it gave, as `LabEstimator` does.
        private func blendedPlacement(
            of athlete: LiveRace.Athlete, run index: Int, in timeline: LabTrueTimeline, at date: Date, done: Bool,
            reached: Int? = nil
        ) -> LabPlacement {
            let reached = reached ?? athlete.shootings.count
            let leg = course.leg(of: athlete)
            let latest = Int(min(date, timelineDate ?? date).timeIntervalSince1970.rounded(.down))
            var changes: [(second: Int, plan: Plan)] = []
            for second in (latest - LabEstimator.window)...latest {
                let plan = plan(of: index, in: timeline, by: second)
                if changes.last?.plan != plan { changes.append((second, plan)) }
            }
            var shown = places(changes[changes.count - 1].plan, at: date, reached: reached, in: timeline)
            var settled = true
            for (previous, change) in zip(changes, changes.dropFirst()) {
                let at = Date(timeIntervalSince1970: TimeInterval(change.second))
                let correction =
                    (places(change.plan, at: at, reached: reached, in: timeline)[1]
                        - places(previous.plan, at: at, reached: reached, in: timeline)[1])
                    * 1_000
                let speed = change.plan.stretch?.speed ?? previous.plan.stretch?.speed ?? LabEstimator.defaultSpeed
                let length = min(
                    TimeInterval(LabEstimator.window),
                    max(LabEstimator.blendMin, 1.5 * abs(correction) / (LabEstimator.catchUp * speed)))
                let share = date.timeIntervalSince(at) / length
                guard share < 1 else { continue }
                settled = false
                let eased = share * share * (3 - 2 * share)
                let before = places(previous.plan, at: date, reached: reached, in: timeline)
                let after = places(change.plan, at: date, reached: reached, in: timeline)
                for quantile in shown.indices { shown[quantile] += (1 - eased) * (before[quantile] - after[quantile]) }
            }
            if done, settled {
                return LabPlacement(
                    estimate: LabEstimate(
                        position: LabPosition(state: .finished, km: course.totalKm, estimated: false, leg: leg),
                        timed: true, certainty: 1))
            }
            guard let stretch = changes.last?.plan.stretch else {
                return LabPlacement(
                    estimate: LabEstimate(
                        position: LabPosition(state: .course, km: shown[1], estimated: false, leg: leg), timed: true,
                        certainty: 1))
            }
            let elapsed = date.timeIntervalSince(stretch.from)
            let timed = elapsed < LabTrackDot.timedFor
            let overdue = elapsed > stretch.skiing + max(4, stretch.scale * log(9))
            return LabPlacement(
                estimate: LabEstimate(
                    position: LabPosition(state: .course, km: shown[1], estimated: !timed, leg: leg), timed: timed,
                    certainty: timed ? 1 : max(0, 1 - elapsed / stretch.skiing), overdue: overdue),
                band: timed ? nil : min(shown[0], shown[2])...max(shown[0], shown[2]),
                next: timed ? nil : stretch.next(at: date))
        }

        /// On the range a moment ago, as the feed's range entrance tells, but the dot still behind it:
        /// it glides there rather than jumping, off no faster than a correction catches up, slowing to
        /// a stop as the athlete does; `nil` once there.
        private func glideOntoRange(
            of athlete: LiveRace.Athlete, run index: Int, in timeline: LabTrueTimeline, at date: Date
        ) -> LabPlacement? {
            let number = athlete.shootings.count
            guard let arrival = arrival?(athlete.bib, number) else { return nil }
            // From where the dot was when the race told the arrival, at the second after it.
            let told = Date(timeIntervalSince1970: arrival.timeIntervalSince1970.rounded(.up))
            guard date >= told else { return nil }
            let before = blendedPlacement(
                of: athlete, run: index, in: timeline, at: told, done: false, reached: number - 1)
            let range = course.rangeKm(number)
            let gap = (range - before.estimate.position.km) * 1_000
            // Even a metre short, as an overdue dot creeps up on the range and stops there.
            guard gap > 0.01, let stretch = plan(of: index, in: timeline, by: Int(told.timeIntervalSince1970)).stretch
            else { return nil }
            // Off at the most a correction catches up by, slowing to a stop at the range, as the athlete.
            let length = min(
                TimeInterval(LabEstimator.window), max(1, 2 * gap / ((1 + LabEstimator.catchUp) * stretch.speed)))
            let share = date.timeIntervalSince(told) / length
            guard share < 1 else { return nil }
            let eased = 1 - (1 - share) * (1 - share)
            return LabPlacement(
                estimate: LabEstimate(
                    position: LabPosition(
                        state: .course, km: range - (1 - eased) * gap / 1_000, estimated: true,
                        leg: course.leg(of: athlete)),
                    timed: false, certainty: 1))
        }

        /// In a replay, from the passing before `date` to the next, which the finished race knows,
        /// skied as the heights have it; past the last passing of an athlete who stopped, as live.
        private func replayPlacement(
            of athlete: LiveRace.Athlete, run index: Int, in full: LabTrueTimeline, at date: Date
        ) -> LabPlacement {
            let leg = course.leg(of: athlete)
            let run = full.runs[index]
            guard let setOff = run.setOff else {
                return LabPlacement(
                    estimate: LabEstimate(
                        position: LabPosition(state: .waiting, km: 0, estimated: false, leg: leg), timed: true,
                        certainty: 1))
            }
            let passed = run.passedCount(by: date)
            // Through, a moment before the feed says so.
            guard passed < full.checkpoints.count else {
                return LabPlacement(
                    estimate: LabEstimate(
                        position: LabPosition(state: .course, km: course.totalKm, estimated: false, leg: leg),
                        timed: true, certainty: 1))
            }
            let from = passed > 0 ? run.passed[passed - 1] : setOff
            let fromKm = passed > 0 ? full.checkpoints[passed - 1] : 0
            let toKm = full.checkpoints[passed]
            let stretch: Stretch
            if run.skied.indices.contains(passed) {
                // Skied under the rule the whole race tells.
                stretch = Stretch(
                    index: passed, from: from, fromKm: fromKm, toKm: toKm, skiing: run.skied[passed], scale: 0,
                    shooting: full.shootings[passed], rule: ruleVersion(in: full, by: .distantFuture))
            } else {
                // Guessed as they set off on it, so that it never moves.
                let guess = predicted(of: index, stretch: passed, in: full, by: from)
                let spread = scale(of: index, stretch: passed, in: full, by: from, source: guess.source)
                stretch = Stretch(
                    index: passed, from: from, fromKm: fromKm, toKm: toKm, skiing: guess.time,
                    scale: spread.plain * guess.time, shooting: full.shootings[passed],
                    rule: ruleVersion(in: full, by: from), widened: spread.widened.map { $0 * guess.time })
            }
            let shown = places(.stretch(stretch), at: date, reached: athlete.shootings.count, in: full)
            let elapsed = date.timeIntervalSince(from)
            let timed = elapsed < LabTrackDot.timedFor
            return LabPlacement(
                estimate: LabEstimate(
                    position: LabPosition(state: .course, km: shown[1], estimated: !timed, leg: leg), timed: timed,
                    certainty: timed ? 1 : stretch.scale > 0 ? max(0, 1 - elapsed / stretch.skiing) : 0.6,
                    overdue: stretch.scale > 0 && elapsed > stretch.skiing + max(4, stretch.scale * log(9))),
                band: timed || (stretch.scale == 0 && options.realism?.calibratedBand != true)
                    ? nil : min(shown[0], shown[2])...max(shown[0], shown[2]),
                next: timed ? nil : stretch.next(at: date))
        }
    }

    /// The middle value of `values`, not empty.
    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// The value below which `share` of `values` are, not empty.
    func quantile(_ values: [Double], _ share: Double) -> Double {
        let sorted = values.sorted()
        let position = share * Double(sorted.count - 1)
        let low = Int(position.rounded(.down))
        let high = min(low + 1, sorted.count - 1)
        return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
    }
#endif
