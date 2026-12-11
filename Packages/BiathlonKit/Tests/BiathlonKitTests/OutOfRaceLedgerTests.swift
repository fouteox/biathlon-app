import Foundation
import Testing

@testable import BiathlonKit

/// Those out of the race in a race order, by the clock each test gives the ledger.
struct OutOfRaceLedgerTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A row seen out stays in place, folded, for ten seconds of the clock given, then moves aside.
    @Test func aRowOutStaysInPlaceForTheGraceThenMovesAside() {
        var ledger = OutOfRaceLedger()
        let racing = LiveRaceOrder(
            liveRace(3, liveAthlete("1", (1, 1)), liveAthlete("2", (1, 2)), liveAthlete("3", (1, 3))))
        #expect(ledger.note(racing, at: Self.start).isEmpty)
        let seen = Self.start + 42
        let out = LiveRaceOrder(
            liveRace(3, liveAthlete("1", (1, 1)), liveAthlete("2", (1, 2), irm: "DNF"), liveAthlete("3", (1, 3))))
        #expect(ledger.note(out, at: seen) == ["2"])
        #expect(ledger.note(out, at: seen + 1).isEmpty)
        for after: TimeInterval in [0, 5, 9.9] {
            let board = out.board(ledger, at: seen + after)
            #expect(board.main.map(\.id) == ["1", "2", "3"])
            #expect(board.aside.isEmpty)
        }
        let board = out.board(ledger, at: seen + OutOfRaceLedger.grace)
        #expect(board.main.map(\.id) == ["1", "3"])
        #expect(board.main.map(\.rank) == [1, 2])
        #expect(board.aside.map(\.id) == ["2"])
    }

    /// Those out already when the app first sees the race were out before the reader looked: aside
    /// at once, and nothing to announce. A race not loaded yet isn't seen.
    @Test func thoseOutBeforeTheAppLooksAreAsideAtOnce() {
        var ledger = OutOfRaceLedger()
        #expect(ledger.note(LiveRaceOrder(LiveRace()), at: Self.start).isEmpty)
        let order = LiveRaceOrder(
            liveRace(2, liveAthlete("1", (1, 1)), liveAthlete("2", (1, 2), irm: "DNF"), liveAthlete("3", irm: "DNS")))
        #expect(ledger.note(order, at: Self.start + 1).isEmpty)
        let board = order.board(ledger, at: Self.start + 1)
        #expect(board.main.map(\.id) == ["1"])
        #expect(board.aside.map(\.id) == ["2", "3"])
    }

    @Test func theLappedNeverMoveAside() {
        var ledger = OutOfRaceLedger()
        let order = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 1), (2, 1)), liveAthlete("2", (1, 2), irm: "LAP"),
                liveAthlete("3", (1, 3), (2, 2))))
        ledger.note(order, at: Self.start)
        ledger.note(order, at: Self.start + 1)
        let board = order.board(ledger, at: Self.start + 3_600)
        #expect(board.main.map(\.id) == ["1", "3", "2"])
        #expect(board.aside.isEmpty)
    }

    /// A row the feed puts back in the race is forgotten: out again, it starts a new grace.
    @Test func aRowBackInTheRaceIsForgotten() {
        var ledger = OutOfRaceLedger()
        let racing = LiveRaceOrder(liveRace(2, liveAthlete("1", (1, 1)), liveAthlete("2", (1, 2))))
        let out = LiveRaceOrder(liveRace(2, liveAthlete("1", (1, 1)), liveAthlete("2", (1, 2), irm: "DSQ")))
        ledger.note(racing, at: Self.start)
        ledger.note(out, at: Self.start + 1)
        ledger.note(racing, at: Self.start + 2)
        #expect(ledger.seen.isEmpty)
        #expect(ledger.note(out, at: Self.start + 30) == ["2"])
        #expect(out.board(ledger, at: Self.start + 35).aside.isEmpty)
        #expect(out.board(ledger, at: Self.start + 40).aside.map(\.id) == ["2"])
    }

    /// An update that tells a row out while others pass: the row folds, the screen can keep it as it
    /// was until the others are in their places, then fold it.
    @Test func aRowThatFoldsCanWaitForTheOthersToPass() {
        var ledger = OutOfRaceLedger()
        let before = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 1), (2, 1)), liveAthlete("2", (1, 2), (2, 2)), liveAthlete("3", (1, 3)),
                liveAthlete("4", (1, 4))))
        ledger.note(before, at: Self.start)
        let old = before.board(ledger, at: Self.start)
        // Bib 4 passes bib 3, and bib 2 is told out.
        let after = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 1), (2, 1)), liveAthlete("2", (1, 2), (2, 2), irm: "DNF"),
                liveAthlete("3", (1, 3)), liveAthlete("4", (1, 4), (2, 3))))
        ledger.note(after, at: Self.start + 1)
        let new = after.board(ledger, at: Self.start + 1)
        #expect(new.outChanges(from: old) == ["2"])
        let kept = new.keeping(["2"], as: old)
        #expect(kept.main.map(\.id) == ["1", "2", "4", "3"])
        #expect(kept.main[1] == old.main[1])
        #expect(!kept.main[1].isFolded)
        #expect(new.main[1].isFolded)
        #expect(new.outChanges(from: kept) == ["2"])
    }

    /// A row set aside while others pass: kept in the race order, folded, after the row it followed.
    @Test func aRowSetAsideCanWaitForTheOthersToPass() {
        var ledger = OutOfRaceLedger()
        let racing = LiveRaceOrder(
            liveRace(3, liveAthlete("1", (1, 1)), liveAthlete("2", (1, 2)), liveAthlete("3", (1, 3))))
        ledger.note(racing, at: Self.start)
        let out = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 1), (2, 1)), liveAthlete("2", (1, 2), irm: "DNF"), liveAthlete("3", (1, 3))))
        ledger.note(out, at: Self.start + 1)
        let old = out.board(ledger, at: Self.start + 1)
        #expect(old.main.map(\.id) == ["1", "2", "3"])
        // Bib 3 passes the second point as bib 2's grace ends.
        let on = LiveRaceOrder(
            liveRace(
                3, liveAthlete("1", (1, 1), (2, 1)), liveAthlete("2", (1, 2), irm: "DNF"),
                liveAthlete("3", (1, 3), (2, 2))))
        let new = on.board(ledger, at: Self.start + 1 + OutOfRaceLedger.grace)
        #expect(new.main.map(\.id) == ["1", "3"])
        #expect(new.aside.map(\.id) == ["2"])
        #expect(new.outChanges(from: old) == ["2"])
        let kept = new.keeping(["2"], as: old)
        #expect(kept.main.map(\.id) == ["1", "2", "3"])
        #expect(kept.main[1].isFolded)
        #expect(kept.aside.isEmpty)
        #expect(new.outChanges(from: kept) == ["2"])
    }

    /// A mass start in miniature, run a second at a time as the lab measured whole races: eight
    /// athletes over six points, in another order at each; bib 7 stops after the third point but is
    /// told out only after the others pass the fourth, bib 8 is lapped after the second, and bib 9
    /// never starts.
    enum MiniMassStart {
        static let points = 6
        /// The last point of those who stop, and when their IRM shows.
        static let stops: [Int: (point: Int, irm: String, at: Int)] = [
            7: (3, "DNF", 450), 8: (2, "LAP", 260), 9: (0, "DNS", 0),
        ]

        /// When `bib` passes `point`, in seconds from the start: never two at once.
        static func second(_ bib: Int, at point: Int) -> Int { point * 100 + (bib * 7 + point * 3) % 8 * 5 }

        static func race(at now: Int) -> LiveRace {
            let passed = (1...9).map { bib in
                (1...points).filter { $0 <= stops[bib]?.point ?? points && second(bib, at: $0) <= now }
            }
            let athletes = (1...9).map { bib in
                LiveRace.Athlete(
                    bib: String(bib), athleteID: nil, name: "ATHLETE \(bib)", shortName: nil, nation: nil, start: nil,
                    irm: stops[bib].flatMap { now >= $0.at ? $0.irm : nil },
                    passings: passed[bib - 1].map { point in
                        let time = second(bib, at: point)
                        let times = (1...9).filter { passed[$0 - 1].contains(point) }.map { second($0, at: point) }
                        return LiveRace.Passing(
                            point: "P\(point)", time: .seconds(time), rank: times.count { $0 < time } + 1,
                            behind: .seconds(time - (times.min() ?? time)))
                    },
                    shootings: [])
            }
            return LiveRace(points: liveRace(points).points, athletes: athletes)
        }
    }

    /// Each second the ranks run without gaps, and a row stopped but not yet told out sinks with its
    /// rank as the others pass further. Each row out but the lapped stays in place ten seconds, those
    /// out from the start excepted, and each batch is announced once. At the end, the rows read as
    /// the IBU's results: those who finish by their rank there, the lapped, those who gave up, then
    /// those who never started.
    @Test func aRaceRunSecondBySecondEndsAsTheResults() throws {
        var ledger = OutOfRaceLedger()
        var announced: [Int: [String]] = [:]
        var told: [String: Int] = [:]
        var setAside: [String: Int] = [:]
        var last: (order: LiveRaceOrder, board: LiveRaceOrder.Board)?
        for now in 0...700 {
            let order = LiveRaceOrder(MiniMassStart.race(at: now))
            let date = Self.start + TimeInterval(now)
            let fresh = ledger.note(order, at: date)
            if !fresh.isEmpty { announced[now] = fresh }
            let board = order.board(ledger, at: date)
            for row in order.rows where row.irm != nil && told[row.id] == nil { told[row.id] = now }
            for row in board.aside where setAside[row.id] == nil { setAside[row.id] = now }
            #expect(LiveRaceOrderTests.runsWithoutGaps(order), "\(now) s")
            if now == 440 {
                #expect(order.rows.map(\.id) == ["4", "3", "2", "1", "6", "5", "7", "8", "9"])
                #expect(order.rows.first { $0.id == "7" }?.rank == 7)
            }
            last = (order, board)
        }
        #expect(announced == [260: ["8"], 450: ["7"]])
        #expect(told == ["9": 0, "8": 260, "7": 450])
        #expect(setAside == ["9": 0, "7": 460])
        let (order, board) = try #require(last)
        let finishers = (1...6).sorted { MiniMassStart.second($0, at: 6) < MiniMassStart.second($1, at: 6) }
        #expect((board.main + board.aside).map(\.id) == finishers.map(String.init) + ["8", "7", "9"])
        #expect(board.aside.map(\.id) == ["7", "9"])
        #expect(order.rows.prefix(6).allSatisfy { $0.rank == $0.passing?.rank })
    }
}
