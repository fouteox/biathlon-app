import Foundation

/// Where an athlete is along their leg at a moment, as the track draws them, and how sure that is.
public struct TrackPlacement: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        /// Before their start.
        case waiting
        case course
        /// On the range, at shooting `number` of their leg, from 1: the dot a moment behind it as it
        /// glides there.
        case range(number: Int)
        /// Off the range, on the penalty loop, with `laps` to ski.
        case penaltyLoop(laps: Int)
        case finished
        /// Out of the race: DNF, DNS, LAP…
        case out
    }

    public let state: State
    /// From the start of the leg, in kilometres.
    public let km: Double
    /// The lap `km` falls in, from 1: a range closes the lap it ends.
    public let lap: Int
    /// How far into `lap`, in kilometres.
    public let kmInLap: Double
    /// Whether `km` is estimated between two timing points, rather than timed a moment ago or held
    /// where the race tells the athlete is.
    public let estimated: Bool
    /// Whether `km`, estimated, lies between two passings the race timed, both known: a replay's place
    /// drawn from the times at the passing behind and the one ahead, rather than a guess at when the
    /// athlete reaches the next point. Never live, nor past the last passing of one who stopped.
    public let interpolated: Bool
    /// Where the athlete is eight times out of ten, in kilometres of the leg, while estimated on the
    /// course.
    public let band: ClosedRange<Double>?

    /// Half the band, to 10 m and at least 10: the N of « à N m près ».
    public var margin: Int? {
        band.map { max(10, Int((($0.upperBound - $0.lowerBound) * 50).rounded()) * 10) }
    }

    init(
        state: State, km: Double, course: TrackCourse, estimated: Bool = false, interpolated: Bool = false,
        band: ClosedRange<Double>? = nil
    ) {
        self.state = state
        self.km = km
        lap = min(course.laps, max(1, Int(((km - 1e-9) / course.lapKm).rounded(.down)) + 1))
        kmInLap = km - Double(lap - 1) * course.lapKm
        self.estimated = estimated
        self.interpolated = estimated && interpolated
        self.band = band
    }
}

/// What places the athletes on the track: `TrackEstimator` live, given each race the server sends,
/// or `TrackReplay` for a race the server kept, which knows the whole race.
public protocol TrackPlacing: AnyObject {
    /// The race as the screen now has it.
    func update(_ race: LiveRace)
    /// Where each athlete is at `date`, by bib.
    func placements(at date: Date) -> [String: TrackPlacement]
    /// Where the athlete of `bib` is at `date`, as `placements(at:)` has it.
    func placement(of bib: String, at date: Date) -> TrackPlacement?
}

extension TrackEstimator: TrackPlacing {}
