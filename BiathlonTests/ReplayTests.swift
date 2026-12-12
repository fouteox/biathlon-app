import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// A finished race replayed: the player's clock, the race it gives the screen to the second, the race a
/// finished race's screen offers to replay, and the track at the player's time, there and back.
struct ReplayTests {
    /// The race's first start, and a real date far from it, as a replay is watched days later.
    static let start = Date(timeIntervalSince1970: 1_765_440_000)
    static let end = start + 3_000
    static let real = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Clock

    /// The race runs at the clock's rate while it plays, and stands still while it pauses; a new rate
    /// goes on from where the race is. None of it is a jump.
    @Test func playsAtItsRateAndPauses() {
        let clock = ReplayClock(bounds: Self.start...Self.end, at: Self.start, now: Self.real)
        #expect(clock.isPlaying)
        #expect(clock.raceDate(at: Self.real + 10) == Self.start + 10)
        clock.setRate(20, at: Self.real + 10)
        #expect(clock.raceDate(at: Self.real + 11) == Self.start + 30)
        clock.pause(at: Self.real + 11)
        #expect(!clock.isPlaying)
        #expect(clock.raceDate(at: Self.real + 100) == Self.start + 30)
        clock.play(at: Self.real + 100)
        #expect(clock.raceDate(at: Self.real + 101) == Self.start + 50)
        #expect(clock.elapsed(at: Self.real + 101) == 50)
        // No rate stops or turns back the race.
        clock.setRate(0, at: Self.real + 101)
        clock.setRate(-5, at: Self.real + 101)
        #expect(clock.rate == 20)
        #expect(clock.seeks == 0)
    }

    /// A seek, a skip, stays within the race, and each counts as a jump.
    @Test func seeksWithinTheRace() {
        let clock = ReplayClock(bounds: Self.start...Self.end, at: Self.start, playing: false, now: Self.real)
        clock.seek(to: Self.start - 100, at: Self.real)
        #expect(clock.raceDate(at: Self.real) == Self.start)
        clock.seek(to: Self.end + 100, at: Self.real)
        #expect(clock.raceDate(at: Self.real) == Self.end)
        #expect(clock.isOver(at: Self.real))
        clock.skip(by: -60, at: Self.real)
        #expect(clock.raceDate(at: Self.real) == Self.end - 60)
        clock.skip(by: 120, at: Self.real)
        #expect(clock.raceDate(at: Self.real) == Self.end)
        #expect(clock.seeks == 4)
        #expect(clock.length == 3_000)
    }

    /// At the end the replay stops, as a video at its last frame; play starts it again from the first
    /// start, a jump. The play button does the same once the end is reached, stopped or not yet.
    @Test func stopsAtTheEndAndPlaysAgainFromTheStart() {
        let clock = ReplayClock(bounds: Self.start...Self.end, at: Self.end - 5, now: Self.real)
        clock.stopIfOver(at: Self.real + 2)
        #expect(clock.isPlaying)
        clock.stopIfOver(at: Self.real + 10)
        #expect(!clock.isPlaying)
        #expect(clock.raceDate(at: Self.real + 20) == Self.end)
        clock.playOrPause(at: Self.real + 20)
        #expect(clock.isPlaying)
        #expect(clock.raceDate(at: Self.real + 20) == Self.start)
        #expect(clock.seeks == 1)
        // Playing, mid-race: the button pauses.
        clock.playOrPause(at: Self.real + 30)
        #expect(!clock.isPlaying)
        #expect(clock.raceDate(at: Self.real + 40) == Self.start + 10)

        let running = ReplayClock(bounds: Self.start...Self.end, at: Self.end - 5, now: Self.real)
        running.playOrPause(at: Self.real + 10)
        #expect(running.isPlaying)
        #expect(running.raceDate(at: Self.real + 10) == Self.start)
        #expect(running.seeks == 1)
    }

    @Test func namesItsSpeeds() {
        #expect(ReplaySpeed.allCases.map(\.rawValue) == [1, 5, 20, 60])
        #expect(ReplaySpeed.title(20) == "×20")
        #expect(ReplaySpeed.title(1) == "×1")
    }

