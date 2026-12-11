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
        let race = try JSONDecoder().decode(LiveRace.self, from: Data(Self.race.utf8))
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
                    HeldPointSection(race: race, favorites: favorites, category: nil, held: held)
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

    /// Two athletes of an interval start, both out of the race after the first split.
    private static let race = """
        {
          "points": [
            {"id": "I1", "kind": "split", "km": 2},
            {"id": "ST1", "kind": "shooting", "km": 3.3},
            {"id": "finish", "kind": "finish", "km": 10}
          ],
          "athletes": [
            {"bib": "1", "name": "ONE A.", "nation": "NOR", "start": 1765440000000, "irm": "DNF",
             "passings": [{"point": "I1", "time": 302000, "rank": 2, "behind": 4000}], "shootings": []},
            {"bib": "2", "name": "TWO B.", "nation": "FRA", "start": 1765440030000, "irm": "DNF",
             "passings": [{"point": "I1", "time": 298000, "rank": 1, "behind": 0}], "shootings": []}
          ]
        }
        """
}
