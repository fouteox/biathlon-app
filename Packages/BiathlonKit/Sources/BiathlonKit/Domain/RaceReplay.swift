import Foundation

/// A race the server kept (`ServerClient.storedRace(raceID:)`), played back: the race as the app
/// would have seen it live at any date (`race(at:)`), from its first start to the last thing it
/// tells (`bounds`), and its chapters.
///
/// The race kept dates its passings by their race time: from the athlete's own start in an interval
/// start, from the first start otherwise, an individual's penalty minutes taken off, which nobody
/// skis. It dates each stay on a range by the clock, as the IBU's live feed tells it. At a date, the
/// race shows the passings done by then, each ranked among those done at its point, and the gap to
/// the first of them; the shootings begun, one under way as under way; and those out of the race
/// once it told so. The race kept doesn't date the shots: they fall evenly over the stay
/// (`shotShare(_:of:)`).
public struct RaceReplay: Sendable {
    /// A moment of the race to go to: the replay's chapters.
    public struct Chapter: Hashable, Sendable {
        public enum Kind: Hashable, Sendable {
            /// The first start.
            case start
            /// The range of shooting `number`, from 1, opening as the first athlete reaches it.
            case shooting(Int)
            /// The first finish.
            case finish
        }

        public let kind: Kind
        public let date: Date
    }

    /// The race as kept, to its end.
    public let race: LiveRace
    /// When the race started: the first athlete's start in an interval start; otherwise the time
    /// scheduled, unless the times on the ranges tell it started later, or earlier.
    public let firstStart: Date
    /// From the first start to the last thing the race tells: its last finish, for a race run to its
    /// end. An athlete who never finishes ends nothing: their race stops at their last passing or
    /// range, and they are out of the race at its end at the latest.
    public let bounds: ClosedRange<Date>
    /// The start, each range's opening, the first finish, by date. A range the race doesn't time,
    /// as in a race known from its results only, has none. A relay's would be its exchanges, which the
    /// race doesn't tell yet (#191): its start and first finish only.
    public let chapters: [Chapter]

    /// By athlete, in the race's order.
    private let timelines: [Timeline]
    /// Each point's passings, by point, in the order of their ranks in the race kept: the order they
    /// rank in at any date.
    private let ranking: [String: [Entry]]

    /// When the race tells each thing of an athlete.
    private struct Timeline: Sendable {
        /// When the athlete passed each of their passings, in their order.
        var passings: [Date]
        /// Each shooting's stay on the range, in order.
        var stays: [Stay] = []
        /// From when the race tells the athlete out of the race; `nil` for one who isn't.
        var out: Date?
    }

    private struct Stay: Sendable {
        /// When the shooting shows under way: the arrival on the range.
        let arrival: Date
        /// When it shows done, the athlete off the range; `nil` for one the race kept under way.
        let departure: Date?
        /// Whether the range timed it, or the way out of it, rather than a point further on.
        let timed: Bool
    }

    private struct Entry: Sendable {
        let athlete: Int
        let passing: Int
        let rank: Int
        let behind: Duration
        let date: Date
    }

