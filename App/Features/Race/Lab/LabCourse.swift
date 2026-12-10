#if DEBUG
    import BiathlonKit
    import Foundation

    /// The course as the design lab draws it: laps of the same length, a range at the end of each
    /// lap but the last, its penalty loop just after; in a relay, each of the four legs on it again.
    /// The format tells what the live feed doesn't: the laps, the positions, the spare rounds, and
    /// whether race times count from the first start.
    struct LabCourse: Equatable {
        let format: SampleRaceRun.Format
        /// Four in a relay, one otherwise.
        let legs: Int
        /// The laps of a leg.
        let laps: Int
        let lapKm: Double
        /// Each shooting of a leg, prone or standing.
        let positions: [SampleRaceRun.Course.Position]
        /// Three in a relay, none otherwise.
        let spareRounds: Int
        /// A minute for each miss, as in the individual, rather than a penalty loop.
        let penaltyMinute: Bool
        /// Whether race times count from the first start rather than from each athlete's own.
        let timesFromFirstStart: Bool
        /// The first start.
        let start: Date
        /// A penalty loop of 150 m, as the IBU rules have it.
        static let penaltyLoopKm = 0.15
        /// What a miss costs on the penalty loop, about.
        static let penaltyLoopTime: TimeInterval = 23
        /// From the arrival on the range to the way out, about.
        static let rangeTime: TimeInterval = 30

        init(run: SampleRaceRun) {
            format = run.format
            legs = run.course.legs
            laps = run.course.lapsPerLeg
            lapKm = run.course.lapKm
            positions = run.course.positions
            spareRounds = run.course.spareRounds
            penaltyMinute = run.course.penaltyMinute
            timesFromFirstStart = run.course.timesFromFirstStart
            start = run.start
        }

        /// The length of a leg: the whole race's but in a relay.
        var totalKm: Double { Double(laps) * lapKm }
        var isRelay: Bool { legs > 1 }
        var shootingsPerLeg: Int { positions.count }

        /// Where the range of shooting `number` of a leg is, from 1.
        func rangeKm(_ number: Int) -> Double { Double(number) * lapKm }

        /// The lap at `km` of a leg, from 1.
        func lap(at km: Double) -> Int { min(laps, Int(km / lapKm) + 1) }

        /// Prone or standing, shooting `number` of a leg, from 1.
        func position(ofShooting number: Int) -> SampleRaceRun.Course.Position {
            positions[(number - 1) % positions.count]
        }

        /// An athlete's leg: a relay leg's bib ends with it, "3-2".
        func leg(of athlete: LiveRace.Athlete) -> Int {
            isRelay ? athlete.bib.split(separator: "-").last.flatMap { Int($0) } ?? 1 : 1
        }

        /// A relay team's bib, "3" for the leg "3-2".
        func team(of athlete: LiveRace.Athlete) -> String {
            String(athlete.bib.prefix { $0 != "-" })
        }

        /// A shooting point's number in its leg, from 1.
        func shootingNumber(of point: LiveRace.Point, in race: LiveRace) -> Int {
            (race.number(of: point) - 1) % shootingsPerLeg + 1
        }

        /// Where a timing point is, from the start of its leg.
        func km(of point: LiveRace.Point, in race: LiveRace) -> Double {
            switch point.kind {
            case .split: point.km ?? 0
            case .shooting: rangeKm(shootingNumber(of: point, in: race))
            case .finish: totalKm
            }
        }

        /// The points of leg `leg`, in order: all of them but in a relay.
        func points(ofLeg leg: Int, in race: LiveRace) -> [LiveRace.Point] {
            race.points.filter { ($0.leg ?? 1) == leg }
        }

        /// Every place leg `leg` times or stops the athletes, in order: its splits, ranges and end.
        func checkpoints(in race: LiveRace, leg: Int = 1) -> [Double] {
            points(ofLeg: leg, in: race).map { km(of: $0, in: race) }
        }

        /// Whether `point` ends its leg: the finish, or in a relay the exchange.
        func endsLeg(_ point: LiveRace.Point, in race: LiveRace) -> Bool {
            point.kind == .finish || point == points(ofLeg: point.leg ?? 1, in: race).last
        }

        /// When the athlete passed `passing`: the feed's race time counts from the first start or
        /// their own, an individual's penalty minutes included, which the athlete didn't ski.
        func date(of passing: LiveRace.Passing, by athlete: LiveRace.Athlete, in race: LiveRace) -> Date? {
            guard let origin = timesFromFirstStart ? start : athlete.start else { return nil }
            var seconds = passing.time.seconds
            if penaltyMinute, let point = race.points.first(where: { $0.id == passing.point }) {
                let shot =
                    race.points.prefix { $0 != point }.count { $0.kind == .shooting }
                    + (point.kind == .shooting ? 1 : 0)
                seconds -=
                    60 * TimeInterval(athlete.shootings.prefix(shot).filter(\.done).reduce(0) { $0 + $1.penalties })
            }
            return origin + seconds
        }

        /// When the athlete sets off: their own start, the first one, or in a relay the tag, `nil`
        /// for a relay leg until then.
        func setOff(of athlete: LiveRace.Athlete, in race: LiveRace) -> Date? {
            let leg = leg(of: athlete)
            guard leg > 1 else { return athlete.start ?? (timesFromFirstStart ? start : nil) }
            guard let before = race.athletes.first(where: { $0.bib == "\(team(of: athlete))-\(leg - 1)" }),
                let exchange = points(ofLeg: leg - 1, in: race).last,
                let passing = before.passing(at: exchange)
            else { return nil }
            return date(of: passing, by: before, in: race)
        }
    }

    /// Where an athlete is at a date: what they are doing, how far along their leg, and whether that
    /// is estimated from their pace since their last passing rather than timed.
    struct LabPosition: Equatable {
        enum State: Equatable {
            /// Before their start, or in a relay before the tag.
            case waiting
            case course
            /// On the range, at shooting `number` of their leg, from 1.
            case range(number: Int)
            /// On the penalty loop, with `laps` to run.
            case penaltyLoop(laps: Int)
            /// Past the finish, or in a relay past the exchange.
            case finished
            /// Out of the race: DNF, DNS, LAP…
            case out
        }

        let state: State
        /// From the start of the leg.
        let km: Double
        /// Whether `km` comes from the athlete's pace rather than from a timing point or the range.
        let estimated: Bool
        /// The relay leg, from 1: 1 outside a relay.
        var leg = 1
    }

    extension LabCourse {
        /// Where `athlete` is at `date`: at their last timing point, on the range or penalty loop, or
        /// past their last point at their pace so far, never past the next point they will be timed at.
        func position(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabPosition {
            let leg = leg(of: athlete)
            let passings = athlete.passings.compactMap { passing in
                race.points.first { $0.id == passing.point }.flatMap { point in
                    self.date(of: passing, by: athlete, in: race).map {
                        (point: point, km: km(of: point, in: race), at: $0)
                    }
                }
            }
            if athlete.irm != nil {
                return LabPosition(state: .out, km: passings.last?.km ?? 0, estimated: false, leg: leg)
            }
            guard let setOff = setOff(of: athlete, in: race), date >= setOff else {
                return LabPosition(state: .waiting, km: 0, estimated: false, leg: leg)
            }
            if let shooting = athlete.shootings.last, !shooting.done {
                return LabPosition(
                    state: .range(number: athlete.shootings.count), km: rangeKm(athlete.shootings.count),
                    estimated: false, leg: leg)
            }
            if let last = passings.last, endsLeg(last.point, in: race) {
                return LabPosition(state: .finished, km: totalKm, estimated: false, leg: leg)
            }
            // Off the range, not yet past its way out: on the penalty loop, or about to leave.
            if let shooting = athlete.shootings.last,
                athlete.shootings.count > passings.count(where: { $0.point.kind == .shooting })
            {
                let km = rangeKm(athlete.shootings.count)
                let state: LabPosition.State =
                    !penaltyMinute && shooting.penalties > 0 ? .penaltyLoop(laps: shooting.penalties) : .course
                return LabPosition(state: state, km: km, estimated: true, leg: leg)
            }
            let fromKm = passings.last?.km ?? 0
            let fromDate = passings.last?.at ?? setOff
            // The pace on the course so far: the time since the set-off but the range and the penalty loops.
            let stops = athlete.shootings.filter(\.done).reduce(0.0) {
                $0 + Self.rangeTime + (penaltyMinute ? 0 : Self.penaltyLoopTime * TimeInterval($1.penalties))
            }
            let courseTime = fromDate.timeIntervalSince(setOff) - stops
            let metresPerSecond = fromKm > 0 && courseTime > 60 ? fromKm * 1_000 / courseTime : 6.6
            let next = checkpoints(in: race, leg: leg).filter { $0 > fromKm + 0.001 }.min() ?? totalKm
            let km = min(fromKm + metresPerSecond * date.timeIntervalSince(fromDate) / 1_000, next - 0.01)
            return LabPosition(state: .course, km: max(fromKm, km), estimated: true, leg: leg)
        }
    }

    extension Duration {
        /// In seconds, with their fraction.
        var seconds: TimeInterval {
            TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
        }
    }
#endif
