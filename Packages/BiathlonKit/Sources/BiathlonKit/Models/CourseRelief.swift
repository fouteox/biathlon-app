import Foundation

/// The relief of a venue's ski loops, for weighing the time between two timing points: each metre
/// of climb costs time, each metre of descent gives some back.
///
/// The server serves it at `/v1/courses/<venue>` (`ServerClient.course(venue:)`) as `Course` in
/// `server/src/courses.ts` builds it, from a trace of each loop laid on a terrain model, checked
/// against the `course.json` fixture, Hochfilzen's as served.
public struct CourseRelief: Decodable, Hashable, Sendable {
    /// Our key for the venue: "hochfilzen".
    public let venue: String
    public let name: String
    /// The `Organizer` of the venue's events in the IBU's calendar (`BiathlonEvent.organizer`),
    /// which the server finds the venue by.
    public let organizers: [String]
    /// IOC code, the events' `Nat`.
    public let nation: String
    /// The IBU season the traces were drawn for, "2627": organisers redraw their loops.
    public let season: String
    /// Where the loops' traces come from.
    public let trace: String
    /// The terrain model the heights come from.
    public let elevation: String
    /// What the app must show with the profile, as each source's licence asks.
    public let attribution: [String]
    public let loops: [Loop]

    /// A loop of the venue, `CourseLoop` on the server. Its heights and climbs follow the trace,
    /// which is rarely the loop's nominal length; the rules below take a point's metres by the
    /// nominal length, as the IBU's live feed counts them, and stretch them to the trace's.
    public struct Loop: Decodable, Hashable, Sendable {
        /// The loop's length as the rules and the race's distance name it: 2.5, 3.3, 4.
        public let km: Double
        /// Its length along the trace, in metres.
        public let length: Double
        /// Metres between two `heights`, along the trace.
        public let step: Double
        /// Heights above sea level, in metres, from the lap's start, the line the IBU's distances
        /// count from, every `step` metres; the last one at `length`.
        public let heights: [Double]
        /// Metres climbed between each height and the next, from a profile five metres fine: more
        /// than their difference when a bump hides between them. `descents` likewise.
        public let climbs: [Double]
        public let descents: [Double]
        /// The sum of the climbs, in metres (the rules' TC).
        public let climb: Double
        /// Between the highest and the lowest point, in metres (HD).
        public let heightDifference: Double
        /// The highest single climb, in metres (MC).
        public let maxClimb: Double
        /// The steepest grade over 25 m, in percent.
        public let maxGrade: Double
        /// Whether the profile was checked against the organiser's published one or the IBU's figures.
        public let verified: Bool
    }
}

extension CourseRelief.Loop {
    private enum CodingKeys: String, CodingKey {
        case km, length, step, heights, climbs, descents, climb, heightDifference, maxClimb, maxGrade, verified
    }

    /// Refuses a loop whose profile doesn't hold, which the server's tests keep out of its data: a
    /// length or a step that isn't positive, or fewer than two heights, which the rules below can't
    /// read; or a climb and a descent short of one between each height and the next.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        km = try c.decode(Double.self, forKey: .km)
        length = try c.decode(Double.self, forKey: .length)
        step = try c.decode(Double.self, forKey: .step)
        heights = try c.decode([Double].self, forKey: .heights)
        climbs = try c.decode([Double].self, forKey: .climbs)
        descents = try c.decode([Double].self, forKey: .descents)
        climb = try c.decode(Double.self, forKey: .climb)
        heightDifference = try c.decode(Double.self, forKey: .heightDifference)
        maxClimb = try c.decode(Double.self, forKey: .maxClimb)
        maxGrade = try c.decode(Double.self, forKey: .maxGrade)
        verified = try c.decode(Bool.self, forKey: .verified)
        guard km > 0, length > 0, step > 0, heights.count >= 2, climbs.count == heights.count - 1,
            descents.count == climbs.count
        else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: c.codingPath, debugDescription: "A loop whose profile can't be read"))
        }
    }
}

// MARK: Rules, as in server/src/courses.ts

extension CourseRelief {
    /// The venue's loop closest to `km`, a lap's nominal length (`RaceFormat.lapKm`), within 250 m:
    /// none when the venue's data lacks it. `loopOf` on the server.
    public func loop(km: Double) -> Loop? {
        guard let nearest = loops.min(by: { abs($0.km - km) < abs($1.km - km) }), abs(nearest.km - km) <= 0.25
        else { return nil }
        return nearest
    }

    /// The loop a race of `format` skis, for the track to read: the venue's loop for the format's lap
    /// (`loop(km:)`), once its profile was checked against the organiser's or the IBU's figures. None
    /// for a format that doesn't tell its lap's length, a venue without that loop, or a loop not
    /// verified: the track then takes the course as flat, and states a wider margin for it.
    public func verifiedLoop(for format: RaceFormat) -> Loop? {
        guard let km = format.lapKm, let loop = loop(km: km), loop.verified else { return nil }
        return loop
    }
}

extension CourseRelief.Loop {
    /// The loop's height `metres` into the lap, by the nominal length; linear between two `heights`,
    /// and held past the lap's ends. `heightAt` on the server.
    public func height(at metres: Double) -> Double {
        let along = alongTrace(metres)
        let index = min(Int((along / step).rounded(.down)), heights.count - 2)
        let start = Double(index) * step
        let end = min(start + step, length)
        let fraction = end > start ? (along - start) / (end - start) : 0
        return heights[index] + (heights[index + 1] - heights[index]) * fraction
    }

    /// Metres along the trace of a point `metres` into the lap by the nominal length, stretched to
    /// the trace's.
    private func alongTrace(_ metres: Double) -> Double {
        min(max(metres, 0), km * 1_000) * (length / (km * 1_000))
    }
}
