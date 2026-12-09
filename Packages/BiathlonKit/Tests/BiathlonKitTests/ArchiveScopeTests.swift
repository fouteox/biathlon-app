import Foundation
import Testing

@testable import BiathlonKit

/// `Fixtures/archive-scope.json` is shared with the server (`server/test/archiver.test.ts`), whose
/// archiver reads from the IBU API everything the app can show.
struct ArchiveScopeTests {
    struct Scope: Decodable {
        struct Standings: Decodable {
            let season: String
            let cupIds: [String]
        }

        struct Analyses: Decodable {
            let shootings: Int
            let typeIds: [String]
        }

        /// A fictional list of a season's standings, and those of `level` the app can show.
        struct ListedStandings: Decodable {
            let level: String
            let cups: [ListedCup]
            let cupIds: [String]
        }

        let firstSeason: String
        let firstStandingsSeason: String
        let worldCupLevels: [String]
        let standings: Standings
        let listedStandings: ListedStandings
        let analyses: [Analyses]
    }

    static func scope() throws -> Scope {
        let url = try #require(
            Bundle.module.url(forResource: "archive-scope", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Scope.self, from: Data(contentsOf: url))
    }

    @Test func seasonsTheAppShows() throws {
        let scope = try Self.scope()
        #expect(SeasonID.firstWithRaces.rawValue == scope.firstSeason)
        #expect(SeasonID.firstWorldCup.rawValue == scope.firstStandingsSeason)
        #expect(Circuit.worldCup.firstSeason == .firstWithRaces)
        #expect(Circuit.worldCup.firstStandingsSeason == .firstWorldCup)
    }

    /// The IBU Cup's calendar and standings go back to 1998-99, after the oldest season the server
    /// archives for every circuit.
    @Test func seasonsOfTheIBUCup() throws {
        let scope = try Self.scope()
        let seasons = SeasonID.since(Circuit.ibuCup.firstSeason, now: date("2026-12-09T12:00:00Z"))
        #expect(seasons.first?.displayName == "2026-27")
        #expect(seasons.last?.displayName == "1998-99")
        #expect(Circuit.ibuCup.firstSeason > SeasonID(rawValue: scope.firstSeason))
        #expect(Circuit.ibuCup.firstStandingsSeason == Circuit.ibuCup.firstSeason)
    }

    @Test func circuitsOfTheWorldCup() throws {
        #expect(Circuit.worldCup.resultLevels == Set(try Self.scope().worldCupLevels))
    }

    @Test func standingsOfASeason() throws {
        let standings = try Self.scope().standings
        let season = SeasonID(rawValue: standings.season)
        let cupIDs = RaceCategory.withStandings.flatMap { category in
            StandingsDiscipline.allCases.map { Cup.worldCupID(season, category: category, discipline: $0) }
        }
        #expect(cupIDs == standings.cupIds)
    }

    /// The IBU Cup's standings, those of its level a season lists.
    @Test func standingsTheSeasonLists() throws {
        let listed = try Self.scope().listedStandings
        #expect(Circuit.ibuCup.level == listed.level)
        let found = RaceCategory.withStandings.flatMap { category in
            StandingsDiscipline.allCases.compactMap {
                Cup.listed(in: listed.cups, circuit: .ibuCup, category: category, discipline: $0)
            }
        }
        #expect(Set(found) == Set(listed.cupIds))
        #expect(found.count == listed.cupIds.count)
    }

    @Test func rankingsOfARace() throws {
        for example in try Self.scope().analyses {
            #expect(RaceAnalysis.all(shootings: example.shootings).map(\.typeID) == example.typeIds)
        }
    }
}
