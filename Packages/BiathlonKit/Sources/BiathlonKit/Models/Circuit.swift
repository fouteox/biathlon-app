/// A circuit the app follows, as biathlonresults.com groups the events in its script (`Levels`):
/// its calendar is `Events?Level=` its `level`, and so are its standings in a season's list
/// (`Cups?SeasonId=`). The server archives the same ones (`CIRCUITS`, `server/src/archiver.ts`).
public enum Circuit: CaseIterable, Identifiable, Hashable, Sendable {
    /// The World Cup, with the World Championships and the Olympics: "WORLD CUP/WCH".
    case worldCup
    /// The IBU Cup, with the Open European Championships: "IBU CUP/ECH".
    case ibuCup

    public var id: Self { self }

    /// Its calendar's `Level`, by which the server knows it too (`levels` of a device's alerts).
    public var level: String {
        switch self {
        case .worldCup: "1"
        case .ibuCup: "2"
        }
    }

    /// The circuit whose calendar is `Events?Level=` `level`, `nil` for another level.
    public init?(level: String) {
        guard let circuit = Self.allCases.first(where: { $0.level == level }) else { return nil }
        self = circuit
    }

    /// The `Level` of its races in an athlete's results (`AllResults`): the IBU Cup's under the
    /// European Cup's code too (`BT1112SCEUCP…`), and the European Championships', "BTS___CH" until
    /// 2008-09.
    static func of(resultLevel level: String) -> Circuit? {
        allCases.first { $0.resultLevels.contains(level) }
    }

    /// The server counts the World Cup's in its athletes' index (`WORLD_CUP_LEVELS`).
    var resultLevels: Set<String> {
        switch self {
        case .worldCup: ["WC", "WCH", "OWG"]
        case .ibuCup: ["IBU C.", "ECH", "BTS___CH"]
        }
    }

    /// The oldest season of its calendar.
    public var firstSeason: SeasonID {
        switch self {
        case .worldCup: .firstWithRaces
        case .ibuCup: .firstIBUCup
        }
    }

    /// The oldest season of its standings.
    public var firstStandingsSeason: SeasonID {
        switch self {
        case .worldCup: .firstWorldCup
        case .ibuCup: .firstIBUCup
        }
    }
}
