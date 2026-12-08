import Foundation
import Testing

@testable import BiathlonKit

struct AthleteIndexTests {
    private static func athlete(_ given: String, _ family: String, results: Int = 0) -> IndexedAthlete {
        IndexedAthlete(
            id: "\(given) \(family)", familyName: family, givenName: given, nation: "FRA", results: results)
    }

    private static func names(_ text: String, among athletes: [IndexedAthlete]) -> [String] {
        AthleteIndex(athletes).search(text).map(\.name)
    }

    /// `Fixtures/athlete-index.json`, as the server serves it (`server/test/archiver.test.ts`).
    static func serverIndex() throws -> String {
        let url = try #require(
            Bundle.module.url(forResource: "athlete-index", withExtension: "json", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: The server's index

    @Test func decodesTheServersIndex() async throws {
        let server = ServerStub(["GET /v1/athletes": [.init(200, try Self.serverIndex())]])

        let athletes = try await server.client.athletes()

        #expect(athletes.map(\.id) == ["BTFRA1", "BTFRA3", "BTNOR2"])
        #expect(
            athletes.first
                == IndexedAthlete(id: "BTFRA1", familyName: "MARTEL", givenName: "Hugo", nation: "FRA", results: 2))
        #expect(athletes.first?.name == "Hugo MARTEL")
    }

    @Test func keepsTheIndexItDownloadsForTheNextLaunch() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let server = ServerStub(["GET /v1/athletes": [.init(200, try Self.serverIndex()), .init(503)]])
        let directory = AthleteDirectory(server: server.client, file: file)
        #expect(await directory.savedIndex() == nil)

        #expect(try await directory.latestIndex().search("martel").map(\.id) == ["BTFRA1"])

        // The next launch, while the server fails.
        let next = AthleteDirectory(server: server.client, file: file)
        await #expect(throws: ServerError.self) { try await next.latestIndex() }
        #expect(await next.savedIndex()?.search("martel").map(\.id) == ["BTFRA1"])
    }

    // MARK: Search

    @Test func blankTextFindsNobody() {
        #expect(Self.names(" \n", among: [Self.athlete("Hugo", "MARTEL")]).isEmpty)
    }

    @Test func findsAnAthleteByEitherNameInAnyOrderWhateverTheCase() {
        let athletes = [Self.athlete("Hugo", "MARTEL"), Self.athlete("Aksel", "VANGEN")]
        for text in ["martel", "HUGO", "Hugo Martel", "martel hugo", "  hugo   martel "] {
            #expect(Self.names(text, among: athletes) == ["Hugo MARTEL"])
        }
        #expect(Self.names("hugo vangen", among: athletes).isEmpty)
    }

    @Test func theLastWordMayBeUnfinishedTheOthersAreWhole() {
        let athletes = [Self.athlete("Quentin", "FILLON MAILLET")]
        #expect(Self.names("fil", among: athletes) == ["Quentin FILLON MAILLET"])
        #expect(Self.names("fillon mai", among: athletes) == ["Quentin FILLON MAILLET"])
        #expect(Self.names("fil maillet", among: athletes).isEmpty)
    }

    @Test func ignoresAccentsAndTheLettersTheyComeFrom() {
        let athletes = [Self.athlete("Chloé", "BERTIN"), Self.athlete("Bjørn", "LIEN"), Self.athlete("Mats", "KUEHN")]
        #expect(Self.names("chloe", among: athletes) == ["Chloé BERTIN"])
        #expect(Self.names("bjorn", among: athletes) == ["Bjørn LIEN"])
        #expect(Self.names("BJØRN LIEN", among: athletes) == ["Bjørn LIEN"])
        #expect(Self.names("Bertín", among: athletes) == ["Chloé BERTIN"])
        // An umlaut the IBU writes "ue", one typo away.
        #expect(Self.names("kühn", among: athletes) == ["Mats KUEHN"])
    }

    @Test func splitsNamesAtHyphensAndApostrophes() {
        let athletes = [Self.athlete("Anne-Sophie", "D'ARCY")]
        for text in ["sophie", "anne sophie", "darcy", "arcy", "d'arcy"] {
            #expect(Self.names(text, among: athletes) == ["Anne-Sophie D'ARCY"])
        }
    }

    /// As Typesense's `typo_tokens_threshold`: typos only when no athlete matches without.
    @Test func toleratesTyposOnlyWhenNoAthleteMatchesWithout() {
        let athletes = [Self.athlete("Hugo", "MARTEL"), Self.athlete("Maren", "LIEN")]
        #expect(Self.names("mart", among: athletes) == ["Hugo MARTEL"])
        #expect(Self.names("nart", among: athletes) == ["Hugo MARTEL"])
    }

    /// As Typesense's `min_len_1typo` and `min_len_2typo`.
    @Test func allowsOneTypoFromFourLettersAndTwoFromSeven() {
        let athletes = [Self.athlete("Felix", "KESSLER")]
        #expect(Self.names("kex", among: athletes).isEmpty)
        #expect(Self.names("kezs", among: athletes) == ["Felix KESSLER"])
        #expect(Self.names("kezz", among: athletes).isEmpty)
        #expect(Self.names("kezzle", among: athletes).isEmpty)
        #expect(Self.names("kezzler", among: athletes) == ["Felix KESSLER"])
        #expect(Self.names("kezzlerr", among: athletes).isEmpty)
    }

    @Test func ranksFewerTyposFirstThenWholeWordsThenMoreResults() {
        let athletes = [
            Self.athlete("Anton", "BOEHM", results: 500), Self.athlete("Tarjei", "BOE", results: 50),
            Self.athlete("Johannes", "BOE", results: 100), Self.athlete("Lina", "HARTMAN", results: 100),
            Self.athlete("Lena", "HARTMANN", results: 1),
        ]
        #expect(Self.names("boe", among: athletes) == ["Johannes BOE", "Tarjei BOE", "Anton BOEHM"])
        #expect(Self.names("lena hartmamn", among: athletes) == ["Lena HARTMANN", "Lina HARTMAN"])
    }
}
