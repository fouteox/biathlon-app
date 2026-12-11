import Foundation

/// A loop's heights read as how long each part of a leg takes to ski, which places an athlete along
/// a stretch whose time is known: the design lab's « Piste précise » reading. Read twice and
/// averaged, as combined forecasts beat either alone (Bates and Granger 1969, Clemen 1989), with
/// equal weights, which fitted ones seldom beat (Smith and Wallis 2009):
///
/// - by a rule, as Naismith's has it for walkers, a metre of rise costing some metres of flat and a
///   metre of drop saving some, each 10 m part's speed reached only over some 45 m as momentum
///   carries a descent's speed into the climb after it, the first 50 m off a standstill slower;
/// - as a skier's power against gravity, the snow and the air has it.
///
/// The heights are the server's, every 50 m or so along the loop's trace, stretched to the lap.
struct TrackRelief {
    /// How many metres of flat a metre of rise costs, and a metre of drop saves. Published race
    /// speeds give some 5.0 m/s up 7 to 9 % (Luchsinger et al. 2019), some 7.5 on the flat
    /// (Sandbakk et al. 2010) and 9.6 down some 7 %.
    struct Rule: Equatable {
        var climb: Double
        var descent: Double

        static let published = Rule(climb: 6, descent: 3.5)
    }

    /// What the skier's power is read under: the snow's friction under the skis, 0.02 to 0.05 on race
    /// snow (Budde and Himes 2017), and the speed on the flat, 7.5 m/s at race pace on a treadmill
    /// (Sandbakk et al. 2010) to 8.3 in World Cup sprints (Luchsinger et al. 2019). Published, the
    /// middles of both.
    struct Snow: Equatable {
        var friction: Double
        var flatSpeed: Double

        static let published = Snow(friction: 0.035, flatSpeed: 8)
    }

    /// A skier of the published figures, as a power balance models one (Moxnes et al. 2014,
    /// Sundström et al. 2013, Carlsson et al. 2011): 75 kg and the rifle's 3.5; an air drag area of
    /// 0.5 m² skating and 0.3 tucked, in air of 1.1 kg/m³ at a venue's altitude; some 35 % more power
    /// on a climb of 6 % or more than on the flat, none past 4 % down or once skating no longer
    /// helps, some 9 to 10.5 m/s; a descent's curves taken at 12.5 m/s at the most.
    enum Skier {
        static let mass = 78.5
        static let air = 1.1
        static let upright = 0.5
        static let tucked = 0.3
        static let climbing = 0.35
        static let cornering = 12.5
        /// The flat against a stretch's mean speed: some 8.3 m/s to 6.9 over a lap of a World Cup
        /// sprint (Luchsinger et al. 2019).
        static let flatOverMean = 1.2
    }

    /// How long each part of the leg takes, from the leg's start: in metres of flat under a rule, in
    /// seconds under a skier's power.
    struct Table {
        let lapMetres: Double
        /// Each part's length in a lap.
        let lengths: [Double]
        let costs: [Double]
        /// From the leg's start to each part's, then to the leg's end.
        let cumulative: [Double]

        init(lapMetres: Double, lengths: [Double], costs: [Double]) {
            self.lapMetres = lapMetres
            self.lengths = lengths
            self.costs = costs
            var cumulative = [0.0]
            for cost in costs { cumulative.append(cumulative[cumulative.count - 1] + cost) }
            self.cumulative = cumulative
        }

        var total: Double { cumulative[cumulative.count - 1] }

        /// From the leg's start to `km`.
        func cost(at km: Double) -> Double {
            let laps = costs.count / lengths.count
            let metres = min(max(km * 1_000, 0), Double(laps) * lapMetres)
            let lap = min(Int(metres / lapMetres), laps - 1)
            let within = metres - Double(lap) * lapMetres
            let part = min(Int(within / TrackRelief.part), lengths.count - 1)
            let into = min(max((within - Double(part) * TrackRelief.part) / lengths[part], 0), 1)
            return cumulative[lap * lengths.count + part] + into * costs[lap * lengths.count + part]
        }

