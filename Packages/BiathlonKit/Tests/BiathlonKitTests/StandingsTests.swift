import Foundation
import Testing

@testable import BiathlonKit

struct StandingsTests {
    static let empty = #"{"CupId":"X","Rows":[]}"#
    static let one = #"""
        {"CupId":"X","AsOf":"after 1 of 26 races","Rows":[{"Rank":"1","IBUId":"A","Name":"A","Nat":"FRA","Score":"90"}]}
        """#

    @Test func currentSeasonWhenItHasRows() async throws {
        let client = stubClient(["CupResults?CupId=BT2627SWRLCP__SWSP": Self.one])
        let standings = try await client.standings(
            of: .worldCup, category: .women, discipline: .sprint, now: date("2026-12-10T12:00:00Z"))
        #expect(standings.season.rawValue == "2627")
        #expect(!standings.isFallback)
        #expect(standings.standings.rows.count == 1)
    }

    @Test func previousSeasonBeforeTheFirstRace() async throws {
        let client = stubClient([
            "CupResults?CupId=BT2627SWRLCP__SMTS": Self.empty,
            "CupResults?CupId=BT2526SWRLCP__SMTS": Self.one,
        ])
        let standings = try await client.standings(
            of: .worldCup, category: .men, discipline: .total, now: date("2026-10-19T12:00:00Z"))
        #expect(standings.season.rawValue == "2526")
        #expect(standings.requestedSeason.rawValue == "2627")
        #expect(standings.isFallback)
    }

    /// A season picked on the standings screen shows as it is, even before its first race.
    @Test func pickedSeasonWithoutFallback() async throws {
        let client = stubClient(["CupResults?CupId=BT2627SWRLCP__SMTS": Self.empty])
        let standings = try await client.standings(
            of: .worldCup, category: .men, discipline: .total, season: SeasonID(rawValue: "2627"))
        #expect(standings.season.rawValue == "2627")
        #expect(!standings.isFallback)
        #expect(standings.standings.rows.isEmpty)
    }

    @Test func pickedPastSeason() async throws {
        let client = stubClient(["CupResults?CupId=BT2425SWRLCP__SWPU": Self.one])
        let standings = try await client.standings(
            of: .worldCup, category: .women, discipline: .pursuit, season: SeasonID(rawValue: "2425"))
        #expect(standings.season.rawValue == "2425")
        #expect(standings.standings.rows.count == 1)
    }

    /// A season's list, the IBU Cup's standings among the World Cup's and others, as `Cups` lists them.
    static let listed = #"""
        [{"CupId":"BT1112SWRLCP__SMTS","Level":1,"CatId":"SM","DisciplineId":"TS"},
         {"CupId":"BT1112SCEUCP__SMRL","Level":2,"CatId":"SM","DisciplineId":"RL"},
         {"CupId":"BT1112SCEUCP__SMTS","Level":2,"CatId":"SM","DisciplineId":"TS"},
         {"CupId":"BT1112SCEUCP__MXRL","Level":2,"CatId":"MX","DisciplineId":"RL"}]
        """#

    /// The IBU Cup's standings are those of its level the season lists, whatever their ID.
    @Test func ibuCupStandingsTheSeasonLists() async throws {
        let client = stubClient([
            "Cups?SeasonId=1112": Self.listed,
            "CupResults?CupId=BT1112SCEUCP__SMTS": Self.one,
        ])
        let standings = try await client.standings(
            of: .ibuCup, category: .men, discipline: .total, season: SeasonID(rawValue: "1112"))
        #expect(standings.standings.rows.count == 1)
        // None listed: no standings, without asking for any.
        let none = try await client.standings(
            of: .ibuCup, category: .women, discipline: .sprint, season: SeasonID(rawValue: "1112"))
        #expect(none.standings.rows.isEmpty)
        #expect(none.standings.asOf == nil)
    }

    /// Before the season lists the IBU Cup's standings, the previous season's show.
    @Test func ibuCupPreviousSeasonBeforeTheFirstRace() async throws {
        let client = stubClient([
            "Cups?SeasonId=2627": "[]",
            "Cups?SeasonId=2526": #"[{"CupId":"BT2526SIBUCP__SWSP","Level":2,"CatId":"SW","DisciplineId":"SP"}]"#,
            "CupResults?CupId=BT2526SIBUCP__SWSP": Self.one,
        ])
        let standings = try await client.standings(
            of: .ibuCup, category: .women, discipline: .sprint, now: date("2026-11-20T12:00:00Z"))
        #expect(standings.season.rawValue == "2526")
        #expect(standings.isFallback)
        #expect(standings.standings.rows.count == 1)
    }

    /// A nation's screen lists its athletes in the order of the standings, without the nation's own row.
    @Test func athletesOfANation() throws {
        let cup: CupStandings = try decode(
            #"""
            {"Rows":[{"Rank":"1","IBUId":"BTFRA1","Name":"A","Nat":"FRA"},{"Rank":"2","IBUId":"BTNOR1","Name":"B","Nat":"NOR"},
             {"Rank":"3","IBUId":"BTFRA2","Name":"C","Nat":"FRA"},{"Rank":"1","IBUId":"FRA","Name":"France","Nat":"FRA"}]}
            """#)
        #expect(cup.athletes(of: "FRA").map(\.athleteID) == ["BTFRA1", "BTFRA2"])
        #expect(cup.athletes(of: "SWE").isEmpty)
    }

    /// An athlete's standings are those of their gender.
    @Test(arguments: [(Gender.man, RaceCategory.men), (.woman, .women)])
    func standingsCategoryOfAGender(gender: Gender, category: RaceCategory) {
        #expect(gender.category == category)
    }
}
