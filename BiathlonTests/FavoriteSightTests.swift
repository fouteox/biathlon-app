import BiathlonKit
import Foundation
import Testing
import UIKit

@testable import Biathlon

/// Where the favourite's row stands on the list of a race being run, for the bar that stands in for it.
@MainActor struct FavoriteSightTests {
    /// The list from under the navigation bar to over the bar under it, in the window's coordinates.
    private static let list = CGRect(x: 0, y: 132, width: 402, height: 656)

    /// No bar until the list tells what it shows; then the row's side as it tells its frame, and the side
    /// it left by once no view draws it.
    @Test func followsTheRowAcrossTheList() throws {
        let sight = FavoriteSight()
        sight.keep(try Self.pin("1"))
        #expect(!sight.shows(at: .below))
        sight.shows(Self.list)
        // A board too low on the list to be laid out yet: its rows are below.
        #expect(sight.shows(at: .below))

        let view = UUID()
        sight.appeared(view)
        sight.report(CGRect(x: 16, y: 400, width: 370, height: 66), by: view)
        #expect(sight.side == .onScreen)
        #expect(!sight.shows(at: .above) && !sight.shows(at: .below))

        // Scrolled up past the navigation bar, a sliver of it still shows.
        sight.report(CGRect(x: 16, y: 74, width: 370, height: 66), by: view)
        #expect(sight.side == .onScreen)
        sight.report(CGRect(x: 16, y: 72, width: 370, height: 66), by: view)
        #expect(sight.shows(at: .above))

        // Its cell reused for another row: it stays where it left by.
        sight.lost(view)
        #expect(sight.frame == nil)
        #expect(sight.shows(at: .above))
    }

    /// The bar under the list taking the favourite's line covers the row just over it: below, then.
    @Test func aBarThatGrowsCoversTheRow() throws {
        let sight = FavoriteSight()
        sight.keep(try Self.pin("1"))
        sight.shows(Self.list)
        let view = UUID()
        sight.appeared(view)
        sight.report(CGRect(x: 16, y: 750, width: 370, height: 66), by: view)
        #expect(sight.side == .onScreen)
        sight.shows(CGRect(x: 0, y: 132, width: 402, height: 610))
        #expect(sight.shows(at: .below))
        // Brought to the middle of what the list shows: from 132 to 742, its middle at 437.
        #expect(sight.centering == CGFloat(783 - 437))
    }

    /// Another favourite, best placed now, is another row, still to tell where it stands; the same one
    /// moving up keeps its place.
    @Test func anotherFavoriteStartsOver() throws {
        let sight = FavoriteSight()
        sight.keep(try Self.pin("1"))
        sight.shows(Self.list)
        let view = UUID()
        sight.appeared(view)
        sight.report(CGRect(x: 16, y: 400, width: 370, height: 66), by: view)
        sight.keep(try Self.pin("1", rank: 1))
        #expect(sight.side == .onScreen)
        #expect(sight.pin?.rank == 1)
        sight.keep(try Self.pin("2"))
        #expect(sight.frame == nil)
        #expect(sight.shows(at: .below))
        sight.keep(nil)
        #expect(!sight.shows(at: .below))
    }

    /// Set aside once out of the race, the favourite's row lies on the board below the one they left:
    /// below, whichever side the row they left was on, once its view lets it go.
    @Test func aFavoriteSetAsideIsBelow() throws {
        let sight = FavoriteSight()
        sight.keep(try Self.pin("1"))
        sight.shows(Self.list)
        let view = UUID()
        sight.appeared(view)
        // Above the screen, then back on it.
        sight.report(CGRect(x: 16, y: 40, width: 370, height: 66), by: view)
        #expect(sight.shows(at: .above))
        sight.report(CGRect(x: 16, y: 400, width: 370, height: 66), by: view)
        #expect(sight.side == .onScreen)

        sight.keep(try Self.pin("1", on: .aside))
        // The row they left still draws them until its view lets go.
        #expect(sight.side == .onScreen)
        sight.lost(view)
        #expect(sight.frame == nil)
        #expect(sight.shows(at: .below))
    }

    /// The list to scroll for the row is the one its board lies in, as the row last told: not another
    /// race's, open under a sheet. Another favourite's row is still to tell it.
    @Test func theListIsTheOneTheRowLiesIn() throws {
        let sight = FavoriteSight()
        sight.keep(try Self.pin("1"))
        #expect(sight.list == nil)
        let list = UICollectionView(frame: Self.list, collectionViewLayout: UICollectionViewFlowLayout())
        let board = StandingsBoardMeasure()
        board.list = list
        let view = UUID()
        sight.appeared(view)
        sight.report(CGRect(x: 16, y: 400, width: 370, height: 66), by: view, on: board)
        #expect(sight.list === list)
        sight.keep(try Self.pin("2"))
        #expect(sight.list == nil)
    }

    /// A tap asks the list for the row, and once brought, VoiceOver's focus.
    @Test func aTapBringsTheRowThenFocus() {
        let sight = FavoriteSight()
        sight.bring()
        #expect(sight.bringing == 1)
        #expect(sight.focusing == 0)
        sight.brought()
        #expect(sight.focusing == 1)
    }

    /// The bar says where the favourite is: shooting with the lane, or the point passed with the gap.
    @Test func thePinTellsWhereTheyAre() throws {
        let race = try Self.race()
        let shooting = FavoritePin(
            try #require(race.athletes.first { $0.bib == "1" }), rank: 2, of: race, on: .main, women: false)
        #expect(shooting.whereabouts == .shooting(1, lane: 4, targets: [true, false, false, false, false]))
        #expect(shooting.shooting?.hitTargets == [true, false, false, false, false])
        #expect(shooting.number == nil)
        let passed = FavoritePin(
            try #require(race.athletes.first { $0.bib == "2" }), rank: 1, gap: .seconds(4), of: race, on: .main,
            women: false)
        #expect(passed.number == 1)
        #expect(passed.gap == .seconds(4))
        #expect(passed.shooting == nil)
    }

    private static func pin(_ bib: String, rank: Int = 2, on board: FavoritePin.Board = .main) throws -> FavoritePin {
        let race = try race()
        let athlete = try #require(race.athletes.first { $0.bib == bib })
        return FavoritePin(athlete, rank: rank, of: race, on: board, women: false)
    }

    private static func race() throws -> LiveRace {
        let json = """
            {
              "points": [
                {"id": "I1", "kind": "split", "km": 2},
                {"id": "ST1", "kind": "shooting", "km": 3.3},
                {"id": "finish", "kind": "finish", "km": 10}
              ],
              "athletes": [
                {"bib": "1", "name": "ONE A.", "nation": "NOR", "start": 1765440000000,
                 "passings": [{"point": "I1", "time": 302000, "rank": 2, "behind": 4000}],
                 "shootings": [{"lane": 4, "targets": [true, false, false, false, false], "penalties": 4, "done": false}]},
                {"bib": "2", "name": "TWO B.", "nation": "FRA", "start": 1765440030000,
                 "passings": [{"point": "I1", "time": 298000, "rank": 1, "behind": 0}], "shootings": []}
              ]
            }
            """
        return try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
    }
}
