#if DEBUG
    import BiathlonKit
    import Foundation

    /// How a mockup of the track places a dot between two timing points: the variants of the
    /// « Piste fluide » family, each set against where the sample says the athletes really are.
    enum LabEstimation: String, CaseIterable, Sendable {
        /// The athlete's average pace since their set-off, from their last passing, stopped 10 m
        /// before the next point: `LabCourse.position(of:in:at:)`, as the other track mockups have it.
        case pace
        /// How long the athletes who already skied the stretch took, scaled by this athlete's pace
        /// relative to theirs on the last stretches, stopped 10 m before the next point; each
        /// correction blended in over a few seconds rather than snapped to.
        case field
        /// As `field`, slowing as the dot nears a point the athlete isn't timed at yet, so that it
        /// never quite reaches it, and telling when the athlete is overdue there.
        case approach
        /// In a replay, where every passing is known: from one passing to the next, at the speed
        /// the stretches before and after give at each end.
        case replay
    }

    /// Where a dot goes at a date, and how far the lab trusts it.
    struct LabEstimate: Equatable {
        var position: LabPosition
        /// Timed a moment ago, or held where the race knows the athlete is: on the range, at the start.
        var timed: Bool
        /// From 1 at a timing point down to 0 once the athlete is due at the next one: the dot's fill.
        var certainty: Double
        /// Past the date the athlete was due at the next point, which hasn't timed them yet.
        var overdue = false
    }

    extension LabCourse {
        /// How long a shooting kept the athlete off the course, from the arrival on the range to the
        /// way out: the range, a few seconds for each spare round, the penalty loops. An estimate:
        /// the feed tells neither the arrival on the range nor the way off it.
        func stop(at shooting: LiveRace.Shooting) -> TimeInterval {
            Self.rangeTime + 8 * TimeInterval(shooting.spares ?? 0)
                + (penaltyMinute ? 0 : Self.penaltyLoopTime * TimeInterval(shooting.penalties))
        }
    }

    /// The race's passings as dates along a leg, as the estimators read them: for each athlete, or
    /// relay leg, when they set off and passed each point of their leg, and how long they skied
    /// each stretch, from a point to the next.
    struct LabTimeline {
        struct Run {
            let leg: Int
            /// Their own start, the first one, or in a relay the tag; `nil` until then.
            let setOff: Date?
            /// When they passed each point of their leg, in order, as far as they went.
            let passed: [Date]
            /// For each stretch passed, on the course alone: the range and the penalty loops before
            /// a shooting's way out taken off, as `LabCourse.stop(at:)` estimates them.
            let skied: [TimeInterval]

            /// The points of their leg the athlete had passed by `cutoff`.
            func passedCount(by cutoff: Date) -> Int {
                var count = passed.count
                while count > 0, passed[count - 1] > cutoff { count -= 1 }
                return count
            }
        }

        /// Where each point of a leg is, from its start: stretch `k` ends at point `k`.
        let checkpoints: [Double]
        /// For each point of a leg, its shooting's number in the leg when it is a shooting's way out.
        let shootings: [Int?]
        /// For each stretch, the same stretch of the course a lap earlier, if any.
        let lapBefore: [Int?]
        let runs: [Run]
        let index: [String: Int]
        /// For each stretch, who skied it and when they finished it, by date.
        let finishers: [[(date: Date, run: Int)]]

        init(race: LiveRace, course: LabCourse) {
            let points = course.points(ofLeg: 1, in: race)
            checkpoints = points.map { course.km(of: $0, in: race) }
            shootings = points.map { $0.kind == .shooting ? course.shootingNumber(of: $0, in: race) : nil }
            let checkpoints = checkpoints
            lapBefore = checkpoints.indices.map { stretch in
                let from = stretch > 0 ? checkpoints[stretch - 1] : 0
                return (0..<stretch).last { earlier in
                    let shift = checkpoints[stretch] - checkpoints[earlier]
                    let laps = (shift / course.lapKm).rounded()
                    return laps >= 1 && abs(shift - laps * course.lapKm) < 0.005
                        && abs((earlier > 0 ? checkpoints[earlier - 1] : 0) + shift - from) < 0.005
                }
            }
            // Each point's place in its leg, by id.
            var place: [String: Int] = [:]
            for leg in 1...course.legs {
                for (index, point) in course.points(ofLeg: leg, in: race).enumerated() { place[point.id] = index }
            }
            var runs: [Run] = []
            var index: [String: Int] = [:]
            var finishers = Array(repeating: [(date: Date, run: Int)](), count: checkpoints.count)
            for athlete in race.athletes {
                let setOff = course.setOff(of: athlete, in: race)
                var passed: [Date] = []
                var skied: [TimeInterval] = []
                for passing in athlete.passings {
                    guard let setOff, place[passing.point] == passed.count, passed.count < checkpoints.count,
                        let date = course.date(of: passing, by: athlete, in: race)
                    else { break }
                    let stretch = passed.count
                    let from = passed.last ?? setOff
                    let stop =
                        shootings[stretch].flatMap { number in
                            athlete.shootings.indices.contains(number - 1)
                                ? course.stop(at: athlete.shootings[number - 1]) : nil
                        } ?? 0
                    let time = date.timeIntervalSince(from)
                    skied.append(max(time - stop, 0.3 * time, 1))
                    passed.append(date)
                    finishers[stretch].append((date, runs.count))
                }
                index[athlete.bib] = runs.count
                runs.append(Run(leg: course.leg(of: athlete), setOff: setOff, passed: passed, skied: skied))
            }
            self.runs = runs
            self.index = index
            self.finishers = finishers.map { $0.sorted { $0.date < $1.date } }
        }
    }

    /// What an estimator knows of an athlete at a cutoff: not off yet, through their leg, or on a
    /// stretch, from where and when it began, with how long they should take to ski it.
    enum LabPlan: Equatable {
        struct Stretch: Equatable {
            /// The point the stretch ends at, in the leg.
            let index: Int
            let from: Date
            let fromKm: Double
            let toKm: Double
            /// On the course, to the next point, or to the range for a shooting's way out.
            let skiing: TimeInterval
            /// The shooting the stretch ends at, its number in the leg.
            let shooting: Int?

            /// Metres a second, on average.
            var speed: Double { (toKm - fromKm) * 1_000 / skiing }

            /// Where the athlete is at `date`: on a line at their predicted speed, stopped `hold`
            /// metres before the next point; or, `eased`, slowing within `LabEstimator.easing` of it
            /// so that they never quite reach it.
            func km(at date: Date, eased: Bool, hold: Double = 10) -> Double {
                let length = (toKm - fromKm) * 1_000
                let left = length * (1 - date.timeIntervalSince(from) / skiing)
                let shown: Double
                if eased {
                    let reach = min(LabEstimator.easing, length / 3)
                    shown = left >= reach ? left : reach * exp(left / reach - 1)
                } else {
                    shown = max(left, min(hold, length / 2))
                }
                return max(fromKm, toKm - min(shown, length) / 1_000)
            }
        }

        case waiting
        case stretch(Stretch)
        case done

        var stretch: Stretch? {
            if case .stretch(let stretch) = self { stretch } else { nil }
        }
    }

    /// Where each athlete is at a date, by `method`, from the race alone: the estimates before each
    /// recent passing are worked out again from the race rather than remembered, so that a seek in a
    /// replay lands where playing would have.
    final class LabEstimator {
        let method: LabEstimation
        let course: LabCourse
        /// The finished race's, for `.replay`: every passing.
        private let full: LabTimeline?
        private var timeline: LabTimeline?
        private var timelineDate: Date?
        private var plans: [PlanKey: LabPlan] = [:]

        private struct PlanKey: Hashable {
            let run: Int
            let second: Int
        }

        /// How far before the next point an eased dot slows down, in metres.
        nonisolated static let easing = 45.0
        /// The shortest a correction is blended in over, in seconds.
        nonisolated static let blendMin: TimeInterval = 2
        /// How much faster or slower than the athlete a dot may move while it blends a correction
        /// in, as a share of their speed: never backwards.
        nonisolated static let catchUp = 0.7
        /// How far back the corrections still blending in are looked for, in seconds: the longest
        /// a blend takes.
        nonisolated static let window = 15
        /// The stretches before this one the athlete's pace is compared on.
        nonisolated static let recentStretches = 3
        /// The athletes who skied the stretch last that an estimate is taken from.
        nonisolated static let references = 8
        /// Metres a second when nobody has skied the stretch yet, as `LabCourse` assumes.
        nonisolated static let defaultSpeed = 6.6

        /// `finished`, the race once over, for `.replay`.
        init(method: LabEstimation, course: LabCourse, finished: LiveRace? = nil) {
            self.method = method
            self.course = course
            full = finished.map { LabTimeline(race: $0, course: course) }
        }

        /// Where `athlete` is at `date`, in `race`: the race as the feed tells it at `date`, to the second.
        func estimate(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabEstimate {
            if method == .pace { return paceEstimate(of: athlete, in: race, at: date) }
            let timeline = timeline(of: race)
            let leg = course.leg(of: athlete)
            func held(_ state: LabPosition.State, km: Double, timed: Bool = true) -> LabEstimate {
                LabEstimate(
                    position: LabPosition(state: state, km: km, estimated: !timed, leg: leg), timed: timed,
                    certainty: 1)
            }
            guard let runIndex = timeline.index[athlete.bib] else { return held(.waiting, km: 0) }
            let run = timeline.runs[runIndex]
            if athlete.irm != nil {
                return held(.out, km: run.passed.isEmpty ? 0 : timeline.checkpoints[run.passed.count - 1])
            }
            guard let setOff = run.setOff, date >= setOff else { return held(.waiting, km: 0) }
            if let shooting = athlete.shootings.last, !shooting.done {
                return held(.range(number: athlete.shootings.count), km: course.rangeKm(athlete.shootings.count))
            }
            let done = run.passed.count == timeline.checkpoints.count
            // Off the range, not yet past its way out: on the penalty loop, or about to leave.
            let ways = timeline.shootings.prefix(run.passed.count).count { $0 != nil }
            if !done, let shooting = athlete.shootings.last, athlete.shootings.count > ways {
                let km = course.rangeKm(athlete.shootings.count)
                return !penaltyLoopless && shooting.penalties > 0
                    ? held(.penaltyLoop(laps: shooting.penalties), km: km) : held(.course, km: km)
            }
            // In a replay, from passing to passing, but past the last one of an athlete who stopped.
            if method == .replay, let full, let index = full.index[athlete.bib] {
                if done { return held(.finished, km: course.totalKm) }
                if let estimate = replayEstimate(of: athlete, run: full.runs[index], in: full, at: date) {
                    return estimate
                }
            }
            return blendedEstimate(of: athlete, run: runIndex, in: timeline, at: date, done: done)
        }

        private var penaltyLoopless: Bool { course.penaltyMinute }

        // MARK: Pace

        /// Today's estimate, timed for a few seconds after each passing.
        private func paceEstimate(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> LabEstimate {
            let position = course.position(of: athlete, in: race, at: date)
            var timed = !position.estimated
            if position.state == .course {
                let last = athlete.passings.last.flatMap { course.date(of: $0, by: athlete, in: race) }
                timed = last.map { date.timeIntervalSince($0) < 4 } ?? false
            }
            return LabEstimate(position: position, timed: timed, certainty: timed ? 1 : 0)
        }

        // MARK: Field

        private func timeline(of race: LiveRace) -> LabTimeline {
            if let timeline, timelineDate == race.updatedAt { return timeline }
            let built = LabTimeline(race: race, course: course)
            timeline = built
            timelineDate = race.updatedAt
            // The plans the window still reaches; a plan by a second stays right whatever the race
            // since, as passings never change, so a seek back keeps those it lands among.
            if let second = race.updatedAt.map({ Int($0.timeIntervalSince1970) }) {
                plans = plans.filter { abs($0.key.second - second) <= Self.window + 2 }
            }
            return built
        }

        /// What the race told of run `index` by `second`, in seconds since 1970.
        private func plan(of index: Int, in timeline: LabTimeline, by second: Int) -> LabPlan {
            let key = PlanKey(run: index, second: second)
            if let plan = plans[key] { return plan }
            let cutoff = Date(timeIntervalSince1970: TimeInterval(second))
            let run = timeline.runs[index]
            let plan: LabPlan
            if let setOff = run.setOff, setOff <= cutoff {
                let passed = run.passedCount(by: cutoff)
                if passed == timeline.checkpoints.count {
                    plan = .done
                } else {
                    let fromKm = passed > 0 ? timeline.checkpoints[passed - 1] : 0
                    let toKm = timeline.checkpoints[passed]
                    plan = .stretch(
                        LabPlan.Stretch(
                            index: passed, from: passed > 0 ? run.passed[passed - 1] : setOff, fromKm: fromKm,
                            toKm: toKm,
                            skiing: skiing(
                                of: index, stretch: passed, in: timeline, by: cutoff,
                                length: (toKm - fromKm) * 1_000),
                            shooting: timeline.shootings[passed]))
                }
            } else {
                plan = .waiting
            }
            plans[key] = plan
            return plan
        }

        /// How long run `index` should take on `stretch`, by `cutoff`: as long as the last athletes
        /// who skied it took, each scaled by how this athlete's last stretches compare with theirs;
        /// failing them, as long as the athlete took on the same stretch a lap earlier, or at their
        /// pace so far.
        private func skiing(
            of index: Int, stretch: Int, in timeline: LabTimeline, by cutoff: Date, length: Double
        ) -> TimeInterval {
            let run = timeline.runs[index]
            let recent = max(0, stretch - Self.recentStretches)..<stretch
            let own = recent.reduce(0) { $0 + run.skied[$1] }
            var guesses: [Double] = []
            for finisher in timeline.finishers[stretch].reversed() where finisher.date <= cutoff {
                guard finisher.run != index else { continue }
                let other = timeline.runs[finisher.run]
                let theirs = recent.reduce(0) { $0 + other.skied[$1] }
                guesses.append(other.skied[stretch] * (recent.isEmpty || theirs <= 0 ? 1 : own / theirs))
                if guesses.count == Self.references { break }
            }
            if !guesses.isEmpty {
                guesses.sort()
                let middle = guesses.count / 2
                return guesses.count % 2 == 1 ? guesses[middle] : (guesses[middle - 1] + guesses[middle]) / 2
            }
            if let before = timeline.lapBefore[stretch] { return run.skied[before] }
            if stretch > 0 {
                let skied = run.skied.prefix(stretch).reduce(0, +)
                return length * skied / (timeline.checkpoints[stretch - 1] * 1_000)
            }
            return length / Self.defaultSpeed
        }

        /// Where the plan puts the athlete at `date`, in km of their leg: at the range once they are
        /// on it, whatever the plan said.
        private func km(_ plan: LabPlan, at date: Date, reached: Int) -> Double {
            switch plan {
            case .waiting: return 0
            case .done: return course.totalKm
            case .stretch(let stretch):
                if let shooting = stretch.shooting, reached >= shooting { return stretch.toKm }
                return stretch.km(at: date, eased: method == .approach)
            }
        }

        /// The latest plan's place, each correction of the last seconds blended in from the place
        /// the plan before it gave, as projective velocity blending has it: both plans are projected
        /// to `date`, and what the newer one moved the dot fades from all of it to none, smoothly,
        /// over a time long enough that the dot never runs much faster or slower than the athlete.
        private func blendedEstimate(
            of athlete: LiveRace.Athlete, run index: Int, in timeline: LabTimeline, at date: Date, done: Bool
        ) -> LabEstimate {
            let reached = athlete.shootings.count
            let leg = course.leg(of: athlete)
            let latest = Int(min(date, timelineDate ?? date).timeIntervalSince1970.rounded(.down))
            var changes: [(second: Int, plan: LabPlan)] = []
            for second in (latest - Self.window)...latest {
                let plan = plan(of: index, in: timeline, by: second)
                if changes.last?.plan != plan { changes.append((second, plan)) }
            }
            // The latest plan's place, and for each change still blending in, what it corrected, fading
            // out on its own clock: a change arriving while another blends in leaves it be.
            var shown = km(changes[changes.count - 1].plan, at: date, reached: reached)
            var settled = true
            for (previous, change) in zip(changes, changes.dropFirst()) {
                let at = Date(timeIntervalSince1970: TimeInterval(change.second))
                let correction =
                    (km(change.plan, at: at, reached: reached) - km(previous.plan, at: at, reached: reached)) * 1_000
                let speed = change.plan.stretch?.speed ?? previous.plan.stretch?.speed ?? Self.defaultSpeed
                let length = min(
                    TimeInterval(Self.window), max(Self.blendMin, 1.5 * abs(correction) / (Self.catchUp * speed)))
                let share = date.timeIntervalSince(at) / length
                guard share < 1 else { continue }
                settled = false
                let eased = share * share * (3 - 2 * share)
                shown +=
                    (1 - eased)
                    * (km(previous.plan, at: date, reached: reached) - km(change.plan, at: date, reached: reached))
            }
            if done, settled {
                return LabEstimate(
                    position: LabPosition(state: .finished, km: course.totalKm, estimated: false, leg: leg),
                    timed: true, certainty: 1)
            }
            // The newest stretch: how long since the athlete was timed, and whether they are due.
            guard let stretch = changes.last?.plan.stretch else {
                return LabEstimate(
                    position: LabPosition(state: .course, km: shown, estimated: false, leg: leg), timed: true,
                    certainty: 1)
            }
            let elapsed = date.timeIntervalSince(stretch.from)
            let timed = elapsed < 4
            let overdue = method == .approach && elapsed > stretch.skiing + max(4, 0.05 * stretch.skiing)
            return LabEstimate(
                position: LabPosition(state: .course, km: shown, estimated: !timed, leg: leg), timed: timed,
                certainty: timed ? 1 : max(0, 1 - elapsed / stretch.skiing), overdue: overdue)
        }

        // MARK: Replay

        /// From the passing before `date` to the next one, which the finished race knows, as a cubic
        /// that leaves and reaches each point at the speed the stretches around it give.
        private func replayEstimate(
            of athlete: LiveRace.Athlete, run: LabTimeline.Run, in full: LabTimeline, at date: Date
        ) -> LabEstimate? {
            guard let setOff = run.setOff else { return nil }
            let passed = run.passedCount(by: date)
            let leg = course.leg(of: athlete)
            guard passed < run.passed.count else {
                // Through, a moment before the feed says so; or stopped, past their last passing.
                return passed == full.checkpoints.count
                    ? LabEstimate(
                        position: LabPosition(state: .course, km: course.totalKm, estimated: false, leg: leg),
                        timed: true, certainty: 1) : nil
            }
            let from = passed > 0 ? run.passed[passed - 1] : setOff
            let fromKm = passed > 0 ? full.checkpoints[passed - 1] : 0
            let toKm = full.checkpoints[passed]
            let skiing = run.skied[passed]
            let speed = (toKm - fromKm) / skiing
            func slope(_ stretch: Int) -> Double? {
                guard run.skied.indices.contains(stretch), stretch >= 0 else { return nil }
                let length = full.checkpoints[stretch] - (stretch > 0 ? full.checkpoints[stretch - 1] : 0)
                return length / run.skied[stretch] / speed
            }
            // Off the start or a range, and onto one, from or to a standstill the cubic leaves alone.
            let leaving = passed > 0 && full.shootings[passed - 1] == nil ? slope(passed - 1).map { ($0 + 1) / 2 } : nil
            let arriving = full.shootings[passed] == nil ? slope(passed + 1).map { ($0 + 1) / 2 } : nil
            let m0 = min(max(leaving ?? 1, 0.3), 2.5)
            let m1 = min(max(arriving ?? 1, 0.3), 2.5)
            // Past 1 only on the way to a range, whose arrival is an estimate: held at it.
            let u = min(date.timeIntervalSince(from) / skiing, 1)
            let u2 = u * u
            let u3 = u2 * u
            let share = (-2 * u3 + 3 * u2) + (u3 - 2 * u2 + u) * m0 + (u3 - u2) * m1
            let km = fromKm + (toKm - fromKm) * min(max(share, 0), 1)
            let elapsed = date.timeIntervalSince(from)
            let timed = elapsed < 4
            return LabEstimate(
                position: LabPosition(state: .course, km: km, estimated: !timed, leg: leg), timed: timed,
                certainty: timed ? 1 : 0.6)
        }
    }
#endif
