import BiathlonKit
import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(HomeFeedStore.self) private var homeFeed
    /// The circuit whose events and races the screen features: the World Cup, the most followed,
    /// unless the user picks another.
    @State private var circuit = Circuit.worldCup
    @Query private var favorites: [Favorite]
    @Environment(SettingsPresentation.self) private var settingsPresentation
    @Environment(\.ibu) private var ibu
    @Environment(\.news) private var news
    /// The latest biathlon articles, below the races: loaded on their own, the races show without them.
    @State private var headlines = Loader<[Headline]>()
    /// Picked on the press page, whose language the home screen's articles follow.
    @AppStorage(PressLanguage.storageKey) private var pressLanguage = PressLanguage.automatic

    var body: some View {
        LoadableView(state: homeFeed.state(of: circuit), retry: { await homeFeed.load(circuit) }) { feed in
            List {
                // The anchor: the live race, otherwise the next one, under its event, the
                // context of the races below, rather than a section of its own.
                if let live = feed.live {
                    Section {
                        eventRow(feed.event)
                        NavigationLink(value: Route.race(live)) {
                            RaceHeading(race: live)
                        }
                        if let results = feed.liveResults {
                            featured(results, top: 5)
                        }
                    }
                } else if let next = feed.next {
                    Section {
                        eventRow(feed.event)
                        NavigationLink(value: Route.race(next)) {
                            RaceHeading(race: next)
                        }
                    }
                } else if let event = feed.event {
                    // No race ahead, as after a season's last race: the event on its own.
                    Section("Event") {
                        NavigationLink(value: Route.event(event)) { EventRow(event: event) }
                    }
                }

                // The next race keeps its section while another is live.
                if feed.live != nil, let next = feed.next {
                    Section("Next race") {
                        NavigationLink(value: Route.race(next)) {
                            VStack(alignment: .leading, spacing: 4) {
                                RaceRow(race: next)
                                Text(next.startTime, style: .relative)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let results = feed.latestResults, let race = feed.latestFinished {
                    // The race in the header and its start in the footer: the podium comes first.
                    Section {
                        featured(results, top: 3)
                        NavigationLink("All results", value: Route.race(race))
                    } header: {
                        Text("Latest result · \(race.title)")
                    } footer: {
                        latestResultFooter(race, in: feed)
                    }
                }

                // Its link opens the press page.
                HeadlinesSection(state: headlines.state, subject: .biathlon, limit: 3)
            }
            .refreshable {
                async let races: Void = homeFeed.load(circuit)
                async let press: Void = loadHeadlines()
                _ = await (races, press)
            }
            .overlay {
                // Hidden once the press has articles, which it would cover.
                if feed.isEmpty && headlines.state.value?.isEmpty != false {
                    ContentUnavailableView("No races", systemImage: "calendar")
                }
            }
        }
        .circuitTabs($circuit)
        .navigationTitle("Home")
        // Under the tabs, a large title would show blurred (`screenTabs`).
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    settingsPresentation.isPresented = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        // The articles of another language replace the section, not follow it.
        .onChange(of: pressLanguage) { headlines.reset() }
        // Again each time the tab shows: the press moves faster than the races.
        .task(id: pressLanguage) { await loadHeadlines() }
    }

    private var favoriteSet: FavoriteSet { FavoriteSet(favorites) }

    private func loadHeadlines() async {
        await headlines.loadPress {
            try await NewsSubject.biathlon.headlines(ibu: ibu, news: news, in: $0)
        }
    }

    /// The top of the standings, then the favorites ranked below it.
    private func featured(_ results: RaceResults, top count: Int) -> some View {
        TopResults(
            rows: results.featuredStandings(top: count, favorites: favoriteSet), of: results, favorites: favoriteSet)
    }

    /// The event over the races below it, which opens its schedule.
    @ViewBuilder
    private func eventRow(_ event: BiathlonEvent?) -> some View {
        if let event {
            NavigationLink(value: Route.event(event)) { EventRow(event: event) }
        }
    }

    /// When the race started and, between two events, where: its event is then not the one at the top.
    private func latestResultFooter(_ race: Competition, in feed: HomeFeed) -> Text {
        let start = Text(race.startTime, format: RaceStart.format)
        guard let event = feed.event(of: race), event != feed.event else { return start }
        return Text("\(start) · \(Text(Nation.titled(event.shortDescription, nation: event.nation)))")
    }
}

/// The race the home screen is anchored on, larger than the rows below it: its name, its start
/// and, while it is still to come, how far away that is.
private struct RaceHeading: View {
    let race: Competition

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if race.state == .live {
                Label("Live", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.bold())
                    .foregroundStyle(Competition.State.live.tint)
            }
            Text(race.title).font(.title2.bold())
            if race.state == .live {
                Text("Start \(race.startTime, format: .dateTime.hour().minute())")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                RaceStart(race: race)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(race.startTime, style: .relative)
                    .font(.headline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct TopResults: View {
    let rows: [ResultRow]
    let results: RaceResults
    let favorites: FavoriteSet

    init(rows: [ResultRow], of results: RaceResults, favorites: FavoriteSet) {
        self.rows = rows
        self.results = results
        self.favorites = favorites
    }

    var body: some View {
        ForEach(rows) { row in
            ResultLine(row: row, of: results, highlighted: results.isFavorite(row, in: favorites))
        }
    }
}

/// A line of results: rank, nation, name with the penalties of each shooting, then time and gap.
struct ResultLine: View {
    /// The rank, or why the athlete is out of the race (DNF…).
    let rank: String?
    let nation: String?
    let name: String
    let shootings: String?
    let time: String?
    /// The gap to the first, none for the first.
    let behind: String?
    let highlighted: Bool
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    init(
        rank: String?, nation: String?, name: String, shootings: String?, time: String?, behind: String?,
        highlighted: Bool
    ) {
        self.rank = rank
        self.nation = nation
        self.name = name
        self.shootings = shootings
        self.time = time
        self.behind = behind
        self.highlighted = highlighted
    }

    /// A row of the IBU's results, which write the first's gap "0.0", named as `results` name it.
    init(row: ResultRow, of results: RaceResults, highlighted: Bool = false) {
        self.init(
            rank: row.irm ?? row.rank, nation: row.nation, name: results.name(of: row), shootings: row.shootings,
            time: row.totalTime, behind: row.behind == "0.0" ? nil : row.behind, highlighted: highlighted)
    }

    var body: some View {
        RowStack(spacing: 12) { columns in
            HStack(spacing: 12) {
                RankText(rank: rank).frame(width: rankWidth, alignment: .leading)
                NationMark(code: nation)
            }
            VStack(alignment: .leading, spacing: 2) {
                RowName(name: name, highlighted: highlighted)
                if let shootings {
                    Text(shootings)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: columns.trailingAlignment, spacing: 2) {
                if let time {
                    Text(time).font(.subheadline.monospacedDigit())
                }
                if let behind {
                    Text(behind)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rank or result status (DNF…), in the leading column of result rows.
struct RankText: View {
    let rank: String?

    var body: some View {
        if let rank {
            Text(rank).font(.headline.monospacedDigit())
        }
    }
}

#if DEBUG
    #Preview("Result lines, largest text size") {
        let results = try? JSONDecoder().decode(
            RaceResults.self,
            from: Data(
                #"""
                {"Results":[{"IBUId":"BTFRA1","Name":"PERROT Eric","ShortName":"PERROT E.","Nat":"FRA","Rank":"1",
                  "Shootings":"0+0+1+0","TotalTime":"24:51.3","Behind":"0.0"},
                 {"IBUId":"BTNOR2","Name":"BOTN Johan-Olav Smoerdal","Nat":"NOR","Rank":"2",
                  "Shootings":"1+0+0+0","TotalTime":"25:03.7","Behind":"+12.4"}]}
                """#.utf8))
        List {
            if let results {
                ForEach(results.rows) { ResultLine(row: $0, of: results, highlighted: $0.rank == "2") }
            }
        }
        .environment(\.dynamicTypeSize, .accessibility5)
    }
#endif
