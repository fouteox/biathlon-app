import Foundation

/// A race, from `Competitions?EventId=` or the `Competition` block of `Results`.
public struct Competition: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let shortDescription: String
    public let startTime: Date
    public let statusID: Int
    public let statusText: String?
    public let scheduleStatus: String?
    public let isLive: Bool
    public let categoryID: String?
    public let legCount: Int?
    /// Whether the IBU publishes the race's analysis: its rankings of course, range and shooting times.
    public let hasAnalysis: Bool
    /// Shootings of each athlete, or of each leg of a relay.
    public let shootingCount: Int?
    /// The race's distance in kilometres, as the IBU writes it: "20", "7.5", a relay's "4x7.5";
    /// empty for a single mixed relay.
    public let km: String?
    /// How the athletes set off: "I" one at a time, "P" in a pursuit, "M" all together.
    public let startMode: String?
    /// Each shooting of an athlete, or of a relay leg, prone or standing: "PS", "PPSS", "PSPS".
    public let shootingPositions: String?
    /// The rounds loaded by hand at each shooting once the magazine's five are fired: 3 in a relay.
    public let spareRounds: Int?
    /// The seconds a miss adds to the time, 60 in an individual; 0 where it costs a penalty loop.
    public let penaltySeconds: Int?

    enum CodingKeys: String, CodingKey {
        case id = "RaceId"
        case shortDescription = "ShortDescription"
        case startTime = "StartTime"
        case statusID = "StatusId"
        case statusText = "StatusText"
        case scheduleStatus = "ScheduleStatus"
        case isLive = "IsLive"
        case categoryID = "catId"
        case legCount = "NrLegs"
        case hasAnalysis = "HasAnalysis"
        case shootingCount = "NrShootings"
        case km
        case startMode = "StartMode"
        case shootingPositions = "ShootingPositions"
        case spareRounds = "NrSpareRounds"
        case penaltySeconds = "PenaltySeconds"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        shortDescription = try c.decode(String.self, forKey: .shortDescription)
        startTime = try c.decode(Date.self, forKey: .startTime)
        statusID = try c.decodeLooseInt(forKey: .statusID) ?? 0
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText)
        scheduleStatus = try c.decodeIfPresent(String.self, forKey: .scheduleStatus)
        isLive = try c.decodeIfPresent(Bool.self, forKey: .isLive) ?? false
        categoryID = try c.decodeIfPresent(String.self, forKey: .categoryID)
        legCount = try c.decodeLooseInt(forKey: .legCount)
        hasAnalysis = try c.decodeIfPresent(Bool.self, forKey: .hasAnalysis) ?? false
        shootingCount = try c.decodeLooseInt(forKey: .shootingCount)
        km = try c.decodeLooseString(forKey: .km)
        startMode = try c.decodeLooseString(forKey: .startMode)
        shootingPositions = try c.decodeLooseString(forKey: .shootingPositions)
        spareRounds = try c.decodeLooseInt(forKey: .spareRounds)
        penaltySeconds = try c.decodeLooseInt(forKey: .penaltySeconds)
    }

    /// Same rules as the server (`server/src/ibu.ts`), checked against the
    /// shared `race-status.json` fixture. Observed values: StatusId 1
    /// "Scheduled", 6 "Cancelled", 11 "Final". biathlonresults.com shows
    /// results from StatusId 10, which covers results not yet official.
    public var state: State {
        if isLive { return .live }
        let text = "\(scheduleStatus ?? "") \(statusText ?? "")".uppercased()
        if text.contains("CANCEL") || statusID == 6 { return .cancelled }
        if text.contains("FINISHED") || statusID >= Self.firstResultStatusID { return .finished }
        return .scheduled
    }

    private static let firstResultStatusID = 10

    public enum State: String, CaseIterable, Codable, Sendable, Hashable {
        case scheduled, live, cancelled, finished

        /// A race's state by its results, the latest word but in one case: the server archives
        /// the calendar and the results at their own pace, and the results can still say the
        /// race is upcoming once the calendar has it live.
        public init(calendar: Self, results: Self?) {
            self = calendar == .live && results == .scheduled ? .live : results ?? calendar
        }
    }

    public var eventID: String { Self.eventID(ofRace: id) }

    /// A `RaceId` starts with its 14-character `EventId`, as biathlonresults.com reads it.
    public static func eventID(ofRace raceID: String) -> String { String(raceID.prefix(14)) }

    public var category: RaceCategory? { categoryID.flatMap(RaceCategory.init(rawValue:)) }

    public var kind: RaceKind? { RaceKind(raceID: id) }

    public var isRelay: Bool { (legCount ?? 0) > 1 }
}
