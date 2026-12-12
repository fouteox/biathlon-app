import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// A shooting's marks, and what VoiceOver says of them in each language the app ships: each count
/// only when there is one, in the order the marks show.
struct TargetsWordsTests {
    private static let underWay = shooting(#"{"shots": [true, false, true, true], "penalties": 1, "done": false}"#)
    private static let relay = shooting(
        #"{"shots": [true, false, true, false, true, false, true, true], "penalties": 0, "spares": 3, "done": true}"#)

    @Test func marksTheShotsInTheOrderFired() throws {
        let marks = try #require(Self.underWay.marks)
        #expect(marks.five == [.hit, .miss, .hit, .hit, .toFire])
        #expect(!marks.relay)
        let relay = try #require(Self.relay.marks)
        #expect(relay.five == [.hit, .miss, .hit, .miss, .hit])
        #expect(relay.spares == [.miss, .hit, .hit])
        #expect(relay.relay)
    }

    @Test(arguments: [
        ("en", "3 hits, 1 miss, 1 to shoot"),
        ("fr", "3 touchées, 1 manquée, 1 à tirer"),
        ("de", "3 Treffer, 1 Fehler, 1 ausstehend"),
    ])
    func saysAShootingUnderWay(language: String, words: String) throws {
        let marks = try #require(Self.underWay.marks)
        #expect(Targets.words(marks, locale: Locale(identifier: language)) == words)
    }

    @Test(arguments: [
        ("en", "5 hits"),
        ("fr", "5 touchées"),
        ("de", "5 Treffer"),
    ])
    func saysACleanShooting(language: String, words: String) throws {
        let marks = try #require(
            Self.shooting(#"{"shots": [true, true, true, true, true], "penalties": 0, "done": true}"#).marks)
        #expect(Targets.words(marks, locale: Locale(identifier: language)) == words)
    }

    @Test(arguments: [
        ("en", "5 to shoot"),
        ("fr", "5 à tirer"),
        ("de", "5 ausstehend"),
    ])
    func saysAShootingNotBegun(language: String, words: String) throws {
        let marks = try #require(Self.shooting(#"{"shots": [], "penalties": 0, "done": false}"#).marks)
        #expect(Targets.words(marks, locale: Locale(identifier: language)) == words)
    }

    @Test(arguments: [
        ("en", "3 hits, 2 misses, 2 spare rounds hit, 1 spare round missed"),
        ("fr", "3 touchées, 2 manquées, 2 balles de pioche touchées, 1 balle de pioche manquée"),
        ("de", "3 Treffer, 2 Fehler, 2 Nachlader getroffen, 1 Nachlader daneben"),
    ])
    func saysARelaysSpareRounds(language: String, words: String) throws {
        let marks = try #require(Self.relay.marks)
        #expect(Targets.words(marks, locale: Locale(identifier: language)) == words)
    }

    /// A shooting as the server sends it.
    private static func shooting(_ json: String) -> LiveRace.Shooting {
        try! JSONDecoder().decode(LiveRace.Shooting.self, from: Data(json.utf8))
    }
}
