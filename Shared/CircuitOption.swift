import AppIntents
import BiathlonKit

/// A circuit, as Siri, the Shortcuts app and the widget's settings offer it (HIG App Shortcuts: a
/// short list of predictable values, the likeliest as the default, which the World Cup is).
nonisolated enum CircuitOption: String, AppEnum {
    case worldCup
    case ibuCup

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Circuit"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .worldCup: "World Cup",
        .ibuCup: "IBU Cup",
    ]

    var circuit: Circuit {
        switch self {
        case .worldCup: .worldCup
        case .ibuCup: .ibuCup
        }
    }
}
