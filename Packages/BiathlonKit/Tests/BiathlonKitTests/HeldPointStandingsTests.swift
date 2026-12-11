import Foundation
import Testing

@testable import BiathlonKit

/// An interval start's standings at a point held, on sprints built by hand over P1, P2 and the finish
/// P3, by the clock each test gives.
struct HeldPointStandingsTests {
    typealias Standout = UpdateSummary.Standout

    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A sprint whose clock reads `seconds`: athletes "1"…"`count`" starting 30 s apart in bib order,
    /// or without start times unless `started`, listed in `order` or by bib; `timed` at each point
    /// those timed there in rank order, `irm` those out of the race.
    static func sprint(
        _ count: Int, _ timed: [Int: [Int]], irm: [Int: String] = [:], order: [Int]? = nil, started: Bool = true,
        at seconds: TimeInterval
    ) -> LiveRace {
        var race = liveRace(3)
        race.athletes = (order ?? Array(1...count)).map { bib in
            LiveRace.Athlete(
                bib: String(bib), athleteID: "IBU\(bib)", name: "ATHLETE \(bib)", shortName: nil, nation: nil,
                start: started ? start + TimeInterval(bib * 30) : nil, irm: irm[bib],
                passings: timed.keys.sorted().compactMap { point in
                    timed[point]?.firstIndex(of: bib).map { index in
                        LiveRace.Passing(
                            point: "P\(point)", time: .seconds(point * 600 + index), rank: index + 1,
                            behind: .seconds(index))
                    }
                },
                shootings: [])
        }
        race.updatedAt = start + seconds
        return race
    }

    /// At P2, 3 alone is timed. The others keep their row below in start order, 2 after 1 though first
    /// at P1, and show nothing of it.
    @Test func rowsNotYetTimedKeepTheirRowInStartOrder() {
        var standings = HeldPointStandings()
        let race = Self.sprint(6, [1: [2, 1, 3, 5], 2: [3]], at: 0)
        standings.update(race, holding: "P2", at: Self.start)
        #expect(standings.rows.map(\.id) == ["3", "1", "2", "4", "5", "6"])
        #expect(standings.rows.map(\.state) == [.timed, .untimed, .untimed, .untimed, .untimed, .untimed])
        #expect(standings.rows.map(\.rank) == [1, nil, nil, nil, nil, nil])
        #expect(standings.rows.allSatisfy { $0.state == .timed || $0.standing.passing == nil })
        standings.update(race, holding: "P1", at: Self.start)
        #expect(standings.rows.map(\.id) == ["2", "1", "3", "5", "4", "6"])
        #expect(standings.rows.map(\.rank) == [1, 2, 3, 4, nil, nil])
    }

    /// A race the results told first lists its athletes in their order, and keeps it as the feed comes:
    /// those not yet timed, and those set aside, go by start time, else by bib as a number.
    @Test(arguments: [true, false])
    func startOrderIsNeverTheArrayOrder(started: Bool) {
        var standings = HeldPointStandings()
        let order = [11, 7, 3, 9, 2, 10, 5, 1, 8, 4, 6]
        let irm = [3: "DNS", 10: "DNF"]
        standings.update(Self.sprint(11, [1: [7, 2]], irm: irm, order: order, started: started, at: 0), at: Self.start)
        #expect(standings.rows.map(\.id) == ["7", "2", "1", "4", "5", "6", "8", "9", "11", "3", "10"])
        #expect(standings.rows.suffix(2).allSatisfy { $0.state == .aside })
    }

    @Test func aRowNewlyTimedFarUpArrivesAndOneNearSlides() {
        var standings = HeldPointStandings()
        standings.update(Self.sprint(11, [1: Array(1...8)], at: 0), at: Self.start)
        // 10 is timed first at P1, nine places up: it fades into its place, a new row to the board.
        let far = standings.update(Self.sprint(11, [1: [10] + Array(1...8)], at: 1), at: Self.start + 1)
        #expect(far.change == .slide)
        #expect(far.arrivals == ["10#1"])
        #expect(far.timed == ["10#1"])
        #expect(far.move.added == ["10#1"])
        #expect(far.move.moved.isEmpty)
        #expect(standings.rows.map(\.id) == ["10#1", "1", "2", "3", "4", "5", "6", "7", "8", "9", "11"])
        // 9 lands seventh, three places up: it slides.
        let timed = [1: [10, 1, 2, 3, 4, 5, 9, 6, 7, 8]]
        let near = standings.update(Self.sprint(11, timed, at: 2), at: Self.start + 2)
        #expect(near.change == .slide)
        #expect(near.arrivals.isEmpty)
        #expect(near.move.moved == ["9"])
        #expect(near.move.places == ["9": 3])
        #expect(standings.rows.prefix(8).map(\.id) == ["10#1", "1", "2", "3", "4", "5", "9", "6"])
        // Another point held starts the board again, its rows by bib.
        standings.update(Self.sprint(11, timed, at: 2), holding: "P2", at: Self.start + 3)
        let back = standings.update(Self.sprint(11, timed, at: 2), holding: "P1", at: Self.start + 4)
        #expect(back.change == .still)
        #expect(standings.rows.first?.id == "10")
    }

