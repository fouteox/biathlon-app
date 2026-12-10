import BiathlonKit
import Testing

@testable import Biathlon

struct NationViewTests {
    /// Romania's former code, on its athletes of the time, opens on Romania of today, whose
    /// athletes the standings list under `ROU`.
    @MainActor @Test func aFormerCodeOpensOnTheNationOfToday() {
        #expect(NationView(nation: "ROM", category: .men, circuit: .worldCup).nation == "ROU")
        #expect(NationView(nation: "FRA", category: .women, circuit: .ibuCup).nation == "FRA")
        #expect(NationView(nation: "URS", category: .men, circuit: .worldCup).nation == "URS")
    }
}
