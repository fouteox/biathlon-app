import Foundation
import Testing

@testable import BiathlonKit

struct UpdateSummaryTests {
    typealias Standout = UpdateSummary.Standout

    @Test func namesTheFavouriteWhoseRowWasPassed() {
        // E leaves the range past B, the favourite, C and D.
        let move = StandingsMove(from: board("ABCDE"), to: board("AEBCD"))
        let summary = UpdateSummary(told: move, lastPoints: ["E": "range-1"], favorite: "B", silence: 2)
        let favorite = Standout(id: "B", role: .favorite, places: -1)
        #expect(summary == .reordered(count: 1, point: "range-1", silence: nil, standout: favorite))
    }

    @Test func countsTheRowsThatMoveNotThoseMakingRoom() {
        // E passes B, C and D, whose rank changes too: E alone moves, and its point is told.
        let move = StandingsMove(from: board("ABCDE"), to: board("AEBCD"))
        #expect(move.shifts.count == 4)
        let points = ["B": "split-2", "C": "split-2", "D": "split-2", "E": "range-1"]
        let summary = UpdateSummary(told: move, lastPoints: points, favorite: nil, silence: 0)
        let mover = Standout(id: "E", role: .mover, places: 3)
        #expect(summary == .reordered(count: 1, point: "range-1", silence: nil, standout: mover))
    }

    @Test func elseNamesTheNewLeader() {
        // G and F pass everyone. Their two points are as common: the first row's is told.
        let move = StandingsMove(from: board("ABCDEFG"), to: board("GFABCDE"))
        let summary = UpdateSummary(
            told: move, lastPoints: ["F": "range-1", "G": "range-2"], favorite: "Z", silence: 0)
        let leader = Standout(id: "G", role: .leader, places: 6)
        #expect(summary == .reordered(count: 2, point: "range-2", silence: nil, standout: leader))
    }

    @Test func namesALeaderNewToTheBoard() {
        // X comes in first while H comes up six places.
        let move = StandingsMove(from: board("ABCDEFGH"), to: board("XHABCDEFG"))
        #expect(move.isToldInWords)
        let summary = UpdateSummary(told: move, lastPoints: ["H": "range-1"], favorite: nil, silence: 0)
        let leader = Standout(id: "X", role: .leader, places: nil)
        #expect(summary == .reordered(count: 1, point: "range-1", silence: nil, standout: leader))
    }

    @Test func elseNamesWhoGainedMost() {
        // F and G come up, A stays first, H the favourite stays last.
        let move = StandingsMove(from: board("ABCDEFGH"), to: board("AFBGCDEH"))
        let points = ["B": "split-1", "F": "range-1", "G": "range-1"]
        let summary = UpdateSummary(told: move, lastPoints: points, favorite: "H", silence: 0)
        let mover = Standout(id: "F", role: .mover, places: 4)
        #expect(summary == .reordered(count: 2, point: "range-1", silence: nil, standout: mover))
    }

    @Test func saysHowLongTheFeedWasSilent() {
        let move = StandingsMove(from: board("AB"), to: board("BA"))
        let silences = [4.9, 5, 30].map { silence in
            UpdateSummary(told: move, lastPoints: [:], favorite: nil, silence: silence)
        }
        let leader = Standout(id: "B", role: .leader, places: 1)
        #expect(
            silences == [
                .reordered(count: 1, point: nil, silence: nil, standout: leader),
                .reordered(count: 1, point: nil, silence: 5, standout: leader),
                .reordered(count: 1, point: nil, silence: 30, standout: leader),
            ])
    }

    @Test func atAPointHeldNamesTheFavouriteAmongTheNewTimes() {
        // The standings at the first range after the update, which timed X, Y and Z there.
        let order = board("XAYBZ")
        let summary = { (timed: Set<String>, favorite: String?) in
            UpdateSummary(timed: timed, at: "range-1", order: order, favorite: favorite, silence: 30)
        }
        let told = { (count: Int, id: String, role: Standout.Role) in
            UpdateSummary.timed(
                count: count, point: "range-1", silence: 30, standout: Standout(id: id, role: role, places: nil))
        }
        #expect(summary(["X", "Y", "Z"], "Y") == told(3, "Y", .favorite))
        #expect(summary(["X", "Y", "Z"], "A") == told(3, "X", .leader))
        #expect(summary(["Y", "Z"], nil) == told(2, "Y", .mover))
    }

    /// Each case, and what the lab said for it.
    static let said: [(UpdateSummary, String)] = [
        (
            .reordered(
                count: 7, point: "range-1", silence: nil, standout: Standout(id: "12", role: .favorite, places: -7)),
            "Tir 1 : 7 changent · MARTEL H. ▼7"
        ),
        (.reordered(count: 12, point: "range-1", silence: 30, standout: nil), "En 30 s : 12 changent"),
        (
            .timed(count: 6, point: "range-1", silence: 30, standout: Standout(id: "7", role: .leader, places: nil)),
            "En 30 s : 6 nouveaux temps · RIVAL L. en tête"
        ),
        (.out(["12", "7"]), "Hors course : MARTEL H., RIVAL L."),
        (.newPoint("range-1"), "Nouveaux temps au tir 1"),
    ]

    /// Each case holds all the lab said, with the names the app knows.
    @Test(arguments: said)
    func carriesWhatTheLabSaid(summary: UpdateSummary, said: String) {
        let names = ["12": "MARTEL H.", "7": "RIVAL L."]
        let points = ["range-1": "Tir 1"]
        func who(_ standout: Standout?) -> String {
            guard let standout, let name = names[standout.id] else { return "" }
            if standout.role == .leader { return " · \(name) en tête" }
            return standout.places.map { " · \(name) \($0 > 0 ? "▲" : "▼")\(abs($0))" } ?? ", dont \(name)"
        }
        let words =
            switch summary {
            case .reordered(let count, let point, let silence, let standout):
                "\(silence.map { "En \(Int($0)) s" } ?? points[point ?? ""] ?? "") : \(count) changent" + who(standout)
            case .timed(let count, _, let silence, let standout):
                "En \(Int(silence ?? 0)) s : \(count) nouveaux temps" + who(standout)
            case .out(let ids): "Hors course : " + ids.compactMap { names[$0] }.joined(separator: ", ")
            case .newPoint(let point): "Nouveaux temps au " + (points[point] ?? "").lowercased()
            }
        #expect(words == said)
    }
}
