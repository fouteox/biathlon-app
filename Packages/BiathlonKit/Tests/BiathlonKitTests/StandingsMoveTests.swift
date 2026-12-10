import Foundation
import Testing

@testable import BiathlonKit

/// A board's rows, a letter each: "ABC" for A, then B, then C.
func board(_ letters: String) -> [String] { letters.map(String.init) }

struct StandingsMoveTests {
    let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func aRowPassingOthersMovesAndTheyMakeRoom() {
        let move = StandingsMove(from: board("ABCDE"), to: board("AEBCD"))
        #expect(move.moved == ["E"])
        #expect(move.places == ["E": 3])
        #expect(move.shifts == ["E": 3, "B": -1, "C": -1, "D": -1])
        #expect(move.sliding == ["B", "C", "D", "E"])
        #expect(move.direction(of: "E") == .up)
        #expect(move.direction(of: "B") == nil)
        #expect(move.leader == nil)
    }

    @Test func aSwapMovesTheRowThatPasses() {
        let move = StandingsMove(from: board("AB"), to: board("BA"))
        #expect(move.moved == ["B"])
        #expect(move.leader == "B")
    }

    @Test func aRowFallingBackMovesDown() {
        let move = StandingsMove(from: board("ABCDEF"), to: board("BCDEFA"))
        #expect(move.moved == ["A"])
        #expect(move.places == ["A": -5])
        #expect(move.direction(of: "A") == .down)
    }

    @Test func rowsComingOrGoingMoveNothing() {
        // D comes, C goes: B makes room, no row passes another.
        let move = StandingsMove(from: board("ABC"), to: board("ADB"))
        #expect(move.moved.isEmpty)
        #expect(move.shifts == ["B": -1])
        // The first order moves nothing either.
        #expect(StandingsMove(from: [], to: board("AB")) == StandingsMove(from: board("AB"), to: board("AB")))
    }

    @Test func moreThanThreeRowsMovedAreToldInWords() {
        // Pairs swapped: the second of each passes the first.
        let three = StandingsMove(from: board("ABCDEFGH"), to: board("BADCFEGH"))
        #expect(three.moved == ["B", "D", "F"])
        #expect(!three.isToldInWords)
        let four = StandingsMove(from: board("ABCDEFGH"), to: board("BADCFEHG"))
        #expect(four.moved == ["B", "D", "F", "H"])
        #expect(four.isToldInWords)
    }

    @Test func aRowTravellingMoreThanFivePlacesIsToldInWords() {
        let five = StandingsMove(from: board("ABCDEF"), to: board("FABCDE"))
        #expect(five.farthest == 5)
        #expect(!five.isToldInWords)
        let six = StandingsMove(from: board("ABCDEFG"), to: board("GABCDEF"))
        #expect(six.farthest == 6)
        #expect(six.isToldInWords)
        #expect(StandingsMove(from: board("ABCDEFG"), to: board("BCDEFGA")).isToldInWords)
    }

    @Test func marksStayThreeSeconds() {
        var marks = MoveMarks()
        marks.record(StandingsMove(from: board("ABCDE"), to: board("AEBCD")), at: start)
        #expect(marks.marks == ["E": .init(places: 3, date: start)])
        #expect(marks.marks["E"]?.direction == .up)
        #expect(marks.nextExpiry == start + 3)
        marks.prune(at: start + 2.9)
        #expect(marks.marks.keys.sorted() == ["E"])
        marks.prune(at: start + 3)
        #expect(marks.marks.isEmpty)
        #expect(marks.nextExpiry == nil)
    }

    @Test func aLaterMoveKeepsTheYoungMarksAndRenewsItsRows() {
        var marks = MoveMarks()
        marks.record(StandingsMove(from: board("ABCDE"), to: board("AEBCD")), at: start)
        // B passes E back.
        marks.record(StandingsMove(from: board("AEBCD"), to: board("ABECD")), at: start + 2)
        #expect(marks.marks.keys.sorted() == ["B", "E"])
        // E moves again: its mark starts over, down this time.
        marks.record(StandingsMove(from: board("ABECD"), to: board("ABCDE")), at: start + 2.5)
        #expect(marks.marks["E"] == .init(places: -2, date: start + 2.5))
        #expect(marks.marks["E"]?.direction == .down)
        marks.prune(at: start + 5)
        #expect(marks.marks.keys.sorted() == ["E"])
        #expect(marks.nextExpiry == start + 5.5)
    }

    @Test func aRowNewlyTimedFarAwayArrivesAtItsPlace() {
        // At the point held, A to G timed there, X and Y not yet. X lands first, 7 places up, and Y
        // fourth, 5 up: X fades into its place, Y slides.
        let move = StandingsMove(from: board("ABCDEFGXY"), to: board("XABYCDEFG"))
        #expect(move.places == ["X": 7, "Y": 5])
        #expect(move.arrivals(timed: ["A", "B", "C", "D", "E", "F", "G", "X", "Y"]) == ["X"])
        // A row the point hasn't timed slides however far.
        #expect(move.arrivals(timed: ["Y"]).isEmpty)
    }

    @Test func updatesToldUnderSixSecondsApartAreToldTogether() {
        let orders = ["ABCDEFGH", "BACDEFGH", "BADCEFGH", "BADCFEGH", "BADCFEHG"].map(board)
        var burst = SummaryBurst()
        // At 0, 5 and 10 s, each under 6 s after the one before: one run, from the first order.
        #expect(burst.tell(from: orders[0], to: orders[1], at: start).moved == ["B"])
        #expect(burst.tell(from: orders[1], to: orders[2], at: start + 5).moved == ["B", "D"])
        #expect(burst.tell(from: orders[2], to: orders[3], at: start + 10).moved == ["B", "D", "F"])
        // 6 s after the last: a run of its own.
        #expect(burst.tell(from: orders[3], to: orders[4], at: start + 16).moved == ["H"])
    }
}
