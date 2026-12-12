import Foundation
import Testing

@testable import BiathlonKit

/// The favourites' highlights the live screen's bar shows: each shooting once fired, each finish, and
/// the queue that shows them one at a time.
struct HighlightReelTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Everyone in `race`, by their nations.
    static func everyone(in race: LiveRace) -> FavoriteSet {
        FavoriteSet(athleteIDs: [], nations: Set(race.athletes.compactMap(\.nation)))
    }

    /// A race played second by second from `from` to `to`, then on until the queue is empty, through
    /// a reel noting it with `favorites`: what it queued at each second, and what showed.
    struct Played {
        var queued: [(date: Date, highlight: RaceHighlight)] = []
        /// What showed at each second, a highlight once for each second it showed.
        var shown: [(date: Date, highlight: RaceHighlight)] = []
    }

    static func play(
        _ race: (Date) -> LiveRace, from: Date, to: Date, favorites: (LiveRace) -> FavoriteSet = everyone(in:),
        locked: String? = nil
    ) -> Played {
        var reel = HighlightReel()
        var played = Played()
        var date = from
        let favorites = favorites(race(to))
        // Once past the end at least, for a last update at the end itself.
        while date <= to + 1 || !reel.queue.isEmpty {
            for highlight in reel.note(race(min(date, to)), favorites: favorites, locked: locked, at: date) {
                played.queued.append((date, highlight))
            }
            if let showing = reel.showing(at: date) { played.shown.append((date, showing)) }
            date += 1
        }
        return played
    }

    // MARK: Sample races

    /// One at a time, each shooting as its fifth shot is fired, before the athlete leaves the range;
    /// each finish as the athlete crosses the line, at their rank there. Each once, all shown in turn.
    @Test(arguments: [RaceKind.menSprint, .womenSprint])
    func aSprintTellsEachShootingAndFinishOnce(kind: RaceKind) throws {
        let sample = SampleLiveRaceTests.race(kind)
        let played = Self.play({ sample.race(at: $0) }, from: sample.start, to: sample.end)
        let kept = sample.race(at: sample.end, kept: true)
        let finish = try #require(kept.points.last)

        let ids = played.queued.map(\.highlight.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.count == kept.athletes.count * (sample.shootings + 1))
        for (date, highlight) in played.queued {
            let athlete = try RaceReplayTests.athlete(highlight.bib, in: kept)
            switch highlight.kind {
            case .shooting(let number, let misses, let spares):
                let shooting = athlete.shootings[number - 1]
                #expect(misses == shooting.penalties)
                #expect(spares == nil)
                // The fifth shot, 24 s after the arrival, within the second before; the athlete leaves at 30.
                let fifth = try #require(shooting.arrival) + SampleLiveRace.shotTime(4)
                #expect(date >= fifth - 0.001 && date < fifth + 1, "\(highlight.id)")
                #expect(highlight.date == date)
            case .finish(let rank, let gap):
                let passing = try #require(athlete.passing(at: finish))
                let crossed = try #require(athlete.start) + passing.time / .seconds(1)
                #expect(abs(try #require(highlight.date).timeIntervalSince(crossed)) < 0.001)
                #expect(date >= crossed - 0.001 && date < crossed + 1, "\(highlight.id)")
                let then = sample.race(at: date).standings(at: finish).first { $0.id == highlight.bib }
                #expect(String(rank) == then?.rank)
                #expect(gap == then?.gap)
            }
        }
        Self.expectEachShownInTurn(played)
    }

    /// Head to head, a mass start and a pursuit: each shooting fired and each finish once, none for
    /// those out of the race past where they stopped, the pursuit's DNF and lapped.
    @Test(arguments: [RaceKind.menMassStart, .womenMassStart, .menPursuit, .womenPursuit])
    func headToHeadEachShootingAndFinishOnce(kind: RaceKind) throws {
        let sample = SampleLiveRaceTests.race(kind, headToHead: true)
        let played = Self.play({ sample.race(at: $0) }, from: sample.start, to: sample.end)
        let kept = sample.race(at: sample.end, kept: true)
        let finish = try #require(kept.points.last)

        let ids = played.queued.map(\.highlight.id)
        #expect(Set(ids).count == ids.count)
        let shootings = kept.athletes.reduce(0) { $0 + $1.shootings.count { $0.result(relay: false) != nil } }
        let finishers = kept.athletes.count { $0.passing(at: finish) != nil }
        #expect(ids.count == shootings + finishers)
        let stopped = kept.athletes.filter { $0.irm != nil }.map(\.bib)
        #expect(!stopped.isEmpty)
        for bib in stopped { #expect(!ids.contains("\(bib)/finish/\(finish.id)")) }
        for (date, highlight) in played.queued {
            if case .finish(let rank, _) = highlight.kind {
                // No start of their own: dated by the update that tells it, the race's end at the latest.
                #expect(highlight.date == min(date, sample.end))
                let then = sample.race(at: date).standings(at: finish).first { $0.id == highlight.bib }
                #expect(String(rank) == then?.rank)
            }
        }
        Self.expectEachShownInTurn(played)
    }

    /// Nothing dropped: each highlight queued shows, in the order queued, for `dwell` or one second
    /// short of it at a second's grain, then the next.
    static func expectEachShownInTurn(_ played: Played) {
        var runs: [(id: String, seconds: Int)] = []
        for (_, highlight) in played.shown {
            if runs.last?.id == highlight.id {
                runs[runs.count - 1].seconds += 1
            } else {
                runs.append((highlight.id, 1))
            }
        }
        #expect(runs.map(\.id) == played.queued.map(\.highlight.id))
        #expect(runs.allSatisfy { $0.seconds == 4 || $0.seconds == 5 })
    }

    // MARK: A race the server kept

    /// `Fixtures/stored-sprint.json` replayed second by second: each shooting once, before the athlete
    /// leaves the range, with its misses; a finish for each athlete timed there, none for the DNF nor the
    /// DNS, dated as they cross the line.
    @Test func aKeptSprintReplayedTellsEachShootingAndFinishOnce() throws {
        let kept = try RaceReplayTests.storedSprint()
        let replay = try RaceReplayTests.replay(kept)
        let played = Self.play(
            { replay.race(at: $0) }, from: replay.bounds.lowerBound, to: replay.bounds.upperBound + 1)
        let finish = try #require(kept.points.last)

        let ids = played.queued.map(\.highlight.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.filter { $0.contains("/shooting") }.count == 12)
        #expect(
            Set(ids.filter { $0.contains("/finish") }) == Set(["1", "2", "4", "40", "105"].map { "\($0)/finish/FINN" }))
        #expect(!ids.contains { $0.hasPrefix("3/") })
        for (date, highlight) in played.queued {
            let athlete = try RaceReplayTests.athlete(highlight.bib, in: kept)
            switch highlight.kind {
            case .shooting(let number, let misses, _):
                let shooting = athlete.shootings[number - 1]
                #expect(misses == shooting.penalties, "\(highlight.id)")
                #expect(date >= replay.arrivals[highlight.bib]![number - 1], "\(highlight.id)")
                if let departure = shooting.departure { #expect(date <= departure + 1, "\(highlight.id)") }
            case .finish(let rank, let gap):
                let passing = try #require(athlete.passing(at: finish))
                let crossed = try #require(athlete.start) + passing.time / .seconds(1)
                #expect(abs(try #require(highlight.date).timeIntervalSince(crossed)) < 0.001)
                #expect(date >= crossed - 0.001 && date < crossed + 1)
                let then = replay.race(at: date).standings(at: finish).first { $0.id == highlight.bib }
                #expect(String(rank) == then?.rank)
                #expect(gap == then?.gap)
            }
        }
        let roux = played.queued.map(\.highlight).first { $0.id == "4/shooting2" }
        #expect(roux?.kind == .shooting(number: 2, misses: 3, spares: nil))
        #expect(roux?.isClean == false)
        #expect(played.queued.map(\.highlight).first { $0.id == "2/shooting1" }?.isClean == true)
        Self.expectEachShownInTurn(played)
    }

    // MARK: Whose

    /// Only the favourites', through an athlete or a nation, and the athlete locked on's.
    @Test func onlyTheFavouritesAndTheAthleteLockedOn() {
        let sample = SampleLiveRaceTests.race(.menSprint)
        let favorites: (LiveRace) -> FavoriteSet = { race in
            FavoriteSet(athleteIDs: [race.athletes[0].athleteID!], nations: ["FRA"])
        }
        let played = Self.play(
            { sample.race(at: $0) }, from: sample.start, to: sample.end, favorites: favorites, locked: "3")
        let bibs = Set(played.queued.map(\.highlight.bib))
        // Bib 1 followed, 2 and 7 of France, 3 locked on.
        #expect(bibs == ["1", "2", "3", "7"])
    }

    /// A screen opened mid-race starts quiet: nothing of what was done before, only what follows.
    @Test func aScreenOpenedMidRaceStartsQuiet() {
        let sample = SampleLiveRaceTests.race(.menSprint)
        let opened = sample.start + 15 * 60
        let before = sample.race(at: opened)
        #expect(!before.highlights().isEmpty)
        var reel = HighlightReel()
        // A race not loaded yet isn't the first.
        #expect(reel.note(LiveRace(), favorites: Self.everyone(in: before), at: opened - 1).isEmpty)
        #expect(reel.note(before, favorites: Self.everyone(in: before), at: opened).isEmpty)
        #expect(reel.queue.isEmpty)
        let done = Set(before.highlights().map(\.id))
        var queued: [RaceHighlight] = []
        for second in 1...600 {
            let date = opened + TimeInterval(second)
            queued += reel.note(sample.race(at: date), favorites: Self.everyone(in: before), at: date)
        }
        #expect(!queued.isEmpty)
        #expect(queued.allSatisfy { !done.contains($0.id) })
    }

    // MARK: Detection by hand

    /// A race of three athletes, a range and a finish.
    static func race(_ athletes: LiveRace.Athlete..., at date: Date = start) -> LiveRace {
        LiveRace(
            points: [.init(id: "ST1", kind: .shooting), .init(id: "F", kind: .finish)], athletes: athletes,
            updatedAt: date)
    }

    static func athlete(
        _ bib: String, nation: String = "FRA", _ shootings: LiveRace.Shooting...,
        finish: (rank: Int, behind: Int)? = nil
    ) -> LiveRace.Athlete {
        LiveRace.Athlete(
            bib: bib, athleteID: "ID\(bib)", name: "ATHLETE \(bib)", shortName: nil, nation: nation, start: nil,
            passings: finish.map {
                [
                    LiveRace.Passing(
                        point: "F", time: .seconds(1_500 + $0.behind), rank: $0.rank, behind: .seconds($0.behind))
                ]
            } ?? [],
            shootings: shootings)
    }

    static func shots(_ hits: Bool..., done: Bool = false, spares: Int? = nil, departure: Date? = nil)
        -> LiveRace.Shooting
    {
        LiveRace.Shooting(
            shots: hits, penalties: max(0, 5 - hits.count { $0 }), spares: spares, done: done, departure: departure)
    }

    /// A shooting counts once its five shots are fired or once done, whichever first; never twice, even
    /// when the feed takes it back and tells it again.
    @Test func aShootingCountsOnceFiredOrDone() {
        var reel = HighlightReel()
        let favorites = FavoriteSet(athleteIDs: [], nations: ["FRA"])
        reel.note(Self.race(Self.athlete("1")), favorites: favorites, at: Self.start)
        #expect(
            reel.note(
                Self.race(Self.athlete("1", Self.shots(true, false, true))), favorites: favorites, at: Self.start + 1
            ).isEmpty)
        let fired = reel.note(
            Self.race(Self.athlete("1", Self.shots(true, false, true, true, false)), at: Self.start + 2),
            favorites: favorites,
            at: Self.start + 2)
        #expect(fired.map(\.kind) == [.shooting(number: 1, misses: 2, spares: nil)])
        #expect(fired.first?.date == Self.start + 2)
        // Done, then taken back, then done again: told once.
        #expect(
            reel.note(
                Self.race(Self.athlete("1", Self.shots(true, false, true, true, false, done: true))),
                favorites: favorites, at: Self.start + 3
            ).isEmpty)
        #expect(
            reel.note(Self.race(Self.athlete("1", Self.shots(true, false))), favorites: favorites, at: Self.start + 4)
                .isEmpty)
        #expect(
            reel.note(
                Self.race(Self.athlete("1", Self.shots(true, false, true, true, false, done: true))),
                favorites: favorites, at: Self.start + 5
            ).isEmpty)
        // Known by its totals only: once done.
        let totals = LiveRace.Shooting(penalties: 1, done: false)
        #expect(
            reel.note(
                Self.race(Self.athlete("1", Self.shots(true, false, true, true, false), totals)), favorites: favorites,
                at: Self.start + 6
            ).isEmpty)
        let done = LiveRace.Shooting(penalties: 1, done: true)
        #expect(
            reel.note(
                Self.race(Self.athlete("1", Self.shots(true, false, true, true, false), done)), favorites: favorites,
                at: Self.start + 7
            )
            .map(\.kind) == [.shooting(number: 2, misses: 1, spares: nil)])
    }

    /// `highlights(since:)` tells what an update added, in the order it happened: dated by the
    /// departure from the range, else by the update.
    @Test func anUpdateTellsWhatItAddedInTheOrderItHappened() {
        let old = Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3"))
        let new = Self.race(
            Self.athlete("1", Self.shots(true, true, true, true, true, done: true, departure: Self.start - 5)),
            Self.athlete("2", finish: (2, 3)),
            Self.athlete("3", Self.shots(true, true, true, true, true, done: true, departure: Self.start - 9)),
            at: Self.start)
        let added = new.highlights(since: old)
        #expect(added.map(\.id) == ["3/shooting1", "1/shooting1", "2/finish/F"])
        #expect(added.map(\.date) == [Self.start - 9, Self.start - 5, Self.start])
        #expect(added[2].kind == .finish(rank: 2, gap: .seconds(3)))
        #expect(new.highlights(since: new).isEmpty)
    }

    /// The finish at the rank and gap of the standings there as the athlete crosses the line.
    @Test func aFinishTellsTheRankAndGapThere() {
        let race = Self.race(Self.athlete("1", finish: (1, 0)), Self.athlete("2", finish: (2, 12)))
        let finishes = race.highlights().map(\.kind)
        #expect(finishes == [.finish(rank: 1, gap: nil), .finish(rank: 2, gap: .seconds(12))])
    }

    // MARK: Relays

    /// A relay leg's shooting counts once the leg leaves the range, or once every target is down, or
    /// the three spare rounds fired: its misses after the spare rounds, and the spare rounds used.
    /// Numbered in the leg, the leg told.
    @Test func aRelayLegsShootingCountsItsSpareRounds() throws {
        let points: [LiveRace.Point] = [
            .init(id: "S1", kind: .shooting, leg: 1), .init(id: "S2", kind: .shooting, leg: 1),
            .init(id: "S3", kind: .shooting, leg: 2), .init(id: "S4", kind: .shooting, leg: 2),
            .init(id: "F", kind: .finish, leg: 2),
        ]
        func relay(_ athletes: LiveRace.Athlete...) -> LiveRace {
            LiveRace(points: points, athletes: athletes, updatedAt: Self.start)
        }
        let legs = { (first: [LiveRace.Shooting], second: [LiveRace.Shooting]) in
            relay(
                LiveRace.Athlete(
                    bib: "1-1", athleteID: "A", name: "A", shortName: nil, nation: "FRA", start: nil, passings: [],
                    shootings: first),
                LiveRace.Athlete(
                    bib: "1-2", athleteID: "B", name: "B", shortName: nil, nation: "FRA", start: nil, passings: [],
                    shootings: second))
        }
        // Five shots, two misses: the spare rounds to come.
        #expect(legs([Self.shots(true, false, true, false, true)], []).highlights().isEmpty)
        // Two spare rounds, both hit: clean.
        let clean = legs([Self.shots(true, false, true, false, true, true, true)], []).highlights()
        #expect(clean.map(\.kind) == [.shooting(number: 1, misses: 0, spares: 2)])
        #expect(clean.first?.leg == 1)
        #expect(clean.first?.isClean == true)
        // Three spare rounds, one target left: a penalty loop.
        let missed = legs([Self.shots(true, false, true, false, true, false, false, true)], []).highlights()
        #expect(missed.map(\.kind) == [.shooting(number: 1, misses: 1, spares: 3)])
        // Done, the feed's penalties and spare rounds, the second leg's first shooting numbered 1.
        let done = LiveRace.Shooting(penalties: 1, spares: 3, done: true)
        let second = legs([], [done]).highlights()
        #expect(second.map(\.id) == ["1-2/shooting1"])
        #expect(second.map(\.kind) == [.shooting(number: 1, misses: 1, spares: 3)])
        #expect(second.first?.leg == 2)
        // A team locked on takes its legs' highlights.
        #expect(second.first?.isOf("1") == true)
        #expect(second.first?.isOf("1-1") == false)
    }

    /// A relay as its results tell it, a row per team, its shootings with their spare rounds: through
    /// the race, no leg.
    @Test func aRelayTeamsShootingsCountThroughTheRace() throws {
        let relay = try LiveRaceTests.fixture().fromResults[1].update
        let highlights = relay.highlights()
        #expect(!highlights.isEmpty)
        #expect(highlights.allSatisfy { $0.leg == nil })
        let first = try #require(relay.athletes.first)
        let theirs = highlights.filter { $0.bib == first.bib }
        let shootings = theirs.compactMap { highlight -> Int? in
            if case .shooting(let number, _, let spares) = highlight.kind, spares != nil {
                return number
            } else {
                return nil
            }
        }
        #expect(shootings == Array(1...first.shootings.count))
    }

    // MARK: The queue

    /// Three favourites leave the range together: their highlights queue in the order they left it,
    /// each for 4.5 s, the next as the one before ends.
    @Test func theQueueShowsEachInTurnForItsDwell() {
        var reel = HighlightReel()
        let favorites = FavoriteSet(athleteIDs: [], nations: ["FRA"])
        let now = Self.start
        reel.note(Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3")), favorites: favorites, at: now)
        reel.note(Self.leftTheRange(), favorites: favorites, at: now)
        #expect(reel.queue.map(\.bib) == ["3", "1", "2"])
        #expect(reel.showing(at: now - 1) == nil)
        #expect(reel.showing(at: now)?.bib == "3")
        #expect(reel.next(at: now)?.bib == "1")
        #expect(reel.nextChange(at: now) == now + 4.5)
        #expect(reel.waiting(at: now) == 2)
        #expect(reel.showing(at: now + 4.49)?.bib == "3")
        #expect(reel.showing(at: now + 4.5)?.bib == "1")
        #expect(reel.showing(at: now + 9)?.bib == "2")
        #expect(reel.next(at: now + 9) == nil)
        #expect(reel.nextChange(at: now + 9) == now + 13.5)
        #expect(reel.showing(at: now + 13.5) == nil)
        reel.advance(to: now + 9.1)
        #expect(reel.queue.map(\.bib) == ["2"])
        #expect(reel.showing(at: now + 9.1)?.bib == "2")
        reel.advance(to: now + 20)
        #expect(reel.queue.isEmpty)
        #expect(reel.nextChange(at: now + 20) == nil)
        // A highlight after a quiet spell shows at once.
        let later = reel.note(
            Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3"), Self.athlete("4", finish: (1, 0))),
            favorites: favorites, at: now + 60)
        #expect(later.map(\.bib) == ["4"])
        #expect(reel.showing(at: now + 60)?.bib == "4")
    }

    /// The three of `theQueueShowsEachInTurnForItsDwell` off the range, bib 3 first.
    static func leftTheRange() -> LiveRace {
        Self.race(
            Self.athlete("1", Self.shots(true, true, true, true, true, done: true, departure: start - 5)),
            Self.athlete("2", Self.shots(true, false, true, true, true, done: true, departure: start - 2)),
            Self.athlete("3", Self.shots(true, true, false, false, true, done: true, departure: start - 9)))
    }

    /// The athlete locked on's highlights first: all of them when they come together, after the one
    /// showing otherwise. Locking on later moves theirs up.
    @Test func theAthleteLockedOnComesFirst() {
        let favorites = FavoriteSet(athleteIDs: [], nations: ["FRA"])
        let now = Self.start
        var reel = HighlightReel()
        reel.note(
            Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3")), favorites: favorites, locked: "2",
            at: now)
        reel.note(Self.leftTheRange(), favorites: favorites, locked: "2", at: now)
        #expect(reel.queue.map(\.bib) == ["2", "3", "1"])

        var later = HighlightReel()
        later.note(Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3")), favorites: favorites, at: now)
        later.note(Self.leftTheRange(), favorites: favorites, at: now)
        later.note(Self.leftTheRange(), favorites: favorites, locked: "2", at: now + 1)
        #expect(later.queue.map(\.bib) == ["3", "2", "1"])
        #expect(later.showing(at: now + 1)?.bib == "3")
        #expect(later.showing(at: now + 4.5)?.bib == "2")

        // Locked on, not a favourite: theirs still, first.
        var stranger = HighlightReel()
        stranger.note(
            Self.race(Self.athlete("1"), Self.athlete("9", nation: "NOR")), favorites: favorites, locked: "9", at: now)
        let queued = stranger.note(
            Self.race(
                Self.athlete("1", Self.shots(true, true, true, true, true, done: true, departure: now - 5)),
                Self.athlete(
                    "9", nation: "NOR", Self.shots(true, true, true, true, true, done: true, departure: now - 2))),
            favorites: favorites, locked: "9", at: now)
        #expect(queued.map(\.bib) == ["1", "9"])
        #expect(stranger.queue.map(\.bib) == ["9", "1"])
    }

    /// A replay's jump empties the queue, and the race after it starts quiet.
    @Test func aJumpClearsTheQueue() {
        let favorites = FavoriteSet(athleteIDs: [], nations: ["FRA"])
        let now = Self.start
        var reel = HighlightReel()
        reel.note(Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3")), favorites: favorites, at: now)
        reel.note(Self.leftTheRange(), favorites: favorites, at: now)
        #expect(reel.queue.count == 3)
        let after = Self.race(
            Self.athlete("1", Self.shots(true, true, true, true, true, done: true), finish: (1, 0)),
            Self.athlete("2"), Self.athlete("3"))
        #expect(reel.note(after, favorites: favorites, jumps: 1, at: now + 1).isEmpty)
        #expect(reel.queue.isEmpty)
        #expect(reel.showing(at: now + 1) == nil)
        // Then on from there; and a jump back tells again what follows it.
        let next = Self.race(
            Self.athlete("1", Self.shots(true, true, true, true, true, done: true), finish: (1, 0)),
            Self.athlete("2", finish: (2, 4)), Self.athlete("3"))
        #expect(reel.note(next, favorites: favorites, jumps: 1, at: now + 2).map(\.id) == ["2/finish/F"])
        reel.note(
            Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3")), favorites: favorites, jumps: 2,
            at: now + 3)
        #expect(reel.queue.isEmpty)
        #expect(reel.note(Self.leftTheRange(), favorites: favorites, jumps: 2, at: now + 4).count == 3)
    }

    /// However many wait, none is dropped: a shorter dwell catches up instead.
    @Test func nothingIsDroppedAndAShorterDwellCatchesUp() {
        let sample = SampleLiveRaceTests.race(.menSprint)
        let finished = sample.race(at: sample.end)
        var reel = HighlightReel()
        reel.note(sample.race(at: sample.start), favorites: Self.everyone(in: finished), at: Self.start)
        // The whole race in one update, as a replay at a high rate might bring a long stretch.
        let queued = reel.note(finished, favorites: Self.everyone(in: finished), at: Self.start + 1)
        #expect(queued.count == finished.athletes.count * (sample.shootings + 1))
        #expect(reel.waiting(at: Self.start + 1) == queued.count - 1)
        let end = Self.start + 1 + HighlightReel.standardDwell * TimeInterval(queued.count)
        #expect(reel.showing(at: end - 0.1)?.id == queued.last?.id)
        #expect(reel.showing(at: end) == nil)
        reel.setDwell(1.5, at: Self.start + 1)
        #expect(reel.nextChange(at: Self.start + 1) == Self.start + 2.5)
        #expect(reel.showing(at: Self.start + 1 + 1.5 * TimeInterval(queued.count) - 0.1)?.id == queued.last?.id)
        var shown: [String] = []
        var date = Self.start + 1
        while let showing = reel.showing(at: date) {
            if shown.last != showing.id { shown.append(showing.id) }
            date += 0.5
        }
        #expect(shown == queued.map(\.id))
    }

    // MARK: Review

    /// A dwell shortened mid-highlight skips none: the one showing gives way at once if it has shown
    /// that long already, else at its new end; the others follow at the new dwell.
    @Test func aShorterDwellSkipsNone() {
        let favorites = FavoriteSet(athleteIDs: [], nations: ["FRA"])
        let now = Self.start
        for shortenedAfter: TimeInterval in [1, 3] {
            var reel = HighlightReel()
            reel.note(Self.race(Self.athlete("1"), Self.athlete("2"), Self.athlete("3")), favorites: favorites, at: now)
            reel.note(Self.leftTheRange(), favorites: favorites, at: now)
            var shown: [String] = []
            var date = now
            while let showing = reel.showing(at: date) {
                if shown.last != showing.bib { shown.append(showing.bib) }
                date += 0.25
                if date == now + shortenedAfter { reel.setDwell(1.5, at: date) }
            }
            #expect(shown == ["3", "1", "2"], "shortened after \(shortenedAfter) s")
            #expect(date == now + max(shortenedAfter, 1.5) + 3)
        }
    }

    /// A dwell of none, or of no time, is no dwell: the standard one instead, as `setDwell` refuses it.
    @Test func aDwellOfNoneIsRefused() {
        for dwell: TimeInterval in [0, -1, .nan, .infinity] {
            #expect(HighlightReel(dwell: dwell).dwell == HighlightReel.standardDwell)
            var reel = HighlightReel(dwell: 2)
            reel.setDwell(dwell, at: Self.start)
            #expect(reel.dwell == 2)
        }
    }

    /// A relay known from its results alone has a row per team, without its athletes: the results
    /// tell its legs, through which the team is followed, as the results' favourites are.
    @Test func aRelayTeamIsFollowedThroughItsLegs() throws {
        let results = try DecodingTests().fixture("relay-results", as: RaceResults.self)
        let race = try LiveRaceTests.fixture().fromResults[1].update
        let before = LiveRace(
            points: race.points,
            athletes: race.athletes.map { $0.replacing(irm: nil, outAt: nil, passings: [], shootings: []) })
        // Uldal runs Norway's first leg; Norway, bib 1, isn't followed.
        let favorites = FavoriteSet(athleteIDs: ["BTNOR00000000001"], nations: [])
        var without = HighlightReel()
        without.note(before, favorites: favorites, at: Self.start)
        #expect(without.note(race, favorites: favorites, at: Self.start + 1).isEmpty)
        var reel = HighlightReel()
        reel.note(before, favorites: favorites, results: results, at: Self.start)
        let queued = reel.note(race, favorites: favorites, results: results, at: Self.start + 1)
        #expect(!queued.isEmpty)
        #expect(Set(queued.map(\.bib)) == ["1"])
    }

    /// Neither dated nor timed, as from the results, a team's last shooting and its finish told
    /// together keep their race order: the shooting first.
    @Test func undatedHighlightsKeepTheirRaceOrder() throws {
        let race = try LiveRaceTests.fixture().fromResults[1].update
        let norway = try RaceReplayTests.athlete("1", in: race)
        let before = LiveRace(
            points: race.points,
            athletes: [
                norway.replacing(irm: nil, outAt: nil, passings: [], shootings: Array(norway.shootings.prefix(1)))
            ])
        let after = LiveRace(points: race.points, athletes: [norway], updatedAt: Self.start)
        #expect(after.highlights(since: before).map(\.id) == ["1/shooting2", "1/finish/finish"])
        // So too one at a time, its finish dated from its start, its shootings not.
        let timed = LiveRace.Athlete(
            bib: "4", athleteID: "ID4", name: "ATHLETE 4", shortName: nil, nation: "FRA", start: Self.start - 1_800,
            passings: [.init(point: "F", time: .seconds(1_500), rank: 1, behind: .zero)],
            shootings: [.init(penalties: 1, done: true), .init(penalties: 0, done: true)])
        #expect(
            Self.race(timed, at: Self.start).highlights().map(\.id) == ["4/shooting1", "4/shooting2", "4/finish/F"])
    }
}
