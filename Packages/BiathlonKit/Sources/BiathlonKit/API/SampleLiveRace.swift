#if DEBUG
    import Foundation

    extension LiveRaceSource {
        /// The race `IBUClient.sample(now:liveRace: true)` has live, run from its start, 20 minutes
        /// before `now`, so that the live screens show shot by shot on any day: a connection gets the
        /// race as it is, then each second's changes. The race runs `speed` times faster than real
        /// time from `now` on, its clock and `updatedAt` as well, to see it to the finish in a few
        /// minutes. Any other race has nothing to tell, as on the server. `speed` must be positive.
        /// `start` as `SampleCircuits` has it: one at a time, or head to head.
        public static func sample(now: Date, speed: Double = 1, start: RaceFormat.Start = .interval) -> LiveRaceSource {
            let live = SampleCircuits(now: now, liveRace: true, start: start).liveRace.map(SampleLiveRace.init)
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

    extension StoredRaceSource {
        /// The races of `IBUClient.sample(now:)`'s calendar as the server keeps them once run, without
        /// the server: each race begun by `now`, as far as it went, run as `SampleLiveRace` runs it, a
        /// pursuit or a mass start head to head. Any other race, `nil`, as on the server; so is a race of
        /// a season before the one before `now`'s, as from before the server kept any.
        public static func sample(now: Date) -> StoredRaceSource {
            let circuits = SampleCircuits(now: now)
            return StoredRaceSource { raceID in circuits.keptRace(id: raceID) }
        }
    }

    extension SampleCircuits {
        /// The race of `id` as the server keeps it, once begun by `now`, as far as it went: run as
        /// `SampleLiveRace` runs it, head to head as its format has it. Only this season's and the last
        /// one's: an older race shows a screen without a replay.
        func keptRace(id: String) -> LiveRace? {
            guard var race = race(id: id), race.start <= now, race.event.season >= SeasonID.containing(now).previous
            else { return nil }
            race.headToHead = race.raceFormat.map { $0.start != .interval } ?? false
            let run = SampleLiveRace(race)
            return run.race(at: min(run.end, now), kept: true)
        }
    }

    /// The sample's live race as it is run, the same on every run. One at a time, its athletes start
    /// 20 seconds apart, in the order of the standings, for as many laps, as long, as its calendar
    /// entry's format has them, 4 km failing it, timed halfway, each athlete a little slower than the
    /// one before but the ninth, 20 seconds a lap faster, who comes from afar to the head of the
    /// standings at the points held; five shots at each shooting, one every four seconds, 30 seconds on
    /// the range and 25 seconds of penalty loop for each miss. Ten athletes leave the range empty at
    /// times: these figures keep someone on it as the sample starts, and for the minute after. Head to
    /// head, the race runs as its calendar entry's format has it (`headToHead`).
    struct SampleLiveRace: Sendable {
        let id: String
        let start: Date
        let shootings: Int
        let athletes: [SampleCircuits.Athlete]
        /// A split in each lap, the way out of each shooting, then the finish.
        let points: [LiveRace.Point]
        /// Whether race times count from the first start, as head to head, rather than from each
        /// athlete's own: the live feed then gives no start.
        let headToHead: Bool
        private let runs: [Run]

        init(_ race: SampleCircuits.Race) {
            let athletes = SampleCircuits.athletes(of: race.category)
            id = race.id
            start = race.start
            self.athletes = athletes
            if race.headToHead, let format = race.raceFormat, let lapKm = format.lapKm {
                headToHead = true
                shootings = format.positions.count
                points = Self.points(of: format, lapKm: lapKm)
                runs = Self.headToHead(
                    format, lapKm: lapKm, start: race.start, women: race.category == .women, count: athletes.count)
            } else {
                headToHead = false
                shootings = race.shootings
                // The laps and where they are as the format has them, and the ranges after the laps
                // the track has each bib shoot after (`TrackCourse`): a mass start 60's six laps, its
                // first range after the second for the sample's bibs, 1 to 30. A split past the lap's
                // end, or a finish a lap short, would place the athletes on a course that isn't the
                // race's.
                let course = race.raceFormat.flatMap(TrackCourse.init(format:))
                let lapKm = course?.lapKm ?? 4
                let laps = course?.laps ?? race.shootings + 1
                func rangeLaps(bib: Int) -> [Int] {
                    course?.rangeLaps(bib: String(bib)) ?? Array(1...race.shootings)
                }
                let fieldRangeLaps = rangeLaps(bib: 1)
                points =
                    (1...laps).flatMap { lap in
                        [LiveRace.Point(id: "I\(lap)", kind: .split, km: (Double(lap) - 0.5) * lapKm)]
                            + fieldRangeLaps.indices.filter { fieldRangeLaps[$0] == lap }.map {
                                LiveRace.Point(id: "ST\($0 + 1)", kind: .shooting)
                            }
                    } + [LiveRace.Point(id: "finish", kind: .finish)]
                runs = athletes.indices.map {
                    Self.run(of: $0, start: race.start, laps: laps, rangeLaps: rangeLaps(bib: $0 + 1))
                }
            }
        }

        static let rangeTime: TimeInterval = 30
        static let penaltyLoop: TimeInterval = 25

        /// When a shot is fired, after the athlete reaches the range.
        static func shotTime(_ shot: Int) -> TimeInterval { 8 + 4 * TimeInterval(shot) }

        /// When the race last changes: the last finish, or the last athlete told out of the race.
        var end: Date {
            runs.flatMap { run in
                run.passings.map(\.at) + run.shootings.map(\.leave) + [run.out?.told].compactMap(\.self)
            }.max() ?? start
        }

        /// The race as it is at `date`. `kept`, as the server keeps it, tells what the IBU's live feed
        /// tells and the server adds: when each athlete reached each range and left it, and when the
        /// server first knew them out of the race (`outAt`).
        func race(at date: Date, kept: Bool = false) -> LiveRace {
            // Each point's race times so far, fastest first, which rank its passings.
            var times: [String: [Int64]] = [:]
            for run in runs {
                for passing in run.passings where passing.at <= date {
                    times[passing.point, default: []].append(milliseconds(of: run, to: passing.at))
                }
            }
            for point in times.keys { times[point]?.sort() }
            /// To the millisecond, as the server tells a date.
            func told(_ date: Date) -> Date { Date(millisecondsSince1970: date.millisecondsSince1970) }
            let athletes = zip(athletes, runs).enumerated().map { index, pair in
                let (athlete, run) = pair
                return LiveRace.Athlete(
                    bib: String(index + 1), athleteID: athlete.id, name: athlete.name, shortName: athlete.shortName,
                    nation: athlete.nation, start: headToHead ? nil : run.start,
                    irm: run.out.flatMap { $0.told <= date ? $0.irm : nil },
                    outAt: run.out.flatMap { kept && $0.told <= date ? told($0.told) : nil },
                    passings: run.passings.filter { $0.at <= date }.map { passing in
                        let time = milliseconds(of: run, to: passing.at)
                        let fastest = times[passing.point] ?? [time]
                        return LiveRace.Passing(
                            point: passing.point, time: .milliseconds(time),
                            rank: (fastest.firstIndex(of: time) ?? 0) + 1, behind: .milliseconds(time - fastest[0]))
                    },
                    shootings: run.shootings.filter { $0.arrival <= date }.map { shooting in
                        let fired = shooting.shots.filter { $0.at <= date }.map { $0.hit }
                        let targets = shooting.shots.map { $0.at <= date && $0.hit }
                        let done = shooting.leave <= date
                        return LiveRace.Shooting(
                            lane: shooting.lane, shots: fired, targets: targets, penalties: targets.count { !$0 },
                            done: done, arrival: kept ? told(shooting.arrival) : nil,
                            departure: kept && done ? told(shooting.leave) : nil)
                    })
            }
            return LiveRace(points: points, athletes: athletes, updatedAt: date)
        }

        private func milliseconds(of run: Run, to date: Date) -> Int64 {
            Int64((date.timeIntervalSince(headToHead ? start : run.start) * 1_000).rounded())
        }

        /// One athlete's race: when they pass each point, their shootings, and when the feed tells
        /// them out of the race.
        private struct Run: Sendable {
            let start: Date
            var passings: [(point: String, at: Date)] = []
            var shootings: [Shooting] = []
            var out: (irm: String, told: Date)?

            /// Out of the race at `date`, or from the range's entrance if they are shooting then: what
            /// they would have passed or shot after it is gone.
            mutating func stop(_ irm: String, at date: Date, toldAfter delay: TimeInterval) {
                let stop = shootings.first { $0.arrival <= date && date < $0.leave }?.arrival ?? date
                passings.removeAll { $0.at > stop }
                shootings.removeAll { $0.arrival >= stop }
                out = (irm, date + delay)
            }
        }

        /// When the athlete reaches the range, fires each shot, and leaves the range.
        private struct Shooting: Sendable {
            let arrival: Date
            let lane: Int
            let shots: [(at: Date, hit: Bool)]
            let leave: Date
        }

        /// `laps` of the course, shooting after each of `rangeLaps`.
        private static func run(of index: Int, start: Date, laps: Int, rangeLaps: [Int]) -> Run {
            var run = Run(start: start + 20 * TimeInterval(index))
            // Not a whole second apart, so that no two athletes tie. The ninth, faster, lands first at the
            // points from a row far below.
            let lap = 9 * 60 + 45 + 1.3 * TimeInterval(index) - (index == 8 ? 20 : 0)
            var clock = run.start
            for lapNumber in 1...laps {
                run.passings.append(("I\(lapNumber)", clock + lap / 2))
                clock += lap
                guard let range = rangeLaps.firstIndex(of: lapNumber) else { continue }
                let number = range + 1
                // About one miss in eleven shots, different for each athlete and shooting.
                let hits = (0..<5).map { shot in (7 * index + 3 * number + 5 * shot) % 11 != 0 }
                let shots = hits.enumerated().map { (at: clock + shotTime($0), hit: $1) }
                run.shootings.append(Shooting(arrival: clock, lane: index + 1, shots: shots, leave: clock + rangeTime))
                run.passings.append(("ST\(number)", clock + rangeTime))
                clock += rangeTime + penaltyLoop * TimeInterval(hits.count { !$0 })
            }
            run.passings.append(("finish", clock))
            return run
        }
    }

    // MARK: - Head to head

    extension SampleLiveRace {
        /// A split halfway round each lap, the way out of each shooting, then the finish, each at its
        /// distance from the start, as the live feed gives it.
        private static func points(of format: RaceFormat, lapKm: Double) -> [LiveRace.Point] {
            let ranges = format.rangeLaps()
            let laps = format.laps.first ?? 1
            return (1...laps).flatMap { lap in
                [LiveRace.Point(id: "I\(lap)", kind: .split, km: (Double(lap) - 0.5) * lapKm)]
                    + ranges.indices.filter { ranges[$0] == lap }.map {
                        LiveRace.Point(id: "ST\($0 + 1)", kind: .shooting, km: Double(lap) * lapKm)
                    }
            } + [LiveRace.Point(id: "finish", kind: .finish, km: Double(laps) * lapKm)]
        }

        /// Everyone off together, or in a pursuit by the gaps of the sprint, the sample's last far
        /// behind. Some 6.9 m/s over a lap for the best man, 6.1 for the best woman, each place down
        /// the standings 0.4 % slower; each half lap in packs (`packs`). At each range the first shot
        /// some 15 s after the arrival, then one every 4.1 s, 4.8 for a woman, the way out 8.5 s after
        /// the last; some 85 % of shots hit prone and 77 % standing, as in the World Cup, and each
        /// miss costs a 150 m loop, which reshuffles the packs. Bib 7 gives up on the fourth lap, DNF.
        /// In a pursuit the leader laps bib 10, slower still and missing half their shots: out of the
        /// race as the leader comes up, LAP, as the rules have it.
        private static func headToHead(
            _ format: RaceFormat, lapKm: Double, start: Date, women: Bool, count: Int
        ) -> [Run] {
            let speed = women ? 6.1 : 6.9
            let shotGap = women ? 4.8 : 4.1
            let lapped = format.start == .pursuit ? count - 1 : nil
            let pace = (0..<count).map { $0 == lapped ? 1.15 : 1 + 0.004 * Double($0) }
            // A pursuit's start list rounds the gaps to the second: a few start together.
            var runs = (0..<count).map { index in
                let gap = (0..<index).reduce(0) { $0 + 9 * draw($1, 1) } + (index == lapped ? 150 : 0)
                return Run(start: start + (format.start == .pursuit ? gap.rounded() : 0))
            }
            var clocks = runs.map(\.start)
            let ranges = format.rangeLaps()
            for lap in 1...(format.laps.first ?? 1) {
                for half in 0..<2 {
                    let solo = (0..<count).map { index in
                        lapKm * 500 / speed * pace[index] * (1 + 0.03 * (draw(index, lap, half, 2) - 0.5))
                    }
                    clocks = packs(clocks, solo: solo) { draw($0, lap, half, 3) }
                    for index in runs.indices where half == 0 {
                        runs[index].passings.append(("I\(lap)", clocks[index]))
                    }
                }
                guard let number = ranges.firstIndex(of: lap) else { continue }
                let prone = format.positions[number] == .prone
                // Lanes in the order of arrival.
                for (lane, index) in clocks.indices.sorted(by: { clocks[$0] < clocks[$1] }).enumerated() {
                    let accuracy = index == lapped ? 0.5 : prone ? 0.85 : 0.77
                    let first = clocks[index] + 13.5 + 3 * draw(index, number, 4)
                    let shots = (0..<5).map { shot in
                        (at: first + shotGap * Double(shot), hit: draw(index, number, shot, 5) < accuracy)
                    }
                    let leave = first + shotGap * 4 + 8.5
                    runs[index].shootings.append(
                        Shooting(arrival: clocks[index], lane: lane + 1, shots: shots, leave: leave))
                    // 150 m a loop, its turns slower than the course.
                    clocks[index] = leave + 150 / (0.88 * speed) * Double(shots.count { !$0.hit })
                    runs[index].passings.append(("ST\(number + 1)", clocks[index]))
                }
            }
            for index in runs.indices { runs[index].passings.append(("finish", clocks[index])) }
            // Bib 7 gives up past the third shooting, before the fourth lap's split.
            if count > 6 {
                let (from, to) = (runs[6].passings[5].at, runs[6].passings[6].at)
                runs[6].stop("DNF", at: from + to.timeIntervalSince(from) / 2, toldAfter: 60)
            }
            // Bib 10 is caught as the leader passes a point before they pass the one a lap back: two
            // points a lap, a split, then a shooting or the finish.
            if let lapped, let leader = clocks.indices.min(by: { clocks[$0] < clocks[$1] }) {
                let aLapApart = zip(runs[leader].passings.dropFirst(2), runs[lapped].passings)
                if let caught = aLapApart.first(where: { $0.at < $1.at }) {
                    runs[lapped].stop("LAP", at: caught.0.at, toldAfter: 20)
                }
            }
            return runs
        }

        /// When each skier ends a stretch they set off on at `entries`, which takes them `solo` alone:
        /// whoever sets off within 3 s of the one ahead skis in their pack, at the pace of its
        /// strongest, half a second or so behind the one ahead, closing at most 3 % of a gap; whoever
        /// can't hold that pace in the others' shelter, 4 % of theirs, drops off its back and skis
        /// alone. `spacing`, a draw from 0 to 1 for each skier.
        private static func packs(_ entries: [Date], solo: [TimeInterval], spacing: (Int) -> Double) -> [Date] {
            var packs: [[Int]] = []
            for skier in entries.indices.sorted(by: { (entries[$0], $0) < (entries[$1], $1) }) {
                if let last = packs.last?.last, entries[skier].timeIntervalSince(entries[last]) <= 3 {
                    packs[packs.count - 1].append(skier)
                } else {
                    packs.append([skier])
                }
            }
            var ends = entries
            for pack in packs {
                let pace = pack.map { solo[$0] }.min() ?? 0
                var end: Date?
                for skier in pack {
                    guard solo[skier] * 0.96 <= pace else {
                        ends[skier] = entries[skier] + solo[skier]
                        continue
                    }
                    let next =
                        end.map { max($0 + 0.4 + 0.5 * spacing(skier), entries[skier] + 0.97 * pace) }
                        ?? entries[skier] + pace
                    ends[skier] = next
                    end = next
                }
            }
            return ends
        }

        /// A draw from 0 to 1, the same for the same numbers on every run: SplitMix64's finaliser.
        private static func draw(_ numbers: Int...) -> Double {
            var state: UInt64 = 0x5EED
            for number in numbers {
                state = (state ^ UInt64(bitPattern: Int64(number))) &+ 0x9E37_79B9_7F4A_7C15
                state = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
                state = (state ^ (state >> 27)) &* 0x94D0_49BB_1331_11EB
                state ^= state >> 31
            }
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
    }
#endif
