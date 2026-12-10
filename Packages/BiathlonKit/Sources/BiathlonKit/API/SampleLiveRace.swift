#if DEBUG
    import Foundation

    extension LiveRaceSource {
        /// The race `IBUClient.sample(now:liveRace: true)` has live, run from its start, 20 minutes
        /// before `now`, so that the live screens show shot by shot on any day: a connection gets the
        /// race as it is, then each second's changes. The race runs `speed` times faster than real
        /// time from `now` on, its clock and `updatedAt` as well, to see it to the finish in a few
        /// minutes. Any other race has nothing to tell, as on the server. `speed` must be positive.
        public static func sample(now: Date, speed: Double = 1) -> LiveRaceSource {
            let live = SampleCircuits(now: now, liveRace: true).liveRace.map(SampleLiveRace.init)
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

        init(_ race: SampleCircuits.Race) {
            id = race.id
            start = race.start
            shootings = race.shootings
            athletes = SampleCircuits.athletes(of: race.category)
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