    /// `format`, the race's as its calendar entry tells it (`RaceFormat`), dates an individual's
    /// passings without their penalty minutes; `scheduledStart`, the race's start in the calendar,
    /// times a race whose athletes don't set off one at a time. `nil` when the race tells nothing
    /// that can be dated: no passing nor range, or no start to time them from.
    public init?(race: LiveRace, format: RaceFormat?, scheduledStart: Date?) {
        let indices = Dictionary(race.points.enumerated().map { ($1.id, $0) }) { first, _ in first }
        /// Where the passing's point is in the race's order.
        func position(of passing: LiveRace.Passing) -> Int { indices[passing.point] ?? race.points.count }
        let shootingPoints = race.points.indices.filter { race.points[$0].kind == .shooting }
        let finishes = Set(race.points.filter { $0.kind == .finish }.map(\.id))
        let interval = format.map { $0.start == .interval } ?? race.athletes.contains { $0.start != nil }
        let penaltyMinute: Int64 = if case .time(let seconds) = format?.penalty { Int64(seconds) * 1_000 } else { 0 }

        /// How long after their start the athlete passed `passing`, in milliseconds as the race tells
        /// its times: the race time, but the penalty minutes of the shootings up to its point.
        func offset(_ passing: LiveRace.Passing, of athlete: LiveRace.Athlete) -> Int64 {
            let shot = shootingPoints.count { $0 <= position(of: passing) }
            let misses = athlete.shootings.prefix(shot).filter(\.done).reduce(0) { $0 + $1.penalties }
            return passing.time.milliseconds - penaltyMinute * Int64(misses)
        }

        let ownStarts = interval ? race.athletes.compactMap(\.start) : []
        guard
            let firstStart = ownStarts.min()
                ?? Self.firstStart(
                    of: race, scheduled: scheduledStart, shootingPoints: shootingPoints, position: position(of:),
                    offset: offset(_:of:))
        else { return nil }
        func origin(of athlete: LiveRace.Athlete) -> Date { interval ? athlete.start ?? firstStart : firstStart }

        var timelines = race.athletes.map { athlete in
            let origin = origin(of: athlete).millisecondsSince1970
            return Timeline(
                passings: athlete.passings.map { Date(millisecondsSince1970: origin + offset($0, of: athlete)) })
        }
        /// What the race dates of the athlete at `place`: their passings, and their times on the ranges.
        func told(_ place: Int) -> [Date] {
            timelines[place].passings
                + race.athletes[place].shootings.flatMap { [$0.arrival, $0.departure].compactMap(\.self) }
        }
        let dates = race.athletes.indices.flatMap(told)
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let bounds = min(firstStart, first)...max(last, firstStart)

        for (index, athlete) in race.athletes.enumerated() where athlete.irm != nil {
            // Never before the race last tells anything of them. Without the server's date, an athlete
            // timed at the finish is told out once the race is over, as a ruling after it; any other
            // once the race tells no more of them, at their start for one who never set off. Of one
            // who shot but whom the race dates nothing of, as the results tell an athlete, the race
            // tells it once over.
            let lastSign = told(index).max()
            let finished = athlete.passings.contains { finishes.contains($0.point) }
            let undated = lastSign == nil && !athlete.shootings.isEmpty
            let out =
                athlete.outAt.map { max($0, lastSign ?? $0) }
                ?? (finished || undated ? bounds.upperBound : lastSign ?? origin(of: athlete))
            timelines[index].out = min(out, bounds.upperBound)
        }

        // Off the course on a range for as long as the rules have a shooting take, when the race
        // doesn't tell it, and for each penalty loop.
        let loop: TimeInterval =
            switch format?.penalty ?? .loop(metres: 150) {
            case .loop(let metres): TrackCourse.loopTime * TimeInterval(metres) / 150
            case .time: 0
            }
        for (index, athlete) in race.athletes.enumerated() {
            let passed = Array(zip(athlete.passings.map(position(of:)), timelines[index].passings))
            var previous: Date?
            for (number, shooting) in athlete.shootings.enumerated() {
                // Its way out, where the race times it; otherwise the finish tells it done.
                let wayOut = shootingPoints.indices.contains(number) ? shootingPoints[number] : nil
                let tells = wayOut ?? race.points.firstIndex { $0.kind == .finish } ?? race.points.count
                let outDate = wayOut.flatMap { point in passed.first { $0.0 == point }?.1 }
                let before = ([previous] + passed.filter { $0.0 < tells }.map(\.1)).compactMap(\.self).max()
                let timed = shooting.arrival != nil || shooting.departure != nil || outDate != nil
                let departure =
                    shooting.done
                    ? shooting.departure ?? outDate.map { $0 - loop * TimeInterval(shooting.penalties) }
                        ?? passed.filter { $0.0 >= tells }.map(\.1).min() ?? timelines[index].out
                        ?? bounds.upperBound
                    : nil
                let stay = TrackCourse.rangeTime + TrackCourse.spareTime * TimeInterval(shooting.spares ?? 0)
                let estimated = (timed ? departure.map { $0 - stay } : departure) ?? before ?? origin(of: athlete)
                let arrival = shooting.arrival ?? max(estimated, before ?? estimated)
                let stays = Stay(arrival: arrival, departure: departure.map { max($0, arrival) }, timed: timed)
                timelines[index].stays.append(stays)
                previous = stays.departure ?? arrival
            }
        }

        var ranking: [String: [Entry]] = [:]
        for (index, athlete) in race.athletes.enumerated() {
            for (number, passing) in athlete.passings.enumerated() {
                ranking[passing.point, default: []].append(
                    Entry(
                        athlete: index, passing: number, rank: passing.rank, behind: passing.behind,
                        date: timelines[index].passings[number]))
            }
        }
        for point in ranking.keys { ranking[point]?.sort { ($0.rank, $0.date) < ($1.rank, $1.date) } }

        var chapters = [Chapter(kind: .start, date: bounds.lowerBound)]
        if format.map({ $0.legs == 1 }) ?? !LiveRaceOrder.isRelay(race) {
            for number in 0..<(race.athletes.map(\.shootings.count).max() ?? 0) {
                let openings = timelines.compactMap { timeline in
                    timeline.stays.indices.contains(number) && timeline.stays[number].timed
                        ? timeline.stays[number].arrival : nil
                }
                if let opening = openings.min() { chapters.append(Chapter(kind: .shooting(number + 1), date: opening)) }
            }
        }
        let finished = zip(race.athletes, timelines).flatMap { athlete, timeline in
            zip(athlete.passings, timeline.passings).filter { finishes.contains($0.0.point) }.map(\.1)
        }
        if let first = finished.min() { chapters.append(Chapter(kind: .finish, date: first)) }

        self.race = race
        self.firstStart = firstStart
        self.bounds = bounds
        self.chapters = chapters.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
            .map(\.element)
        self.timelines = timelines
        self.ranking = ranking
    }

