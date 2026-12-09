import Foundation
import Testing

@testable import BiathlonKit

struct AthleteHistoryTests {
    /// A minimal `AllResults` row, whose `Season` reads "25/26".
    static func result(_ raceID: String, season: String, level: String = "WC") -> String {
        #"{"RaceId":"\#(raceID)","SeasonId":null,"Season":"\#(season)","Level":"\#(level)","Place":"Oslo","Rank":"2."}"#
    }

    static func history(_ rows: [String], now: String) throws -> AthleteHistory {
        AthleteHistory(results: try decode("[\(rows.joined(separator: ","))]"), now: date(now))
    }

    @Test func resultsKnowTheirSeason() throws {
        let row: AthleteResult = try decode(Self.result("BT2526SWRLCP09SWSP", season: "25/26"))
        #expect(row.seasonID == SeasonID(rawValue: "2526"))
        let unlabeled: AthleteResult = try decode(#"{"RaceId":"BT2526SWRLCP09SWSP","Season":null}"#)
        #expect(unlabeled.seasonID == nil)
    }

    /// The seasons with results on the circuits the app follows, newest first, and the current one
    /// even without results.
    @Test func seasonsStartWithTheCurrentOne() throws {
        let history = try Self.history(
            [
                Self.result("BT2425SIBUCP01SWSP", season: "24/25", level: "IBU C."),
                Self.result("SB2627SIBUL1MUSWSF", season: "26/27", level: "SBSIBUL1"),
                Self.result("BT2526SWRLOG__SWIN", season: "25/26", level: "OWG"),
                Self.result("BT2526SWRLCP09SWSP", season: "25/26"),
            ], now: "2026-10-26T12:00:00Z")
        #expect(history.seasons.map(\.rawValue) == ["2627", "2526", "2425"])
        #expect(history.results.map(\.raceID) == ["BT2425SIBUCP01SWSP", "BT2526SWRLOG__SWIN", "BT2526SWRLCP09SWSP"])
        #expect(
            history.results(in: SeasonID(rawValue: "2526"), on: .worldCup).map(\.raceID) == [
                "BT2526SWRLOG__SWIN", "BT2526SWRLCP09SWSP",
            ])
        #expect(history.circuits(in: SeasonID(rawValue: "2627")).isEmpty)
    }

    /// A season the athlete raced on both circuits shows the World Cup first, then the IBU Cup.
    @Test func circuitsOfASeason() throws {
        let history = try Self.history(
            [
                Self.result("BT2526SIBUCP05SMSP", season: "25/26", level: "IBU C."),
                Self.result("BT2526SWRLCP09SMSP", season: "25/26"),
                Self.result("BT2526SCEUCH__SMIN", season: "25/26", level: "ECH"),
                Self.result("BT2425SIBUCP01SMSP", season: "24/25", level: "IBU C."),
            ], now: "2026-10-26T12:00:00Z")
        let season = SeasonID(rawValue: "2526")
        #expect(history.circuits(in: season) == [.worldCup, .ibuCup])
        #expect(
            history.results(in: season, on: .ibuCup).map(\.raceID) == ["BT2526SIBUCP05SMSP", "BT2526SCEUCH__SMIN"])
        #expect(history.circuits(in: SeasonID(rawValue: "2425")) == [.ibuCup])
    }

    /// Their nation opens on the circuit of their latest season, the World Cup when they raced both.
    @Test func circuitOfTheLatestSeason() throws {
        let promoted = try Self.history(
            [
                Self.result("BT2526SWRLCP09SMSP", season: "25/26"),
                Self.result("BT2526SIBUCP05SMSP", season: "25/26", level: "IBU C."),
                Self.result("BT2425SIBUCP01SMSP", season: "24/25", level: "IBU C."),
            ], now: "2026-10-26T12:00:00Z")
        #expect(promoted.latestCircuit == .worldCup)
        let relegated = try Self.history(
            [
                Self.result("BT2526SIBUCP05SMSP", season: "25/26", level: "IBU C."),
                Self.result("BT2425SWRLCP09SMSP", season: "24/25"),
            ], now: "2026-10-26T12:00:00Z")
        #expect(relegated.latestCircuit == .ibuCup)
        let newcomer = try Self.history([], now: "2026-10-26T12:00:00Z")
        #expect(newcomer.latestCircuit == nil)
    }

    /// Before the athlete's first race of the season, the profile opens on their last season, as the standings do.
    @Test func opensOnTheLastSeasonWithResults() throws {
        let preseason = try Self.history(
            [Self.result("BT2526SWRLCP09SWSP", season: "25/26")], now: "2026-10-26T12:00:00Z")
        #expect(preseason.initialSeason.rawValue == "2526")
        let inSeason = try Self.history(
            [Self.result("BT2627SWRLCP01SWSP", season: "26/27"), Self.result("BT2526SWRLCP09SWSP", season: "25/26")],
            now: "2026-12-01T12:00:00Z")
        #expect(inSeason.initialSeason.rawValue == "2627")
        let newcomer = try Self.history([], now: "2026-10-26T12:00:00Z")
        #expect(newcomer.seasons.map(\.rawValue) == ["2627"])
        #expect(newcomer.initialSeason.rawValue == "2627")
    }

    static let overall = #"""
        {"Rows":[{"Rank":"1","IBUId":"BTFRA1","Name":"A","Nat":"FRA","Score":"1000"},
         {"Rank":"6","IBUId":"BTFRA20910199601","Name":"SIMON Julia","Nat":"FRA","Score":"827"}]}
        """#

    /// The athlete's row in the overall standings of the circuit, of their category and of the season.
    @Test(arguments: [(Circuit.worldCup, "BT2526SWRLCP__SWTS"), (.ibuCup, "BT2526SIBUCP__SWTS")])
    func standingOfAnAthlete(circuit: Circuit, cupID: String) async throws {
        let client = stubClient([
            "Cups?SeasonId=2526": #"[{"CupId":"BT2526SIBUCP__SWTS","Level":2,"CatId":"SW","DisciplineId":"TS"}]"#,
            "CupResults?CupId=\(cupID)": Self.overall,
        ])
        let season = SeasonID(rawValue: "2526")
        let standing = try await client.standing(
            of: "BTFRA20910199601", on: circuit, category: .women, season: season)
        #expect(standing?.rank == "6")
        #expect(standing?.score == "827")
        #expect(try await client.standing(of: "BTFRA9", on: circuit, category: .women, season: season) == nil)
    }

    /// A season on both circuits: the athlete's row on each they scored points on.
    @Test func standingsOnEachCircuit() async throws {
        let client = stubClient([
            "Cups?SeasonId=2526": #"[{"CupId":"BT2526SIBUCP__SWTS","Level":2,"CatId":"SW","DisciplineId":"TS"}]"#,
            "CupResults?CupId=BT2526SWRLCP__SWTS": Self.overall,
            "CupResults?CupId=BT2526SIBUCP__SWTS": #"{"Rows":[{"Rank":"1","IBUId":"BTFRA1","Name":"A","Nat":"FRA"}]}"#,
        ])
        let season = SeasonID(rawValue: "2526")
        let rows = try await client.standings(
            of: "BTFRA20910199601", on: Circuit.allCases, category: .women, season: season)
        #expect(rows.mapValues(\.rank) == [.worldCup: "6"])
        let both = try await client.standings(of: "BTFRA1", on: Circuit.allCases, category: .women, season: season)
        #expect(Set(both.keys) == Set(Circuit.allCases))
    }
}
