import BiathlonKit
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Biathlon

/// An interval start's standings at the point held, and how their board plays an update.
@MainActor struct HeldPointSectionTests {
    /// A plan that no longer starts from the rows shown, as once the reader's finger lifts after
    /// updates it held back, leaves the board to its own rules: rows arriving from afar count as moved.
    @Test func aStalePlanLeavesTheBoardItsOwnRules() {
        let plan = StandingsBoardPlan(from: ["1", "2", "3"], to: ["1", "2", "3", "4"], change: .slide)
        let shown = ["1", "2", "3", "4", "5"]
        let new = ["6", "7", "8", "9", "1", "2", "3", "4", "5"]
        let planned = StandingsBoardPlan.followed(plan, from: shown, to: new)
        #expect(planned == nil)
        let still = StandingsMove(from: shown, to: shown)
        #expect(StandingsBoardPlan.tells(planned, slide: still, arrivals: 4))
        #expect(!StandingsBoardPlan.tells(planned, slide: still, arrivals: 3))
    }

    /// A plan followed decides alone: its arrivals fade into their places whatever their number.
    @Test func aPlanFollowedDecides() {
        let plan = StandingsBoardPlan(from: ["1", "2"], to: ["3", "1", "2"], change: .slide, arrivals: ["3"])
        let planned = StandingsBoardPlan.followed(plan, from: ["1", "2"], to: ["3", "1", "2"])
        #expect(planned == plan)
        let still = StandingsMove(from: ["1", "2"], to: ["1", "2"])
        #expect(!StandingsBoardPlan.tells(planned, slide: still, arrivals: 4))
        let told = StandingsBoardPlan(from: ["1", "2"], to: ["2", "1"], change: .told)
        #expect(StandingsBoardPlan.tells(told, slide: still, arrivals: 0))
    }

    /// Everyone out of the race before the point held, set aside, leaves no row on the board there: the
    /// point the reader picks in the bar still takes the standings to it, where their times stand.
    @Test func takesThePointPickedWithNoRowOnTheBoard() async throws {
        let race = try Self.race(out: ["1", "2"])
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        let held = HeldPoint()
        held.picked = "finish"
        _ = held.update(race, at: .now, favorites: favorites)
        #expect(held.standings.point?.id == "finish")
        #expect(held.standings.main.isEmpty)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack {
                List {
                    HeldPointSection(
                        race: race, favorites: favorites, category: nil, held: held, sight: FavoriteSight(),
                        rangeOpen: .constant(false))
                }
            })
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))

        held.picked = "I1"
        let end = Date.now + 3
        while held.standings.point?.id != "I1", Date.now < end {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(held.standings.point?.id == "I1")
        #expect(held.standings.main.map(\.id) == ["2", "1"])
    }

    /// A row takes its form from the entry the board shows: while the board holds its rows under the
    /// reader's finger, an athlete the reader learns is out of the race keeps a whole row there, though
    /// the new board folds it.
    @Test func aRowTakesItsFormFromItsEntry() throws {
        let favorites = FavoriteSet(athleteIDs: [], nations: [])
        var standings = HeldPointStandings()
        let racing = try Self.race(out: [])
        standings.update(racing, holding: "finish", at: .now, favorites: favorites)
        let shown = HeldPointBoard(standings, race: racing, favorites: favorites)
        let out = try Self.race(out: ["1"])
        standings.update(out, at: .now + 1, favorites: favorites)
        let board = HeldPointBoard(standings, race: out, favorites: favorites)

        #expect(board.folded == ["1"])
        #expect(board.main.first { $0.id == "1" }?.isFolded == true)
        let held = try #require(shown.main.first { $0.id == "1" })
        #expect(!held.isFolded)
    }

    /// A row newly timed is tinted from when the board plays the update that times it, as once the
    /// reader's finger lifts, for the tint's whole length; a row timed before is not.
    @Test func aTintStartsWhenTheBoardPlaysTheUpdate() {
        let lifted = Date(timeIntervalSinceReferenceDate: 1000)
        var tints = StandingsBoardTints()
        tints.record(timed: ["1", "9#1"], before: ["1"], at: lifted, for: 2)
        #expect(!tints.contains("1"))
        #expect(tints.contains("9#1"))
        #expect(tints.nextExpiry == lifted + 2)
        tints.prune(at: lifted + 1.9)
        #expect(tints.contains("9#1"))
        tints.prune(at: lifted + 2)
        #expect(!tints.contains("9#1"))
        #expect(tints.nextExpiry == nil)
    }

    /// Two athletes of an interval start past the first split, those of `out` out of the race since.
    private static func race(out: Set<String>) throws -> LiveRace {
        func irm(_ bib: String) -> String { out.contains(bib) ? #", "irm": "DNF""# : "" }
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 2},
                {"id": "ST1", "kind": "shooting", "km": 3.3},
                {"id": "finish", "kind": "finish", "km": 10}
              ],
              "athletes": [
                {"bib": "1", "name": "ONE A.", "nation": "NOR", "start": 1765440000000\(irm("1")),
                 "passings": [{"point": "I1", "time": 302000, "rank": 2, "behind": 4000}], "shootings": []},
                {"bib": "2", "name": "TWO B.", "nation": "FRA", "start": 1765440030000\(irm("2")),
                 "passings": [{"point": "I1", "time": 298000, "rank": 1, "behind": 0}], "shootings": []}
              ]
            }
            """
        return try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
    }
}
