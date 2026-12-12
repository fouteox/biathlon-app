import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// The line of an athlete's sheet that says where they are on the track, read from the screen's own
/// track (`LiveTrack`): its words in each language the app ships, live and replayed, and nothing where
/// the track doesn't place the athlete on the course.
@MainActor struct AthleteTrackLineTests {
    static let none = FavoriteSet(athleteIDs: [], nations: [])

    /// The screen's track, holding the live sprint's model with its one athlete on the course at `now`,
    /// or on the range once `shooting`.
    static func live(shooting: Bool = false) throws -> LiveTrack {
        let model = try TrackModelTests.model()
        model.update(
            try TrackModelTests.race(shooting: shooting, at: TrackModelTests.now), favorites: none,
            at: TrackModelTests.now)
        let track = LiveTrack()
        track.hold(model)
        return track
    }

    /// The athlete's line in `language`, as the sheet reads it from `track` at `date`.
    static func line(_ bib: String, in track: LiveTrack, at date: Date, language: String) throws -> String {
        let place = try #require(track.place(of: bib, at: date))
        return try #require(
            TrackWords.line(of: place.placement, state: place.state, locale: Locale(identifier: language)))
    }

    /// Live, between two timing points: the lap, the kilometre and the margin of an estimate.
    @Test(arguments: [
        ("en", #"^Lap 1 · \d\.\d\hkm · estimated, within \d+ m$"#),
        ("fr", #"^Tour 1 · \d,\d\hkm · estimé, à \d+ m près$"#),
        ("de", #"^Runde 1 · \d,\d\hkm · geschätzt, auf \d+ m genau$"#),
    ])
    func saysTheLapTheKilometreAndTheMarginLive(language: String, pattern: String) throws {
        let line = try Self.line("1", in: try Self.live(), at: TrackModelTests.now, language: language)
        #expect(line.range(of: pattern, options: .regularExpression) != nil, "\(line)")
    }

    /// Replayed, a place between two passings comes from the times at both: never "estimated".
    @Test(arguments: [
        ("en", #"^Lap 1 · \d\.\d\hkm · between timing points, within \d+ m$"#),
        ("fr", #"^Tour 1 · \d,\d\hkm · entre deux passages, à \d+ m près$"#),
        ("de", #"^Runde 1 · \d,\d\hkm · zwischen zwei Messpunkten, auf \d+ m genau$"#),
    ])
    func saysAReplayedPlaceIsBetweenTimingPoints(language: String, pattern: String) throws {
        let competition = try TrackModelTests.sprint()
        let format = try #require(RaceFormat(competition))
        let replay = try #require(
            RaceReplay(race: try ReplayTests.keptWithADNF(), format: format, scheduledStart: competition.startTime))
        // Bib 3, off a minute after the first start, between its first two splits.
        let date = ReplayTests.start + 300
        let clock = ReplayClock(bounds: replay.bounds, at: date, playing: false, now: ReplayTests.real)
        let model = try #require(
            TrackModel(
                format: format, scheduledStart: competition.startTime,
                playback: TrackPlayback(replay: replay, clock: clock)))
        model.update(replay.race(at: date), favorites: Self.none, at: ReplayTests.real)
        let track = LiveTrack()
        track.hold(model)
        let line = try Self.line("3", in: track, at: ReplayTests.real, language: language)
        #expect(line.range(of: pattern, options: .regularExpression) != nil, "\(line)")
    }

    /// Off the course, on the range here, the sheet's head says where the athlete is: no line.
    @Test func saysNothingOffTheCourse() throws {
        let place = try #require(try Self.live(shooting: true).place(of: "1", at: TrackModelTests.now))
        #expect(place.state == .range(number: 1))
        #expect(TrackWords.line(of: place.placement, state: place.state) == nil)
    }

    /// No line for a bib the track doesn't place, nor before the screen's track shows.
    @Test func placesNoOneTheTrackDoesnt() throws {
        #expect(try Self.live().place(of: "99", at: TrackModelTests.now) == nil)
        #expect(LiveTrack().place(of: "1", at: TrackModelTests.now) == nil)
    }
}
