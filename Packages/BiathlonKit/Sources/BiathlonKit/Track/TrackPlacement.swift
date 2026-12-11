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
    /// Where the athlete is eight times out of ten, in kilometres of the leg, while estimated on the
    /// course.
    public let band: ClosedRange<Double>?

    /// Half the band, to 10 m and at least 10: the N of « à N m près ».
    public var margin: Int? {
        band.map { max(10, Int((($0.upperBound - $0.lowerBound) * 50).rounded()) * 10) }
    }

    init(state: State, km: Double, course: TrackCourse, estimated: Bool = false, band: ClosedRange<Double>? = nil) {
        self.state = state
        self.km = km
        lap = min(course.laps, max(1, Int(((km - 1e-9) / course.lapKm).rounded(.down)) + 1))
        kmInLap = km - Double(lap - 1) * course.lapKm
        self.estimated = estimated
        self.band = band
    }
}

/// A loop's heights every `step` metres from its start, as the server's course relief gives them.
/// Not read yet: the estimator takes the course as flat, and its band as wide as that makes it.
public struct LapHeights: Hashable, Sendable {
    public let step: Double
    public let heights: [Double]

    public init(step: Double, heights: [Double]) {
        self.step = step
        self.heights = heights
    }
}