        /// Where along the leg, in km, the cost from its start reaches `cost`.
        func km(atCost cost: Double) -> Double {
            // The last part whose start the cost reaches.
            var low = 0
            var high = costs.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if cumulative[middle] <= cost { low = middle } else { high = middle - 1 }
            }
            let into = costs[low] > 0 ? min(max((cost - cumulative[low]) / costs[low], 0), 1) : 0
            let (lap, part) = low.quotientAndRemainder(dividingBy: lengths.count)
            return (Double(lap) * lapMetres + Double(part) * TrackRelief.part + into * lengths[part]) / 1_000
        }
    }

    /// The parts a lap is read by, in metres.
    static let part = 10.0
    /// Over how many metres a part's speed carries into the next: an athlete off a descent at 11 m/s
    /// slows to a climb's 5 in some 40 m.
    static let carry = 45.0
    /// The metres off a standstill, the start or the range, the athlete skis slower, and how much.
    static let launch = (metres: 50.0, factor: 1.5)

    let lapMetres: Double
    let laps: Int
    /// Each part's length along a lap, and its grade, rising positive.
    let lengths: [Double]
    let grades: [Double]

    /// `loop` as `course` skis it, lap after lap: its metres by its own nominal length, should the
    /// race name the lap a little off it. Each table reads the ranges of one athlete, at the end of
    /// the laps `TrackCourse.rangeLaps(bib:)` gives, which a mass start 60 has two of.
    init(loop: CourseRelief.Loop, course: TrackCourse) {
        lapMetres = course.lapKm * 1_000
        laps = course.laps
        let lapMetres = lapMetres
        // The last part shorter where the lap isn't a multiple of 10 m, and no part from a rounding alone.
        let lengths = (0..<max(1, Int((lapMetres / Self.part - 1e-6).rounded(.up)))).map {
            min(Self.part, lapMetres - Double($0) * Self.part)
        }
        let scale = loop.km * 1_000 / lapMetres
        self.lengths = lengths
        grades = lengths.indices.map { index in
            let start = Double(index) * Self.part
            return (loop.height(at: (start + lengths[index]) * scale) - loop.height(at: start * scale)) / lengths[index]
        }
    }

    /// Whether the athlete whose ranges end `ranges` sets off on `lap` from a standstill, at the
    /// start or off a range.
    private static func launches(_ lap: Int, _ ranges: [Int]) -> Bool { lap == 1 || ranges.contains(lap - 1) }

    /// How long each part of the leg takes under `rule` the athlete whose ranges end the laps of
    /// `ranges`, in metres of flat: each part's speed relaxing towards its grade's around the loop,
    /// then the starts slower.
    func table(_ rule: Rule, ranges: [Int]) -> Table {
        let target = grades.map { 1 / max(0.3, 1 + rule.climb * max($0, 0) - rule.descent * max(-$0, 0)) }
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
        for lap in 1...laps {
            var into = 0.0
            for index in speeds.indices {
                let launching = Self.launches(lap, ranges) && into < Self.launch.metres
                costs.append(lengths[index] / speeds[index] * (launching ? Self.launch.factor : 1))
                into += lengths[index]
            }
        }
        return Table(lapMetres: lapMetres, lengths: lengths, costs: costs)
    }

    /// How long each part of the leg takes `Skier` holding `snow.flatSpeed` on the flat on snow of
    /// `snow.friction`, in seconds: from a standstill, or off the range at some 3.5 m/s, momentum
    /// carried from a metre to the next against gravity, the snow and the air, easing off over the
    /// last 150 m into a range and onto it at some 4 m/s, at the end of the laps of `ranges`.
    func powerTable(_ snow: Snow, ranges: [Int]) -> Table {
        let gravity = 9.81
        func drag(_ area: Double) -> Double { 0.5 * Skier.air * area / Skier.mass }
        // Watts a kilogram that hold the flat's speed.
        let power = snow.flatSpeed * (snow.friction * gravity + drag(Skier.upright) * snow.flatSpeed * snow.flatSpeed)
        let step = 2.5
        var costs: [Double] = []
        var speed = 0.5
        for lap in 1...laps {
            let range = ranges.contains(lap)
            if lap > 1, Self.launches(lap, ranges) { speed = 3.5 }
            var metre = 0.0
            for (index, grade) in grades.enumerated() {
                let angle = atan(grade)
                let pull = gravity * (sin(angle) + snow.friction * cos(angle))
                let effort = grade >= 0 ? 1 + Skier.climbing * min(grade / 0.06, 1) : max(0, 1 + grade / 0.04)
                var time = 0.0
                var into = 0.0
                while into < lengths[index] - 1e-9 {
                    let dx = min(step, lengths[index] - into)
                    let left = lapMetres - metre - dx
                    var push = power * effort * min(max((10.5 - speed) / 1.5, 0), 1)
                    if range, left < 150 { push *= 0.75 }
                    let area = push < 0.3 * power ? Skier.tucked : Skier.upright
                    // The speed at the step's end, from the work done over it at the mean speed.
                    var after = speed
                    for _ in 0..<3 {
                        let mean = max((speed + after) / 2, 0.5)
                        after = max(speed * speed + 2 * dx * (push / mean - pull - drag(area) * mean * mean), 1)
                            .squareRoot()
                    }
                    after = min(after, Skier.cornering)
                    if range, left < 60 { after = min(after, 4 + 3 * left / 60) }
                    time += dx / ((speed + after) / 2)
                    speed = after
                    into += dx
                    metre += dx
                }
                costs.append(time)
            }
        }
        return Table(lapMetres: lapMetres, lengths: lengths, costs: costs)
    }

    /// Half of `table`'s cost part by part, and half of `other`'s, in `table`'s unit: the leg costs
    /// what it does under `table`.
    func averaged(_ table: Table, _ other: Table) -> Table {
        let scale = table.total / max(other.total, 1e-9)
        return Table(
            lapMetres: lapMetres, lengths: lengths,
            costs: zip(table.costs, other.costs).map { 0.5 * $0 + 0.5 * $1 * scale })
    }
}

