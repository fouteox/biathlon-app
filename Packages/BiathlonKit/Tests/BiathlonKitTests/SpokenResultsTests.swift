import Foundation
import Testing

@testable import BiathlonKit

/// What Siri says of a race's results.
struct SpokenResultsTests {
    private static func row(
        _ name: String, family: String? = nil, given: String? = nil, nation: String = "NOR", rank: String? = nil,
        irm: String? = nil, isTeam: Bool = false
    ) throws -> ResultRow {
        var fields = [#""Name":"\#(name)""#, #""Nat":"\#(nation)""#, #""IsTeam":\#(isTeam)"#]
        if let family { fields.append(#""FamilyName":"\#(family)""#) }
        if let given { fields.append(#""GivenName":"\#(given)""#) }
        if let rank { fields.append(#""Rank":"\#(rank)""#) }
        if let irm { fields.append(#""IRM":"\#(irm)""#) }
        return try decode("{\(fields.joined(separator: ","))}")
    }

    @Test func athletesGivenNameFirstWithoutCapitals() throws {
        let row = try Self.row(
            "FILLON MAILLET Quentin", family: "FILLON MAILLET", given: "Quentin", nation: "FRA")
        #expect(row.spokenName(locale: Locale(identifier: "fr_FR")) == "Quentin Fillon Maillet")
    }

    @Test func teamsByTheirNation() throws {
        let team = try Self.row("NORWAY", family: "NORWAY", given: "", isTeam: true)
        #expect(team.spokenName(locale: Locale(identifier: "de_DE")) == "Norwegen")
    }

    @Test func theFullNameWithoutItsParts() throws {
        #expect(try Self.row("BOTN Johan-Olav").spokenName() == "BOTN Johan-Olav")
    }

    /// The first three who finished, from the standings: teams only for a relay.
    @Test func podiumOfTheFinishers() throws {
        let results: RaceResults = try decode(
            """
            {"IsResult":true,"Results":[
            {"Name":"A","Rank":"1"},{"Name":"B","Rank":"2"},{"Name":"C","IRM":"DSQ"},
            {"Name":"D","Rank":"3"},{"Name":"E","Rank":"4"}]}
            """)
        #expect(results.podium.map(\.name) == ["A", "B", "D"])
    }

    // MARK: Names shown

    /// A relay team shows its nation's name in the reader's language, not the IBU's English one in
    /// capitals; a nation of the past by its name in `Nation`'s table.
    @Test(arguments: [
        ("fr_FR", "ITALY", "ITA", "Italie"), ("de_DE", "ITALY", "ITA", "Italien"),
        ("en_US", "ITALY", "ITA", "Italy"), ("fr_FR", "Soviet Russian Union", "URS", "Union soviétique"),
        ("fr_FR", "Fed.Republic of Germany", "FRG", "RFA"),
    ])
    func aRelayTeamShowsItsNationsName(locale: String, name: String, nation: String, shown: String) throws {
        let results: RaceResults = try decode(
            """
            {"Results":[
            {"Name":"\(name)","ShortName":"\(name)","Nat":"\(nation)","IsTeam":true,"TeamId":"T1"},
            {"Name":"ATHLETE A.","Nat":"\(nation)","IsTeam":false,"TeamId":"T1","Leg":1}]}
            """)
        let team = try #require(results.standings.first)
        #expect(results.name(of: team, locale: Locale(identifier: locale)) == shown)
    }

    /// A nation's two teams keep the IBU's names, which tell them apart; a team without a nation, or
    /// whose nation has no name, too.
    @Test func aTeamKeepsTheIBUsNameWhenItsNationsWouldNotTellIt() throws {
        let results: RaceResults = try decode(
            """
            {"Results":[
            {"Name":"NORWAY","Nat":"NOR","IsTeam":true,"TeamId":"NOR1"},
            {"Name":"NORWAY 2","Nat":"NOR","IsTeam":true,"TeamId":"NOR2"},
            {"Name":"MIXED TEAM","IsTeam":true,"TeamId":"MIX1"},
            {"Name":"NEUTRAL","Nat":"AIN","IsTeam":true,"TeamId":"AIN1"},
            {"Name":"FRANCE","Nat":"FRA","IsTeam":true,"TeamId":"FRA1"}]}
            """)
        let names = results.standings.map { results.name(of: $0, locale: Locale(identifier: "fr_FR")) }
        #expect(names == ["NORWAY", "NORWAY 2", "MIXED TEAM", "NEUTRAL", "France"])
    }

    /// An athlete shows their short name, or their name when the IBU gives none.
    @Test func anAthleteShowsTheirShortName() throws {
        let results: RaceResults = try decode(
            """
            {"Results":[{"Name":"PERROT Eric","ShortName":"PERROT E.","Nat":"FRA"},{"Name":"BOTN Johan-Olav","Nat":"NOR"}]}
            """)
        #expect(
            results.rows.map { results.name(of: $0, locale: Locale(identifier: "fr_FR")) } == [
                "PERROT E.", "BOTN Johan-Olav",
            ])
    }

    @Test func noPodiumOnAStartList() throws {
        let startList: RaceResults = try decode(#"{"IsStartList":true,"Results":[{"Name":"A"}]}"#)
        #expect(startList.podium.isEmpty)
    }
}
