#if DEBUG
    import Foundation
    import Testing

    @testable import BiathlonKit

    /// The design lab's race, in each format.
    struct SampleRaceRunTests {
        static let start = date("2026-12-03T12:00:00Z")

        @Test(arguments: SampleRaceRun.Format.allCases) func everyoneStillInTheRaceFinishes(
            format: SampleRaceRun.Format
        ) throws {
            let run = SampleRaceRun(start: Self.start, format: format)
            let finished = run.race(at: run.end)
            let finish = try #require(finished.points.last)
            let racing = finished.athletes.filter { $0.irm == nil }
            let finishers = racing.filter { $0.passing(at: finish) != nil }
            if format == .relay {
                // A team finishes with its last leg.
                #expect(Set(finishers.map { $0.bib.prefix { $0 != "-" } }).count == finishers.count)
                #expect(finishers.allSatisfy { $0.bib.hasSuffix("-4") })
            } else {
                #expect(finishers.count == racing.count)
            }
            #expect(Set(finished.athletes.map(\.bib)).count == finished.athletes.count)
            #expect(run.race(at: run.firstFinish - 1).athletes.allSatisfy { $0.passing(at: finish) == nil })
            #expect(run.rangeOpenings == run.rangeOpenings.sorted())
            #expect(run.rangeOpenings.allSatisfy { $0 > Self.start && $0 < run.end })
            #expect(run.rangeOpenings.count == run.course.legs * run.course.positions.count)
        }

        /// A field smaller than a World Cup's, as the lab's `--lab-field` asks for, still races.
        @Test(arguments: SampleRaceRun.Format.allCases, [1, 2, 8, 12]) func aSmallFieldRaces(
            format: SampleRaceRun.Format, size: Int
        ) {
            let run = SampleRaceRun(start: Self.start, format: format, fieldSize: size)
            #expect(!run.race(at: run.end).athletes.isEmpty)
        }

        @Test(arguments: SampleRaceRun.Format.allCases) func someLeaveTheRace(format: SampleRaceRun.Format) {
            let run = SampleRaceRun(start: Self.start, format: format)
            let out = Set(run.race(at: run.end).athletes.compactMap(\.irm))
            switch format {
            case .sprint, .individual, .massStart: #expect(out == ["DNS", "DNF"])
            case .pursuit: #expect(out == ["DNS", "DNF", "LAP"])
            case .relay: #expect(out == ["LAP"])
            }
        }

        /// A pursuit's leader laps a few, as at the Games: the two last starters, who shoot and ski
        /// worst, and those a lap behind only as the leader finishes finish too.
        @Test(arguments: [RaceCategory.men, .women]) func aPursuitLapsAFew(category: RaceCategory) {
            let run = SampleRaceRun(start: Self.start, format: .pursuit, category: category)
            let lapped = run.race(at: run.end).athletes.filter { $0.irm == "LAP" }
            #expect(Set(lapped.map(\.bib)) == ["59", "60"])
        }

        /// Thirty athletes shoot at once at a mass start's first range, each on the lane of their bib.
        @Test func aMassStartFillsTheRange() throws {
            let run = SampleRaceRun(start: Self.start, format: .massStart)
            let opening = try #require(run.rangeOpenings.first)
            let busiest = stride(from: opening, through: opening + 120, by: 1).map { date in
                run.race(at: date).athletes.count { $0.shootings.last?.done == false }
            }
            #expect(busiest.max() ?? 0 >= 20)
            let firstShooting = run.race(at: opening + 300).athletes.compactMap { athlete in
                athlete.shootings.first.map { (bib: athlete.bib, lane: $0.lane) }
            }
            #expect(firstShooting.allSatisfy { String($0.lane ?? 0) == $0.bib })
        }

        /// A mass start's field passes its first split as one pack; its first range spreads it into
        /// several, each passing a little behind the one before.
        @Test func aMassStartSkisInPacks() throws {
            let run = SampleRaceRun(start: Self.start, format: .massStart)
            let race = run.race(at: run.end)
            func gaps(at id: String) throws -> [TimeInterval] {
                let point = try #require(race.points.first { $0.id == id })
                let behind = race.athletes.compactMap { $0.passing(at: point)?.behind }.sorted()
                return zip(behind, behind.dropFirst()).map { pair in
                    let gap = pair.1 - pair.0
                    return TimeInterval(gap.components.seconds) + TimeInterval(gap.components.attoseconds) / 1e18
                }
            }
            #expect(try gaps(at: "I1.1").allSatisfy { $0 <= 2 })
            #expect(try gaps(at: "I1.1").reduce(0, +) < 20)
            #expect(try gaps(at: "ST1").count { $0 > 2 } >= 5)
        }

        /// In a relay, spare rounds follow the magazine's five, and the targets they leave standing
        /// are the penalties.
        @Test func relaysUseSpareRounds() {
            let run = SampleRaceRun(start: Self.start, format: .relay)
            let shootings = run.race(at: run.end).athletes.flatMap(\.shootings).filter(\.done)
            #expect(shootings.contains { ($0.spares ?? 0) > 0 })
            for shooting in shootings {
                let spares = shooting.spares ?? 0
                #expect(spares <= 3)
                #expect(shooting.shots?.count == 5 + spares)
                #expect(shooting.penalties == shooting.targets?.count { !$0 })
                // A spare round is loaded only while a target stands.
                #expect(spares == 0 || shooting.shots?.prefix(5).contains(false) == true)
            }
        }

        /// A leg sets off at the tag: the exchange of the leg before, the times counting from the first start.
        @Test func aRelayLegStartsAtTheTag() throws {
            let run = SampleRaceRun(start: Self.start, format: .relay)
            let race = run.race(at: run.end)
            let exchange = try #require(race.points.first { $0.id == "L1-EX" })
            let first = try #require(race.athletes.first { $0.bib == "1-1" })
            let tag = try #require(first.passing(at: exchange))
            let tagDate = Self.start + tag.time.seconds
            #expect(run.truth(of: "1-2", at: tagDate - 1).state == .waiting)
            #expect(run.truth(of: "1-2", at: tagDate + 1).state == .course)
            #expect(race.points.filter { $0.leg == 2 }.count == race.points.count / 4)
        }

        /// The last laps of those who finish, from the last range on, in the order they left it.
        static func lastLaps(format: SampleRaceRun.Format, category: RaceCategory) throws -> [TimeInterval] {
            let run = SampleRaceRun(start: start, format: format, category: category)
            let race = run.race(at: run.end)
            let leg = run.course.legs > 1 ? "L\(run.course.legs)-" : ""
            let lastRange = try #require(race.points.first { $0.id == "\(leg)ST\(run.course.positions.count)" })
            let finish = try #require(race.points.last)
            return race.athletes.compactMap { athlete -> (out: Duration, lap: TimeInterval)? in
                guard athlete.irm == nil, let out = athlete.passing(at: lastRange),
                    let end = athlete.passing(at: finish)
                else { return nil }
                return (out.time, (end.time - out.time).seconds)
            }
            .sorted { $0.out < $1.out }.map(\.lap)
        }

        /// How much slower the back third of `laps` skis than the first third.
        static func backAgainstFirst(_ laps: [TimeInterval]) -> TimeInterval {
            let third = laps.count / 3
            return (laps.suffix(third).reduce(0, +) - laps.prefix(third).reduce(0, +)) / Double(third)
        }

        /// How closely `laps` follows the order: their correlation with the place.
        static func correlation(_ laps: [TimeInterval]) -> Double {
            let places = laps.indices.map(Double.init)
            let meanPlace = places.reduce(0, +) / Double(laps.count)
            let meanLap = laps.reduce(0, +) / Double(laps.count)
            let both = zip(places, laps).map { ($0 - meanPlace) * ($1 - meanLap) }.reduce(0, +)
            let spread =
                places.map { ($0 - meanPlace) * ($0 - meanPlace) }.reduce(0, +)
                * laps.map { ($0 - meanLap) * ($0 - meanLap) }.reduce(0, +)
            return both / spread.squareRoot()
        }

        /// Late in the race the weaker tire and the last lap is fought: by the order of the last range,
        /// the back third of those who finish skis it slower than the first third, the lap following
        /// that order only so far, both as at the Games of 2010 to 2026, men and women together (to
        /// 2022 for the relays, whose last ranges the Games of 2026 don't time).
        @Test(arguments: SampleRaceRun.Format.allCases, [RaceCategory.men, .women])
        func theLastLapSpreadsTheField(format: SampleRaceRun.Format, category: RaceCategory) throws {
            let laps = try Self.lastLaps(format: format, category: category)
            let (back, order): (ClosedRange<TimeInterval>, ClosedRange<Double>) =
                switch format {
                case .sprint: (23.6...40.5, 0.51...0.74)
                case .individual: (19.9...50.2, 0.49...0.76)
                case .pursuit: (7.1...34.1, 0.22...0.78)
                case .massStart: (16.2...41.8, 0.46...0.78)
                case .relay: (12.8...39.6, 0.56...0.77)
                }
            #expect(back.contains(Self.backAgainstFirst(laps)))
            #expect(order.contains(Self.correlation(laps)))
        }

        /// Where each skis alone, the race is won by as much as at the Games of 2010 to 2026, men and
        /// women together: an individual by 5.5 to 75.7 s, a sprint by 1.3 to 30.9 s.
        @Test(arguments: [SampleRaceRun.Format.individual, .sprint], [RaceCategory.men, .women])
        func theWinnerWinsByAsMuchAsAtTheGames(format: SampleRaceRun.Format, category: RaceCategory) throws {
            let run = SampleRaceRun(start: Self.start, format: format, category: category)
            let race = run.race(at: run.end)
            let finish = try #require(race.points.last)
            let times = race.athletes.compactMap { $0.passing(at: finish)?.time.seconds }.sorted()
            try #require(times.count >= 2)
            let margins: ClosedRange<TimeInterval> = format == .individual ? 5.5...75.7 : 1.3...30.9
            #expect(margins.contains(times[1] - times[0]))
        }

        /// A pursuit's first thirty at the last range barely tire: at the Games of 2010 to 2026 the back
        /// third of them skied the last lap no more than 14.3 s slower than the first third, the lap
        /// following their order by no more than r = .55.
        @Test(arguments: [RaceCategory.men, .women]) func aPursuitsFirstThirtyHoldOn(category: RaceCategory) throws {
            let laps = Array(try Self.lastLaps(format: .pursuit, category: category).prefix(30))
            #expect(Self.backAgainstFirst(laps) <= 14.3)
            #expect(Self.correlation(laps) <= 0.55)
        }

        /// A mass start's last lap goes by the last range: it reorders no more of the field than at the
        /// Games of 2010 to 2026, where it moved some 40 to 87 % of those who finished.
        @Test(arguments: [RaceCategory.men, .women]) func aMassStartsLastLapKeepsMostPlaces(category: RaceCategory)
            throws
        {
            let run = SampleRaceRun(start: Self.start, format: .massStart, category: category)
            let race = run.race(at: run.end)
            let lastRange = try #require(race.points.first { $0.id == "ST\(run.course.positions.count)" })
            let finish = try #require(race.points.last)
            let finishers = race.athletes.filter {
                $0.irm == nil && $0.passing(at: lastRange) != nil && $0.passing(at: finish) != nil
            }
            func order(at point: LiveRace.Point) -> [String] {
                finishers.sorted { $0.passing(at: point)!.time < $1.passing(at: point)!.time }.map(\.bib)
            }
            let moved = zip(order(at: lastRange), order(at: finish)).count { $0 != $1 }
            #expect(moved * 100 <= 87 * finishers.count)
            #expect(moved * 100 >= 40 * finishers.count)
        }

        /// The truth moves on along the course, stays put on the range, and never passes the leg's end.
        @Test(arguments: SampleRaceRun.Format.allCases) func theTruthMovesOn(format: SampleRaceRun.Format) {
            let run = SampleRaceRun(start: Self.start, format: format)
            let bib = format == .relay ? "1-1" : "1"
            var last = 0.0
            for date in stride(from: run.start, through: run.end, by: 10) {
                let truth = run.truth(of: bib, at: date)
                #expect(truth.km >= last - 1e-9)
                #expect(truth.km <= run.course.legKm + 1e-9)
                last = truth.km
            }
        }
    }

    extension Duration {
        fileprivate var seconds: TimeInterval {
            TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
        }
    }
#endif