    /// The race never moves the point held: a later point with times is offered, and the offer follows
    /// the race further on until the reader holds it. Told as it comes, not when the reader goes back.
    @Test func aLaterPointWithTimesIsOfferedUntilTheReaderHoldsIt() {
        var standings = HeldPointStandings()
        standings.update(Self.sprint(4, [1: [1, 2]], at: 0), at: Self.start)
        #expect(standings.point?.id == "P1")
        #expect(standings.offer == nil)
        let offered = standings.update(Self.sprint(4, [1: [1, 2, 3], 2: [1]], at: 1), at: Self.start + 1)
        #expect(standings.point?.id == "P1")
        #expect(standings.offer?.point.id == "P2")
        #expect(standings.offer?.count == 1)
        #expect(offered.summaries == [.newPoint("P2")])
        let more = standings.update(Self.sprint(4, [1: [1, 2, 3], 2: [1, 2]], at: 2), at: Self.start + 2)
        #expect(standings.offer?.count == 2)
        #expect(more.summaries.isEmpty)
        let taken = standings.update(
            Self.sprint(4, [1: [1, 2, 3], 2: [1, 2]], at: 2), holding: "P2", at: Self.start + 3)
        #expect(taken.change == .still)
        #expect(standings.offer == nil)
        let finish = [1: [1, 2, 3], 2: [1, 2], 3: [1]]
        let further = standings.update(Self.sprint(4, finish, at: 3), at: Self.start + 4)
        #expect(standings.point?.id == "P2")
        #expect(standings.offer?.point.id == "P3")
        #expect(further.summaries == [.newPoint("P3")])
        standings.update(Self.sprint(4, finish, at: 3), holding: "P3", at: Self.start + 5)
        #expect(standings.offer == nil)
        let back = standings.update(Self.sprint(4, finish, at: 3), holding: "P1", at: Self.start + 6)
        #expect(standings.offer?.point.id == "P3")
        #expect(back.summaries.isEmpty)
    }

    /// 6 was out before the reader looked: aside at once. Then 4, not yet timed, gives up: in place ten
    /// seconds, then aside. 1, disqualified, keeps the time and rank it had at the point, and 5, lapped,
    /// its row.
    @Test func rowsOutOfTheRaceFoldThenMoveAsideButATimeAtThePointStands() {
        var standings = HeldPointStandings()
        let timed = [1: [2, 1, 3]]
        let first = standings.update(Self.sprint(6, timed, irm: [6: "DNS"], at: 0), at: Self.start)
        #expect(first.summaries.isEmpty)
        #expect(standings.rows.map(\.state) == [.timed, .timed, .timed, .untimed, .untimed, .aside])
        let race = Self.sprint(6, timed, irm: [1: "DSQ", 4: "DNF", 5: "LAP", 6: "DNS"], at: 42)
        let seen = Self.start + 42
        let told = standings.update(race, at: seen)
        #expect(told.summaries == [.out(["1", "4", "5"])])
        #expect(standings.rows.map(\.id) == ["2", "1", "3", "4", "5", "6"])
        #expect(standings.rows.map(\.state) == [.timed, .timed, .timed, .folded, .untimed, .aside])
        #expect(standings.rows.map(\.rank) == [1, 2, 3, nil, nil, nil])
        #expect(standings.nextAside == seen + OutOfRaceLedger.grace)
        standings.update(race, at: seen + 9.9)
        #expect(standings.rows[3].state == .folded)
        let aside = standings.update(race, at: seen + OutOfRaceLedger.grace)
        #expect(aside.change == .slide)
        #expect(aside.summaries.isEmpty)
        #expect(standings.rows.map(\.id) == ["2", "1", "3", "5", "4", "6"])
        #expect(standings.rows.map(\.state) == [.timed, .timed, .timed, .untimed, .aside, .aside])
        #expect(standings.main.map(\.id) == ["2", "1", "3", "5"])
        #expect(standings.nextAside == nil)
        standings.update(race, at: seen + 3_600)
        #expect(standings.rows.prefix(2).map(\.id) == ["2", "1"])
    }

