import BiathlonKit
import SwiftUI

/// A nation's athletes, from the overall standings of a circuit: the API lists them nowhere else.
struct NationView: View {
    let nation: String
    /// The circuit of the standings the screen opens from.
    let circuit: Circuit
    @State private var category: RaceCategory

    @Environment(\.ibu) private var ibu
    @Environment(\.news) private var news
    @State private var loader = Loader<SeasonStandings>()
    /// Loaded after the standings: the press is searched with the athletes they rank.
    @State private var headlines = Loader<[Headline]>()
    /// The athletes first, what the screen is for; the press in a tab of its own.
    @State private var pane = ScreenPane.main
    @AppStorage(PressLanguage.storageKey) private var pressLanguage = PressLanguage.automatic

    /// A former code, Romania's `ROM` on its athletes of the time, opens on the nation of today,
    /// under whose code the standings list its athletes.
    init(nation: String, category: RaceCategory, circuit: Circuit) {
        self.nation = Nation.currentCode(nation)
        self.circuit = circuit
        _category = State(initialValue: category)
    }

    var body: some View {
        LoadableView(state: loader.state, retry: load) { loaded in
            Group {
                switch pane {
                case .main: athletes(in: loaded)
                case .news: PressList(state: headlines.state, retry: loadHeadlines)
                }
            }
            .pressTabs($pane, main: "Athletes")
            .refreshable {
                await load()
                await loadHeadlines()
            }
        }
        .navigationTitle(Nation.namedTitle(nation))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem {
                Picker("Category", selection: $category) {
                    ForEach(RaceCategory.withStandings) { Text($0.title).tag($0) }
                }
            }
            // A text item and a symbol item in groups of their own.
            ToolbarSpacer(.fixed)
            if pane == .news {
                ToolbarItem { PressLanguageMenu() }
                ToolbarSpacer(.fixed)
            }
            ToolbarItem {
                FavoriteButton(kind: .nation, key: nation, name: Nation.localizedName(nation), nation: nation)
            }
        }
        // As on the standings, only a new category shows the loading state.
        .onChange(of: category) {
            loader.reset()
            headlines.reset()
        }
        .task(id: category) { await load() }
        // The articles of another language replace the list, not follow it.
        .onChange(of: pressLanguage) { headlines.reset() }
        // The team's press once the standings name its athletes, again for another category or
        // language: one task, which a change cancels, whatever order the loads end in.
        .task(id: TeamPressSearch(category: category, language: pressLanguage, ranked: loader.state.value != nil)) {
            await loadHeadlines()
        }
    }

    private struct TeamPressSearch: Equatable {
        let category: RaceCategory
        let language: PressLanguage
        /// Whether the category's standings are loaded.
        let ranked: Bool
    }

    /// The nation's athletes in the category's overall standings.
    private func athletes(in loaded: SeasonStandings) -> some View {
        let athletes = loaded.standings.athletes(of: nation)
        return List {
            Section {
                if athletes.isEmpty {
                    ContentUnavailableView("No athletes in the standings", systemImage: "person.3")
                } else {
                    ForEach(athletes) { StandingRow(row: $0, category: category, circuit: circuit) }
                }
            } header: {
                Text("\(category.title) · \(Text(StandingsDiscipline.total.label))")
            } footer: {
                switch circuit {
                case .worldCup: Text("The athletes who scored World Cup points in \(loaded.season.displayName).")
                case .ibuCup: Text("The athletes who scored IBU Cup points in \(loaded.season.displayName).")
                }
            }
        }
    }

    private func load() async {
        await loader.load {
            try await ibu.standings(of: circuit, category: category, discipline: .total, now: .now)
        }
    }

    /// The team's press, once the standings name its athletes.
    private func loadHeadlines() async {
        guard let standings = loader.state.value else { return }
        await headlines.loadPress {
            try await news.headlines(about: .team(nation: nation, standings: standings), in: $0.editions)
        }
    }
}
