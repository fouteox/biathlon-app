/// A race's category and discipline: after its 14-character `EventId`, a `RaceId` goes on with
/// its `catId` and `DisciplineId`, e.g. `BT2526SWRLCP03SMMS` for the men's mass start of
/// Le Grand-Bornand. A few older IDs add a fifth character, e.g. `BT1314SWRLCP08SMSPS`.
///
/// The app names a race from its kind, in the device's language, rather than with the
/// IBU's English `ShortDescription`. The server's alerts do the same (`server/src/payload.ts`).
public enum RaceKind: String, CaseIterable, Sendable {
    case menSprint = "SMSP"
    case womenSprint = "SWSP"
    case menPursuit = "SMPU"
    case womenPursuit = "SWPU"
    case menIndividual = "SMIN"
    case womenIndividual = "SWIN"
    case menShortIndividual = "SMSI"
    case womenShortIndividual = "SWSI"
    case menMassStart = "SMMS"
    case womenMassStart = "SWMS"
    /// The IBU Cup's mass start of 60 athletes, since 2019-20.
    case menMassStart60 = "SMM6"
    case womenMassStart60 = "SWM6"
    /// The IBU Cup's super sprint, until 2022-23: a qualification, then a final of the best 30.
    case menSuperSprint = "SMSS"
    case womenSuperSprint = "SWSS"
    case menSuperSprintQualification = "SMSQ"
    case womenSuperSprintQualification = "SWSQ"
    case menSuperSprintFinal = "SMSF"
    case womenSuperSprintFinal = "SWSF"
    case menRelay = "SMRL"
    case womenRelay = "SWRL"
    case mixedRelay = "MXRL"
    case singleMixedRelay = "MXSR"

    /// `nil` for a kind the IBU adds later: the app then keeps the IBU's name.
    public init?(raceID: String) {
        self.init(rawValue: String(raceID.dropFirst(14).prefix(4)))
    }

    /// The race's name in the app's String Catalog, also sent as an alert's `title-loc-key`.
    public var localizationKey: String { "race.\(rawValue)" }

    /// Whether teams race it, leg after leg.
    public var isRelay: Bool {
        switch self {
        case .menRelay, .womenRelay, .mixedRelay, .singleMixedRelay: true
        default: false
        }
    }
}
