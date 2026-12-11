import Foundation
import Testing

@testable import BiathlonKit

/// The favourite kept in view on a race being run: which row, which edge, how far to scroll, and where
/// the athlete is, on races built by hand.
struct FavoriteInViewTests {
    typealias Side = FavoriteInView.Side

    /// The list shows from 100 to 700, uncovered.
    static let visible = 100.0...700.0

    /// The bar shows as the row leaves, more than a sliver of it never covered.
    @Test(arguments: [
        (200.0...260.0, Side.onScreen),
        // At the foot, 8 points showing, then 7.
        (692.0...752.0, .onScreen),
        (693.0...753.0, .below),
        // At the top, under the bars over the list.
        (48.0...108.0, .onScreen),
        (47.0...107.0, .above),
        ((-400.0)...(-340.0), .above),
        (1_200.0...1_260.0, .below),
    ])
    func theSideIsTheEdgeTheRowLeftBy(row: ClosedRange<Double>, side: Side) {
        #expect(FavoriteInView.side(of: row, in: Self.visible) == side)
    }

    /// A row not laid out yet, of no height, never shows.
    @Test func aRowOfNoHeightIsOffScreen() {
        #expect(FavoriteInView.side(of: 500.0...500.0, in: Self.visible) == .below)
        #expect(FavoriteInView.side(of: 200.0...200.0, in: Self.visible) == .above)
    }

    /// The scroll that sets the row's middle on the middle of what the list shows.
    @Test func theScrollCentresTheRow() {
        #expect(FavoriteInView.scroll(centering: 1_000.0...1_060.0, in: Self.visible) == 630)
        #expect(FavoriteInView.scroll(centering: (-200.0)...(-140.0), in: Self.visible) == -570)
        #expect(FavoriteInView.scroll(centering: 370.0...430.0, in: Self.visible) == 0)
    }

    /// As a row fades out of its place and into its new one, the view that came last speaks for it:
    /// the one leaving moves on, then goes, and neither changes the frame.
    @Test func theViewThatCameLastSpeaksForTheRow() {
        var reports = FavoriteInView.Reports<String, Double>()
        reports.appeared("old")
        var heard = reports.report(100, by: "old")
        #expect(heard)
        reports.appeared("new")
        heard = reports.report(110, by: "old")
        #expect(!heard)
        #expect(reports.frame == 100)
        heard = reports.report(300, by: "new")
        #expect(heard)
        var gone = reports.lost("old")
        #expect(!gone)
        #expect(reports.frame == 300)
        gone = reports.lost("new")
        #expect(gone)
        #expect(reports.frame == nil)
    }

    /// A view may tell its frame before it comes: heard once it does.
    @Test func aFrameToldBeforeTheViewCameIsHeardWhenItDoes() {
        var reports = FavoriteInView.Reports<String, Double>()
        reports.appeared("old")
        reports.report(100, by: "old")
        reports.report(300, by: "new")
        #expect(reports.frame == 100)
        let heard = reports.appeared("new")
        #expect(heard)
        #expect(reports.frame == 300)
    }

    /// Before any view came, the first to tell is heard; the same frame again changes nothing.
    @Test func withNoViewYetTheFirstFrameIsHeard() {
        var reports = FavoriteInView.Reports<String, Double>()
        var heard = reports.report(100, by: "row")
        #expect(heard)
        heard = reports.report(100, by: "row")
        #expect(!heard)
        #expect(reports.frame == 100)
    }

    /// An athlete followed, and one of a nation followed.
    static let favorites = FavoriteSet(athleteIDs: ["IBU4"], nations: ["NOR"])

    /// An athlete with an IBU ID and a nation, timed at each point given at the rank given there.
    static func athlete(
        _ bib: String, nation: String, _ passings: (point: Int, rank: Int)..., irm: String? = nil, start: Date? = nil,
        shootings: [LiveRace.Shooting] = []
    ) -> LiveRace.Athlete {
        LiveRace.Athlete(
            bib: bib, athleteID: "IBU\(bib)", name: "ATHLETE \(bib)", shortName: nil, nation: nation, start: start,
            irm: irm,
            passings: passings.map { point, rank in
                LiveRace.Passing(
                    point: "P\(point)", time: .seconds(point * 600 + rank), rank: rank, behind: .seconds(rank - 1))
            },
            shootings: shootings)
    }

    /// Head to head, the best placed is the favourite first in the race order, whoever is followed, by
    /// name or by nation.
    @Test func headToHeadTheBestPlacedIsTheFirstInTheRaceOrder() {
        let race = liveRace(
            4, Self.athlete("1", nation: "FRA", (1, 1), (2, 1)), Self.athlete("2", nation: "NOR", (1, 3)),
            Self.athlete("3", nation: "GER", (1, 2), (2, 3)), Self.athlete("4", nation: "SWE", (1, 4), (2, 2)))
        let board = LiveRaceOrder(race).board(OutOfRaceLedger(), at: .now)
        #expect(board.main.map(\.id) == ["1", "4", "3", "2"])
        #expect(board.favorite(in: race, favorites: Self.favorites)?.id == "4")
        #expect(board.favorite(in: race, favorites: FavoriteSet(athleteIDs: [], nations: ["NOR"]))?.id == "2")
        #expect(board.favorite(in: race, favorites: FavoriteSet(athleteIDs: [], nations: ["ITA"])) == nil)
    }

