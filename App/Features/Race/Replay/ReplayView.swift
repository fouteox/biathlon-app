import BiathlonKit
import SwiftData
import SwiftUI

/// A finished race the server kept, to replay (`ReplayView`): its calendar entry, the race as kept
/// with the final word of its results laid over it, the event it was held at, and the results
/// themselves, which tell a relay team's legs for the bar's highlights (`LiveHighlights`).
struct KeptRace: Hashable {
    let competition: Competition
    let race: LiveRace
    let event: BiathlonEvent?
    /// The race's results, as the screen that offered the replay loaded them.
    let results: RaceResults

    /// What a finished race's screen replays: `kept`, the race as the server kept it, its `results`'
    /// final word laid over it. `nil` until both are in, for a race not finished, and for one the server
    /// never kept, whose screen stays as it was.
    init?(_ competition: Competition, state: Competition.State, kept: LiveRace?, results: RaceResults?) {
        guard state == .finished, let kept, let results else { return nil }
        self.competition = competition
        race = kept.withResults(results)
        event = results.event
        self.results = results
    }

    /// The same race, kept and with the same results: their rows, which the race replayed doesn't
    /// already tell whole.
    static func == (lhs: KeptRace, rhs: KeptRace) -> Bool {
        lhs.competition == rhs.competition && lhs.race == rhs.race && lhs.event == rhs.event
            && lhs.results.rows == rhs.results.rows
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(competition)
        hasher.combine(race)
        hasher.combine(event)
        hasher.combine(results.rows)
    }

    /// `race`, as the server kept `competition`, if a replay can play it: `nil` for a race with nothing
    /// to date, no passing nor range, or no start to time them from.
    static func replayable(_ race: LiveRace?, of competition: Competition) -> LiveRace? {
        guard let race, Self.replay(of: race, competition) != nil else { return nil }
        return race
    }

    /// The race played back, as the live screen would have seen it at any date.
    var replay: RaceReplay? { Self.replay(of: race, competition) }

    private static func replay(of race: LiveRace, _ competition: Competition) -> RaceReplay? {
        RaceReplay(race: race, format: RaceFormat(competition), scheduledStart: competition.startTime)
    }
}

/// A race replayed: the race at the player's date, to the second, as the live screen gets it from the
/// feed, once a second of the race at most; and the reader's jumps it is as of, for the screen to show
/// a jump at once, never as the race going on.
@Observable final class ReplaySession {
    let replay: RaceReplay
    let clock: ReplayClock
    /// The race at the clock's date, to the second.
    private(set) var race: LiveRace
    /// The clock's seeks the race is as of (`ReplayClock.seeks`).
    private(set) var jumps = 0

    /// From the first start, playing at the speed the race was run.
    init(replay: RaceReplay, now: Date = .now) {
        self.replay = replay
        clock = ReplayClock(bounds: replay.bounds, at: replay.bounds.lowerBound, now: now)
        race = replay.race(at: replay.bounds.lowerBound)
    }

    /// Takes the race at the clock's date at `now`, once it moved on a second or the reader jumped,
    /// and stops at the end. Whether the race changed.
    @discardableResult
    func follow(at now: Date = .now) -> Bool {
        clock.stopIfOver(at: now)
        let date = Self.second(of: clock.raceDate(at: now), in: clock.bounds)
        guard date != race.updatedAt || clock.seeks != jumps else { return false }
        race = replay.race(at: date)
        jumps = clock.seeks
        return true
    }

    /// How long until the race may next move on: a tenth of a second, a second of the race at ×10, the
    /// fastest, and often enough that a seek shows at once.
    var tick: Duration { .milliseconds(100) }

    /// `date` to the second of the race, as the feed tells it; the end, the end itself, for its last
    /// finish to show.
    static func second(of date: Date, in bounds: ClosedRange<Date>) -> Date {
        guard date < bounds.upperBound else { return bounds.upperBound }
        return max(Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)), bounds.lowerBound)
    }
}

