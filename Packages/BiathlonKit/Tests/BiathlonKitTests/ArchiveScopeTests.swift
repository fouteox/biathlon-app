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

        let firstSeason: String
        let firstStandingsSeason: String
        let worldCupLevels: [String]
        let standings: Standings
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
    }

    @Test func circuitsOfTheWorldCup() throws {
        #expect(AthleteResult.worldCupLevels == Set(try Self.scope().worldCupLevels))
    }

    @Test func standingsOfASeason() throws {
        let standings = try Self.scope().standings
        let season = SeasonID(rawValue: standings.season)
        let cupIDs = RaceCategory.withStandings.flatMap { category in
            StandingsDiscipline.allCases.map { Cup.worldCupID(season, category: category, discipline: $0) }
        }
        #expect(cupIDs == standings.cupIds)
    }

    @Test func rankingsOfARace() throws {
        for example in try Self.scope().analyses {
            #expect(RaceAnalysis.all(shootings: example.shootings).map(\.typeID) == example.typeIds)
        }
    }
}