    /// A favourite set aside below the race order is kept in view only when no other is in it.
    @Test func aFavouriteSetAsideComesAfterThoseInTheRace() {
        let race = liveRace(
            4, Self.athlete("1", nation: "FRA", (1, 1), (2, 1)), Self.athlete("2", nation: "NOR", (1, 2), irm: "DNF"),
            Self.athlete("4", nation: "SWE", (1, 3)))
        var ledger = OutOfRaceLedger()
        ledger.note(LiveRaceOrder(race), at: .now)
        let board = LiveRaceOrder(race).board(ledger, at: .now)
        #expect(board.aside.map(\.id) == ["2"])
        #expect(board.favorite(in: race, favorites: Self.favorites)?.id == "4")
        #expect(board.favorite(in: race, favorites: FavoriteSet(athleteIDs: [], nations: ["NOR"]))?.id == "2")
    }

    /// A relay team's row is no athlete's: its legs followed don't make it the favourite's.
    @Test func aRelayTeamIsNoAthletesRow() {
        let race = liveRace(
            3, Self.athlete("1-1", nation: "NOR", (1, 1)), Self.athlete("2-1", nation: "FRA", (1, 2)))
        let board = LiveRaceOrder(race).board(OutOfRaceLedger(), at: .now)
        #expect(board.main.map(\.id) == ["1", "2"])
        #expect(board.favorite(in: race, favorites: Self.favorites) == nil)
    }

    /// At a point held, those timed there come first by rank: a favourite timed beats one still to
    /// come, whatever their bibs; one set aside comes last.
    @Test func atAPointHeldTheBestPlacedIsTheFirstOnTheBoard() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var race = liveRace(
            3, Self.athlete("2", nation: "NOR", start: start + 30),
            Self.athlete("4", nation: "SWE", (1, 3), start: start + 60),
            Self.athlete("6", nation: "NOR", (1, 2), irm: "DNF", start: start + 90),
            Self.athlete("8", nation: "FRA", (1, 1), start: start + 120))
        race.updatedAt = start + 600
        var standings = HeldPointStandings()
        standings.update(race, holding: "P1", at: start)
        #expect(standings.rows.map(\.id) == ["8", "6", "4", "2"])
        #expect(standings.favorite(in: Self.favorites)?.id == "6")
        #expect(standings.favorite(in: FavoriteSet(athleteIDs: ["IBU4", "IBU2"], nations: []))?.id == "4")

        // Out of the race, the athlete at 2 leaves the board once the ledger's grace is over.
        race.athletes = race.athletes.map { athlete in
            athlete.bib == "2" ? Self.athlete("2", nation: "NOR", irm: "DNS", start: start + 30) : athlete
        }
        standings.update(race, at: start + 1)
        standings.update(race, at: start + 1 + OutOfRaceLedger.grace)
        #expect(standings.rows.last?.state == .aside)
        #expect(standings.favorite(in: FavoriteSet(athleteIDs: ["IBU2", "IBU8"], nations: []))?.id == "8")
        #expect(standings.favorite(in: FavoriteSet(athleteIDs: ["IBU2"], nations: []))?.id == "2")
    }

    /// Where an athlete is: out of the race first, then shooting, then the furthest point passed, else
    /// when they start, while they have yet to.
    @Test func whereaboutsSayWhereTheAthleteIs() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let shooting = LiveRace.Shooting(
            lane: 7, shots: [true, false], targets: [true, false, false, false, false], penalties: 1, done: false)
        let done = LiveRace.Shooting(lane: 3, penalties: 0, done: true)
        var race = liveRace(
            4, Self.athlete("1", nation: "NOR", (1, 1), (2, 1), irm: "DNF"),
            Self.athlete("2", nation: "NOR", (1, 2), shootings: [done, shooting]),
            Self.athlete("3", nation: "NOR", (2, 2), (1, 3), shootings: [done]),
            Self.athlete("4", nation: "NOR", start: start + 60), Self.athlete("5", nation: "NOR", start: start - 60))
        race.updatedAt = start
        let whereabouts = race.athletes.map(race.whereabouts(of:))
        let p2 = try #require(race.points.first { $0.id == "P2" })
        #expect(
            whereabouts == [
                .out(irm: "DNF"), .shooting(2, lane: 7, targets: [true, false, false, false, false]), .passed(p2),
                .notTimed(starts: start + 60), .notTimed(starts: nil),
            ])
    }
}