    /// When a race whose athletes don't set off one at a time started: the time scheduled, unless
    /// the ranges tell otherwise. Each athlete reached a range after the passing before it, and left it
    /// before its way out: the race started neither after the first bound nor before the second.
    /// Without the time scheduled, halfway between them.
    private static func firstStart(
        of race: LiveRace, scheduled: Date?, shootingPoints: [Int], position: (LiveRace.Passing) -> Int,
        offset: (LiveRace.Passing, LiveRace.Athlete) -> Int64
    ) -> Date? {
        var latest: Int64?
        var earliest: Int64?
        for athlete in race.athletes {
            for (number, shooting) in athlete.shootings.enumerated() where shootingPoints.indices.contains(number) {
                let wayOut = shootingPoints[number]
                if let arrival = shooting.arrival, let before = athlete.passings.last(where: { position($0) < wayOut })
                {
                    let bound = arrival.millisecondsSince1970 - offset(before, athlete)
                    latest = min(latest ?? bound, bound)
                }
                if let departure = shooting.departure,
                    let out = athlete.passings.first(where: { position($0) == wayOut })
                {
                    let bound = departure.millisecondsSince1970 - offset(out, athlete)
                    earliest = max(earliest ?? bound, bound)
                }
            }
        }
        var start = scheduled?.millisecondsSince1970
        if start == nil, let earliest, let latest { start = earliest + (latest - earliest) / 2 }
        guard var start = start ?? earliest ?? latest else { return nil }
        if let latest { start = min(start, latest) }
        if let earliest { start = max(start, earliest) }
        return Date(millisecondsSince1970: start)
    }

    /// The race as the app would have seen it live at `date`, as of then (`updatedAt`).
    public func race(at date: Date) -> LiveRace {
        var ranked = timelines.map { [(rank: Int, behind: Duration)?](repeating: nil, count: $0.passings.count) }
        for entries in ranking.values {
            let done = entries.filter { $0.date <= date }
            guard let leader = done.map(\.behind).min() else { continue }
            var rank = 0
            for (count, entry) in done.enumerated() {
                // Tied with those of the same rank before them, as the feed ranks them.
                if count == 0 || entry.rank != done[count - 1].rank { rank = count + 1 }
                ranked[entry.athlete][entry.passing] = (rank, entry.behind - leader)
            }
        }
        let athletes = race.athletes.enumerated().map { index, athlete in
            let timeline = timelines[index]
            let out = timeline.out.map { $0 <= date } ?? false
            let begun = zip(athlete.shootings, timeline.stays).prefix { $0.1.arrival <= date }
            return athlete.replacing(
                irm: out ? athlete.irm : nil, outAt: out ? athlete.outAt : nil,
                passings: athlete.passings.indices.compactMap { number in
                    ranked[index][number].map {
                        LiveRace.Passing(
                            point: athlete.passings[number].point, time: athlete.passings[number].time, rank: $0.rank,
                            behind: $0.behind)
                    }
                },
                shootings: begun.map { Self.shooting($0, stay: $1, at: date) })
        }
        return LiveRace(points: race.points, athletes: athletes, updatedAt: date)
    }

    /// The chapter `date` falls in, by its index in `chapters`: the last one begun by then, the first
    /// before the race.
    public func chapterIndex(at date: Date) -> Int {
        chapters.lastIndex { $0.date <= date } ?? 0
    }

