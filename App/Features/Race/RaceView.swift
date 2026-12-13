import ActivityKit
import BiathlonKit
import SwiftData
import SwiftUI
import os

struct RaceView: View {
    let race: Competition
    @Environment(\.ibu) private var ibu
    @Environment(\.server) private var server
    @Environment(\.liveRaces) private var liveRaces
    @Environment(\.storedRaces) private var storedRaces
    @Environment(LiveActivities.self) private var liveActivities
    @State private var loader = Loader<RaceResults>()
    /// The race as it is run, shot by shot, while it is live.
    @State private var live = LiveRace()
    /// The point an interval start's standings hold while it is live, in the bar under the list.
    @State private var held = HeldPoint()
    /// What the navigation bar's subtitle says while the race is live.
    @State private var subtitle = LiveSubtitle()
    /// Where the favourite's row stands while the race is live, for the bar that keeps them in view.
    @State private var sight = FavoriteSight()
    /// The athlete whose sheet is open over the race being run.
    @State private var athlete: PresentedAthlete?
    /// The athlete the screen is locked on, by bib, from their sheet: for as long as the screen is open.
    @State private var locked: String?
    /// The highlights of the favourites and of the athlete locked on, in the bar.
    @State private var highlights = HighlightBar(
        dwell: AppDelegate.highlightDwell(arguments: ProcessInfo.processInfo.arguments))
    @State private var tvGuide = Loader<TVGuide>()
    /// When the results last loaded, which the list says while the race is live.
    @State private var updatedAt: Date?
    @State private var liveActivityFailed = false
    @State private var liveActivityFailure = ""
    @State private var calendarEntry: RaceCalendarEntry?
    /// The race as the server kept it, once finished, to replay: `nil` until it loads, and for a race
    /// the server never kept.
    @State private var kept: LiveRace?
    /// Whether the server told the race kept, or that it kept none: asked once.
    @State private var askedKept = false
    @Query private var favorites: [Favorite]

    /// The race as its results last gave it, or as the calendar did.
    private var latest: Competition { loader.state.value?.competition ?? race }

    /// By the results, unless they lag behind the calendar entry that opened the screen: until
    /// they catch up, a race the calendar has live is followed and reloaded as one.
    private var state: Competition.State {
        Competition.State(calendar: race.state, results: loader.state.value?.competition?.state)
    }

    private var isLive: Bool { state == .live }

