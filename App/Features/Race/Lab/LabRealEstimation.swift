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
    }

    extension LabRealism {
        /// « Piste réaliste »'s mockups, each doing what the one before does, and more.
        static let lisse = LabRealism()
        static let appris = LabRealism(learnsRule: true)
        static let athlete = LabRealism(learnsRule: true, athleteTerrain: true)
        static let tir = LabRealism(learnsRule: true, athleteTerrain: true, rangeGuard: true)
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
            var cumulative = [0.0]
            for cost in costs { cumulative.append(cumulative[cumulative.count - 1] + cost) }
            return LabCourseProfile.Table(
                lapKm: course.totalKm, step: Self.part, lengths: lengths, costs: costs, cumulative: cumulative)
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
            var skied: [(date: Date, run: Int, stretch: Int)] = []
            for (stretch, finishers) in timeline.finishers.enumerated() {
                for finisher in finishers { skied.append((finisher.date, finisher.run, stretch)) }
            }
            skied.sort { ($0.date, $0.run, $0.stretch) < ($1.date, $1.run, $1.stretch) }
            let known = Set(skied.prefix(version * Self.every).map { $0.run * 1_000 + $0.stretch })
            // Each pair of stretches one after the other in a lap, both skied: their times' ratio.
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
            let fit = pairs.isEmpty ? prior : fitted(pairs, checkpoints: timeline.checkpoints)
            fits[version] = fit
            return fit
        }

        /// The rates that best explain `pairs`' ratios, the published ones weighing in: a coarse
        /// grid, then a finer one around its best.
        private func fitted(
            _ pairs: [(first: Int, second: Int, ratio: Double)], checkpoints: [Double]
        ) -> LabCourseProfile.Rule {
            func misfit(_ rule: LabCourseProfile.Rule) -> Double {
                let table = reading.table(rule)
                var bounds = [0.0]
                bounds += checkpoints
                let costs = zip(bounds, bounds.dropFirst()).map { table.cost(at: $1) - table.cost(at: $0) }
                var total = 0.0
                for pair in pairs {
                    let error = (pair.ratio - log(costs[pair.second] / costs[pair.first])) / Self.ratioNoise
                    // Huber's, so that an athlete who falls or stops weighs no more than a few.
                    total += abs(error) < 2 ? error * error : 4 * abs(error) - 4
                }
                let climb = (rule.climb / prior.climb - 1) / Self.priorSpread
                let descent = (rule.descent / prior.descent - 1) / Self.priorSpread
                return total + climb * climb + descent * descent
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
