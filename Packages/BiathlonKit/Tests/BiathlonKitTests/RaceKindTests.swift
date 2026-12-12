import Foundation
import Testing

@testable import BiathlonKit

/// `Fixtures/race-kinds.json` lists every `catId` + `DisciplineId` pair of the World Cup,
/// Olympic and World Championships races of seasons 2024-25 to 2026-27, and of the IBU Cup's own
/// races, the mass start 60 and the super sprint. It is shared with the server (`server/test`),
/// whose alerts name a race by the same localization key.
struct RaceKindTests {
    @Test func knowsEveryRaceKind() throws {
        let url = try #require(
            Bundle.module.url(forResource: "race-kinds", withExtension: "json", subdirectory: "Fixtures"))
        let codes = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        #expect(RaceKind.allCases.map(\.rawValue).sorted() == codes)
    }

    /// Real IDs: `BT2526SWRLCP03SMMS` (Le Grand-Bornand), `BT2526SWRLOG__MXRL` (Antholz-Anterselva
    /// Olympics) and `BT1314SWRLCP08SMSPS` (a Kontiolahti sprint, with a fifth character).
    @Test(arguments: [
        ("BT2526SWRLCP03SMMS", RaceKind.menMassStart), ("BT2526SWRLOG__MXRL", .mixedRelay),
        ("BT1314SWRLCP08SMSPS", .menSprint),
    ])
    func readsTheRaceID(raceID: String, kind: RaceKind) throws {
        let race: Competition = try decode(race(raceID, start: "2026-02-10T12:30:00Z"))
        #expect(race.kind == kind)
        #expect(kind.localizationKey == "race.\(kind.rawValue)")
    }

    @Test func knowsItsRelays() {
        #expect(RaceKind.allCases.filter(\.isRelay) == [.menRelay, .womenRelay, .mixedRelay, .singleMixedRelay])
    }

    @Test func leavesAnUnknownKindOut() throws {
        let race: Competition = try decode(race("BT2526SWRLCP03SMXX", start: "2026-02-10T12:30:00Z"))
        #expect(race.kind == nil)
    }

    /// Real IDs of the IBU Cup's own races: `BT2122SIBUCP02SMM6`, the men's mass start 60, and
    /// `BT2122SIBUCP02SMSQ`, the men's super sprint qualification (Sjusjøen).
    @Test(arguments: [
        ("BT2122SIBUCP02SMM6", RaceKind.menMassStart60), ("BT2122SIBUCP02SMSQ", .menSuperSprintQualification),
    ])
    func readsTheIBUCupsRaces(raceID: String, kind: RaceKind) throws {
        let race: Competition = try decode(race(raceID, start: "2021-12-04T09:30:00Z"))
        #expect(race.kind == kind)
    }

    /// An athlete's history, from `AllResults`: the races of the circuits the app follows, by the
    /// level of their circuit.
    @Test(arguments: [
        ("BT2526SWRLCP09SMPU", "WC", Circuit.worldCup), ("BT2526SWRLOG__SMIN", "OWG", .worldCup),
        ("BT2425SWRLCH__SMSP", "WCH", .worldCup), ("BT2223SIBUCP04SMSP", "IBU C.", .ibuCup),
        ("BT1112SCEUCP01SMSP", "IBU C.", .ibuCup), ("BT2021SCEUCH__SMSP", "ECH", .ibuCup),
        ("BT0809SCEUCH__SMSP", "BTS___CH", .ibuCup),
    ])
    func athleteHistory(raceID: String, level: String, circuit: Circuit) throws {
        let result: AthleteResult = try decode(
            #"{"RaceId":"\#(raceID)","Season":"25/26","Comp":"SP","Level":"\#(level)","Place":"Oslo","Rank":"1."}"#)
        #expect(result.circuit == circuit)
        #expect(result.kind != nil)
    }

    @Test func leavesOtherCircuitsOut() throws {
        let summer: AthleteResult = try decode(
            #"{"RaceId":"SB2627SIBUL1MUSMSF","Season":"26/27","Comp":"SF","Level":"SBSIBUL1","Place":"Munich"}"#)
        #expect(summer.circuit == nil)
    }
}
