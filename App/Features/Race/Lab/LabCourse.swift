#if DEBUG
    import BiathlonKit
    import Foundation

    /// The course as the design lab draws it: laps of the same length, a range at the end of each
    /// lap but the last, its penalty loop just after. The live feed gives the km of its splits only,
    /// so a lap is the distance between the splits of two laps in a row.
    struct LabCourse: Equatable {
        let laps: Int
        let lapKm: Double
        /// A penalty loop of 150 m, as the IBU rules have it.
        static let penaltyLoopKm = 0.15
        /// What a miss costs on the penalty loop, as the sample runs it.
        static let penaltyLoopTime: TimeInterval = 25
        /// From the arrival on the range to the way out, as the sample runs it.
        static let rangeTime: TimeInterval = 30

        var totalKm: Double { Double(laps) * lapKm }

        init(race: LiveRace) {
            laps = race.points.count { $0.kind == .shooting } + 1
            let splits = race.points.filter { $0.kind == .split }.compactMap(\.km)
            let perLap = max(1, splits.count / laps)
            lapKm = splits.count > perLap ? splits[perLap] - splits[0] : 3.3
        }

        /// Where the range of shooting `number` is, from 1.
        func rangeKm(_ number: Int) -> Double { Double(number) * lapKm }

        /// The lap at `km`, from 1.
        func lap(at km: Double) -> Int { min(laps, Int(km / lapKm) + 1) }

        /// Where a timing point is.
        func km(of point: LiveRace.Point, in race: LiveRace) -> Double {
            switch point.kind {
            case .split: point.km ?? 0
            case .shooting: rangeKm(race.number(of: point))
            case .finish: totalKm
            }
        }

        /// Every place the race times or stops the athletes, in order: its splits, ranges and finish.
        func checkpoints(in race: LiveRace) -> [Double] {
            race.points.map { km(of: $0, in: race) }
        }
    }

    /// Where an athlete is at a date: what they are doing, how far along the course, and whether that
    /// is estimated from their pace since their last passing rather than timed.
    struct LabPosition: Equatable {
        enum State: Equatable {
            /// Before their start.
            case waiting
            case course
            /// On the range, at shooting `number` from 1.
            case range(number: Int)
            /// On the penalty loop, with `laps` to run.
            case penaltyLoop(laps: Int)
            case finished
            /// Out of the race: DNF, DSQ, LAP…
            case out
        }

        let state: State
        /// From the start.
        let km: Double
        /// Whether `km` comes from the athlete's pace rather than from a timing point or the range.
        let estimated: Bool
    }

    extension LabCourse {
        /// Where `athlete` is at `date`: at their last timing point, on the range or penalty loop, or
        /// past their last point at their pace so far, never past the next point they will be timed at.
        func position(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabPosition {
            let passings = athlete.passings.compactMap { passing in
                race.points.first { $0.id == passing.point }.map { point in
                    (point: point, km: km(of: point, in: race), at: (athlete.start ?? date) + passing.time.seconds)
                }
            }
            if athlete.irm != nil {
                return LabPosition(state: .out, km: passings.last?.km ?? 0, estimated: false)
            }
            guard let start = athlete.start, date >= start else {
                return LabPosition(state: .waiting, km: 0, estimated: false)
            }
            if let shooting = athlete.shootings.last, !shooting.done {
                return LabPosition(
                    state: .range(number: athlete.shootings.count), km: rangeKm(athlete.shootings.count),
                    estimated: false)
            }
            var fromKm = 0.0
            var fromDate = start
            if let last = passings.last {
                if last.point.kind == .finish { return LabPosition(state: .finished, km: totalKm, estimated: false) }
                fromKm = last.km
                fromDate = last.at
                if last.point.kind == .shooting {
                    let number = race.number(of: last.point)
                    let penalties =
                        athlete.shootings.indices.contains(number - 1)
                        ? athlete.shootings[number - 1].penalties : 0
                    let loopEnd = last.at + Self.penaltyLoopTime * TimeInterval(penalties)
                    if date < loopEnd {
                        return LabPosition(state: .penaltyLoop(laps: penalties), km: fromKm, estimated: true)
                    }
                    fromDate = loopEnd
                }
            }
            // The pace on the course so far: the time since the start but the range and the penalty loops.
            let stops = athlete.shootings.filter(\.done).reduce(0.0) {
                $0 + Self.rangeTime + Self.penaltyLoopTime * TimeInterval($1.penalties)
            }
            let courseTime = fromDate.timeIntervalSince(start) - stops
            let metresPerSecond = fromKm > 0 && courseTime > 60 ? fromKm * 1_000 / courseTime : 6.6
            let next = checkpoints(in: race).filter { $0 > fromKm + 0.001 }.min() ?? totalKm
            let km = min(fromKm + metresPerSecond * date.timeIntervalSince(fromDate) / 1_000, next - 0.01)
            return LabPosition(state: .course, km: max(fromKm, km), estimated: true)
        }
    }

    extension Duration {
        /// In seconds, with their fraction.
        var seconds: TimeInterval {
            TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
        }
    }
#endif
