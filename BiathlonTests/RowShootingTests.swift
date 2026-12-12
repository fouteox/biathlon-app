import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// An athlete's shooting on their own row: when the row shows it, what VoiceOver says of it in each
/// language the app ships, and that it changes the row of its athlete alone, never the order.
struct RowShootingTests {
    /// The second shooting under way on lane 4: a hit, a miss, two hits, one to shoot.
    private static let underWay = #"{"lane": 4, "shots": [true, false, true, true], "penalties": 1, "done": false}"#
    private static let first = #"{"lane": 7, "shots": [true, true, true, true, true], "penalties": 0, "done": true}"#
    /// The second shooting once left: four hits and a miss.
    private static let left = #"{"lane": 4, "shots": [true, false, true, true, true], "penalties": 1, "done": true}"#

    @Test func showsTheLatestShootingWhileOnTheRange() throws {
        let shooting = try #require(RowShooting(athlete: Self.athlete(1, shootings: [Self.first, Self.underWay])))
        #expect(shooting.number == 2)
        #expect(shooting.onRange)
        #expect(shooting.lane == 4)
        #expect(shooting.hits == 3)
    }

    /// Once left, the result, without the lane, which tells nothing more.
    @Test func keepsTheResultOnceLeft() throws {
        let shooting = try #require(RowShooting(athlete: Self.athlete(1, shootings: [Self.first, Self.left])))
        #expect(shooting.number == 2)
        #expect(!shooting.onRange)
        #expect(shooting.lane == nil)
        #expect(shooting.hits == 4)
    }

    /// Before the first shooting, nothing; out of the race, the range is no longer the athlete's.
    @Test func showsNothingBeforeTheFirstShootingNorOutOfTheRace() throws {
        #expect(RowShooting(athlete: try Self.athlete(1, shootings: [])) == nil)
        #expect(RowShooting(athlete: try Self.athlete(1, irm: "DNF", shootings: [Self.underWay])) == nil)
    }

    @Test(arguments: [
        ("en", "at shooting 2, lane 4, 3 hits, 1 miss, 1 to shoot"),
        ("fr", "au tir 2, couloir 4, 3 touchées, 1 manquée, 1 à tirer"),
        ("de", "beim Schießen 2, Schießbahn 4, 3 Treffer, 1 Fehler, 1 ausstehend"),
    ])
    func saysTheShootingUnderWay(language: String, words: String) throws {
        let shooting = try #require(RowShooting(athlete: Self.athlete(1, shootings: [Self.first, Self.underWay])))
        #expect(shooting.spoken(locale: Locale(identifier: language)) == words)
    }

    @Test(arguments: [
        ("en", "Shooting 2, 4 hits, 1 miss"),
        ("fr", "Tir 2, 4 touchées, 1 manquée"),
        ("de", "Schießen 2, 4 Treffer, 1 Fehler"),
    ])
    func saysTheResultOnceLeft(language: String, words: String) throws {
        let shooting = try #require(RowShooting(athlete: Self.athlete(1, shootings: [Self.first, Self.left])))
        #expect(shooting.spoken(locale: Locale(identifier: language)) == words)
    }

    /// The lane unknown, the shooting alone; the targets alone when the source tells no shots.
    @Test func saysWhatTheSourceTells() throws {
        let shooting = try #require(
            RowShooting(
                athlete: Self.athlete(
                    1, shootings: [#"{"targets": [true, true, false, false, false], "penalties": 0, "done": false}"#])))
        #expect(shooting.hits == 2)
        #expect(shooting.spoken(locale: Locale(identifier: "en")) == "at shooting 1, 2 of 5 targets hit")
        #expect(shooting.spoken(locale: Locale(identifier: "fr")) == "au tir 1, 2 cibles touchées sur 5")
    }

    /// An athlete coming onto the range changes their own row of the race order, and neither another's
    /// nor the order: no row moves because someone shoots.
    @MainActor @Test func aShootingChangesItsOwnRowOfTheRaceOrderAlone() throws {
        let before = try Self.headToHead(shooting: [])
        let during = try Self.headToHead(shooting: [Self.underWay])
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        let was = RaceOrderBoard(race: before, favorites: favorites)
        let now = RaceOrderBoard(race: during, favorites: favorites)
        #expect(now.main.map(\.id) == was.main.map(\.id))
        #expect(now.rows == was.rows)
        for (row, old) in zip(now.main, was.main) where row.id != "2" {
            #expect(row == old)
        }
        #expect(now.main.first { $0.id == "2" }?.shooting?.onRange == true)
    }

    /// At an interval start's point held as well: the standings keep their order, and only the
    /// shooter's row tells it.
    @MainActor @Test func aShootingChangesItsOwnRowOfTheStandingsAtThePointHeldAlone() throws {
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        var standings = HeldPointStandings()
        let before = try Self.headToHead(shooting: [])
        standings.update(before, holding: "I1", at: .now, favorites: favorites)
        let was = HeldPointBoard(standings, race: before, favorites: favorites)
        let during = try Self.headToHead(shooting: [Self.underWay])
        let update = standings.update(during, holding: "I1", at: .now, favorites: favorites)
        let now = HeldPointBoard(standings, race: during, favorites: favorites)
        #expect(update.change == .still)
        #expect(now.main.map(\.id) == was.main.map(\.id))
        for (row, old) in zip(now.main, was.main) where row.id != "2" {
            #expect(row == old)
        }
        #expect(now.main.first { $0.id == "2" }?.shooting?.onRange == true)
    }

    /// Three athletes timed at the first split, bib 2 with `shooting`, `shooting` as JSON.
    private static func headToHead(shooting: [String]) throws -> LiveRace {
        let athletes = try (1...3).map { bib in
            try json(bib, passings: [passing(at: "I1", rank: bib)], shootings: bib == 2 ? shooting : [])
        }
        let json = #"""
            {"points": [{"id": "I1", "kind": "split", "km": 2}, {"id": "ST1", "kind": "shooting"},
                        {"id": "finish", "kind": "finish"}],
             "athletes": [\#(athletes.joined(separator: ", "))]}
            """#
        return try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
    }

    /// An athlete as the server writes them.
    private static func json(_ bib: Int, irm: String? = nil, passings: [String] = [], shootings: [String]) throws
        -> String
    {
        let out = irm.map { #", "irm": "\#($0)""# } ?? ""
        return #"""
            {"bib": "\#(bib)", "ibuId": "IBU\#(bib)", "name": "ATHLETE \#(bib)"\#(out),
             "passings": [\#(passings.joined(separator: ", "))], "shootings": [\#(shootings.joined(separator: ", "))]}
            """#
    }

    private static func athlete(_ bib: Int, irm: String? = nil, shootings: [String]) throws -> LiveRace.Athlete {
        let text = try json(bib, irm: irm, shootings: shootings)
        return try JSONDecoder().decode(LiveRace.Athlete.self, from: Data(text.utf8))
    }

    /// Ranked `rank` at `point`, a second behind the one before.
    private static func passing(at point: String, rank: Int) -> String {
        let behind = (rank - 1) * 1_000
        return #"{"point": "\#(point)", "time": \#(300_000 + behind), "rank": \#(rank), "behind": \#(behind)}"#
    }
}
