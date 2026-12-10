#if DEBUG
    import Foundation

    /// A race of the sample from its first start to its last finish, at any date, for the live
    /// screen's design lab: each format the World Cup runs, on a course that climbs and descends, so
    /// that a pace is never quite right; head to head the field in packs, which each range reshuffles;
    /// shots one at a time, spare rounds loaded by hand in a relay;
    /// and a few athletes out of the race, as on any day: one who doesn't start, one who gives up,
    /// and in a pursuit or a relay those the leader laps. The same on every run.
    public struct SampleRaceRun: Sendable {
        public enum Format: String, CaseIterable, Sendable {
            case sprint
            case pursuit = "poursuite"
            case massStart = "mass-start"
            case individual = "individuel"
            case relay = "relais"
        }

        /// How a format runs, as the IBU rules have it.
        public struct Course: Sendable, Hashable {
            public enum Position: Sendable, Hashable {
                case prone
                case standing
            }

            /// Four in a relay, one otherwise.
            public let legs: Int
            public let lapsPerLeg: Int
            public let lapKm: Double
            /// Where each lap is timed, from 0 to 1 of the lap.
            public let splits: [Double]
            /// Each shooting of a leg, in order, at the end of each lap but the last.
            public let positions: [Position]
            /// The rounds an athlete may load by hand at each shooting once the magazine's five are
            /// fired: three in a relay.
            public let spareRounds: Int
            /// A minute added to the time for each miss, as in the individual, rather than a penalty loop.
            public let penaltyMinute: Bool
            /// Whether race times count from the first start, as in a pursuit, a mass start or a
            /// relay, rather than from each athlete's own.
            public let timesFromFirstStart: Bool

            public var legKm: Double { Double(lapsPerLeg) * lapKm }

            /// Where split `number` of `lap` is, from the start of the leg, both from 1: to the 100 m,
            /// as the IBU gives it.
            public func splitKm(lap: Int, number: Int) -> Double {
                ((Double(lap - 1) + splits[number - 1]) * lapKm * 10).rounded() / 10
            }
        }

        /// Where an athlete really is, which the live feed never tells: for the lab to set its
        /// estimates against.
        public struct Truth: Sendable, Equatable {
            public enum State: Sendable, Equatable {
                case waiting
                case course
                /// On the range, at the shooting `number` of their leg, from 1.
                case range(number: Int)
                case penaltyLoop
                /// Past the finish, or in a relay past the exchange.
                case finished
                case out
            }

            public let state: State
            /// From the start of the athlete's leg.
            public let km: Double
        }

        public let format: Format
        public let category: RaceCategory
        public let course: Course
        /// The first start.
        public let start: Date
        /// When the last athlete finishes, or the last one out of the race is told.
        public let end: Date
        /// When the first athlete reaches each range, in the order of the whole race.
        public let rangeOpenings: [Date]
        /// When the first athlete, or relay team, finishes.
        public let firstFinish: Date
        /// When the first team reaches each exchange, in a relay.
        public let exchanges: [Date]
        private let points: [LiveRace.Point]
        private let runners: [Runner]
        private let runnerIndex: [String: Int]

        /// A race of `format` whose first start is `start`, with `fieldSize` athletes, or relay teams;
        /// by default as many as a World Cup's. `moreOuts` adds a few out of the race to any day's: in
        /// a relay a team mid-field that gives up, elsewhere an athlete of the leading group, late.
        public init(
            start: Date, format: Format = .sprint, category: RaceCategory = .men, fieldSize: Int? = nil,
            moreOuts: Bool = false
        ) {
            self.format = format
            self.category = category
            self.start = start
            let course = Self.course(of: format, category: category)
            self.course = course
            points = Self.points(of: course)
            var maker = Maker(
                start: start, format: format, category: category, course: course, points: points, moreOuts: moreOuts)
            let runners = maker.runners(fieldSize: fieldSize ?? Self.fieldSize(of: format))
            self.runners = runners
            runnerIndex = Dictionary(uniqueKeysWithValues: runners.enumerated().map { ($1.bib, $0) })
            let finishes = runners.compactMap { $0.passings.last { $0.point == "finish" }?.at }
            end =
                (finishes + runners.compactMap { $0.out?.told } + runners.flatMap { $0.passings.map(\.at) }).max()
                ?? start
            firstFinish = finishes.min() ?? end
            let shootings = course.legs * course.positions.count
            rangeOpenings = (1...shootings).map { number in
                runners.flatMap(\.shootings).filter { $0.raceNumber == number }.map(\.arrival).min() ?? start
            }
            exchanges = (1..<course.legs).map { leg in
                runners.compactMap { $0.passings.first { $0.point == "L\(leg)-EX" }?.at }.min() ?? start
            }
        }

        /// The race as the live feed tells it at `date`.
        public func race(at date: Date) -> LiveRace {
            // Each point's race times so far, fastest first, which rank its passings.
            var times: [String: [Int64]] = [:]
            for runner in runners {
                for passing in runner.passings where passing.at <= date {
                    times[passing.point, default: []].append(milliseconds(of: passing, by: runner))
                }
            }
            for point in times.keys { times[point]?.sort() }
            let athletes = runners.map { runner in
                LiveRace.Athlete(
                    bib: runner.bib, athleteID: runner.athlete.id, name: runner.athlete.name,
                    shortName: runner.athlete.shortName, nation: runner.athlete.nation, start: runner.reportedStart,
                    irm: runner.out.flatMap { $0.told <= date ? $0.irm : nil },
                    passings: runner.passings.filter { $0.at <= date }.map { passing in
                        let time = milliseconds(of: passing, by: runner)
                        let fastest = times[passing.point] ?? [time]
                        return LiveRace.Passing(
                            point: passing.point, time: .milliseconds(time),
                            rank: (fastest.firstIndex(of: time) ?? 0) + 1, behind: .milliseconds(time - fastest[0]))
                    },
                    shootings: runner.shootings.filter { $0.arrival <= date }.map {
                        $0.state(at: date, spareRounds: course.spareRounds)
                    })
            }
            return LiveRace(points: points, athletes: athletes, updatedAt: date)
        }

        /// Where the athlete of `bib` really is at `date`.
        public func truth(of bib: String, at date: Date) -> Truth {
            guard let index = runnerIndex[bib] else { return Truth(state: .waiting, km: 0) }
            let runner = runners[index]
            if let out = runner.out, date >= out.stop {
                return Truth(state: .out, km: runner.km(at: out.stop))
            }
            guard date >= runner.setOff else { return Truth(state: .waiting, km: 0) }
            if let last = runner.passings.last, last.point == runner.legEnd, date >= last.at {
                return Truth(state: .finished, km: course.legKm)
            }
            if let shooting = runner.shootings.first(where: { $0.arrival <= date && date < $0.leave }) {
                return Truth(state: .range(number: shooting.number), km: runner.km(at: date))
            }
            if runner.loops.contains(where: { $0.lowerBound <= date && date < $0.upperBound }) {
                return Truth(state: .penaltyLoop, km: runner.km(at: date))
            }
            return Truth(state: .course, km: runner.km(at: date))
        }

        /// When the athlete of `bib` arrives on the range, and leaves it, at shooting `number` of
        /// their leg: what the feed's range entrance and exit tell, which the server doesn't pass on yet.
        public func rangeVisit(of bib: String, shooting number: Int) -> ClosedRange<Date>? {
            guard let index = runnerIndex[bib] else { return nil }
            return runners[index].shootings.first { $0.number == number }.map { $0.arrival...$0.leave }
        }

        /// The height of the course every `step` metres of a lap, from its start to its end, in
        /// metres above the start: what a GPS trace of the course laid on a lidar terrain model
        /// gives, which the server could serve with the race. Coarser than the terrain the athletes
        /// ski, its metres drifting a little from the course's, each height off by `noise` metres on
        /// average and rounded to the metre, so that the lab reads it as the app would.
        public func lapHeights(step: Double = 100, noise: Double = 1) -> [Double] {
            SampleTerrain.loop(lapKm: course.lapKm).surveyed(step: step, noise: noise) { index in
                // A standard normal law's draw, the same for the same point on every run.
                let radius = (-2 * log(max(Maker.unit(index, 16), 1e-12))).squareRoot()
                return radius * cos(2 * .pi * Maker.unit(index, 17))
            }
        }

        /// A race time as the feed gives it: from the first start or the athlete's own, the minutes
        /// of an individual's misses included.
        private func milliseconds(of passing: Runner.Passing, by runner: Runner) -> Int64 {
            let origin = course.timesFromFirstStart ? start : runner.setOff
            return Int64(((passing.at.timeIntervalSince(origin) + passing.penaltyTime) * 1_000).rounded())
        }

        // MARK: - Formats

        static func course(of format: Format, category: RaceCategory) -> Course {
            let men = category != .women
            let prone = Course.Position.prone
            let standing = Course.Position.standing
            let splits = [0.35, 0.7]
            switch format {
            case .sprint:
                return Course(
                    legs: 1, lapsPerLeg: 3, lapKm: men ? 3.3 : 2.5, splits: splits, positions: [prone, standing],
                    spareRounds: 0, penaltyMinute: false, timesFromFirstStart: false)
            case .pursuit:
                return Course(
                    legs: 1, lapsPerLeg: 5, lapKm: men ? 2.5 : 2, splits: splits,
                    positions: [prone, prone, standing, standing], spareRounds: 0, penaltyMinute: false,
                    timesFromFirstStart: true)
            case .massStart:
                return Course(
                    legs: 1, lapsPerLeg: 5, lapKm: men ? 3 : 2.5, splits: splits,
                    positions: [prone, prone, standing, standing], spareRounds: 0, penaltyMinute: false,
                    timesFromFirstStart: true)
            case .individual:
                return Course(
                    legs: 1, lapsPerLeg: 5, lapKm: men ? 4 : 3, splits: splits,
                    positions: [prone, standing, prone, standing], spareRounds: 0, penaltyMinute: true,
                    timesFromFirstStart: false)
            case .relay:
                return Course(
                    legs: 4, lapsPerLeg: 3, lapKm: men ? 2.5 : 2, splits: splits, positions: [prone, standing],
                    spareRounds: 3, penaltyMinute: false, timesFromFirstStart: true)
            }
        }

        /// A World Cup's: about 100 in a sprint or an individual, the best 60 in a pursuit, 30 in a
        /// mass start, some twenty teams in a relay. The lab keeps the sprint and the individual to 40.
        static func fieldSize(of format: Format) -> Int {
            switch format {
            case .sprint, .individual: 40
            case .pursuit: 60
            case .massStart: 30
            case .relay: 22
            }
        }

        /// Each leg's splits, the way out of each shooting past its penalty loop, then the exchange,
        /// or the finish: the points a relay's leg has carry the leg.
        static func points(of course: Course) -> [LiveRace.Point] {
            (1...course.legs).flatMap { leg in
                let prefix = course.legs > 1 ? "L\(leg)-" : ""
                let relayLeg = course.legs > 1 ? leg : nil
                let laps = (1...course.lapsPerLeg).flatMap { lap in
                    course.splits.indices.map { index in
                        LiveRace.Point(
                            id: "\(prefix)I\(lap).\(index + 1)", kind: .split,
                            km: course.splitKm(lap: lap, number: index + 1), leg: relayLeg)
                    }
                        + (lap <= course.positions.count
                            ? [LiveRace.Point(id: "\(prefix)ST\(lap)", kind: .shooting, leg: relayLeg)] : [])
                }
                let end =
                    leg < course.legs
                    ? LiveRace.Point(id: "\(prefix)EX", kind: .split, km: course.legKm, leg: relayLeg)
                    : LiveRace.Point(id: "finish", kind: .finish, leg: relayLeg)
                return laps + [end]
            }
        }
    }

    // MARK: - Runners

    extension SampleRaceRun {
        /// An athlete's race, or a relay leg's: where they are along the course at each date, when
        /// they pass each point, and their shootings.
        fileprivate struct Runner: Sendable {
            struct Passing: Sendable {
                let point: String
                let at: Date
                /// The minutes of an individual's misses so far, which its race times count.
                let penaltyTime: TimeInterval
            }

            /// Along the course, at a date: between two, the athlete skis at an even pace.
            struct Knot: Sendable {
                let date: Date
                let km: Double
            }

            struct Out: Sendable {
                let irm: String
                /// When the athlete stops.
                let stop: Date
                /// When the feed tells it.
                let told: Date
            }

            let bib: String
            let athlete: SampleCircuits.Athlete
            /// When the athlete sets off: their own start, the first one, or in a relay the tag.
            let setOff: Date
            /// The start the feed gives: an interval start's, or a pursuit's.
            let reportedStart: Date?
            /// The leg's last point: the exchange, or the finish.
            let legEnd: String
            var knots: [Knot] = []
            var passings: [Passing] = []
            var shootings: [ShootingRun] = []
            var loops: [ClosedRange<Date>] = []
            var out: Out?

            /// From the start of the leg, at `date`.
            func km(at date: Date) -> Double {
                guard let first = knots.first, date > first.date else { return knots.first?.km ?? 0 }
                guard let next = knots.firstIndex(where: { $0.date >= date }) else { return knots.last?.km ?? 0 }
                let from = knots[next - 1]
                let to = knots[next]
                let span = to.date.timeIntervalSince(from.date)
                return span > 0 ? from.km + (to.km - from.km) * date.timeIntervalSince(from.date) / span : to.km
            }

            /// When the athlete reaches `km` of the leg.
            func date(atKm km: Double) -> Date? {
                guard let next = knots.firstIndex(where: { $0.km >= km }) else { return nil }
                guard next > 0 else { return knots[next].date }
                let from = knots[next - 1]
                let to = knots[next]
                return from.date + to.date.timeIntervalSince(from.date) * (km - from.km) / (to.km - from.km)
            }

            /// Stopped at `date`: what they would pass or shoot after it is gone.
            mutating func stop(_ irm: String, at date: Date, toldAfter delay: TimeInterval) {
                let km = km(at: date)
                knots = knots.filter { $0.date < date } + [Knot(date: date, km: km)]
                passings = passings.filter { $0.at <= date }
                shootings = shootings.filter { $0.arrival <= date }
                loops = loops.filter { $0.lowerBound <= date }
                out = Out(irm: irm, stop: date, told: date + delay)
            }
        }

        /// A shooting as it is fired: the five rounds of the magazine, then the spare rounds loaded by
        /// hand at the targets still standing, in a relay.
        fileprivate struct ShootingRun: Sendable {
            struct Shot: Sendable {
                let at: Date
                let hit: Bool
            }

            /// In the athlete's leg, from 1.
            let number: Int
            /// In the whole race, from 1.
            let raceNumber: Int
            let arrival: Date
            let shots: [Shot]
            let leave: Date
            var lane: Int?

            /// The targets standing once every round is fired.
            var penalties: Int { 5 - targets(after: shots.count).count { $0 } }

            /// The five targets after the first `count` rounds: the magazine's aim at each target in
            /// turn, from the left, a spare round at the first one still standing.
            func targets(after count: Int) -> [Bool] {
                var targets = Array(repeating: false, count: 5)
                for (index, shot) in shots.prefix(count).enumerated() where shot.hit {
                    if index < 5 {
                        targets[index] = true
                    } else if let standing = targets.firstIndex(of: false) {
                        targets[standing] = true
                    }
                }
                return targets
            }

            /// As the feed tells it at `date`: the rounds fired, the targets they hit, the misses so far
            /// until the athlete leaves, then the penalties.
            func state(at date: Date, spareRounds: Int) -> LiveRace.Shooting {
                let fired = shots.count { $0.at <= date }
                let targets = targets(after: fired)
                let done = leave <= date
                return LiveRace.Shooting(
                    lane: lane, shots: shots.prefix(fired).map(\.hit), targets: targets,
                    penalties: done ? 5 - targets.count { $0 } : (0..<min(fired, 5)).count { !targets[$0] },
                    spares: spareRounds > 0 ? max(0, fired - 5) : nil, done: done)
            }
        }

        /// Builds the runners of a race, the same on every run.
        fileprivate struct Maker {
            let start: Date
            let format: Format
            let category: RaceCategory
            let course: Course
            let points: [LiveRace.Point]
            /// A few more out of the race than any day's.
            var moreOuts = false

            mutating func runners(fieldSize: Int) -> [Runner] {
                var runners =
                    format == .relay
                    ? relayRunners(teams: max(fieldSize, 2)) : individualRunners(count: max(fieldSize, 2))
                assignLanes(&runners)
                return runners
            }

            // MARK: Individual formats

            /// One athlete per bib: the sample's ten, then fictional ones, each with their strength on
            /// skis and on the range.
            private func individualRunners(count: Int) -> [Runner] {
                let sample = SampleCircuits.athletes(of: category)
                let athletes = Array(
                    (sample + Self.fieldAthletes(of: category, count: max(0, count - sample.count))).prefix(count))
                // The sample's athletes the strongest; the others drawn, the same on every run.
                let strengths = athletes.indices.map { index in
                    index < sample.count ? 0.03 * Double(index) : 0.25 + 0.75 * Self.unit(index, 1)
                }
                let order: [Int]
                var starts: [Date]
                switch format {
                case .massStart:
                    // Bib 1 the best of the standings, everyone off together.
                    order = athletes.indices.sorted { strengths[$0] < strengths[$1] }
                    starts = order.map { _ in start }
                case .pursuit:
                    // In the order of the sprint, each behind the one before by the gap there.
                    order = athletes.indices.sorted {
                        strengths[$0] + 0.2 * Self.unit($0, 2) < strengths[$1] + 0.2 * Self.unit($1, 2)
                    }
                    starts = Self.startGaps(count: order.count).map { start + $0 }
                default:
                    // Thirty seconds apart, the strong ones spread through the field.
                    order = athletes.indices.sorted { Self.unit($0, 4) < Self.unit($1, 4) }
                    starts = order.indices.map { start + 30 * TimeInterval($0) }
                }
                var runners = order.enumerated().map { place, index in
                    Runner(
                        bib: String(place + 1), athlete: athletes[index], setOff: starts[place],
                        reportedStart: format == .massStart ? nil : starts[place], legEnd: "finish")
                }
                let forms = order.enumerated().map { place, index in
                    // The last starters of a pursuit, behind already, shoot and ski worst, some 9 to 10 %
                    // slower than the best on rolling terrain: the leader laps them.
                    let weak = format == .pursuit && place >= order.count - 2
                    return form(
                        index: index, leg: 1, strength: weak ? (category == .women ? 1.4 : 2) : strengths[index],
                        shooting: weak ? 0.55 : nil)
                }
                if course.timesFromFirstStart {
                    // Head to head, in packs; the one who doesn't start skis with none.
                    run(&runners, forms: forms, skipping: runners.count > 12 ? [11] : [])
                } else {
                    for place in runners.indices { run(&runners[place], form: forms[place]) }
                }
                // One athlete doesn't start, one gives up on the second lap.
                if runners.count > 12 {
                    // The start list tells it before the first start.
                    runners[11].stop(
                        "DNS", at: runners[11].setOff, toldAfter: start.timeIntervalSince(runners[11].setOff))
                }
                if runners.count > 7 {
                    let giveUp = runners.count > 17 ? 16 : 6
                    let km = (1 + 0.55) * course.lapKm
                    if let date = runners[giveUp].date(atKm: km) {
                        runners[giveUp].stop("DNF", at: date, toldAfter: 90)
                    }
                }
                // With more, one of the leading group gives up past the third shooting.
                if moreOuts, runners.count > 7, let date = runners[3].date(atKm: 3.45 * course.lapKm) {
                    runners[3].stop("DNF", at: date, toldAfter: 60)
                }
                if format == .pursuit { lap(&runners, teams: runners.indices.map { [$0] }) }
                return runners
            }

            // MARK: Relay

            /// Teams by bib, the strongest first, each of four legs: the first off together, each
            /// next one at the tag.
            private func relayRunners(teams: Int) -> [Runner] {
                let nations = [
                    "NOR", "FRA", "GER", "SWE", "ITA", "AUT", "SUI", "FIN", "CZE", "USA", "CAN", "SLO", "UKR", "POL",
                    "SVK", "EST", "LAT", "BUL", "KAZ", "JPN", "CHN", "BEL", "LTU", "ROU", "KOR",
                ]
                let sample = SampleCircuits.athletes(of: category)
                let count = min(teams, nations.count)
                // Each team's legs, a leg of every team at a time: those of a leg ski together, each
                // setting off at their team's tag.
                var table = Array(repeating: [Runner](), count: count)
                for leg in 1...course.legs {
                    var legRunners: [Runner] = []
                    var forms: [Form] = []
                    for team in 0..<count {
                        let nation = nations[team]
                        let own = sample.filter { $0.nation == nation }
                        // The weakest team, last, is lapped.
                        let weak = team == teams - 1 && teams > 4
                        let athlete =
                            leg - 1 < own.count
                            ? own[leg - 1]
                            : Self.relayAthlete(nation: nation, category: category, team: team, leg: leg)
                        legRunners.append(
                            Runner(
                                bib: "\(team + 1)-\(leg)", athlete: athlete,
                                setOff: table[team].last?.passings.last?.at ?? start, reportedStart: nil,
                                legEnd: leg < course.legs ? "L\(leg)-EX" : "finish"))
                        // The weakest, some 8 % slower than the best man and 13.5 % than the best woman.
                        let strength =
                            weak
                            ? (category == .women ? 1.8 : 1.5) : 0.04 * Double(team) + 0.3 * Self.unit(team, leg, 5)
                        forms.append(
                            form(index: team * 4 + leg, leg: leg, strength: strength, shooting: weak ? 0.6 : nil))
                    }
                    run(&legRunners, forms: forms)
                    for team in 0..<count { table[team].append(legRunners[team]) }
                }
                var runners = table.flatMap(\.self)
                let teamsRunners = (0..<count).map { team in (0..<course.legs).map { team * course.legs + $0 } }
                // With more, a team mid-field gives up on its second leg's second lap: the legs to come
                // never set off.
                if moreOuts, teamsRunners.count > 10,
                    let date = runners[teamsRunners[8][1]].date(atKm: 1.55 * course.lapKm)
                {
                    for index in teamsRunners[8].dropFirst() {
                        runners[index].stop("DNF", at: date, toldAfter: 90)
                    }
                }
                lap(&runners, teams: teamsRunners)
                return runners
            }

            // MARK: Skiing and shooting

            /// How a runner skis and shoots their leg, drawn once.
            struct Form {
                /// What their draws are made from.
                let index: Int
                let leg: Int
                /// 0 for the best, more for the others.
                let strength: Double
                /// Metres a second on rolling terrain, the pace `times(of:lap:pace:)` skis the terrain at.
                let speed: Double
                /// How much of that pace they have lost by the race's last lap, tiring as it goes on.
                let fade: Double
                /// The chance each round hits, prone and standing.
                let prone: Double
                let standing: Double
            }

            /// A runner's form; `accuracy` for every round when they shoot worse than any.
            private func form(index: Int, leg: Int, strength: Double, shooting accuracy: Double?) -> Form {
                let men = category != .women
                // Metres a second on rolling terrain: about 7.45 for the best man, 6.4 for the best
                // woman, so that over the course she skis some 12 % slower than he does, as the
                // World Cup's best women do (Luchsinger et al. 2018; Björklund and Laaksonen 2022);
                // over a whole lap, climbs and descents, some 7 % less.
                let speed =
                    (men ? 7.45 : 6.4) * (1 - Self.spread(of: format, category: category) * strength)
                    * (1 + 0.01 * (Self.unit(index, 6) - 0.5))
                // The weaker tire as the race goes on, the best quarter of the field not at all: by its
                // last lap the weakest man has lost some 5 % of his pace, the weakest woman 6 %. So the
                // last lap spreads a field as at the Games of 2010 to 2026, where the back third by the
                // order of the last range skis it some 25 to 40 s slower than the first third in a
                // sprint, 10 to 40 in a pursuit or a mass start, 20 to 50 in an individual. A mass
                // start's weakest woman, one of the best thirty, loses some 4.5 %: there the women's
                // back third skis the last lap only 21 to 29 s slower than the first. A pursuit's
                // sixty, the sprint's best, tire only from about half way down the field: its first
                // thirty by the last range ski the last lap within some 14 s of each other, back
                // third against first, its last ten some 30 to 35 s slower than its first ten. Those
                // set apart to be lapped, who shoot worse than any, keep their pace.
                let most = men ? 0.05 : format == .massStart ? 0.045 : 0.06
                let fresh = format == .pursuit ? (men ? 0.47 : 0.5) : 0.25
                let fade = accuracy == nil ? most * max(0, min(strength, 1) - fresh) / (1 - fresh) : 0
                // Some 85 % of rounds hit prone and 77 % standing, as in the World Cup's pursuits
                // and the Games' mass starts and pursuits of 2022 and 2026: about 3.7 misses a race,
                // half the field clean at the first shooting; a mass start's thirty, side by side on
                // the range, miss more standing (Heinrich et al. 2022), some 1.5 times a shooting.
                let crowded = format == .massStart ? 0.06 : 0
                // Where each skis alone, the better skiers shoot a little better: at the Games of 2010
                // to 2026 an individual's course times and misses go together by r = .07 to .43, a
                // sprint's by -.03 to .36, about .2 in both, and so the last lap follows the order of
                // the last range by r = .49 to .76. Head to head, shooting stays apart from skiing.
                // The individual's tie is a little looser, a miss costing a minute there: as tight as
                // the sprint's, this race's best skier also shoots clean and wins it by a minute and a
                // half or more, where the Games' individuals were won by 5.5 to 76 s.
                let tie: Double =
                    switch format {
                    case .individual: 0.06
                    case .sprint: 0.07
                    default: 0
                    }
                let skill = tie * (min(strength, 1) - 0.5)
                return Form(
                    index: index, leg: leg, strength: strength, speed: speed, fade: fade,
                    prone: accuracy ?? (0.9 - 0.1 * Self.unit(index, 7) - skill),
                    standing: accuracy ?? (0.84 - 0.14 * Self.unit(index, 8) - crowded - skill))
            }

            /// The runner's leg alone, from their set-off: each lap over the terrain at their own pace,
            /// part by part (`parts`), then the lap's end (`endLap`).
            private func run(_ runner: inout Runner, form: Form) {
                var clock = runner.setOff
                var penaltyTime = 0.0
                runner.knots = [Runner.Knot(date: clock, km: 0)]
                for lap in 1...course.lapsPerLeg {
                    for (number, seconds) in parts(form, lap: lap).enumerated() {
                        clock += seconds
                        runner.knots.append(Runner.Knot(date: clock, km: km(lap: lap, through: number)))
                    }
                    endLap(&runner, form: form, lap: lap, clock: &clock, penaltyTime: &penaltyTime)
                }
                runner.passings.append(Runner.Passing(point: runner.legEnd, at: clock, penaltyTime: penaltyTime))
            }

            /// Head to head, a leg skied by every runner of `runners` at once: each stretch of the lap,
            /// a climb or what lies between two, in packs (`packs`), each runner shooting on their own.
            /// Within a stretch, each skis its parts as they would alone, in the time their pack takes:
            /// slower up, faster down. Those `skipping` don't ski it.
            private func run(_ runners: inout [Runner], forms: [Form], skipping: Set<Int> = []) {
                let members = runners.indices.filter { !skipping.contains($0) }
                let stretches = SampleTerrain.loop(lapKm: course.lapKm).stretches(part: Self.partMetres)
                var clocks = runners.map(\.setOff)
                var penaltyTimes = Array(repeating: 0.0, count: runners.count)
                // The order they set off in, the grid's or the start list's, then at each stretch's end.
                var places = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($1, $0) })
                for index in members { runners[index].knots = [Runner.Knot(date: clocks[index], km: 0)] }
                for lap in 1...course.lapsPerLeg {
                    // Where each sets off on the lap, from 0 for the first to 1 for the last.
                    let order = members.sorted { clocks[$0] < clocks[$1] }
                    let standing = Dictionary(
                        uniqueKeysWithValues: order.enumerated().map {
                            ($1, Double($0) / Double(max(order.count - 1, 1)))
                        })
                    let alone = members.map { parts(forms[$0], lap: lap, place: standing[$0] ?? 0.5) }
                    for (number, stretch) in stretches.enumerated() {
                        let skiers = members.enumerated().map { skier, index in
                            Skier(
                                start: clocks[index], solo: alone[skier][stretch.parts].reduce(0, +),
                                form: forms[index], place: places[index] ?? 0)
                        }
                        let ends = packs(
                            skiers, lap: lap, stretch: number, climb: stretch.climb,
                            endsLap: number == stretches.count - 1)
                        for (skier, index) in members.enumerated() {
                            let scale = ends[skier].timeIntervalSince(clocks[index]) / skiers[skier].solo
                            var at = clocks[index]
                            for part in stretch.parts {
                                at += alone[skier][part] * scale
                                let date = part == stretch.parts.last ? ends[skier] : at
                                runners[index].knots.append(Runner.Knot(date: date, km: km(lap: lap, through: part)))
                            }
                            clocks[index] = ends[skier]
                        }
                        let ranked = members.indices.sorted {
                            (ends[$0], skiers[$0].place) < (ends[$1], skiers[$1].place)
                        }
                        for (place, skier) in ranked.enumerated() { places[members[skier]] = place }
                    }
                    for index in members {
                        endLap(
                            &runners[index], form: forms[index], lap: lap, clock: &clocks[index],
                            penaltyTime: &penaltyTimes[index])
                    }
                }
                for index in members {
                    runners[index].passings.append(
                        Runner.Passing(
                            point: runners[index].legEnd, at: clocks[index], penaltyTime: penaltyTimes[index]))
                }
            }

            /// How long each part of lap `lap` takes `form` alone, `partMetres` at a time over the
            /// terrain (`times(of:lap:pace:)`): a little slower each lap, the weaker slower still as the
            /// race goes on, and never quite the same on two. `place`, where they set off on the lap
            /// among those skiing it, from 0 for the first to 1 for the last.
            private func parts(_ form: Form, lap: Int, place: Double = 0.5) -> [TimeInterval] {
                // How far into the race the lap sets off, from 0 on the first to 1 on the last, the
                // fade telling most on the last laps: a relay's legs count as one race, its field
                // stringing out leg after leg, its first legs hardly tiring, its anchors most. A
                // pursuit's field holds the order it set off in until late, its weaker tiring on the
                // last laps only, so that its leader laps no more of them than at the Games.
                let laps = course.legs * course.lapsPerLeg
                let progress = Double((form.leg - 1) * course.lapsPerLeg + lap - 1) / Double(max(laps - 1, 1))
                let tiring: Double =
                    switch format {
                    case .pursuit: 4
                    case .relay: 3
                    default: 1.5
                    }
                // Head to head, the race's last lap is fought: some find more, others give in. In a
                // mass start, where all thirty race for the same places from the gun, it goes by the
                // last range: those it left ahead fight for them, the first some 1 % faster, those it
                // left behind give in, the last some 1 % slower. So the last lap follows the order of
                // the last range as at the Games, where the back third skis it 16 to 42 s slower than
                // the first and it reorders some 40 to 85 % of the field. A relay's anchors fight
                // hardest, each with the team's place to win or lose: at the Games of 2010 to 2022
                // their last lap followed the order of the last range by no more than r = .77.
                let fought = course.timesFromFirstStart && form.leg == course.legs && lap == course.lapsPerLeg
                let massStart = format == .massStart
                let fight: Double =
                    switch format {
                    case .massStart: 0.03
                    case .relay: 0.11
                    default: 0.06
                    }
                let pace =
                    form.speed * Self.lapFactor(lap, headToHead: course.timesFromFirstStart)
                    * (1 + 0.015 * (Self.unit(form.index, lap, 9) - 0.5))
                    * (1 - form.fade * pow(progress, tiring))
                    * (fought && massStart ? 1 + 0.02 * (0.5 - place) : 1)
                    * (fought ? 1 + fight * (Self.unit(form.index, form.leg, 31) - 0.5) : 1)
                return times(of: form.index, lap: lap, pace: pace).enumerated().map { number, seconds in
                    seconds / (1 + 0.03 * (Self.unit(form.index, lap, number, 10) - 0.5))
                }
            }

            /// From the start of the leg, at the end of part `number` of lap `lap`.
            private func km(lap: Int, through number: Int) -> Double {
                let lapMetres = course.lapKm * 1_000
                return (Double(lap - 1) + min(Double(number + 1) * Self.partMetres, lapMetres) / lapMetres)
                    * course.lapKm
            }

            /// The end of lap `lap`, reached at `clock`: its splits, then but on the last lap a shooting,
            /// its penalty loop, and the way out past it.
            private func endLap(
                _ runner: inout Runner, form: Form, lap: Int, clock: inout Date, penaltyTime: inout TimeInterval
            ) {
                let prefix = course.legs > 1 ? "L\(form.leg)-" : ""
                for number in course.splits.indices {
                    if let date = runner.date(atKm: course.splitKm(lap: lap, number: number + 1)) {
                        runner.passings.append(
                            Runner.Passing(point: "\(prefix)I\(lap).\(number + 1)", at: date, penaltyTime: penaltyTime))
                    }
                }
                guard lap <= course.positions.count else { return }
                let position = course.positions[lap - 1]
                let shots = fire(
                    index: form.index, number: lap, from: clock,
                    accuracy: position == .prone ? form.prone : form.standing, position: position)
                let km = Double(lap) * course.lapKm
                let shooting = ShootingRun(
                    number: lap, raceNumber: (form.leg - 1) * course.positions.count + lap, arrival: clock,
                    shots: shots, leave: leave(index: form.index, number: lap, after: shots.last?.at ?? clock))
                runner.shootings.append(shooting)
                runner.knots.append(Runner.Knot(date: shooting.leave, km: km))
                clock = shooting.leave
                if course.penaltyMinute {
                    penaltyTime += 60 * TimeInterval(shooting.penalties)
                } else if shooting.penalties > 0 {
                    // 150 m a loop, its turns slower than the flat: 22 to 25 s.
                    let loops = 150 * Double(shooting.penalties) / (form.speed * 0.88)
                    runner.loops.append(clock...(clock + loops))
                    clock += loops
                    runner.knots.append(Runner.Knot(date: clock, km: km))
                }
                runner.passings.append(
                    Runner.Passing(point: "\(prefix)ST\(lap)", at: clock, penaltyTime: penaltyTime))
            }

            // MARK: Packs

            /// A runner setting off on a stretch of the lap, for `packs`.
            struct Skier {
                let start: Date
                /// How long the stretch takes them alone.
                let solo: TimeInterval
                let form: Form
                /// Their place when the stretch before ended, which breaks a common start's ties.
                let place: Int
            }

            /// Stretch `number` of lap `lap` skied together, as packs do, a `climb` or not, `endsLap` or
            /// not. Whoever is within `packGap` of the one ahead skis in their pack, between two climbs
            /// within `catchGap`, at the pace its strongest sets, a little under their own while laps
            /// remain; those who can hold it in the others' shelter stay, the others drop off its back;
            /// a pack that comes up on another joins it. Within a pack places change, more on a climb,
            /// the strongest moving up; the last stretch before the finish is a sprint, which strings
            /// the pack out across the line. When each skier ends the stretch, in their order.
            private func packs(_ skiers: [Skier], lap: Int, stretch number: Int, climb: Bool, endsLap: Bool) -> [Date] {
                guard let leg = skiers.first?.form.leg else { return [] }
                let lastLap = lap == course.lapsPerLeg
                let sprint = lastLap && endsLap && leg == course.legs
                // Two or three abreast on a common start's first lap, in single file after.
                let tight = lap == 1 && leg == 1 && format != .pursuit
                let slack = lastLap ? 0 : Self.slack(of: format, lap: lap, climb: climb, commonStart: tight)
                // The time a skier saves in another's wheel: little on a climb, more where it is fast.
                let shelter = climb ? 0.015 : 0.06
                func draw(_ skier: Int, _ salt: Int) -> Double {
                    Self.unit(skiers[skier].form.index, leg, lap, number, salt)
                }
                func spacing(_ skier: Int) -> TimeInterval {
                    // Into the range in single file.
                    !tight
                        ? 0.3 + 0.4 * draw(skier, 21)
                        : endsLap ? 0.2 + 0.3 * draw(skier, 21) : 0.15 + 0.3 * draw(skier, 21)
                }
                let order = skiers.indices.sorted {
                    (skiers[$0].start, skiers[$0].place) < (skiers[$1].start, skiers[$1].place)
                }
                var packs: [[Int]] = []
                for skier in order {
                    if let last = packs.last?.last,
                        skiers[skier].start.timeIntervalSince(skiers[last].start)
                            <= (climb ? Self.packGap : Self.catchGap)
                    {
                        packs[packs.count - 1].append(skier)
                    } else {
                        packs.append([skier])
                    }
                }
                var ends = skiers.map(\.start)
                // The back of the pack ahead at the stretch's end.
                var tail: Date?
                for pack in packs {
                    let fastest = pack.map { skiers[$0].solo }.min() ?? 0
                    let pace = pack.count > 1 ? fastest * (1 + slack) : fastest
                    let holding = pack.filter { skiers[$0].solo * (1 - shelter) <= pace }
                    let dropped = pack.filter { skiers[$0].solo * (1 - shelter) > pace }
                    let ordered: [Int]
                    if sprint {
                        // The strongest, and the freshest, first across the line.
                        let keys = holding.map { skiers[$0].form.strength + 0.4 * draw($0, 22) }
                        ordered = holding.indices.sorted { keys[$0] < keys[$1] }.map { holding[$0] }
                    } else {
                        // Each a place or two up or down, the strongest working forward, on a climb too:
                        // the terrain already sets the climbers apart there. A common start's first
                        // metres jostled.
                        let jitter = tight && number == 0 ? 6 : climb ? 2.2 : 1
                        let push = lastLap ? 30.0 : 15
                        let keys = holding.enumerated().map { place, skier in
                            Double(place) + jitter * (draw(skier, 23) - 0.5) + push * (skiers[skier].solo / fastest - 1)
                        }
                        ordered = holding.indices.sorted { keys[$0] < keys[$1] }.map { holding[$0] }
                    }
                    var at = (pack.first.map { skiers[$0].start } ?? .distantPast) + pace
                    if let tail, at < tail + 0.3 {
                        // Up to the pack ahead: on its back.
                        at = tail + 0.3 + 0.3 * draw(pack[0], 24)
                    }
                    for (place, skier) in ordered.enumerated() {
                        if place > 0 { at += spacing(skier) + (sprint ? 2.5 * draw(skier, 25) : 0) }
                        // A gap to the one ahead closes over a few stretches, not at once.
                        at = max(at, skiers[skier].start + pace * 0.97)
                        ends[skier] = at
                    }
                    tail = at
                    var last = at
                    let alone = dropped.map { skiers[$0].start + skiers[$0].solo * (1 - shelter / 2) }
                    for index in alone.indices.sorted(by: { alone[$0] < alone[$1] }) {
                        last = max(alone[index], last + spacing(dropped[index]))
                        ends[dropped[index]] = last
                    }
                }
                return ends
            }

            /// Within this of the one ahead, a skier is in their wheel: their pack's.
            static let packGap: TimeInterval = 2

            /// Between two climbs, within this of the one ahead, a skier catches their wheel: dropped on
            /// a climb by a few seconds, they close the gap where it is fast, in the pack's shelter.
            static let catchGap: TimeInterval = 3

            /// How much slower than the strongest can a pack skis while laps remain, by format: a
            /// mass start's waits for the range, until the race is on past the second shooting; a
            /// relay's first leg strings out as the Games' do, its 20th team some 90 s behind at the
            /// exchange; a pursuit's chases. On a `commonStart`'s first climbs, as slow as most of
            /// the field can climb: nobody attacks so early, and a climb sets the climbers further
            /// apart than any flat.
            static func slack(of format: Format, lap: Int, climb: Bool, commonStart: Bool) -> Double {
                if commonStart, climb { return format == .massStart ? 0.12 : 0.05 }
                return switch format {
                case .massStart: lap == 1 ? 0.035 : lap == 2 ? 0.025 : 0.01
                case .relay: lap == 1 ? 0.02 : 0.01
                default: 0.025
                }
            }

            /// How much slower on rolling terrain than the best the weakest of the field skis, which a
            /// climb nearly doubles: a mass start's thirty are the best, the closest, a pursuit's
            /// sixty the sprint's best, a relay's men closer than a sprint's whole field. The best
            /// men ski closer than the best women: in the World Cup's pursuits, the 10th and the 20th
            /// fastest of the first thirty on the course lose some 1.7 and 2.7 % to the fastest man,
            /// 3.3 and 5.2 % to the fastest woman (the data of Luchsinger et al. 2020). The women's
            /// relays are the furthest apart: at the Games of 2010 to 2022 their anchors' last laps
            /// spread some 17 to 21 s about their mean, the men's 10 to 24 s, the fight on that lap
            /// (`parts`) as much as the teams' strength: the lap follows the order of the last range
            /// by r = .56 to .77 only.
            static func spread(of format: Format, category: RaceCategory) -> Double {
                let women = category == .women
                return switch format {
                case .massStart: women ? 0.045 : 0.03
                case .relay: women ? 0.075 : 0.055
                case .pursuit: women ? 0.07 : 0.045
                default: 0.07
                }
            }

            /// When the athlete leaves the range after their last round: up, the rifle on the back, and
            /// skiing out to the range's exit.
            private func leave(index: Int, number: Int, after last: Date) -> Date {
                last + (category == .women ? 9 : 8.5) + 2 * (Self.unit(index, number, 11) - 0.5)
            }

            /// Each lap's pace against the first's: a little slower each lap; head to head the first
            /// faster still, the field rushing for its place.
            static func lapFactor(_ lap: Int, headToHead: Bool) -> Double {
                (1 - 0.008 * Double(lap - 1)) * (headToHead && lap == 1 ? 1.015 : 1)
            }

            /// A pursuit's start list: each behind the first by their gap in the sprint, to the
            /// nearest second, as the start list rounds it, so that a few start together. As in the
            /// sprints of the 2022 and 2026 Games, the first ten finish some 8 s apart on average,
            /// a few nearly together and one or two some 20 s apart; then some 2 s apart: the 10th
            /// some 70 s behind, the 30th some 115, the 60th some 170.
            static func startGaps(count: Int) -> [TimeInterval] {
                // The gaps from one to the next, by stretch of the list: an exponential law's draws,
                // scaled so that the stretch spans what it does on average.
                let stretches: [(places: Range<Int>, mean: TimeInterval)] = [
                    (0..<9, 8), (9..<29, 2.15), (29..<max(count, 29), 1.9),
                ]
                var steps: [TimeInterval] = []
                for stretch in stretches where stretch.places.lowerBound < count - 1 {
                    let places = stretch.places.clamped(to: 0..<(count - 1))
                    let draws = places.map { -log(max(unit($0, 3), 1e-9)) }
                    let scale = stretch.mean * Double(draws.count) / max(draws.reduce(0, +), 1e-9)
                    steps += draws.map { $0 * scale }
                }
                var gap = 0.0
                return (0..<count).map { place in
                    defer { if place < steps.count { gap += steps[place] } }
                    return gap.rounded()
                }
            }

            /// The rounds of a shooting from the arrival on the range: the first once the athlete has
            /// settled on the mat, then one every few seconds; in a relay, each spare round loaded by
            /// hand while a target stands. Clean, some 28 s on the mat for a man and 32 for a woman
            /// (realbiathlon.com), some 39 and 44 s from the arrival to the way out: the IBU's range
            /// time, some 48 and 53 s in the World Cup's pursuits, less the metres into the range
            /// that the lap already skis. Each athlete their own rhythm, each shooting a few seconds
            /// either way, so that over four shootings the 10th of the first thirty spends some 17 s
            /// more on the range than the quickest, the 20th some 25, as there (the data of
            /// Luchsinger et al. 2020).
            private func fire(
                index: Int, number: Int, from arrival: Date, accuracy: Double, position: Course.Position
            ) -> [ShootingRun.Shot] {
                let women = category == .women
                // The athlete's rhythm, and this shooting's: a standard normal law's draws.
                let rhythm = Self.gaussian(Self.unit(index, 16), Self.unit(index, 28))
                let moment = Self.gaussian(Self.unit(index, number, 12), Self.unit(index, number, 29))
                let settle = (position == .prone ? 14 : 12) + (women ? 1.5 : 0) + rhythm + 2.8 * moment
                var at = arrival + max(settle, 6)
                var shots: [ShootingRun.Shot] = []
                var standing = 5
                for shot in 0..<(5 + course.spareRounds) {
                    guard shot < 5 || standing > 0 else { break }
                    // Loading a spare round by hand takes a few seconds.
                    if shot >= 5 { at += 5 + 2 * Self.unit(index, number, shot, 13) }
                    let hit = Self.unit(index, number, shot, 14) < accuracy
                    if hit { standing -= 1 }
                    shots.append(ShootingRun.Shot(at: at, hit: hit))
                    at += max(
                        (women ? 4.8 : 4.1) + 0.3 * rhythm + 0.4 * (Self.unit(index, number, shot, 15) - 0.5), 2.2)
                }
                return shots
            }

            /// Each shooting's lanes: the first shooting of a mass start or a relay's first leg by bib,
            /// every other in the order of arrival, from lane 1.
            private func assignLanes(_ runners: inout [Runner]) {
                let shootings = course.legs * course.positions.count
                for number in 1...shootings {
                    var arrivals: [(runner: Int, shooting: Int, arrival: Date)] = []
                    for (runnerIndex, runner) in runners.enumerated() {
                        for (shootingIndex, shooting) in runner.shootings.enumerated()
                        where shooting.raceNumber == number {
                            arrivals.append((runnerIndex, shootingIndex, shooting.arrival))
                        }
                    }
                    let byBib = number == 1 && (format == .massStart || format == .relay)
                    arrivals.sort { $0.arrival < $1.arrival }
                    for (order, arrival) in arrivals.enumerated() {
                        let bib = Int(runners[arrival.runner].bib.prefix { $0 != "-" }) ?? order + 1
                        runners[arrival.runner].shootings[arrival.shooting].lane = (byBib ? bib - 1 : order) % 30 + 1
                    }
                }
            }

            /// Those the leader laps leave the race, LAP, as in a pursuit or a relay: those the leader
            /// overtakes before finishing, a whole lap ahead, as the IBU's rules have it (9.2.3 and
            /// 9.2.4.1.1), out of it as soon as the leader comes within 100 m of them, often at the
            /// range. Those a lap behind only while the leader shoots, or as the leader finishes, finish
            /// too: at the Games, a pursuit's last finish some 390 to 580 s behind, and the leader laps
            /// three at most. `teams` are the runners of each team, by leg, or each athlete alone.
            private func lap(_ runners: inout [Runner], teams: [[Int]]) {
                func along(_ team: [Int], at date: Date) -> Double {
                    for (leg, index) in team.enumerated().reversed() where date >= runners[index].setOff {
                        return Double(leg) * course.legKm + runners[index].km(at: date)
                    }
                    return 0
                }
                let finishes = teams.map { team in
                    team.last.flatMap { runners[$0].passings.last { $0.point == "finish" }?.at } ?? .distantFuture
                }
                guard let leader = finishes.indices.min(by: { finishes[$0] < finishes[$1] }) else { return }
                for (number, team) in teams.enumerated() where number != leader {
                    // Every 5 s until the leader finishes.
                    let dates = stride(from: start + 5, to: finishes[leader] + 5, by: 5)
                    func gap(at date: Date) -> Double { along(teams[leader], at: date) - along(team, at: date) }
                    guard dates.contains(where: { gap(at: $0) > course.lapKm }),
                        let date = dates.first(where: { gap(at: $0) >= course.lapKm - 0.1 })
                    else { continue }
                    // The legs already relayed keep their race; the one under way and those to come leave it.
                    for index in team
                    where runners[index].out == nil
                        && runners[index].passings.last?.at ?? .distantFuture > date
                    {
                        runners[index].stop("LAP", at: date, toldAfter: 20)
                    }
                }
            }

            // MARK: Names and draws

            /// Fictional athletes past the sample's ten, for a field the size of a World Cup's.
            static func fieldAthletes(of category: RaceCategory, count: Int) -> [SampleCircuits.Athlete] {
                let nations = ["NOR", "FRA", "GER", "SWE", "ITA", "AUT", "SUI", "FIN", "CZE", "USA", "CAN", "SLO"]
                return (0..<count).map { index in
                    let nation = nations[index % nations.count]
                    return SampleCircuits.Athlete(
                        id: "BT\(nation)\(category.rawValue)\(String(format: "%02d", index + 11))",
                        givenName: given(category)[index % 10], familyName: families[index % families.count],
                        nation: nation, category: category)
                }
            }

            /// A relay leg of a nation the sample has no athlete of, or too few.
            static func relayAthlete(nation: String, category: RaceCategory, team: Int, leg: Int)
                -> SampleCircuits.Athlete
            {
                SampleCircuits.Athlete(
                    id: "BT\(nation)\(category.rawValue)R\(leg)", givenName: given(category)[(team + leg * 3) % 10],
                    familyName: families[(team * 4 + leg * 7) % families.count], nation: nation, category: category)
            }

            private static let families = [
                "SKOGLUND", "DUMONT", "WEBER", "NYSTROM", "ROSSETTI", "HAUGEN", "LEBLANC", "KELLER", "LINDGREN",
                "MARINI", "BAKKEN", "GIRARD", "HOFFMANN", "EKBERG", "CONTI", "SOLBERG", "FAURE", "ZIMMER", "HOLM",
                "BIANCHI", "VIK", "ROUX", "LANG", "SANDBERG", "GALLO", "MOEN", "PERRIN", "BRAUN", "DAHL", "FERRARO",
                "KOVAC", "NOVAK", "TAMM", "BERZINS", "PETROV", "SATO", "WANG", "MAES", "JONAITIS", "POPA", "KIM",
            ]

            private static func given(_ category: RaceCategory) -> [String] {
                category == .women
                    ? ["Ingrid", "Chloé", "Lena", "Elsa", "Giulia", "Marit", "Léa", "Anna", "Maja", "Sara"]
                    : ["Erik", "Louis", "Jonas", "Nils", "Marco", "Sindre", "Paul", "Felix", "Oskar", "Luca"]
            }

            /// A standard normal law's draw from two draws from 0 to 1.
            static func gaussian(_ first: Double, _ second: Double) -> Double {
                (-2 * log(max(first, 1e-12))).squareRoot() * cos(2 * .pi * second)
            }

            /// A draw from 0 to 1, the same for the same numbers on every run.
            static func unit(_ numbers: Int...) -> Double {
                var state: UInt64 = 0x9E37_79B9_7F4A_7C15 ^ (SampleRaceRun.seed &* 0x5851_F42D_4C95_7F2D)
                for number in numbers { state = mix(state ^ UInt64(bitPattern: Int64(number))) }
                return Double(state >> 11) / Double(UInt64(1) << 53)
            }

            /// SplitMix64's finaliser.
            private static func mix(_ value: UInt64) -> UInt64 {
                var z = value &+ 0x9E37_79B9_7F4A_7C15
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return z ^ (z >> 31)
            }
        }
    }

    // MARK: - Terrain

    extension SampleRaceRun.Maker {
        /// The metres of a lap each of the parts `times(of:lap:pace:)` times runs.
        static let partMetres = 25.0

        /// How long runner `index` takes over each `partMetres` of lap `lap`, alone, at `pace`: what
        /// they hold on rolling terrain, slower on a climb, faster on a descent, never quite the same
        /// from one lap or one athlete to the next. The flat itself goes 12 % faster than `pace`,
        /// some 8.3 m/s for the best man, so that a lap averages some 6.9, climbs some 5 and
        /// descents some 10, as GNSS measured them in a World Cup sprint (Luchsinger et al. 2019).
        func times(of index: Int, lap: Int, pace: Double) -> [TimeInterval] {
            let terrain = SampleTerrain.loop(lapKm: course.lapKm)
            var skier = skier(index)
            // Climbs tire some more than others, lap after lap.
            skier.climbing *= 1 - 0.03 * Double(lap - 1) * Self.unit(index, 22)
            let lastLap = lap == course.lapsPerLeg
            let phase = 2 * Double.pi * Self.unit(index, lap, 21)
            let span = 500 + 400 * Self.unit(index, lap, 23)
            // Alone, harder on some parts than others, never the same from one lap to the next; head
            // to head, the pack sets the effort.
            let swing = course.timesFromFirstStart ? 0 : 0.05
            let effort = { (metre: Double) -> Double in
                // A sprint home on the last lap.
                (1 + swing * sin(2 * .pi * metre / span + phase))
                    * (lastLap && terrain.lapMetres - metre < 400 ? 1.08 : 1)
            }
            return terrain.times(
                of: skier, flatSpeed: 1.12 * pace,
                lap: SampleTerrain.Lap(
                    startSpeed: lap == 1 ? 0 : 3.5, effort: effort, range: lap <= course.positions.count),
                segment: Self.partMetres)
        }

        /// How runner `index` skis whatever the lap: their weight, how much harder they push on a
        /// climb, how they tuck and corner on a descent, the same on every run.
        func skier(_ index: Int) -> SampleSkier {
            let men = category != .women
            return SampleSkier(
                mass: (men ? 75 : 61) + (men ? 10 : 8) * (Self.unit(index, 24) - 0.5) + 3.5,
                climbing: 0.25 + 0.1 * Self.unit(index, 25), tuck: 0.22 + 0.1 * Self.unit(index, 26),
                cornering: 11.5 + 2.5 * Self.unit(index, 27))
        }
    }
#endif