/// The rule's rates and the snow as the race's times tell them: the stretches of a lap climb and
/// descend unlike, so how long each athlete takes on two stretches of the same lap, one after the
/// other, tells how much a metre of rise costs and a metre of drop saves, and how the snow slows the
/// skier. Fitted every `every` stretches anyone skied, the published figures weighing in as a few
/// dozen ratios would. A stretch into a range is left out: the rule doesn't read the ease into it,
/// and a rule fitted on it read the server's reliefs worse than the published one.
final class TrackRuleLearner {
    /// How many stretches skied, by anyone, between two fits.
    static let every = 8
    /// How far a ratio is off its rule's, typically, in log: the athletes' own variations.
    static let ratioNoise = 0.04
    /// How far off the published figures may be, as a share of each.
    static let priorSpread = 0.3

    /// Two stretches one after the other in a lap, by their ends in km, and the log of the ratio of
    /// the second's time to the first's.
    private struct Pair {
        let from: Double
        let through: Double
        let to: Double
        let ratio: Double
    }

    /// The pairs of the athletes whose ranges end the same laps, which one table reads.
    private struct Group {
        let ranges: [Int]
        var pairs: [Pair]
    }

    private struct Skied: Hashable {
        let bib: String
        let stretch: TrackTimeline.Key
    }

    let relief: TrackRelief
    private let course: TrackCourse
    private var rules: [Int: TrackRelief.Rule] = [:]
    private var snows: [Int: TrackRelief.Snow] = [:]

    init(relief: TrackRelief, course: TrackCourse) {
        self.relief = relief
        self.course = course
    }