/// A finished race replayed: the live screen's sections, the track among them, at the player's date,
/// and under the list, in one glass, the player (`ReplayPlayer`). With an interval start, the point
/// the standings hold is the player's first line; the favourite's comes over it while their row is
/// below, in the same glass rather than one of their own: one bar under the list, never two.
///
/// The race moves on as the feed told it, once a second of the race, whatever the speed: the boards
/// slide, fade or tell in words as they do live. A jump of the reader's, a seek, a chapter, the race
/// played again from its start, shows at once. The replay pauses as the screen leaves, as a video does.
struct ReplayView: View {
    let kept: KeptRace
    @State private var session: ReplaySession?
    /// The point an interval start's standings hold, the player's first line.
    @State private var held = HeldPoint()
    /// What the navigation bar's subtitle says: "Replay", or an update told in words.
    @State private var subtitle = LiveSubtitle()
    /// Where the favourite's row stands, for the line that keeps them in view.
    @State private var sight = FavoriteSight()
    /// The athlete whose sheet is open over the replay, which follows the player's date.
    @State private var athlete: PresentedAthlete?
    /// The athlete the replay is locked on, by bib, from their sheet: as live, following the player.
    @State private var locked: String?
    /// The highlights of the favourites and of the athlete locked on, in the bar.
    @State private var highlights = HighlightBar()
    @Query private var favorites: [Favorite]
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(kept: KeptRace) {
        self.kept = kept
        _session = State(initialValue: kept.replay.map { ReplaySession(replay: $0) })
    }

    private var format: RaceFormat? { RaceFormat(kept.competition) }

    var body: some View {
        Group {
            if let session {
                screen(session)
            } else {
                ContentUnavailableView {
                    Label {
                        Text(
                            "This race can't be replayed", comment: "The title of a race's replay that can't be played."
                        )
                    } icon: {
                        Image(systemName: "play.slash")
                    }
                } description: {
                    Text(
                        "Its times can't be dated.",
                        comment: "Under the title of a race's replay that can't be played: why.")
                }
            }
        }
        .environment(subtitle)
        .navigationTitle(kept.competition.title)
        .navigationBarTitleDisplayMode(.inline)
        // The player has the screen's foot to itself, as the live race has in its sheet.
        .toolbarVisibility(.hidden, for: .tabBar)
        .liveSubtitle(
            subtitle,
            state: String(localized: "Replay", comment: "The navigation bar's subtitle of a race being replayed."))
    }

    private func screen(_ session: ReplaySession) -> some View {
        let race = session.race
        let favorites = FavoriteSet(favorites)
        let competition = kept.competition
        return List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    if let event = kept.event {
                        EventPlace(event: event)
                    }
                    RaceStart(race: competition)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            TrackSection(
                race: race, favorites: favorites, format: format, scheduledStart: competition.startTime,
                category: competition.category, venue: kept.event?.organizer,
                playback: TrackPlayback(replay: session.replay, clock: session.clock), jumps: session.jumps)
            LiveRaceSections(
                race: race, favorites: favorites, format: format, category: competition.category, held: held,
                sight: sight, jumps: session.jumps)
        }
        .liveRaceBars(
            held: held, sight: sight, race: race, format: format, shown: true,
            highlights: LiveHighlights(
                bar: highlights, favorites: favorites, results: kept.results, relay: format.map { $0.legs > 1 },
                jumps: session.jumps)
        ) { line, holds in
            ReplayPlayer(replay: session.replay, clock: session.clock, opens: line != .none || holds) {
                VStack(spacing: 0) {
                    if line != .none {
                        LiveLine(line: line, bring: sight.bring)
                            .transition(.opacity)
                        if holds { Divider() }
                    }
                    if holds {
                        HeldPointControls(race: race, held: held)
                            .frame(minHeight: 44)
                    }
                }
                // The glass grows or shrinks with the favourite's line, at once under Reduce Motion.
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: line == .none)
            }
        }
        .liveAthleteSheet(
            $athlete, locked: $locked, race: race, format: format, category: competition.category,
            favorites: favorites
        )
        .task { await follow(session) }
        .onDisappear { session.clock.pause() }
        .onChange(of: scenePhase) {
            if scenePhase != .active { session.clock.pause() }
        }
    }

    /// Keeps the race at the player's date while the screen is open: the subtitle hears each second of
    /// the race as an update of the feed, and forgets what it told at a jump.
    private func follow(_ session: ReplaySession) async {
        subtitle.hear(session.race.updatedAt)
        while !Task.isCancelled {
            let jumps = session.jumps
            if session.follow() {
                if session.jumps != jumps { subtitle.forget() }
                subtitle.hear(session.race.updatedAt)
            }
            try? await Task.sleep(for: session.tick)
        }
    }
}
