#if DEBUG
    import BiathlonKit
    import Foundation

    // The « Piste réaliste » estimators: « Piste juste »'s, set against a sample whose loops climb
    // as a World Cup's do, whose athletes ski them as power, gravity, snow and air have it, each
    // their own way, and whose heights come as a survey's would, every 100 m and a metre or so off.
    // They read the heights as a skier skis them: each part's speed carried into the next, as
    // momentum does, slower off a standstill, under rates from published race speeds; then, as the
    // race goes, under the rates its split times tell, and each athlete's pace set against the
    // field's on the same stretch a lap earlier.
    //
    // The « Piste précise » ones read the heights twice, as the rule has them and as a skier's power
    // against gravity, the snow and the air has them, and average the two; time a stretch nobody
    // has skied yet as that skier would; set the athlete against all of those who skied the stretch,
    // on all the laps they skied it; and draw the band as wide as both the arrival's spread and the
    // reading's own error make it, the spread widened as few errors call for.

    /// What a « Piste réaliste » estimator does beyond reading the heights as a skier skis them.
    struct LabRealism: Equatable {
        /// The rule's rates as the race's split times tell them, from the published ones.
        var learnsRule = false
        /// The field's time on a stretch scaled by the athlete's pace against theirs on the same
        /// stretch a lap earlier, rather than on the last stretches whatever their terrain.
        var athleteTerrain = false
        /// On the range before the dot got there, as when the athlete arrives early: the dot glides
        /// onto it rather than jumping.
        var rangeGuard = false
        /// The heights also read as a skier's power has them (`LabTerrainReading.powerTable`), the
        /// snow's friction as the split times tell it, and the two readings averaged.
        var power = false
        /// The athlete's pace set against all of those who skied the stretch rather than the last
        /// eight, on their last two stretches and on the same stretch every earlier lap.
        var wholeField = false
        /// The band as wide as the arrival's spread and the reading's own error make it together,
        /// rather than as far as the rule's rates a little off take it (`LabBand`).
        var calibratedBand = false
        /// The skier's power under the published snow and speed on the flat, rather than as the
        /// split times tell them.
        var publishedSnow = false
        /// The first stretch, until someone has skied it, at the field's default speed along the
        /// rule's table rather than as the published skier takes it.
        var ruleStart = false
        /// Those who set off on a stretch within this many seconds of each other count as one among
        /// the errors the band is drawn from: a pack's errors move together.
        var packGap: TimeInterval?
        /// How far off the reading of the heights places an athlete, rather than
        /// `LabTrueEstimator.readingSpread`.
        var readingSpread: Double?
    }

    extension LabRealism {
        /// « Piste réaliste »'s mockups, each doing what the one before does, and more.
        static let lisse = LabRealism()
        static let appris = LabRealism(learnsRule: true)
        static let athlete = LabRealism(learnsRule: true, athleteTerrain: true)
        static let tir = LabRealism(learnsRule: true, athleteTerrain: true, rangeGuard: true)
        /// « Piste réaliste »'s live, each with one of « Piste précise »'s changes, to set it apart.
        static let physique = LabRealism(learnsRule: true, athleteTerrain: true, rangeGuard: true, power: true)
        static let champ = LabRealism(learnsRule: true, athleteTerrain: true, rangeGuard: true, wholeField: true)
        static let marge = LabRealism(learnsRule: true, athleteTerrain: true, rangeGuard: true, calibratedBand: true)
        /// « Piste précise »: all of them.
        static let precis = LabRealism(
            learnsRule: true, athleteTerrain: true, rangeGuard: true, power: true, wholeField: true,
            calibratedBand: true)
        /// « Piste précise » in a replay, every stretch's time known.
        static let precisReplay = LabRealism(learnsRule: true, power: true, calibratedBand: true)

        /// « Piste précise » for `format`, live or replayed. A mass start's field skis in packs whose
        /// tactics the split times read as slow snow, a friction of 0.0475 to 0.05 on some draws
        /// against 0.02 to 0.03 in the other formats: the published snow places its dots better, and
        /// its start, one pack setting off easy, goes at the field's default speed. Its errors move
        /// together in a pack, so its band counts a pack as one; and the heights, read under a snow
        /// the race hasn't told, a little wider. Set on four draws of the lab's sample and checked on
        /// four others, against `tir` and `appris`.
        static func precis(for format: SampleRaceRun.Format, replay: Bool) -> LabRealism {
            var realism = replay ? precisReplay : precis
            guard format == .massStart else { return realism }
            realism.publishedSnow = true
            realism.ruleStart = true
            realism.packGap = 2
            realism.readingSpread = replay ? 0.0425 : 0.04
            return realism
        }
    }

    /// The heights the server would serve: `--lab-heights <step>,<noise>`, every 100 m and a metre
    /// off on average by default; the lab's sample draws them so.
    struct LabSurvey: Equatable {
        var step = 100.0
        var noise = 1.0

        nonisolated static let launched: LabSurvey = {
            guard let values = labLaunchArgument(after: "--lab-heights") else { return LabSurvey() }
            let numbers = values.split(separator: ",").compactMap { Double($0) }
            guard numbers.count == 2, numbers[0] >= 10 else { return LabSurvey() }
            return LabSurvey(step: numbers[0], noise: max(0, numbers[1]))
        }()
    }

    // MARK: - Reading

    /// A lap's heights read as a skier skis them, part by part along a whole leg: each part's speed
    /// from its grade under a rule, as `LabCourseProfile` has it, but reached only over some 45 m,
    /// as momentum carries a descent's speed into the climb after it and a climb's slowness into
    /// the descent after it; the first 50 m off the start, the tag or the range half as long again,
    /// the athlete picking up speed; the heights smoothed until their noise no longer shows in the
    /// grades.
    struct LabTerrainReading {
        /// The parts a leg is read by, in metres.
        static let part = 10.0
        /// Over how many metres a part's speed carries into the next: an athlete off a descent at
        /// 11 m/s slows to a climb's 5 m/s in some 40 m (inference, from the descent's and the
        /// climb's speeds and the grade's pull).
        static let carry = 45.0
        /// The metres off a standstill the athlete skis slower, and by how much: from a range's
        /// 3 m/s to the flat's 7 in some 50 m (inference).
        static let launch = (metres: 50.0, factor: 1.5)
        /// The grade's noise from the heights' below which they are no longer smoothed.
        static let gradeNoise = 0.025
        /// The rates published race speeds give: some 5.0 m/s up 7 to 9 % (Luchsinger et al. 2019),
        /// some 7.5 on the flat (Sandbakk et al. 2010, Luchsinger's 7.0 on varied terrain), 9.6 down
        /// some 7 %. As `LabCourseProfile.Rule.served`, metres of flat a metre of rise costs and a
        /// metre of drop saves.
        static let published = LabCourseProfile.Rule(climb: 6, descent: 3.5)
        /// How far off the rule may be, each rate: the band holds what that changes.
        static let uncertainty = 0.3

        let course: LabCourse
        /// Each part's grade along a lap, rising positive.
        let grades: [Double]
        let lengths: [Double]

        init(course: LabCourse, heights: [Double], survey: LabSurvey) {
            self.course = course
            let lapMetres = course.lapKm * 1_000
            // Smoothed by [1, 2, 1] / 4 around the loop while the grades' noise shows.
            var smoothed = heights
            var noise = survey.noise * 2.squareRoot() / survey.step
            let count = heights.count - 1
            while noise > Self.gradeNoise, count > 2 {
                let raw = smoothed
                smoothed = (0...count).map { index in
                    let before = raw[(index - 1 + count) % count]
                    let after = raw[(index + 1) % count]
                    return (before + 2 * raw[index % count] + after) / 4
                }
                noise *= (6.0 / 16).squareRoot()
            }
            let parts = max(1, Int((lapMetres / Self.part).rounded()))
            lengths = (0..<parts).map { min(Self.part, lapMetres - Double($0) * Self.part) }
            grades = (0..<parts).map { index in
                let middle = (Double(index) + 0.5) * Self.part
                let segment = min(Int(middle / survey.step), smoothed.count - 2)
                let length = min(survey.step, lapMetres - Double(segment) * survey.step)
                return length > 0 ? (smoothed[segment + 1] - smoothed[segment]) / length : 0
            }
        }

        /// How long each part of the leg takes under `rule`, in metres of flat: each part's speed
        /// relaxing towards its grade's, around the loop, then the starts slower.
        func table(_ rule: LabCourseProfile.Rule) -> LabCourseProfile.Table {
            let target = grades.map { grade in
                1 / max(0.3, 1 + rule.climb * max(grade, 0) - rule.descent * max(-grade, 0))
            }
            // Twice round the loop, so that its start carries its end's speed.
            let share = 1 - exp(-Self.part / Self.carry)
            var speed = 1.0
            var speeds = target
            for _ in 0..<2 {
                for index in target.indices {
                    speed += (target[index] - speed) * share
                    speeds[index] = speed
                }
            }
            var costs: [Double] = []
            var lengths: [Double] = []
            for _ in 0..<course.laps {
                var into = 0.0
                for index in speeds.indices {
                    let launching = into < Self.launch.metres ? Self.launch.factor : 1
                    costs.append(self.lengths[index] / speeds[index] * launching)
                    lengths.append(self.lengths[index])
                    into += self.lengths[index]
                }
            }
            return leg(costs: costs, lengths: lengths)
        }

        private func leg(costs: [Double], lengths: [Double]) -> LabCourseProfile.Table {
            var cumulative = [0.0]
            for cost in costs { cumulative.append(cumulative[cumulative.count - 1] + cost) }
            return LabCourseProfile.Table(
                lapKm: course.totalKm, step: Self.part, lengths: lengths, costs: costs, cumulative: cumulative)
        }

        // MARK: Power

        /// A skier of the published figures, as a power balance models one (Moxnes et al. 2014,
        /// Sundström et al. 2013, Carlsson et al. 2011): 75 kg and the rifle's 3.5; an air drag area
        /// of 0.5 m² skating and 0.3 tucked, in air of 1.1 kg/m³ at a venue's altitude; some 35 % more
        /// power on a climb of 6 % or more than on the flat, as GNSS and power studies of races
        /// find; none past 4 % down or once skating no longer helps, some 9 to 10.5 m/s; a descent's
        /// curves taken at 12.5 m/s at the most, as GNSS traces of World Cup courses show.
        enum Skier {
            static let mass = 78.5
            static let air = 1.1
            static let upright = 0.5
            static let tucked = 0.3
            static let climbing = 0.35
            static let cornering = 12.5
            /// The snow's friction under the skis, before the race tells it: 0.02 to 0.05 as
            /// measured on race snow (Budde and Himes 2017), the middle of it.
            static let friction = 0.035
            /// Metres a second on the flat, before the race tells it: 7.5 at race pace on a
            /// treadmill (Sandbakk et al. 2010) to 8.3 in World Cup sprints (Luchsinger et al. 2019).
            static let flatSpeed = 8.0
            /// The flat against a stretch's mean speed: some 8.3 m/s to 6.9 over a lap of a World
            /// Cup sprint (Luchsinger et al. 2019).
            static let flatOverMean = 1.2
        }

        /// How long each part of the leg takes `Skier` holding `flatSpeed` on the flat on snow of
        /// `friction`, in seconds: lap after lap from a standstill or off the range, momentum carried
        /// from a metre to the next against gravity, the snow and the air, and easing off over the
        /// last 150 m into a range, onto it at some 4 m/s.
        func powerTable(friction: Double, flatSpeed: Double) -> LabCourseProfile.Table {
            let gravity = 9.81
            func drag(_ area: Double) -> Double { 0.5 * Skier.air * area / Skier.mass }
            // Watts a kilogram that hold `flatSpeed` on the flat.
            let power = flatSpeed * (friction * gravity + drag(Skier.upright) * flatSpeed * flatSpeed)
            let lapMetres = course.lapKm * 1_000
            let step = 2.5
            var costs: [Double] = []
            var lengths: [Double] = []
            for lap in 1...course.laps {
                let range = lap <= course.shootingsPerLeg
                var speed = lap == 1 ? 0.5 : 3.5
                var metre = 0.0
                for (index, grade) in grades.enumerated() {
                    let angle = atan(grade)
                    var time = 0.0
                    var into = 0.0
                    while into < self.lengths[index] - 1e-9 {
                        let dx = min(step, self.lengths[index] - into)
                        let left = lapMetres - metre - dx
                        var push = power
                        push *= grade >= 0 ? 1 + Skier.climbing * min(grade / 0.06, 1) : max(0, 1 + grade / 0.04)
                        push *= min(max((10.5 - speed) / 1.5, 0), 1)
                        if range, left < 150 { push *= 0.75 }
                        let area = push < 0.3 * power ? Skier.tucked : Skier.upright
                        // The speed at the step's end, from the work done over it at the mean speed.
                        var after = speed
                        for _ in 0..<3 {
                            let mean = max((speed + after) / 2, 0.5)
                            let resist = gravity * (sin(angle) + friction * cos(angle)) + drag(area) * mean * mean
                            after = (max(speed * speed + 2 * dx * (push / mean - resist), 1)).squareRoot()
                        }
                        after = min(after, Skier.cornering)
                        if range, left < 60 { after = min(after, 4 + 3 * left / 60) }
                        time += dx / ((speed + after) / 2)
                        speed = after
                        into += dx
                        metre += dx
                    }
                    costs.append(time)
                    lengths.append(self.lengths[index])
                }
            }
            return leg(costs: costs, lengths: lengths)
        }

        /// Half of `table`'s share of the leg part by part, and half of `other`'s: two readings
        /// averaged, as combined forecasts beat either alone (Bates and Granger 1969, Clemen 1989),
        /// with equal weights, which fitted ones seldom beat (Smith and Wallis 2009); in `table`'s
        /// unit, so that the leg costs what it does under `table`.
        func averaged(_ table: LabCourseProfile.Table, _ other: LabCourseProfile.Table) -> LabCourseProfile.Table {
            let scale = table.lapCost / max(other.lapCost, 1e-9)
            return leg(costs: zip(table.costs, other.costs).map { 0.5 * $0 + 0.5 * $1 * scale }, lengths: table.lengths)
        }
    }

    extension LabCourseProfile.Rule {
        /// This rule, then each rate `uncertainty` higher or lower, alone or together.
        func variants(uncertainty: Double) -> [Self] {
            let low = 1 - uncertainty
            let high = 1 + uncertainty
            return [self]
                + [(low, low), (high, high), (low, high), (high, low)].map {
                    Self(climb: climb * $0.0, descent: descent * $0.1)
                }
        }
    }

    // MARK: - Learning the rule

    /// The rule's rates as the race's split times tell them: the stretches of a lap climb and
    /// descend unlike, so how long the athletes take on each against the others tells how much a
    /// metre of rise costs and a metre of drop saves. Fitted every few stretches skied, on the
    /// ratios of each athlete's times on two stretches of the same lap, the published rates
    /// weighing as a few dozen of them.
    final class LabRuleLearner {
        /// How many stretches skied, by anyone, between two fits.
        nonisolated static let every = 8
        /// How far a ratio is off its rule's, typically, in log: the athletes' own variations.
        nonisolated static let ratioNoise = 0.04
        /// How far off the published rates may be, as a share of each.
        nonisolated static let priorSpread = 0.3

        let reading: LabTerrainReading
        let prior: LabCourseProfile.Rule
        private var fits: [Int: LabCourseProfile.Rule] = [:]

        /// The rule fitted on the most stretches yet.
        var latest: LabCourseProfile.Rule? { fits.max { $0.key < $1.key }?.value }
        /// The skier's snow and flat fitted on the most stretches yet.
        var latestPower: Power? { powers.max { $0.key < $1.key }?.value }

        init(reading: LabTerrainReading, prior: LabCourseProfile.Rule) {
            self.reading = reading
            self.prior = prior
        }

        /// Which fit the race leads to by `cutoff`: how many stretches it had seen skied, in
        /// `every`s.
        func version(in timeline: LabTrueTimeline, by cutoff: Date) -> Int {
            var count = 0
            for finishers in timeline.finishers {
                // The finishers are by date: those by the cutoff come first.
                var low = 0
                var high = finishers.count
                while low < high {
                    let middle = (low + high) / 2
                    if finishers[middle].date <= cutoff { low = middle + 1 } else { high = middle }
                }
                count += low
            }
            return count / Self.every
        }

        /// The rule fitted on the first `version` × `every` stretches skied in the race, by date:
        /// the same whatever the timeline that holds them.
        func rule(version: Int, in timeline: LabTrueTimeline) -> LabCourseProfile.Rule {
            if version == 0 { return prior }
            if let fit = fits[version] { return fit }
            let pairs = pairs(version: version, in: timeline)
            let fit = pairs.isEmpty ? prior : fitted(pairs, checkpoints: timeline.checkpoints)
            fits[version] = fit
            return fit
        }

        /// What `LabTerrainReading.powerTable` reads the heights under.
        struct Power: Equatable {
            var friction: Double
            var flatSpeed: Double
        }

        private var powers: [Int: Power] = [:]

        /// The flat's speed and the snow's friction the first `version` × `every` stretches skied
        /// in the race tell: the flat some `Skier.flatOverMean` times their median speed, the
        /// friction that best explains their ratios as the rule's rates do, the published middle
        /// weighing in.
        func power(version: Int, in timeline: LabTrueTimeline) -> Power {
            typealias Skier = LabTerrainReading.Skier
            let published = Power(friction: Skier.friction, flatSpeed: Skier.flatSpeed)
            if version == 0 { return published }
            if let fit = powers[version] { return fit }
            let known = known(version: version, in: timeline)
            var speeds: [Double] = []
            for (number, run) in timeline.runs.enumerated() {
                for (stretch, time) in run.skied.enumerated() where known.contains(number * 1_000 + stretch) {
                    let from = stretch > 0 ? timeline.checkpoints[stretch - 1] : 0
                    speeds.append((timeline.checkpoints[stretch] - from) * 1_000 / time)
                }
            }
            let pairs = pairs(version: version, in: timeline)
            var fit = published
            if !speeds.isEmpty {
                speeds.sort()
                fit.flatSpeed = Skier.flatOverMean * speeds[speeds.count / 2]
            }
            if !pairs.isEmpty {
                var bestMisfit = Double.infinity
                for step in 0...14 {
                    let friction = 0.02 + 0.0025 * Double(step)
                    let spread = (friction / Skier.friction - 1) / Self.priorSpread
                    let value =
                        misfit(
                            reading.powerTable(friction: friction, flatSpeed: fit.flatSpeed), pairs,
                            timeline.checkpoints)
                        + spread * spread
                    if value < bestMisfit {
                        bestMisfit = value
                        fit.friction = friction
                    }
                }
            }
            powers[version] = fit
            return fit
        }

        /// Which stretches the first `version` × `every` skied in the race are, by date: run × 1 000
        /// + stretch.
        private func known(version: Int, in timeline: LabTrueTimeline) -> Set<Int> {
            var skied: [(date: Date, run: Int, stretch: Int)] = []
            for (stretch, finishers) in timeline.finishers.enumerated() {
                for finisher in finishers { skied.append((finisher.date, finisher.run, stretch)) }
            }
            skied.sort { ($0.date, $0.run, $0.stretch) < ($1.date, $1.run, $1.stretch) }
            return Set(skied.prefix(version * Self.every).map { $0.run * 1_000 + $0.stretch })
        }

        /// Each pair of stretches one after the other in a lap among the first `version` × `every`
        /// skied, by run: their times' ratio, in log.
        private func pairs(version: Int, in timeline: LabTrueTimeline) -> [(first: Int, second: Int, ratio: Double)] {
            let known = known(version: version, in: timeline)
            let lapOf = timeline.checkpoints.indices.map { stretch in
                Int(
                    ((stretch > 0 ? timeline.checkpoints[stretch - 1] : 0) / reading.course.lapKm + 1e-6).rounded(.down)
                )
            }
            var pairs: [(first: Int, second: Int, ratio: Double)] = []
            for (number, run) in timeline.runs.enumerated() {
                for stretch in 1..<max(1, run.skied.count) where lapOf[stretch] == lapOf[stretch - 1] {
                    guard known.contains(number * 1_000 + stretch), known.contains(number * 1_000 + stretch - 1),
                        run.skied[stretch - 1] > 0
                    else { continue }
                    pairs.append((stretch - 1, stretch, log(run.skied[stretch] / run.skied[stretch - 1])))
                }
            }
            return pairs
        }

        /// How badly `table` explains `pairs`' ratios.
        private func misfit(
            _ table: LabCourseProfile.Table, _ pairs: [(first: Int, second: Int, ratio: Double)],
            _ checkpoints: [Double]
        ) -> Double {
            var bounds = [0.0]
            bounds += checkpoints
            let costs = zip(bounds, bounds.dropFirst()).map { table.cost(at: $1) - table.cost(at: $0) }
            var total = 0.0
            for pair in pairs {
                let error = (pair.ratio - log(costs[pair.second] / costs[pair.first])) / Self.ratioNoise
                // Huber's, so that an athlete who falls or stops weighs no more than a few.
                total += abs(error) < 2 ? error * error : 4 * abs(error) - 4
            }
            return total
        }

        /// The rates that best explain `pairs`' ratios, the published ones weighing in: a coarse
        /// grid, then a finer one around its best.
        private func fitted(
            _ pairs: [(first: Int, second: Int, ratio: Double)], checkpoints: [Double]
        ) -> LabCourseProfile.Rule {
            func misfit(_ rule: LabCourseProfile.Rule) -> Double {
                let climb = (rule.climb / prior.climb - 1) / Self.priorSpread
                let descent = (rule.descent / prior.descent - 1) / Self.priorSpread
                return self.misfit(reading.table(rule), pairs, checkpoints) + climb * climb + descent * descent
            }
            var best = prior
            var bestMisfit = misfit(prior)
            for (span, steps) in [(0.6, 6), (0.12, 3)] {
                let centre = best
                for i in -steps...steps {
                    for j in -steps...steps {
                        let rule = LabCourseProfile.Rule(
                            climb: centre.climb * (1 + span * Double(i) / Double(steps)),
                            descent: centre.descent * (1 + span * Double(j) / Double(steps)))
                        guard rule.climb > 0, rule.descent > 0 else { continue }
                        let value = misfit(rule)
                        if value < bestMisfit {
                            best = rule
                            bestMisfit = value
                        }
                    }
                }
            }
            return best
        }
    }
#endif