    /// Which fit the race leads to by `cutoff`: how many stretches it had seen skied, in `every`s.
    func version(in timeline: TrackTimeline, by cutoff: Date) -> Int {
        var count = 0
        for finishers in timeline.finishers.values {
            // By date: those by the cutoff come first.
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

    /// The rule fitted on the first `version` × `every` stretches skied in the race, by date: once
    /// fitted, the same whatever the timeline that holds them. A coarse grid, then a finer one around
    /// its best.
    func rule(version: Int, in timeline: TrackTimeline) -> TrackRelief.Rule {
        let prior = TrackRelief.Rule.published
        if version == 0 { return prior }
        if let fit = rules[version] { return fit }
        let groups = groups(version: version, in: timeline)
        func misfit(_ rule: TrackRelief.Rule) -> Double {
            let climb = (rule.climb / prior.climb - 1) / Self.priorSpread
            let descent = (rule.descent / prior.descent - 1) / Self.priorSpread
            return self.misfit(groups) { relief.table(rule, ranges: $0) } + climb * climb + descent * descent
        }
        var best = prior
        if !groups.isEmpty {
            var bestMisfit = misfit(prior)
            for (span, steps) in [(0.6, 6), (0.12, 3)] {
                let centre = best
                for i in -steps...steps {
                    for j in -steps...steps {
                        let rule = TrackRelief.Rule(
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
        }
        rules[version] = best
        return best
    }

    /// The snow the first `version` × `every` stretches skied in the race tell: the flat some
    /// `Skier.flatOverMean` times their median speed, the friction that best explains the pairs'
    /// ratios, from 0.02 to 0.055, the published one weighing in.
    func snow(version: Int, in timeline: TrackTimeline) -> TrackRelief.Snow {
        let published = TrackRelief.Snow.published
        if version == 0 { return published }
        if let fit = snows[version] { return fit }
        let known = known(version: version, in: timeline)
        var speeds: [Double] = []
        for (bib, run) in timeline.runs {
            for stretch in run.skied.indices
            where run.skied[stretch] > 0 && known.contains(Skied(bib: bib, stretch: run.key(stretch))) {
                speeds.append((run.route[stretch].km - run.fromKm(stretch)) * 1_000 / run.skied[stretch])
            }
        }
        var fit = published
        if !speeds.isEmpty {
            speeds.sort()
            fit.flatSpeed = TrackRelief.Skier.flatOverMean * speeds[speeds.count / 2]
        }
        let groups = groups(version: version, in: timeline)
        if !groups.isEmpty {
            var bestMisfit = Double.infinity
            for step in 0...14 {
                let snow = TrackRelief.Snow(friction: 0.02 + 0.0025 * Double(step), flatSpeed: fit.flatSpeed)
                let spread = (snow.friction / published.friction - 1) / Self.priorSpread
                let value = misfit(groups) { relief.powerTable(snow, ranges: $0) } + spread * spread
                if value < bestMisfit {
                    bestMisfit = value
                    fit.friction = snow.friction
                }
            }
        }
        snows[version] = fit
        return fit
    }

    /// The first `version` × `every` stretches skied in the race, by date.
    private func known(version: Int, in timeline: TrackTimeline) -> Set<Skied> {
        var skied: [(date: Date, stretch: Skied)] = []
        for (key, finishers) in timeline.finishers {
            for finisher in finishers { skied.append((finisher.date, Skied(bib: finisher.bib, stretch: key))) }
        }
        skied.sort {
            ($0.date, $0.stretch.bib, $0.stretch.stretch.from, $0.stretch.stretch.to)
                < ($1.date, $1.stretch.bib, $1.stretch.stretch.from, $1.stretch.stretch.to)
        }
        return Set(skied.prefix(version * Self.every).map(\.stretch))
    }

    /// Each pair of stretches one after the other in a lap among the first `version` × `every`
    /// skied, the second not into a range, by bib, those of the athletes whose ranges end the same
    /// laps together.
    private func groups(version: Int, in timeline: TrackTimeline) -> [Group] {
        let known = known(version: version, in: timeline)
        let lapKm = relief.lapMetres / 1_000
        func lap(_ km: Double) -> Int { Int((km / lapKm + 1e-6).rounded(.down)) }
        var groups: [Group] = []
        for (bib, run) in timeline.runs.sorted(by: { $0.key < $1.key }) {
            var pairs: [Pair] = []
            for stretch in run.skied.indices.dropFirst() {
                let (from, through) = (run.fromKm(stretch - 1), run.fromKm(stretch))
                guard lap(from) == lap(through), run.route[stretch].shooting == nil, run.skied[stretch - 1] > 0,
                    run.skied[stretch] > 0, known.contains(Skied(bib: bib, stretch: run.key(stretch - 1))),
                    known.contains(Skied(bib: bib, stretch: run.key(stretch)))
                else { continue }
                pairs.append(
                    Pair(
                        from: from, through: through, to: run.route[stretch].km,
                        ratio: log(run.skied[stretch] / run.skied[stretch - 1])))
            }
            guard !pairs.isEmpty else { continue }
            let ranges = course.rangeLaps(bib: bib)
            if let group = groups.firstIndex(where: { $0.ranges == ranges }) {
                groups[group].pairs += pairs
            } else {
                groups.append(Group(ranges: ranges, pairs: pairs))
            }
        }
        return groups
    }

    /// How badly the tables `read` makes for each group's ranges explain its pairs' ratios: Huber's
    /// loss, so that an athlete who falls or stops weighs no more than a few.
    private func misfit(_ groups: [Group], _ read: ([Int]) -> TrackRelief.Table) -> Double {
        var total = 0.0
        for group in groups {
            let table = read(group.ranges)
            for pair in group.pairs {
                let first = table.cost(at: pair.through) - table.cost(at: pair.from)
                let second = table.cost(at: pair.to) - table.cost(at: pair.through)
                let error = (pair.ratio - log(second / first)) / Self.ratioNoise
                total += abs(error) < 2 ? error * error : 4 * abs(error) - 4
            }
        }
        return total
    }
}