    /// When each athlete arrived on the range of each shooting the race kept, by bib, in order: as the
    /// race tells it, or failing that as long before leaving it as the rules have a shooting take.
    /// `race(at:)` shows the shooting under way from then.
    var arrivals: [String: [Date]] {
        Dictionary(zip(race.athletes, timelines).map { ($0.bib, $1.stays.map(\.arrival)) }) { first, _ in first }
    }

    /// `shooting` at `date`, its stay begun: as kept once done; under way until then, with the shots
    /// fired by then, the misses so far its penalties, and of its targets the first ones hit, from
    /// the left, as many as the hits so far.
    private static func shooting(_ shooting: LiveRace.Shooting, stay: Stay, at date: Date) -> LiveRace.Shooting {
        if let departure = stay.departure, departure <= date { return shooting }
        let length =
            stay.departure.map { $0.timeIntervalSince(stay.arrival) }
            ?? TrackCourse.rangeTime + TrackCourse.spareTime * TimeInterval(shooting.spares ?? 0)
        let elapsed = date.timeIntervalSince(stay.arrival) / max(length, 1)
        let count = shooting.shots?.count ?? 0
        let fired = (0..<count).count { shotShare($0, of: count) <= elapsed }
        // Kept under way: as kept once its shots are fired.
        if stay.departure == nil, fired == count { return shooting }
        let shots = shooting.shots.map { Array($0.prefix(fired)) }
        var hits = shots?.count { $0 } ?? 0
        let targets = shooting.targets.map { kept in
            kept.map { hit in
                guard hit, hits > 0 else { return false }
                hits -= 1
                return true
            }
        }
        return LiveRace.Shooting(
            lane: shooting.lane, shots: shots, targets: targets, penalties: shots?.count { !$0 } ?? 0,
            spares: shooting.spares.map { _ in max(0, fired - 5) }, done: false, arrival: shooting.arrival)
    }

    /// When shot `shot` of `count`, from 0, is fired, as a share of the stay on the range: evenly from
    /// a third of it to four fifths, about as the World Cup's athletes shoot.
    static func shotShare(_ shot: Int, of count: Int) -> Double {
        count > 1 ? 1 / 3 + (4 / 5 - 1 / 3) * Double(shot) / Double(count - 1) : 1 / 3
    }
}

// MARK: - The results' final word

extension LiveRace {
    /// The race with the final word of its results laid over it, as the server lays them over a race
    /// the IBU's live feed built once the feed stops (`resultsOnFeedRace` in server/src/liveRace.ts),
    /// which a race kept after a normal finish rarely got: each athlete the results tell of, by bib,
    /// out of the race or not as they tell (`irm`), and their rank and gap at the finish once ranked
    /// there, the race's time kept, or the results' finish whole for an athlete the race saw no finish
    /// of. The athletes the results don't tell of are left as they are, and a start list, which tells
    /// no final word, leaves the race as it is.
    public func withResults(_ results: RaceResults) -> LiveRace {
        guard !results.isStartList else { return self }
        let rows = Dictionary(results.standings.compactMap { row in row.bib.map { ($0, row) } }) { first, _ in first }
        let finish = points.last { $0.kind == .finish }
        var race = self
        race.athletes = athletes.map { athlete in
            guard let row = rows[athlete.bib] else { return athlete }
            var passings = athlete.passings
            if let finish, let ranked = row.finishPassing(at: finish.id) {
                if let index = passings.firstIndex(where: { $0.point == finish.id }) {
                    passings[index] = Passing(
                        point: finish.id, time: passings[index].time, rank: ranked.rank, behind: ranked.behind)
                } else {
                    passings.append(ranked)
                }
            }
            return athlete.replacing(
                irm: row.irm.flatMap { $0.isEmpty ? nil : $0 }, outAt: athlete.outAt, passings: passings,
                shootings: athlete.shootings)
        }
        return race
    }
}

extension ResultRow {
    /// The row's passing at the finish, `point`, once ranked there, as the server reads it
    /// (`finishPassing` in server/src/liveRace.ts): none for a row out of the race, or whose rank,
    /// time or gap doesn't read.
    func finishPassing(at point: String) -> LiveRace.Passing? {
        guard irm?.isEmpty ?? true, let rank = rank.flatMap({ Int($0) }),
            let time = totalTime.flatMap(Duration.init(raceTime:)),
            let behind = behind.flatMap(Duration.init(raceTime:))
        else { return nil }
        return LiveRace.Passing(point: point, time: time, rank: rank, behind: behind)
    }
}
