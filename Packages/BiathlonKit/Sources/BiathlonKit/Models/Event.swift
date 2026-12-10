import Foundation

/// An event (Kontiolahti, Hochfilzen…), from `Events`.
public struct BiathlonEvent: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let shortDescription: String
    public let startDate: Date
    public let endDate: Date
    public let nation: String?
    /// The circuit whose calendar lists it, by its `Level`; `nil` for another level.
    public let circuit: Circuit?
    /// The venue, as the IBU names it: "Hochfilzen", "Oestersund". The server finds the venue's
    /// course by it (`server/src/courses.ts`).
    public let organizer: String?

    enum CodingKeys: String, CodingKey {
        case id = "EventId"
        case shortDescription = "ShortDescription"
        case startDate = "StartDate"
        case endDate = "EndDate"
        case nation = "Nat"
        case level = "Level"
        case organizer = "Organizer"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        shortDescription = try c.decode(String.self, forKey: .shortDescription)
        startDate = try c.decode(Date.self, forKey: .startDate)
        endDate = try c.decode(Date.self, forKey: .endDate)
        nation = try c.decodeIfPresent(String.self, forKey: .nation)
        circuit = try c.decodeLooseString(forKey: .level).flatMap(Circuit.init(level:))
        organizer = try c.decodeLooseString(forKey: .organizer)
    }

    /// World Championships IDs end in `SWRLCH__` (`BT2425SWRLCH__`), World Cup
    /// stages in `SWRLCP` and a number.
    public var isWorldChampionships: Bool { id.hasSuffix("SWRLCH__") }

    /// The Olympics, in the World Cup calendar too, end in `SWRLOG__` (`BT2526SWRLOG__`).
    public var isOlympics: Bool { id.hasSuffix("SWRLOG__") }

    /// The Open European Championships, in the IBU Cup calendar, end in `SCEUCH__` (`BT2021SCEUCH__`).
    public var isEuropeanChampionships: Bool { id.hasSuffix("SCEUCH__") }
}
