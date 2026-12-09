#if DEBUG
    import Foundation

    extension LiveRaceSource {
        /// The race `IBUClient.sample(now:liveRace: true)` has live, run from its start, 20 minutes
        /// before `now`, so that the live screens show shot by shot on any day: a connection gets the
        /// race as it is, then each second's changes. The race runs `speed` times faster than real
        /// time from `now` on, its clock and `updatedAt` as well, to see it to the finish in a few
        /// minutes. Any other race has nothing to tell, as on the server. `speed` must be positive.
        public static func sample(now: Date, speed: Double = 1) -> LiveRaceSource {
            let live = SampleCircuits(now: now, liveRace: true).liveRace.map { SampleLiveRace($0) }
            let clock: @Sendable () -> Date = { now + Date.now.timeIntervalSince(now) * speed }
            // A second of the race at each change, whatever its speed, from a millisecond to 100 s
            // apart, which a `Duration` holds.
            let tick = Duration.seconds(min(max(1 / speed, 0.001), 100))
            return LiveRaceSource { raceID in
                AsyncThrowingStream { continuation in
                    guard let live, live.id == raceID else {
                        continuation.yield(.race(LiveRace()))
                        return
                    }
                    let task = Task {
                        var race = live.race(at: clock())
                        continuation.yield(.race(race))
                        while (try? await Task.sleep(for: tick)) != nil {
                            let next = live.race(at: clock())
                            let changed = zip(next.athletes, race.athletes).filter { $0 != $1 }.map(\.0)
                            if !changed.isEmpty, let updatedAt = next.updatedAt {
                                continuation.yield(.athletes(changed, updatedAt: updatedAt))
                            }
                            race = next
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        }
    }

    /// A race of the sample from `start` to its last finish, at any date, for the live screen's design
    /// lab: run as `--sample-live` runs its race, with the sample's ten athletes, then fictional ones
    /// up to `fieldSize`.
    public struct SampleRaceRun: Sendable {
        public let start: Date
        /// When the last athlete finishes.
        public let end: Date
        /// When the first athlete reaches each range, in order.
        public let rangeOpenings: [Date]
        private let live: SampleLiveRace

        public init(start: Date, kind: RaceKind = .menSprint, fieldSize: Int = 10) {
            let event = SampleCircuits.Event(
                season: .containing(start), circuit: .worldCup, code: "SWRLCP02", place: "Lac-Blanc",
                nation: "FRA", start: start)
            live = SampleLiveRace(
                SampleCircuits.Race(event: event, kind: kind, start: start, isOver: false, isLive: true),
                fieldSize: fieldSize)
            self.start = start
            end = live.end
            rangeOpenings = live.rangeOpenings
        }

        /// The race as it is at `date`.
        public func race(at date: Date) -> LiveRace { live.race(at: date) }
    }

    /// The sample's live race as it is run, the same on every run: its athletes start 20 seconds
    /// apart, in the order of the standings, for laps of 4 km timed halfway, each athlete a little
    /// slower than the one before; five shots at each shooting, one every four seconds, 30 seconds on
    /// the range and 25 seconds of penalty loop for each miss. Ten athletes leave the range empty at
    /// times: these figures keep someone on it as the sample starts, and for the minute after.
    struct SampleLiveRace: Sendable {
        let id: String
        let start: Date
        let shootings: Int
        let athletes: [SampleCircuits.Athlete]

        /// The sample's ten athletes of the race's category, then fictional ones up to `fieldSize`.
        init(_ race: SampleCircuits.Race, fieldSize: Int = 10) {
            id = race.id
            start = race.start
            shootings = race.shootings
            let sample = SampleCircuits.athletes(of: race.category)
            athletes = Array(
                (sample + Self.fieldAthletes(of: race.category, count: max(0, fieldSize - sample.count)))
                    .prefix(fieldSize))
        }

        /// When the last athlete finishes.
        var end: Date {
            athletes.indices.compactMap { run(of: $0).passings.last?.at }.max() ?? start
        }

        /// When the first athlete reaches each range, in order.
        var rangeOpenings: [Date] {
            (0..<shootings).map { number in
                athletes.indices.map { run(of: $0).shootings[number].arrival }.min() ?? start
            }
        }

        /// Fictional athletes past the sample's ten, for a field the size of a World Cup's.
        static func fieldAthletes(of category: RaceCategory, count: Int) -> [SampleCircuits.Athlete] {
            let families = [
                "SKOGLUND", "DUMONT", "WEBER", "NYSTROM", "ROSSETTI", "HAUGEN", "LEBLANC", "KELLER", "LINDGREN",
                "MARINI", "BAKKEN", "GIRARD", "HOFFMANN", "EKBERG", "CONTI", "SOLBERG", "FAURE", "ZIMMER", "HOLM",
                "BIANCHI", "VIK", "ROUX", "LANG", "SANDBERG", "GALLO", "MOEN", "PERRIN", "BRAUN", "DAHL", "FERRARO",
            ]
            let given =
                category == .men
                ? ["Erik", "Louis", "Jonas", "Nils", "Marco", "Sindre", "Paul", "Felix", "Oskar", "Luca"]
                : ["Ingrid", "Chloé", "Lena", "Elsa", "Giulia", "Marit", "Léa", "Anna", "Maja", "Sara"]
            let nations = ["NOR", "FRA", "GER", "SWE", "ITA", "AUT", "SUI", "FIN", "CZE", "USA", "CAN", "SLO"]
            return (0..<count).map { index in
                let nation = nations[index % nations.count]
                return SampleCircuits.Athlete(
                    id: "BT\(nation)\(category.rawValue)\(String(format: "%02d", index + 11))",
                    givenName: given[index % given.count], familyName: families[index % families.count],
                    nation: nation, category: category)
            }
        }

        static let rangeTime: TimeInterval = 30
        static let penaltyLoop: TimeInterval = 25

        /// When a shot is fired, after the athlete reaches the range.
        static func shotTime(_ shot: Int) -> TimeInterval { 8 + 4 * TimeInterval(shot) }

        /// A split in each lap, the way out of each shooting, then the finish.
        var points: [LiveRace.Point] {
            (1...shootings + 1).flatMap { lap in
                [LiveRace.Point(id: "I\(lap)", kind: .split, km: Double(lap - 1) * 4 + 2)]
                    + (lap <= shootings ? [LiveRace.Point(id: "ST\(lap)", kind: .shooting)] : [])
            } + [LiveRace.Point(id: "finish", kind: .finish)]
        }

        /// The race as it is at `date`.
        func race(at date: Date) -> LiveRace {
            let runs = athletes.indices.map(run(of:))
            // Each point's race times so far, fastest first, which rank its passings.
            var times: [String: [Int64]] = [:]
            for run in runs {
                for passing in run.passings where passing.at <= date {
                    times[passing.point, default: []].append(run.milliseconds(to: passing.at))
                }
            }
            for point in times.keys { times[point]?.sort() }
            let athletes = zip(athletes, runs).enumerated().map { index, pair in
                let (athlete, run) = pair
                return LiveRace.Athlete(
                    bib: String(index + 1), athleteID: athlete.id, name: athlete.name, shortName: athlete.shortName,
                    nation: athlete.nation, start: run.start,
                    passings: run.passings.filter { $0.at <= date }.map { passing in
                        let time = run.milliseconds(to: passing.at)
                        let fastest = times[passing.point] ?? [time]
                        return LiveRace.Passing(
                            point: passing.point, time: .milliseconds(time),
                            rank: (fastest.firstIndex(of: time) ?? 0) + 1, behind: .milliseconds(time - fastest[0]))
                    },
                    shootings: run.shootings.filter { $0.arrival <= date }.map { shooting in
                        let fired = shooting.hits.indices.filter { shooting.arrival + Self.shotTime($0) <= date }
                        let targets = shooting.hits.indices.map { fired.contains($0) && shooting.hits[$0] }
                        return LiveRace.Shooting(
                            lane: index + 1, shots: fired.map { shooting.hits[$0] }, targets: targets,
                            penalties: targets.count { !$0 }, done: shooting.arrival + Self.rangeTime <= date)
                    })
            }
            return LiveRace(points: points, athletes: athletes, updatedAt: date)
        }

        /// One athlete's race: when they pass each point, and when they reach each range, with the shots that hit.
        private struct Run {
            let start: Date
            var passings: [(point: String, at: Date)] = []
            var shootings: [(arrival: Date, hits: [Bool])] = []

            func milliseconds(to date: Date) -> Int64 {
                Int64((date.timeIntervalSince(start) * 1_000).rounded())
            }
        }

        private func run(of index: Int) -> Run {
            var run = Run(start: start + 20 * TimeInterval(index))
            // Not a whole second apart, so that no two athletes tie.
            let lap = 9 * 60 + 45 + 1.3 * TimeInterval(index)
            var clock = run.start
            for number in 1...shootings + 1 {
                run.passings.append(("I\(number)", clock + lap / 2))
                clock += lap
                guard number <= shootings else { break }
                // About one miss in eleven shots, different for each athlete and shooting.
                let hits = (0..<5).map { shot in (7 * index + 3 * number + 5 * shot) % 11 != 0 }
                run.shootings.append((clock, hits))
                run.passings.append(("ST\(number)", clock + Self.rangeTime))
                clock += Self.rangeTime + Self.penaltyLoop * TimeInterval(hits.count { !$0 })
            }
            run.passings.append(("finish", clock))
            return run
        }
    }
#endif
