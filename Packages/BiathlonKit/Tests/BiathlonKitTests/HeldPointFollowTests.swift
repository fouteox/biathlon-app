import Foundation
import Testing

@testable import BiathlonKit

/// The point an interval start's standings hold, following the athlete the reader locks on, over the
/// points P1, P2 and the finish P3.
struct HeldPointFollowTests {
    /// Athletes 1 to 3, each timed at the points given.
    static func race(_ timed: [String: [Int]]) -> LiveRace {
        var race = liveRace(3)
        race.athletes = ["1", "2", "3"].map { bib in
            LiveRace.Athlete(
                bib: bib, athleteID: nil, name: "ATHLETE \(bib)", shortName: nil, nation: nil, start: nil, irm: nil,
                passings: (timed[bib] ?? []).map { point in
                    LiveRace.Passing(point: "P\(point)", time: .seconds(point * 600), rank: 1, behind: .zero)
                },
                shootings: [])
        }
        return race
    }

    @Test func thePointHeldFollowsTheAthleteFromPointToPoint() {
        var follow = HeldPointFollow()
        // Locked as they pass P1: P1 at once.
        #expect(follow.point(in: Self.race(["2": [1]]), locked: "2") == "P1")
        // Nothing new of theirs: the point held stays as it is.
        #expect(follow.point(in: Self.race(["2": [1], "1": [1, 2]]), locked: "2") == nil)
        // They pass P2, then finish.
        #expect(follow.point(in: Self.race(["2": [1, 2]]), locked: "2") == "P2")
        #expect(follow.point(in: Self.race(["2": [1, 2]]), locked: "2") == nil)
        #expect(follow.point(in: Self.race(["2": [1, 2, 3]]), locked: "2") == "P3")
        // At the finish it stays.
        #expect(follow.point(in: Self.race(["2": [1, 2, 3], "3": [1, 2, 3]]), locked: "2") == nil)
        #expect(follow.bib == "2")
    }

    /// Before their first point, the point held stays: it moves once they pass one.
    @Test func anAthleteNotYetTimedLeavesThePointHeldUntilTheirFirstPoint() {
        var follow = HeldPointFollow()
        #expect(follow.point(in: Self.race(["1": [1, 2]]), locked: "3") == nil)
        #expect(follow.point(in: Self.race(["1": [1, 2]]), locked: "3") == nil)
        #expect(follow.point(in: Self.race(["1": [1, 2], "3": [1]]), locked: "3") == "P1")
    }

    /// A point picked by hand stands until the athlete passes their next point: the follow tells
    /// nothing in between, whatever the reader holds.
    @Test func aPointPickedByHandStandsUntilTheNextPoint() {
        var follow = HeldPointFollow()
        #expect(follow.point(in: Self.race(["2": [1]]), locked: "2") == "P1")
        // The reader holds P3 by hand; the race goes on without the athlete passing anything.
        #expect(follow.point(in: Self.race(["2": [1], "1": [1, 2, 3]]), locked: "2") == nil)
        #expect(follow.point(in: Self.race(["2": [1, 2]]), locked: "2") == "P2")
    }

    /// Let go, the follow tells nothing more, the point held left where it was; locked again, at once
    /// the athlete's latest point. Locking another takes theirs.
    @Test func unlockingStopsFollowingAndLockingAgainHoldsTheLatestPoint() {
        var follow = HeldPointFollow()
        #expect(follow.point(in: Self.race(["2": [1]]), locked: "2") == "P1")
        #expect(follow.point(in: Self.race(["2": [1, 2]]), locked: nil) == nil)
        #expect(follow.bib == nil)
        #expect(follow.point(in: Self.race(["2": [1, 2, 3]]), locked: nil) == nil)
        #expect(follow.point(in: Self.race(["2": [1, 2, 3]]), locked: "2") == "P3")
        #expect(follow.point(in: Self.race(["2": [1, 2, 3], "1": [1]]), locked: "1") == "P1")
        #expect(follow.bib == "1")
    }

    /// A replay back in time takes the athlete back: the point held goes back with them, or stays
    /// before their first point.
    @Test func aReplayBackInTimeTakesThePointHeldBack() {
        var follow = HeldPointFollow()
        #expect(follow.point(in: Self.race(["2": [1, 2, 3]]), locked: "2") == "P3")
        #expect(follow.point(in: Self.race(["2": [1]]), locked: "2") == "P1")
        #expect(follow.point(in: Self.race([:]), locked: "2") == nil)
        #expect(follow.point(in: Self.race(["2": [1]]), locked: "2") == "P1")
    }

    /// An athlete the race no longer has leaves the point held as it is.
    @Test func anAthleteNotInTheRaceLeavesThePointHeld() {
        var follow = HeldPointFollow()
        #expect(follow.point(in: Self.race(["1": [1]]), locked: "9") == nil)
    }
}
