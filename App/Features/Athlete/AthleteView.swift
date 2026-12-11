import BiathlonKit
import SwiftUI

struct AthleteView: View {
    let athleteID: String
    let name: String
    /// The circuit whose standings opened the profile, if any.
    let openedFrom: Circuit?

    @Environment(\.ibu) private var ibu
    @Environment(\.wikidata) private var wikidata
    @Environment(\.news) private var news
    @State private var bio = Loader<AthleteBio>()
    /// Loaded on its own, like the history: the profile goes without the link until it comes, or if it fails.
    @State private var wikipedia = Loader<WikipediaArticles>()
    /// Loaded once the profile gives the athlete's names, which the press is searched with.
    @State private var headlines = Loader<[Headline]>()
    /// Loaded on its own: the profile shows without waiting for it, and without it.
    @State private var history = Loader<AthleteHistory>()
    /// The season picked in the toolbar; until then, the one the history opens on.
    @State private var pickedSeason: SeasonID?
    /// The athlete's row in the season's overall standings of each circuit they raced, none on a
    /// circuit they scored no points on.
    @State private var standings = Loader<[Circuit: CupRow]>()
    /// Counts the pulls to refresh, which reload the standings through their own task: a new
    /// season cancels that task, so a refresh of the previous one can't land after it.
    @State private var refreshes = 0
    /// The results first, what the screen is for; the press in a tab of its own.
    @State private var pane = ScreenPane.main
    @AppStorage(PressLanguage.storageKey) private var pressLanguage = PressLanguage.automatic
    @ScaledMetric private var photoSize = 72.0

