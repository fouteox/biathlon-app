import Foundation

/// What a race's Live Activity shows.
///
/// It is the Live Activity's `ContentState`: the server builds it from the calendar and
/// `Results?RaceId=` (`server/src/live.ts`) and sends it as the push payload's
/// `content-state`, which ActivityKit decodes with the default `Codable` strategies
/// (a `Date` is seconds since 2001-01-01), checked against the shared `live-activity.json` fixture.
public struct RaceLiveState: Codable, Hashable, Sendable {
    public var phase: Competition.State
    public var startTime: Date
    /// The first ranked rows, at most three (`LEADER_COUNT` on the server): at the last point
    /// anyone passed while the race tells more than its results (`activityOf` on the server).
    public var leaders: [Leader]
    /// The point the leaders are timed at, before the finish; `nil` at the finish and from the results.
    public var point: Point? = nil
    /// The last shooting someone left in the first places at its way out; `nil` from the results.
    public var rangeExit: RangeExit? = nil

    public struct Leader: Codable, Hashable, Sendable {
        public var rank: String
        public var name: String
        public var nation: String?
        /// The leader's time, then each follower's gap to them.
        public var result: String?
    }

    public struct Point: Codable, Hashable, Sendable {
        public var kind: LiveRace.Point.Kind
        /// Its number among the race's points of its kind, from 1, as the race's screen names it.
        public var number: Int
        /// Its distance from the start, in kilometres.
        public var km: Double?
    }

    public struct RangeExit: Codable, Hashable, Sendable {
        /// The shooting's number in the race, from 1.
        public var number: Int
        public var name: String
        public var nation: String?
        public var shooting: LiveRace.Shooting
        /// The rank at the way out of the range.
        public var rank: Int
        /// The gap to the first there, as the IBU writes it ("+8.4"); `nil` for the first.
        public var behind: String?
    }
}

extension RaceLiveState {
    /// Activities show from this long before the start: ActivityKit ends a standard
    /// Live Activity after eight hours, so one started days ahead would end before the race.
    /// The server starts those of later races then (server/src/liveStarts.ts).
    public static let activityLead: TimeInterval = 30 * 60

    /// When the activity of a race starting at `raceStart` shows; `nil` for now.
    public static func activityStart(raceStart: Date, now: Date) -> Date? {
        let start = raceStart - activityLead
        return start > now ? start : nil
    }
}

extension RaceLiveState {
    /// The `relevance-score` of the server's broadcasts (`relevanceScore` in `server/src/live.ts`),
    /// for the app's own updates: with several races followed, the Dynamic Island shows the
    /// live one rather than the first activity started. Upcoming races rank alike: their
    /// activities only show from `activityLead` before the start, and races are farther apart.
    /// Between 0 and 1, as the server explains.
    public var relevanceScore: Double {
        switch phase {
        case .live: 1
        case .scheduled: 0.5
        case .finished, .cancelled: 0
        }
    }
}

extension Competition.State {
    /// A Live Activity follows a race until it ends.
    public var canBeFollowedLive: Bool { self == .scheduled || self == .live }
}

#if DEBUG
    extension RaceLiveState {
        /// A race starting at `startTime`, from its start list to its result, then cancelled
        /// instead: every state its Live Activity shows, for trying it without a race in Xcode
        /// previews and the app's developer settings. Run, it shows the leaders at the second
        /// shooting, which Lægreid just left second.
        public static func demo(startTime: Date) -> [RaceLiveState] {
            let firstPodium = [
                Leader(rank: "1", name: "PERROT E.", nation: "FRA", result: "12:41.6"),
                Leader(rank: "2", name: "LAEGREID S.", nation: "NOR", result: "+4.2"),
                Leader(rank: "3", name: "SAMUELSSON S.", nation: "SWE", result: "+9.8"),
            ]
            let shooting = LiveRace.Shooting(
                lane: 7, shots: [true, true, false, true, true], targets: [true, true, false, true, true],
                penalties: 1, done: true)
            let result = demoResult(startTime: startTime)
            return [
                RaceLiveState(phase: .scheduled, startTime: startTime, leaders: []),
                RaceLiveState(phase: .live, startTime: startTime, leaders: []),
                RaceLiveState(
                    phase: .live, startTime: startTime, leaders: firstPodium,
                    point: Point(kind: .shooting, number: 2),
                    rangeExit: RangeExit(
                        number: 2, name: "LAEGREID S.", nation: "NOR", shooting: shooting, rank: 2, behind: "+4.2")),
                RaceLiveState(phase: .live, startTime: startTime, leaders: result.leaders),
                result,
                RaceLiveState(phase: .cancelled, startTime: startTime, leaders: []),
            ]
        }

        /// The demo race's result, which its activity shows once ended.
        public static func demoResult(startTime: Date) -> RaceLiveState {
            RaceLiveState(
                phase: .finished, startTime: startTime,
                leaders: [
                    Leader(rank: "1", name: "JACQUELIN E.", nation: "FRA", result: "24:58.3"),
                    Leader(rank: "2", name: "PERROT E.", nation: "FRA", result: "+2.1"),
                    Leader(rank: "3", name: "LAEGREID S.", nation: "NOR", result: "+6.4"),
                ])
        }
    }
#endif