    /// 9 to 12 land first to fourth, eight places up each. After the feed was silent 6 s, the board
    /// fades to its order and the summary names the favourite among them; 4 s, they arrive.
    @Test(arguments: [(6.0, true), (4.0, false)])
    func fourNewTimesAfterASilenceAreToldInWords(silence: TimeInterval, told: Bool) {
        var standings = HeldPointStandings()
        standings.update(Self.sprint(14, [1: Array(1...8)], at: 0), at: Self.start)
        let race = Self.sprint(14, [1: [9, 10, 11, 12] + Array(1...8)], at: silence)
        let favorites = FavoriteSet(athleteIDs: ["IBU11", "IBU12"], nations: [])
        let update = standings.update(race, at: Self.start + silence, favorites: favorites)
        #expect(update.timed.count == 4)
        if told {
            let favorite = Standout(id: "11", role: .favorite, places: nil)
            #expect(update.change == .told)
            #expect(update.arrivals.isEmpty)
            #expect(update.summaries == [.timed(count: 4, point: "P1", silence: 6, standout: favorite)])
            #expect(standings.rows.prefix(4).map(\.id) == ["9", "10", "11", "12"])
        } else {
            #expect(update.change == .slide)
            #expect(update.arrivals == ["9#1", "10#1", "11#1", "12#1"])
            #expect(update.summaries.isEmpty)
        }
    }

    /// Six new times at once land above 1, 2 and 3, which fall six places: only a row newly timed
    /// arrives, and those rows would still slide farther than the rows on screen. Told in words, though
    /// the feed was not silent, no row arriving.
    @Test func aBatchPushingOldRowsFarIsToldInWords() {
        var standings = HeldPointStandings()
        standings.update(Self.sprint(12, [1: [1, 2, 3]], at: 0), at: Self.start)
        let race = Self.sprint(12, [1: [4, 5, 6, 7, 8, 9, 1, 2, 3]], at: 1)
        let update = standings.update(race, at: Self.start + 1)
        let leader = Standout(id: "4", role: .leader, places: nil)
        #expect(update.move.places == ["1": -6, "2": -6, "3": -6])
        #expect(update.change == .told)
        #expect(update.arrivals.isEmpty)
        #expect(update.summaries == [.timed(count: 6, point: "P1", silence: nil, standout: leader)])
        #expect(standings.rows.map(\.id) == ["4", "5", "6", "7", "8", "9", "1", "2", "3", "10", "11", "12"])
    }

    /// A sprint in miniature run to `now` seconds: ten athletes 30 s apart in bib order, timed at P1, P2
    /// and the finish each a pace of their own apart; 7 gives up after P1, told out at 500 s.
    static func miniSprint(at now: Int) -> LiveRace {
        let paces = [0, 9, -4, 13, 5, -11, 2, 8, -6, 3]
        func time(_ bib: Int, _ point: Int) -> Int { point * (200 + paces[bib - 1]) }
        let timed = Dictionary(
            uniqueKeysWithValues: (1...3).map { point in
                let passed = (1...10).filter { ($0 != 7 || point == 1) && $0 * 30 + time($0, point) <= now }
                return (point, passed.sorted { time($0, point) < time($1, point) })
            })
        return sprint(10, timed, irm: now >= 500 ? [7: "DNF"] : [:], at: TimeInterval(now))
    }

    /// Played a second at a time, holding P1 then the finish: the timed rows first by rank, the others
    /// in start order, every second; the same updates on a second run. 9 lands second at P1 seven
    /// places up, and at the finish six: it arrives each time. 7 gives up after P1, where its time
    /// stands; at the finish it is aside.
    @Test func aSprintPlayedTwiceUpdatesAlike() {
        func play() -> (updates: [HeldPointStandings.Update], last: HeldPointStandings) {
            var standings = HeldPointStandings()
            let updates = (0...950).map { now in
                let update = standings.update(
                    Self.miniSprint(at: now), holding: now < 600 ? nil : "P3", at: Self.start + TimeInterval(now))
                let timed = standings.rows.prefix { $0.state == .timed }
                let waiting = standings.main.dropFirst(timed.count).compactMap { Int($0.bib) }
                #expect(timed.enumerated().allSatisfy { $0.element.rank == $0.offset + 1 }, "\(now) s")
                #expect(standings.main.dropFirst(timed.count).allSatisfy { $0.state != .timed }, "\(now) s")
                #expect(waiting == waiting.sorted(), "\(now) s")
                return update
            }
            return (updates, standings)
        }
        let (updates, last) = play()
        #expect(updates == play().updates)
        #expect(updates[464].arrivals == ["9#1"])
        #expect(updates[500].summaries == [.out(["7"])])
        #expect(updates.contains { $0.change == .slide && $0.arrivals.isEmpty })
        #expect(updates[852].arrivals == ["9#1"])
        #expect(last.rows.map(\.id) == ["6", "9#1", "3", "1", "10", "5", "8", "2", "4", "7"])
        #expect(last.rows.last?.state == .aside)
    }
}