    var body: some View {
        LoadableView(state: bio.state, retry: load) { bio in
            content(of: bio).refreshable {
                refreshes += 1
                async let profile: Void = load()
                async let press: Void = loadHeadlines()
                _ = await (profile, press)
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The season picks the results: the press tab has no use for it.
            if let history = history.state.value, pane == .main {
                ToolbarItem {
                    SeasonPicker(
                        seasons: history.seasons,
                        selection: Binding(picked: $pickedSeason, opening: history.initialSeason))
                }
                // A text item and a symbol item in groups of their own.
                ToolbarSpacer(.fixed)
            }
            // And the press's language, its tab's.
            if pane == .news {
                ToolbarItem { PressLanguageMenu() }
                ToolbarSpacer(.fixed)
            }
            ToolbarItem {
                FavoriteButton(kind: .athlete, key: athleteID, name: name, nation: bio.state.value?.nation)
            }
        }
        .task { await load() }
        // Loaded with the profile, whichever tab shows: the press is there once its tab opens.
        .task(id: PressSearch(name: bio.state.value?.name, language: pressLanguage)) { await loadHeadlines() }
        // The articles of another language replace the list, not follow it.
        .onChange(of: pressLanguage) { headlines.reset() }
        // Only a new season shows the standings as loading.
        .onChange(of: standingQuery) { standings.reset() }
        .task(id: StandingLoad(query: standingQuery, refresh: refreshes)) { await loadStandings() }
    }

    /// The results, and the press a tab away. The press is searched with the athlete's names: when
    /// the IBU gives none, the results alone.
    @ViewBuilder
    private func content(of bio: AthleteBio) -> some View {
        if bio.name == nil {
            profileAndResults(bio)
        } else {
            Group {
                switch pane {
                case .main: profileAndResults(bio)
                case .news: PressList(state: headlines.state, retry: loadHeadlines, team: team(of: bio))
                }
            }
            .pressTabs($pane, main: "Results")
        }
    }

    /// The profile, then the season's results.
    private func profileAndResults(_ bio: AthleteBio) -> some View {
        List {
            Section {
                RowStack(spacing: 16) { _ in
                    AsyncImage(url: bio.photoURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "person.crop.circle.fill")
                            .resizable()
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: photoSize, height: photoSize)
                    .clipShape(.circle)
                    // The name beside it says who it is.
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(bio.fullName).font(.title3.bold())
                        if bio.isDeceased {
                            Text(.deceased(bio.gender)).foregroundStyle(.secondary)
                        }
                        if let birthdate = bio.birthdate {
                            Group {
                                let date = Text(birthdate, format: Self.birthdateStyle)
                                if let age = bio.age(on: .now) {
                                    Text("\(date) · \(Text("\(age) years old"))")
                                } else {
                                    date
                                }
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                if let nation = bio.nation {
                    // The nation opens on the athlete's standings, the men's when the IBU gives no gender.
                    NavigationLink(
                        value: Route.nation(
                            code: nation, category: bio.gender?.category ?? .men, circuit: nationCircuit)
                    ) {
                        Text.namedNation(nation)
                    }
                }
                if let article = wikipedia.state.value?.article(preferring: Locale.preferredLanguages) {
                    Link("Wikipedia", destination: article)
                }
            }
            if let history = history.state.value, let season {
                let circuits = history.circuits(in: season)
                if circuits.isEmpty {
                    Section("Season \(season.displayName)") {
                        ContentUnavailableView("No results this season", systemImage: "list.number")
                    }
                }
                // Each circuit the athlete raced, the World Cup first, with its own standing.
                ForEach(circuits) { circuit in
                    Section {
                        if case .loaded(let rows) = standings.state {
                            OverallStanding(row: rows[circuit])
                        }
                        ForEach(history.results(in: season, on: circuit)) { result in
                            let title = RaceKind.title(ofRace: result.raceID ?? "", ibuName: result.competition ?? "")
                            if let raceID = result.raceID {
                                NavigationLink(value: Route.raceID(raceID, title: title)) {
                                    ResultSummary(result: result, title: title)
                                }
                            } else {
                                ResultSummary(result: result, title: title)
                            }
                        }
                    } header: {
                        Text("\(Text(circuit.title)) · \(season.displayName)")
                    } footer: {
                        Text(circuit.racesFootnote)
                    }
                }
            }
        }
    }

    /// The press of the athlete's team, the men's when the IBU gives no gender, as their nation's row opens.
    private func team(of bio: AthleteBio) -> NewsSubject? {
        bio.nation.map { .team(nation: $0, category: bio.gender?.category ?? .men, circuit: nationCircuit) }
    }

    /// The circuit the athlete's nation opens on: the one whose standings opened the profile, else
    /// the one of their latest season, the World Cup until their history comes.
    private var nationCircuit: Circuit {
        openedFrom ?? history.state.value?.latestCircuit ?? .worldCup
    }

    /// The season shown: the one picked, or the one the history opens on.
    private var season: SeasonID? {
        pickedSeason ?? history.state.value?.initialSeason
    }

    /// The standings shown depend on the season, the circuits the athlete raced in it and their
    /// category, once all are known.
    private var standingQuery: StandingQuery? {
        guard let season, let history = history.state.value, let category = bio.state.value?.gender?.category
        else { return nil }
        return StandingQuery(season: season, circuits: history.circuits(in: season), category: category)
    }

    private struct StandingQuery: Hashable {
        let season: SeasonID
        let circuits: [Circuit]
        let category: RaceCategory
    }

    private struct StandingLoad: Hashable {
        let query: StandingQuery?
        let refresh: Int
    }

    /// The press is searched again when the athlete's name arrives, and in another language.
    private struct PressSearch: Equatable {
        let name: AthleteName?
        let language: PressLanguage
    }

    /// Birthdates arrive at midnight UTC, so they are formatted in UTC.
    private static let birthdateStyle: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.day().month(.wide).year()
        style.timeZone = .gmt
        return style
    }()

    private func load() async {
        async let bioLoad = bio.load { try await ibu.athlete(id: athleteID) }
        async let historyLoad = history.load {
            AthleteHistory(results: try await ibu.athleteResults(id: athleteID), now: .now)
        }
        async let wikipediaLoad = wikipedia.load { try await wikidata.wikipediaArticles(ofAthlete: athleteID) }
        _ = await (bioLoad, historyLoad, wikipediaLoad)
    }

    private func loadHeadlines() async {
        guard let newsName = bio.state.value?.name else { return }
        await headlines.loadPress {
            try await NewsSubject.athlete(newsName, title: name).headlines(ibu: ibu, news: news, in: $0)
        }
    }

    private func loadStandings() async {
        guard let query = standingQuery else { return }
        await standings.load {
            try await ibu.standings(
                of: athleteID, on: query.circuits, category: query.category, season: query.season)
        }
    }
}

/// The athlete's place in the season's overall standings of a circuit, with their points.
private struct OverallStanding: View {
    let row: CupRow?

    var body: some View {
        LabeledContent("Overall") { value }
            // A labeled row otherwise also exposes its label on its own.
            .accessibilityElement(children: .combine)
    }

    private var value: Text {
        row?.rankAndPoints ?? Text("Not ranked")
    }
}

/// One of an athlete's results: the race, where it was held and the athlete's rank.
private struct ResultSummary: View {
    let result: AthleteResult
    let title: String

    var body: some View {
        RowStack { _ in
            VStack(alignment: .leading) {
                Text(title)
                if let place = result.place {
                    Text(place).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RankText(rank: result.rank)
        }
        .accessibilityElement(children: .combine)
    }
}
