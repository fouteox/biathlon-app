import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// The favourites' highlights in the bar under a race being run: their words in each language the app
/// ships, what the bar's line shows, and the queue it keeps.
@MainActor struct HighlightBarTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Words

    @Test(arguments: [
        ("en", "1", false, "Clean at shooting 1"),
        ("fr", "1", false, "Sans faute au tir 1"),
        ("de", "1", false, "Fehlerfrei beim Schießen 1"),
        ("en", "2", false, "2 penalties at shooting 1"),
        ("fr", "2", false, "2 fautes au tir 1"),
        ("de", "2", false, "2 Fehler beim Schießen 1"),
        ("en", "3", false, "1 penalty at shooting 1"),
        ("fr", "3", false, "1 faute au tir 1"),
    ])
    func tellsAShooting(language: String, bib: String, women: Bool, words: String) throws {
        let highlight = try Self.highlight(of: bib, shooting: true)
        #expect(highlight.words(women: women, locale: Locale(identifier: language)) == words)
    }

    @Test(arguments: [
        ("en", "1", false, "1st at the finish"),
        ("fr", "1", false, "1er à l'arrivée"),
        ("fr", "1", true, "1re à l'arrivée"),
        ("de", "1", true, "1. im Ziel"),
        ("en", "2", false, "4th at the finish, +12.4"),
        ("fr", "2", true, "4e à l'arrivée, +12.4"),
        ("de", "2", false, "4. im Ziel, +12.4"),
    ])
    func tellsAFinishWithThePlaceAsAnOrdinal(language: String, bib: String, women: Bool, words: String) throws {
        let highlight = try Self.highlight(of: bib, shooting: false)
        #expect(highlight.words(women: women, locale: Locale(identifier: language)) == words)
    }

    /// In a relay, the spare rounds used after the shooting.
    @Test(arguments: [
        ("en", "Clean at shooting 1, 2 spare rounds"),
        ("fr", "Sans faute au tir 1, 2 pioches"),
        ("de", "Fehlerfrei beim Schießen 1, 2 Nachlader"),
    ])
    func tellsTheSpareRoundsOfARelay(language: String, words: String) throws {
        let relay = try Self.relay().highlights(relay: true)
        let highlight = try #require(relay.first { $0.bib == "3-1" })
        #expect(highlight.words(women: false, locale: Locale(identifier: language)) == words)
        let one = try #require(relay.first { $0.bib == "4-1" })
        #expect(one.words(women: false, locale: Locale(identifier: "fr")) == "Sans faute au tir 1, 1 pioche")
        let none = try #require(relay.first { $0.bib == "5-1" })
        #expect(none.words(women: false, locale: Locale(identifier: "en")) == "Clean at shooting 1")
    }

    /// VoiceOver hears who, then what.
    @Test func speaksTheAthleteThenTheHighlight() throws {
        let highlight = try Self.highlight(of: "2", shooting: true)
        #expect(highlight.spoken(women: false, locale: Locale(identifier: "en")) == "TWO B.: 2 penalties at shooting 1")
        #expect(highlight.spoken(women: false, locale: Locale(identifier: "fr")) == "TWO B. : 2 fautes au tir 1")
    }

    @Test(arguments: [("en", 1, "1 more waiting"), ("en", 3, "3 more waiting"), ("fr", 2, "2 autres en attente")])
    func saysHowManyWait(language: String, count: Int, words: String) {
        var resource = LocalizedStringResource.highlightsWaiting(count)
        resource.locale = Locale(identifier: language)
        #expect(String(localized: resource) == words)
    }

    // MARK: The bar's line

    /// A highlight takes the line; without one, the athlete's line; without either, nothing.
    @Test func theLineShowsAHighlightFirstThenTheAthlete() throws {
        let highlight = try Self.highlight(of: "1", shooting: true)
        let race = try Self.race()
        let pin = FavoritePin(
            try #require(race.athletes.first), rank: 1, of: race, on: .main, women: false)
        #expect(LiveBarLine(highlight: highlight, pin: pin) == .highlight(highlight))
        #expect(LiveBarLine(highlight: highlight, pin: nil) == .highlight(highlight))
        #expect(LiveBarLine(highlight: nil, pin: pin) == .athlete(pin))
        #expect(LiveBarLine(highlight: nil, pin: nil) == .none)
    }

    /// The race as the screen opens tells nothing: its highlights were there before. Those of a later
    /// update show one at a time, the athlete locked on's first, a badge saying how many wait; each
    /// for 4.5 seconds, then nothing.
    @Test func showsTheNewHighlightsOneAtATime() throws {
        let bar = HighlightBar()
        let before = try Self.race(shot: false)
        let favorites = FavoriteSet(athleteIDs: ["IBU2", "IBU3"], nations: [])
        let first = bar.note(
            before, favorites: favorites, results: nil, locked: nil, jumps: 0, relay: nil, at: Self.start)
        #expect(!first.queued)
        #expect(bar.showing == nil)

        let after = try Self.race()
        let noted = bar.note(
            after, favorites: favorites, results: nil, locked: "1", jumps: 0, relay: nil, at: Self.start + 10)
        #expect(noted.queued)
        // The athlete locked on first, then the favourites, a shooting before a finish.
        #expect(noted.began?.id == "1/shooting1")
        #expect(bar.showing?.id == "1/shooting1")
        #expect(bar.favorites == ["2", "3"])
        let queued = bar.waiting
        #expect(queued >= 3)
        #expect(bar.nextChange == Self.start + 10 + HighlightReel.standardDwell)

        let next = bar.show(at: Self.start + 10 + HighlightReel.standardDwell)
        #expect(next != nil)
        #expect(next?.bib != "1" || next?.id == "1/finish/finish")
        #expect(bar.waiting == queued - 1)
        // Shown again at the same time, it begins nothing.
        #expect(bar.show(at: Self.start + 10 + HighlightReel.standardDwell) == nil)

        bar.show(at: Self.start + 10 + HighlightReel.standardDwell * Double(queued + 1))
        #expect(bar.showing == nil)
        #expect(bar.waiting == 0)
        #expect(bar.nextChange == nil)
    }

    /// A replay's jump empties the queue at once.
    @Test func aJumpEmptiesTheQueue() throws {
        let bar = HighlightBar()
        let favorites = FavoriteSet(athleteIDs: ["IBU2", "IBU3"], nations: [])
        bar.note(
            try Self.race(shot: false), favorites: favorites, results: nil, locked: nil, jumps: 0, relay: nil,
            at: Self.start)
        bar.note(
            try Self.race(), favorites: favorites, results: nil, locked: nil, jumps: 0, relay: nil, at: Self.start + 1)
        #expect(bar.showing != nil)
        let jumped = bar.note(
            try Self.race(), favorites: favorites, results: nil, locked: nil, jumps: 1, relay: nil, at: Self.start + 2)
        #expect(!jumped.queued)
        #expect(jumped.began == nil)
        #expect(bar.showing == nil)
        #expect(bar.waiting == 0)
    }

    // MARK: Races

    /// The highlight of `bib` in `race()`: their shooting, or their finish.
    private static func highlight(of bib: String, shooting: Bool) throws -> RaceHighlight {
        try #require(
            try race().highlights().first {
                guard $0.bib == bib else { return false }
                if case .shooting = $0.kind { return shooting }
                return !shooting
            })
    }

    /// Three athletes of an interval start, each past the range and the finish: 1 clean and first, 2
    /// with two penalties and fourth, 12.4 behind, 3 with one. Before they shot, `shot` false, past the
    /// first split only.
    private static func race(shot: Bool = true) throws -> LiveRace {
        func athlete(_ bib: Int, penalties: Int, rank: Int, behind: Int) -> String {
            let passings =
                shot
                ? #"{"point": "I1", "time": 300000, "rank": \#(rank), "behind": \#(behind / 10)}, {"point": "finish", "time": \#(1_500_000 + behind), "rank": \#(rank), "behind": \#(behind)}"#
                : #"{"point": "I1", "time": 300000, "rank": \#(rank), "behind": \#(behind / 10)}"#
            let shootings = shot ? #"{"lane": \#(bib), "penalties": \#(penalties), "done": true}"# : ""
            let names = ["ONE A.", "TWO B.", "THREE C."]
            return #"""
                {"bib": "\#(bib)", "ibuId": "IBU\#(bib)", "name": "\#(names[bib - 1])", "nation": "NOR",
                 "start": \#(1_765_440_000_000 + bib * 30000), "passings": [\#(passings)], "shootings": [\#(shootings)]}
                """#
        }
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 2},
                {"id": "ST1", "kind": "shooting", "km": 3.3},
                {"id": "finish", "kind": "finish", "km": 10}
              ],
              "athletes": [
                \(athlete(1, penalties: 0, rank: 1, behind: 0)),
                \(athlete(2, penalties: 2, rank: 4, behind: 12400)),
                \(athlete(3, penalties: 1, rank: 5, behind: 20000))
              ]
            }
            """
        return try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
    }

    /// A relay's first legs past the first shooting, clean: 3-1 with two spare rounds, 4-1 with one, 5-1
    /// with none.
    private static func relay() throws -> LiveRace {
        func leg(_ team: Int, spares: Int) -> String {
            #"""
            {"bib": "\#(team)-1", "name": "LEG \#(team)", "nation": "NOR", "passings": [],
             "shootings": [{"lane": \#(team), "penalties": 0, "spares": \#(spares), "done": true}]}
            """#
        }
        let json = """
            {
              "points": [
                {"id": "ST1", "kind": "shooting", "km": 2.5, "leg": 1},
                {"id": "finish", "kind": "finish", "km": 30}
              ],
              "athletes": [\(leg(3, spares: 2)), \(leg(4, spares: 1)), \(leg(5, spares: 0))]
            }
            """
        return try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
    }
}
