import Foundation

/// Where each athlete is along their leg at any date of a race the server kept (`RaceReplay`), and
/// where they are eight times out of ten: the design lab's « Piste précise » in a replay.
///
/// The whole race is known. Between two timing points, the athlete goes from the passing behind them
/// towards the next one, whose time the race tells, as far as the share of the time between them
/// gone by takes them along the loop's heights, read once under the rule and the snow the whole race
/// tells; evenly on a flat course. The stretch to a range ends at the arrival on it. The band is only
/// as wide as that reading may be off. On a range from the arrival the race kept to leaving it, then
/// on the penalty loop until its way out times them. Past the last passing of an athlete who stopped,
/// the dot goes on as the live estimator guessed as they set off, until the race tells them out.
///
/// It keeps nothing from one date to the next: asked about any date, in any order, it places the
/// athletes as a replay just made would.
public final class TrackReplay: TrackPlacing {
    private let replay: RaceReplay
    /// The whole race, read once.
    private let whole: TrackEstimator
    /// When the athlete of each bib arrived on each range, as the replay shows them there.
    private let arrivals: [String: [Date]]

    /// `nil` for a relay, or a race whose lap's length the format doesn't tell. `format` is the race's
    /// as its calendar entry tells it, the one the replay was made with. `relief` is the loop the
    /// race skis, `CourseRelief.verifiedLoop(for:)`: without it the course reads as flat, the band
    /// wider for it.
    public init?(replay: RaceReplay, format: RaceFormat, relief: CourseRelief.Loop? = nil) {
        let arrivals = replay.arrivals
        guard
            let whole = TrackEstimator(
                whole: replay.race, format: format, firstStart: replay.firstStart, relief: relief,
                arrival: { Self.arrival(of: $0, shooting: $1, in: arrivals) })
        else { return nil }
        self.replay = replay
        self.whole = whole
        self.arrivals = arrivals
    }

    /// Nothing to learn: the replay knows the whole race, and rewinds it to whatever date it is asked
    /// about. The race the player shows, `RaceReplay.race(at:)`, may come here as a live race goes to
    /// `TrackEstimator`: it changes nothing.
    public func update(_ race: LiveRace) {}

    /// Where each athlete is at `date`, by bib.
    public func placements(at date: Date) -> [String: TrackPlacement] {
        let race = replay.race(at: date)
        let timeline = timeline(of: race)
        return Dictionary(race.athletes.map { ($0.bib, placement(of: $0, run: timeline.runs[$0.bib], at: date)) }) {
            first, _ in first
        }
    }

    /// Where the athlete of `bib` is at `date`, as `placements(at:)` has it.
    public func placement(of bib: String, at date: Date) -> TrackPlacement? {
        let race = replay.race(at: date)
        guard let athlete = race.athletes.first(where: { $0.bib == bib }) else { return nil }
        let timeline = timeline(of: LiveRace(points: race.points, athletes: [athlete], updatedAt: race.updatedAt))
        return placement(of: athlete, run: timeline.runs[bib], at: date)
    }

    private static func arrival(of athlete: LiveRace.Athlete, shooting number: Int, in arrivals: [String: [Date]])
        -> Date?
    {
        arrivals[athlete.bib].flatMap { $0.indices.contains(number - 1) ? $0[number - 1] : nil }
    }

    /// The race's passings by `race`'s date, as the athletes' ways.
    private func timeline(of race: LiveRace) -> TrackTimeline {
        TrackTimeline(race: race, course: whole.course, firstStart: replay.firstStart) { [arrivals] in
            Self.arrival(of: $0, shooting: $1, in: arrivals)
        }
    }

    /// Where `athlete`, as the race rewound to `date` tells them, `run` their way by then, is at
    /// `date`: what the race tells holds them, as live; on the course, the whole race places them.
    private func placement(of athlete: LiveRace.Athlete, run: TrackTimeline.Run?, at date: Date) -> TrackPlacement {
        let course = whole.course
        func held(_ state: TrackPlacement.State, km: Double) -> TrackPlacement {
            TrackPlacement(state: state, km: km, course: course)
        }
        guard let run else { return held(.waiting, km: 0) }
        if athlete.irm != nil { return held(.out, km: run.passed.isEmpty ? 0 : run.route[run.passed.count - 1].km) }
        guard !run.route.isEmpty, let origin = run.setOff ?? run.passed.first, date >= origin else {
            return held(.waiting, km: 0)
        }
        let number = athlete.shootings.count
        let done = run.passed.count == run.route.count
        // On the range, or off it but not yet past its way out.
        if let shooting = athlete.shootings.last, !shooting.done || !done && number > run.shot {
            let km = course.rangeKm(number, bib: athlete.bib)
            if !shooting.done { return held(.range(number: number), km: km) }
            guard case .loop = course.format.penalty, shooting.penalties > 0 else { return held(.course, km: km) }
            return held(.penaltyLoop(laps: shooting.penalties), km: km)
        }
        if done { return held(.finished, km: course.totalKm) }
        return whole.replayed(athlete.bib, passed: run.passed.count, reached: number, at: date)
    }
}