    var body: some View {
        LoadableView(state: loader.state, retry: load) { results in
            let competition = results.competition ?? race
            List {
                // The title already names the race: where and when it is held, in one row, with
                // its state once it is no longer upcoming.
                Section {
                    LabeledContent {
                        state.badge
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            if let event = results.event {
                                EventPlace(event: event)
                            }
                            RaceStart(race: competition)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                // Only while it can still be watched live.
                if competition.state.canBeFollowedLive, let listings = tvListings(of: competition, in: results.event) {
                    TVCoverageSection(listings: listings)
                }
                // Once the race being run tells more than the results, which it does sooner.
                if isLive, live.tellsMoreThanResults {
                    TrackSection(
                        race: live, favorites: FavoriteSet(favorites), format: RaceFormat(competition),
                        scheduledStart: competition.startTime, category: competition.category,
                        venue: results.event?.organizer)
                    LiveRaceSections(
                        race: live, favorites: FavoriteSet(favorites), format: RaceFormat(competition),
                        category: competition.category, held: held, sight: sight)
                } else if !results.rows.isEmpty {
                    Section {
                        ForEach(results.standings) { row in
                            if competition.isRelay {
                                DisclosureGroup {
                                    ForEach(results.legs(of: row)) { leg in
                                        ResultLink(row: leg, of: results, highlighted: isFavorite(leg, in: results))
                                    }
                                } label: {
                                    ResultLine(row: row, of: results, highlighted: isFavorite(row, in: results))
                                }
                            } else {
                                ResultLink(row: row, of: results, highlighted: isFavorite(row, in: results))
                            }
                        }
                    } header: {
                        Self.listTitle(of: results, live: isLive)
                    } footer: {
                        // The list changes under the reader while the race is live: when it last did.
                        if isLive, let updatedAt {
                            Text("Updated at \(updatedAt, format: .dateTime.hour().minute())")
                        }
                    }
                } else {
                    // In the list, below the sections above it, rather than over them.
                    Section {
                        if competition.state == .cancelled {
                            ContentUnavailableView("Race cancelled", systemImage: "xmark.circle")
                        } else {
                            ContentUnavailableView("No start list yet", systemImage: "clock")
                        }
                    }
                }
            }
            .refreshable { await load() }
            .liveRaceBars(
                held: held, sight: sight, race: live, format: RaceFormat(competition),
                shown: isLive && live.tellsMoreThanResults,
                highlights: LiveHighlights(
                    bar: highlights, favorites: FavoriteSet(favorites), results: results,
                    relay: RaceFormat(competition).map { $0.legs > 1 })
            )
            .liveAthleteSheet(
                $athlete, locked: $locked, race: live, format: RaceFormat(competition),
                category: competition.category, favorites: FavoriteSet(favorites))
        }
        .environment(subtitle)
        .navigationTitle(race.title)
        .navigationBarTitleDisplayMode(.inline)
        .liveSubtitle(subtitle, state: liveState)
        .toolbar {
            // In the bar rather than over the results, which it would push down as it loads.
            if let replay {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.replay(replay)) {
                        Label(
                            String(
                                localized: "Replay the race",
                                comment: "The button of a finished race's screen that replays the race as it was run."),
                            systemImage: "play.circle")
                    }
                    .accessibilityIdentifier("replay")
                }
            }
            // A race has dozens of rows: the analysis sits in the bar rather than below them all.
            if let analysis {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: analysis) {
                        Label("Course, range and shooting times", systemImage: "stopwatch")
                    }
                }
            }
            if let podium {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: String(localized: podium))
                        .accessibilityIdentifier("share")
                }
            }
            if state == .scheduled {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add to Calendar", systemImage: "calendar.badge.plus") {
                        calendarEntry = RaceCalendarEntry(race: latest, event: loader.state.value?.event)
                    }
                }
            }
            // A followed race keeps its toggle to stop following.
            if liveActivities.isAvailable, canBeFollowed || liveActivities.followedRaceIDs.contains(race.id) {
                // A state, apart from the actions before it.
                if replay != nil || analysis != nil || podium != nil || state == .scheduled {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle("Live Activity", systemImage: "dot.radiowaves.left.and.right", isOn: following)
                }
            }
        }
        .sheet(item: $calendarEntry) { entry in
            RaceCalendarEditor(entry: entry).ignoresSafeArea()
        }
        .alert("Unable to start the Live Activity", isPresented: $liveActivityFailed) {
        } message: {
            Text(liveActivityFailure)
        }
        .task { await load() }
        // Beside the results, never before them.
        .task(id: state == .finished) { await loadKept() }
        .task {
            guard let server else { return }
            await tvGuide.load { try await server.tvGuide() }
        }
        .refreshingWhileLive(isLive, action: load)
        .task(id: isLive) {
            guard isLive, let liveRaces else { return }
            let updates = liveRaces.follow(raceID: race.id) { error in
                Logger.data.error("Following the live race failed: \(String(describing: error), privacy: .public)")
            }
            for await state in updates {
                subtitle.hear(state.updatedAt)
                live = state
            }
        }
    }

    /// The race's state in the subtitle while it is live: when it last changed, by the race being run
    /// once it tells more than the results.
    private var liveState: String? {
        guard isLive else { return nil }
        let date = live.tellsMoreThanResults ? live.updatedAt : updatedAt
        guard let date else { return String(localized: "Live") }
        return String(localized: "Updated at \(date.formatted(.dateTime.hour().minute()))")
    }

    /// The race replayed, once finished, kept and its results in.
    private var replay: KeptRace? {
        KeptRace(latest, state: state, kept: kept, results: loader.state.value)
    }

    /// The analysis of the results, once they are in and the IBU has timed the race.
    private var analysis: Route? {
        guard let results = loader.state.value, results.isResult, latest.hasAnalysisRankings else { return nil }
        return .analysis(latest)
    }

    /// The podium in a sentence, to share once the results are in.
    private var podium: LocalizedStringResource? {
        guard let results = loader.state.value else { return nil }
        return RaceSummary.podium(of: latest, at: results.event, results: results)
    }

    /// Only what the response says the rows are: before the start list is out, the API can
    /// return provisional rows that are neither. Live, the title says so.
    private static func listTitle(of results: RaceResults, live: Bool) -> Text? {
        let title: Text? =
            if results.isResult {
                Text("Results")
            } else if results.isStartList {
                Text("Start list")
            } else {
                nil
            }
        guard live else { return title }
        guard let title else { return Text("Live") }
        return Text("\(title) · \(Text("Live"))")
    }

    /// Nothing until the guide loads, or without a server, the guide then never loading.
    private func tvListings(of competition: Competition, in event: BiathlonEvent?) -> TVGuide.Listings? {
        tvGuide.state.value?.listings(
            ofRaceAt: competition.startTime, in: event, home: Locale.current.region?.identifier)
    }

    private func isFavorite(_ row: ResultRow, in results: RaceResults) -> Bool {
        results.isFavorite(row, in: FavoriteSet(favorites))
    }

    /// While the calendar lists the race as upcoming or live, as on the server, which opens its
    /// channels: the results can lag behind the calendar, as for a cancellation called off.
    /// The results, which the screen reloads, show a race reinstated while it is open.
    private var canBeFollowed: Bool {
        [race, loader.state.value?.competition].contains { $0?.state.canBeFollowedLive == true }
    }

    private var following: Binding<Bool> {
        Binding {
            liveActivities.followedRaceIDs.contains(race.id)
        } set: { follow in
            Task {
                guard follow else { return await liveActivities.stopFollowing(raceID: race.id) }
                do {
                    try await liveActivities.follow(
                        raceID: race.id, name: race.shortDescription, startTime: latest.startTime)
                } catch {
                    Logger.notifications.error(
                        "Starting the Live Activity failed: \(String(describing: error), privacy: .public)")
                    liveActivityFailure = Self.message(for: error)
                    liveActivityFailed = true
                }
            }
        }
    }

    /// ActivityKit and network errors carry a plain system message; the others go to the log.
    private static func message(for error: any Error) -> String {
        switch error {
        case LiveActivities.Failure.noChannel:
            String(localized: "This race can't be followed live yet. Try again in a few minutes.")
        case LiveActivities.Failure.ended:
            String(localized: "This race is over.")
        case is ActivityAuthorizationError, is URLError:
            error.localizedDescription
        default:
            String(localized: "Live Activities are temporarily unavailable.")
        }
    }

    private func load() async {
        if await loader.load({ try await ibu.results(raceID: race.id) }) {
            updatedAt = .now
        }
    }

    /// The race as the server kept it, once it is finished: no replay for a race it never kept, nor for
    /// one whose times can't be dated, and none should it fail to load, until the screen shows again.
    private func loadKept() async {
        guard state == .finished, !askedKept, let storedRaces else { return }
        do {
            let race = try await storedRaces.race(raceID: race.id)
            kept = KeptRace.replayable(race, of: latest)
            askedKept = true
        } catch {
            guard !Task.isCancelled else { return }
            Logger.data.error("Loading the race kept failed: \(String(describing: error), privacy: .public)")
        }
    }
}

/// A result row leading to its athlete, when it has one.
struct ResultLink: View {
    let row: ResultRow
    let results: RaceResults
    let highlighted: Bool

    init(row: ResultRow, of results: RaceResults, highlighted: Bool) {
        self.row = row
        self.results = results
        self.highlighted = highlighted
    }

    var body: some View {
        AthleteLink(id: row.athleteID, name: row.name) {
            ResultLine(row: row, of: results, highlighted: highlighted)
        }
    }
}

/// A row leading to the athlete `id`, when there is one: a relay team has none.
struct AthleteLink<Label: View>: View {
    let id: String?
    /// The athlete's screen's title until it loads.
    let name: String
    @ViewBuilder let label: Label

    var body: some View {
        if let id {
            NavigationLink(value: Route.athlete(id: id, name: name)) { label }
        } else {
            label
        }
    }
}

/// A race known by its ID alone, such as an athlete's result: found among its event's races first.
struct RaceByIDView: View {
    let raceID: String
    let title: String
    @Environment(\.ibu) private var ibu
    @State private var loader = Loader<Competition>()

    var body: some View {
        LoadableView(state: loader.state, retry: load) { race in
            RaceView(race: race)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        await loader.load { try await ibu.race(id: raceID) }
    }
}