    @Test(arguments: [
        ("en", 1.0, "Normal speed"),
        ("en", 20.0, "20 times faster"),
        ("fr", 1.0, "Vitesse normale"),
        ("fr", 20.0, "20 fois plus vite"),
        ("de", 1.0, "Normale Geschwindigkeit"),
        ("de", 20.0, "20-mal schneller"),
    ])
    func saysItsSpeed(language: String, rate: Double, words: String) {
        var resource = ReplaySpeed.spoken(rate)
        resource.locale = Locale(identifier: language)
        #expect(String(localized: resource) == words)
    }

    /// VoiceOver reads the time as a position in the race, its length to the minute, and the chapter:
    /// "12 minutes, 30 seconds of 47 minutes, Shooting 1", the durations as the system says them.
    @Test(arguments: [
        ("en", "%1 of %2, Shooting 1", "%1 of %2"),
        ("fr", "%1 sur %2, Tir 1", "%1 sur %2"),
        ("de", "%1 von %2, Schießen 1", "%1 von %2"),
    ])
    func saysWhereTheReplayIs(language: String, inChapter: String, outside: String) {
        let locale = Locale(identifier: language)
        let units = Duration.UnitsFormatStyle.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale)
        func words(_ template: String, _ played: Duration) -> String {
            template.replacing("%1", with: played.formatted(units))
                .replacing("%2", with: Duration.seconds(47 * 60).formatted(units))
        }
        #expect(
            String(localized: ReplayTime.position(750.4, of: 2_830, in: .shooting(1), locale: locale))
                == words(inChapter, .seconds(750)))
        #expect(String(localized: ReplayTime.position(0, of: 2_830, in: nil, locale: locale)) == words(outside, .zero))
    }

    @Test func writesTheTimeAsAPlayerDoes() {
        #expect(ReplayTime.clock(4.9) == "0:04")
        #expect(ReplayTime.clock(750) == "12:30")
        #expect(ReplayTime.clock(3_725) == "1:02:05")
    }

    // MARK: Session

    /// The race to the second, as the feed tells it; the end itself, for its last finish to show.
    @Test func takesTheRaceToTheSecond() {
        let bounds = (Self.start + 0.4)...(Self.end + 0.6)
        #expect(ReplaySession.second(of: Self.start + 12.7, in: bounds) == Self.start + 12)
        #expect(ReplaySession.second(of: Self.start + 0.5, in: bounds) == bounds.lowerBound)
        #expect(ReplaySession.second(of: Self.end + 0.6, in: bounds) == bounds.upperBound)
        #expect(ReplaySession.second(of: Self.end + 0.5, in: bounds) == Self.end)
    }

    /// The session takes the race anew once it moved on a second or the reader jumped, and the jumps
    /// with it; at the end it stops.
    @Test func followsTheClock() async throws {
        let replay = try await Self.sprintReplay()
        let session = ReplaySession(replay: replay, now: Self.real)
        let first = replay.bounds.lowerBound
        #expect(session.race.updatedAt == first)
        #expect(session.clock.isPlaying)
        #expect(!session.follow(at: Self.real + 0.5))
        #expect(session.follow(at: Self.real + 1.2))
        #expect(session.race.updatedAt == first + 1)
        #expect(session.jumps == 0)

        // A seek back to where the race already is: a jump all the same.
        session.clock.seek(to: first + 1, at: Self.real + 1.3)
        #expect(session.follow(at: Self.real + 1.3))
        #expect(session.jumps == 1)

        session.clock.seek(to: replay.bounds.upperBound - 1, at: Self.real + 2)
        #expect(session.follow(at: Self.real + 5))
        #expect(session.race.updatedAt == replay.bounds.upperBound)
        #expect(!session.clock.isPlaying)
        #expect(session.race == replay.race(at: replay.bounds.upperBound))

        #expect(session.tick == .seconds(0.1))
        session.clock.setRate(60)
        #expect(session.tick == .seconds(0.05))
    }

    // MARK: The race offered

    /// A finished race the server kept, its results in, replays with their final word laid over it;
    /// not before it is finished, nor without the race kept or the results.
    @Test func offersTheRaceKeptOnceFinished() async throws {
        let (competition, kept, results) = try await Self.sprint()
        let race = try #require(KeptRace(competition, state: .finished, kept: kept, results: results))
        #expect(race.race == kept.withResults(results))
        #expect(race.event == results.event)
        #expect(race.replay != nil)
        #expect(KeptRace(competition, state: .live, kept: kept, results: results) == nil)
        #expect(KeptRace(competition, state: .finished, kept: nil, results: results) == nil)
        #expect(KeptRace(competition, state: .finished, kept: kept, results: nil) == nil)

        #expect(KeptRace.replayable(kept, of: competition) == kept)
        #expect(KeptRace.replayable(nil, of: competition) == nil)
        // Nothing to date: no replay.
        #expect(KeptRace.replayable(LiveRace(), of: competition) == nil)
    }

    // MARK: Track

    /// Replayed, the track's time is the player's, never the device's, and the dots stand still while
    /// it pauses. They are placed from the whole race kept, on the venue's verified loop, as a replay
    /// just made places them at that date: at the finish, everyone through it or out; after a seek back,
    /// as a fresh replay at the date sought, whatever the track saw before.
    @Test func placesTheAthletesAtThePlayersDateThereAndBack() async throws {
        let (competition, kept, results) = try await Self.sprint()
        let replay = try #require(KeptRace(competition, state: .finished, kept: kept, results: results)?.replay)
        let format = try #require(RaceFormat(competition))
        let organizer = try #require(results.event?.organizer)
        let loop = try #require(CourseRelief.sample(venue: organizer)?.verifiedLoop(for: format))
        let clock = ReplayClock(bounds: replay.bounds, at: replay.bounds.upperBound, playing: false, now: Self.real)
        let model = try #require(
            TrackModel(
                format: format, scheduledStart: competition.startTime, relief: loop,
                playback: TrackPlayback(replay: replay, clock: clock)))
        let none = FavoriteSet(athleteIDs: [], nations: [])
        // The device's clock days after the race: the player's date, all the same.
        #expect(model.raceDate(at: Self.real + 100) == replay.bounds.upperBound)
        #expect(model.standsStill)

        model.update(replay.race(at: replay.bounds.upperBound), favorites: none, at: Self.real)
        let atFinish = model.placements(at: Self.real)
        #expect(!atFinish.isEmpty)
        #expect(atFinish.values.allSatisfy { $0.state == .finished || $0.state == .out })

        // Back ten minutes into the race, playing: placed as a replay made for that date places them.
        let back = replay.bounds.lowerBound + 600
        clock.seek(to: back, at: Self.real + 1)
        clock.play(at: Self.real + 1)
        #expect(model.raceDate(at: Self.real + 3) == back + 2)
        model.update(replay.race(at: back), favorites: none, jumps: clock.seeks, at: Self.real + 1)
        #expect(!model.standsStill)
        let fresh = try #require(TrackReplay(replay: replay, format: format, relief: loop))
        let atBack = model.placements(at: Self.real + 1)
        #expect(atBack == fresh.placements(at: back))
        #expect(atBack.values.contains { $0.isRacing })
        #expect(!atBack.values.contains { $0.state == .finished })
        let bib = try #require(atBack.first { $0.value.isRacing }?.key)
        #expect(model.placement(of: bib, at: Self.real + 3) == fresh.placement(of: bib, at: back + 2))
    }

    /// Replayed, a place between two timing points comes from the times at both: the track's words say
    /// so, "between timing points", and never "estimated". Live, the same place is still estimated.
    @Test func saysThePlaceBetweenTwoTimingPointsNeverEstimated() async throws {
        let (competition, kept, results) = try await Self.sprint()
        let replay = try #require(KeptRace(competition, state: .finished, kept: kept, results: results)?.replay)
        let format = try #require(RaceFormat(competition))
        let back = replay.bounds.lowerBound + 600
        let clock = ReplayClock(bounds: replay.bounds, at: back, playing: false, now: Self.real)
        let model = try #require(
            TrackModel(
                format: format, scheduledStart: competition.startTime,
                playback: TrackPlayback(replay: replay, clock: clock)))
        let race = replay.race(at: back)
        model.update(race, favorites: FavoriteSet(athleteIDs: [], nations: []), at: Self.real)
        let placements = model.placements(at: Self.real)
        let (bib, placement) = try #require(placements.first { $0.value.estimated && $0.value.state == .course })
        let athlete = try #require(race.athletes.first { $0.bib == bib })
        let between = String(localized: "between timing points")
        let estimated = String(localized: "estimated")

        let replayed = TrackWords.parts(
            of: placement, state: .course, athlete: athlete, leader: false, women: false, replayed: true)
        #expect(replayed.contains(between), "\(replayed)")
        #expect(!replayed.contains(estimated), "\(replayed)")
        #expect(replayed.contains { $0.hasPrefix(String(localized: "within \(placement.margin ?? 0) m")) })
        let summary = TrackWords.summary(of: model, placements: placements, selection: bib, women: false)
        #expect(summary.contains(between), "\(summary)")
        #expect(!summary.contains(estimated), "\(summary)")

        let live = TrackWords.parts(of: placement, state: .course, athlete: athlete, leader: false, women: false)
        #expect(live.contains(estimated), "\(live)")
        #expect(!live.contains(between), "\(live)")
        let liveModel = try TrackModelTests.model()
        liveModel.update(
            try TrackModelTests.race(shooting: false, at: TrackModelTests.now),
            favorites: FavoriteSet(athleteIDs: [], nations: []), at: TrackModelTests.now)
        let livePlacements = liveModel.placements(at: TrackModelTests.now)
        #expect(livePlacements["1"]?.estimated == true)
        let liveSummary = TrackWords.summary(of: liveModel, placements: livePlacements, selection: "1", women: false)
        #expect(liveSummary.contains(estimated), "\(liveSummary)")
        #expect(!liveSummary.contains(between), "\(liveSummary)")
    }

    // MARK: Sample

    /// The sample's finished races replay without a server; a build without either has no replays.
    @Test func keepsTheSamplesRacesWithoutTheServer() async throws {
        let kept = try #require(AppDelegate.storedRaces(sampleData: true, server: nil))
        let (competition, _, _) = try await Self.sprint()
        #expect(try await kept.race(raceID: competition.id) != nil)
        let server = ServerClient(baseURL: URL(string: "https://example.invalid")!)
        #expect(AppDelegate.storedRaces(sampleData: false, server: server) != nil)
        #expect(AppDelegate.storedRaces(sampleData: false, server: nil) == nil)
    }

    // MARK: Helpers

    /// The sample's men's sprint of last season's first World Cup event, finished whatever the day: its
    /// calendar entry, the race the sample keeps, and its results.
    static func sprint() async throws -> (Competition, LiveRace, RaceResults) {
        let now = Date.now
        let client = IBUClient.sample(now: now)
        let events = try await client.events(season: SeasonID.containing(now).previous, circuit: .worldCup)
        let event = try #require(events.first)
        let competition = try #require(
            try await client.competitions(eventID: event.id).first { $0.id.hasSuffix(RaceKind.menSprint.rawValue) })
        let id = competition.id
        let kept = try #require(try await StoredRaceSource.sample(now: now).race(raceID: id))
        return (competition, kept, try await client.results(raceID: id))
    }

    static func sprintReplay() async throws -> RaceReplay {
        let (competition, kept, results) = try await sprint()
        return try #require(KeptRace(competition, state: .finished, kept: kept, results: results)?.replay)
    }
}

extension ReplayTests {
    /// An interval start's standings at a jump start afresh, the point the reader picked kept; and the
    /// subtitle forgets the updates heard, the time between them no silence of the feed.
    @Test func startsTheStandingsAndTheSubtitleAfreshAtAJump() throws {
        let held = HeldPoint()
        held.picked = "I1"
        held.restart()
        #expect(held.picked == "I1")
        #expect(held.standings.main.isEmpty)

        let subtitle = LiveSubtitle()
        subtitle.hear(Self.start)
        subtitle.hear(Self.start + 600)
        #expect(subtitle.silence == 600)
        subtitle.forget()
        subtitle.hear(Self.start + 30)
        #expect(subtitle.silence == 0)
        subtitle.hear(Self.start + 31)
        #expect(subtitle.silence == 1)
    }
}
