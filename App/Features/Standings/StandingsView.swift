import BiathlonKit
import SwiftData
import SwiftUI

struct StandingsView: View {
    @Environment(\.ibu) private var ibu
    @State private var circuit = Circuit.worldCup
    @State private var category = RaceCategory.men
    @State private var discipline = StandingsDiscipline.total
    /// The season picked in the toolbar; until then, the one the standings open on.
    @State private var pickedSeason: SeasonID?
    @State private var loader = Loader<SeasonStandings>()
    @Query private var favorites: [Favorite]

    /// The circuit's seasons with standings, back to its first.
    private var seasons: [SeasonID] { SeasonID.since(circuit.firstStandingsSeason, now: .now) }

    var body: some View {
        LoadableView(state: loader.state, retry: load) { loaded in
            let standings = loaded.standings
            let favoriteSet = FavoriteSet(favorites)
            let mine = standings.favorites(in: favoriteSet)
            List {
                // The reader's own first, with their rank; they keep their place below.
                if !mine.isEmpty {
                    Section("My favorites") {
                        ForEach(mine) { row in
                            StandingRow(row: row, category: category, circuit: circuit, highlighted: true)
                        }
                    }
                }
                Section {
                    ForEach(standings.rows) { row in
                        StandingRow(
                            row: row, category: category, circuit: circuit, highlighted: favoriteSet.contains(row))
                    }
                } header: {
                    // Names the standings shown, so the list reads on its own.
                    Text("\(category.title) · \(Text(discipline.label))")
                } footer: {
                    if loaded.isFallback {
                        Text(
                            "Season \(loaded.season.displayName): the \(loaded.requestedSeason.displayName) standings will appear after the first race."
                        )
                    } else if let asOf = standings.asOf {
                        Text(asOf)
                    }
                }
            }
            .refreshable { await load() }
            .overlay {
                if standings.rows.isEmpty {
                    if loaded.season < .containing(.now) {
                        ContentUnavailableView(
                            "No standings", systemImage: "list.number",
                            description: Text("The IBU has no standings for \(loaded.season.displayName)."))
                    } else {
                        // A season picked before its first race.
                        ContentUnavailableView(
                            "No standings yet", systemImage: "list.number",
                            description: Text(
                                "The \(loaded.season.displayName) standings will appear after the first race."))
                    }
                }
            }
        }
        // The circuit in tabs under the title, as the calendar's.
        .circuitTabs($circuit)
        .navigationTitle("Standings")
        // Under the tabs, a large title would show blurred (`screenTabs`).
        .navigationBarTitleDisplayMode(.inline)
        // Each other choice is a pop-up button in the toolbar, which shows its value (HIG Pop-up buttons).
        .toolbar {
            ToolbarItem {
                Picker("Category", selection: $category) {
                    ForEach(RaceCategory.withStandings) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("category")
            }
            // One group for the three text pickers: separated with fixed spacers, as the HIG recommend
            // for text items, they no longer fit an iPhone's top bar once a wider value is picked, and
            // the system folds them into an overflow menu.
            ToolbarItem {
                Picker("Discipline", selection: $discipline) {
                    ForEach(StandingsDiscipline.allCases) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("discipline")
            }
            ToolbarItem {
                SeasonPicker(seasons: seasons, selection: Binding(picked: $pickedSeason, opening: openingSeason))
                    .accessibilityIdentifier("season")
            }
        }
        // A circuit's standings start later: a season picked before them moves to its first, as on the calendar.
        .onChange(of: circuit) {
            if let picked = pickedSeason { pickedSeason = max(picked, circuit.firstStandingsSeason) }
        }
        // The task also runs again each time the screen reappears (back from an
        // athlete): it refreshes the list in place, so the scroll position stays.
        // Only a new filter shows the loading state.
        .onChange(of: filters) { loader.reset() }
        .task(id: filters) { await load() }
    }

    /// The standings shown depend on the circuit and on every picker.
    private var filters: Filters {
        Filters(circuit: circuit, category: category, discipline: discipline, season: pickedSeason)
    }

    private struct Filters: Hashable {
        let circuit: Circuit
        let category: RaceCategory
        let discipline: StandingsDiscipline
        let season: SeasonID?
    }

    /// The season shown until one is picked: the current one, or the previous before its first race.
    private var openingSeason: SeasonID {
        loader.state.value?.season ?? .containing(.now)
    }

    private func load() async {
        await loader.load {
            if let pickedSeason {
                try await ibu.standings(of: circuit, category: category, discipline: discipline, season: pickedSeason)
            } else {
                try await ibu.standings(of: circuit, category: category, discipline: discipline, now: .now)
            }
        }
    }
}

extension StandingsDiscipline {
    var label: LocalizedStringResource {
        switch self {
        case .total: "Overall"
        case .sprint: "Sprint"
        case .pursuit: "Pursuit"
        case .individual: "Individual"
        case .massStart: "Mass start"
        case .nations: "Nations"
        }
    }
}

/// A row of the standings, which opens its athlete or its nation.
struct StandingRow: View {
    let row: CupRow
    /// The standings' category and circuit, which a nation's screen opens on.
    let category: RaceCategory
    let circuit: Circuit
    var highlighted = false
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    var body: some View {
        NavigationLink(value: route) {
            // VoiceOver reads the standing in one go.
            RowStack(spacing: 12) { _ in
                HStack(spacing: 12) {
                    RankText(rank: row.rank).frame(width: rankWidth, alignment: .leading)
                    NationMark(code: row.isNation ? row.nation ?? row.name : row.nation)
                        // A nation's name follows: read by it, the flag or the code would say it twice.
                        .accessibilityHidden(row.isNation)
                }
                HStack(spacing: 12) {
                    RowName(
                        name: row.isNation ? Nation.localizedName(row.nation ?? row.name) : row.shortName ?? row.name,
                        highlighted: highlighted)
                    if row.bibColors.contains("yellow") {
                        // The leader's bib is yellow: here the color is the information.
                        Image(systemName: "tshirt.fill")
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("Yellow bib")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    if let change = row.rankChange, change != 0 {
                        Image(systemName: change < 0 ? "arrow.up" : "arrow.down")
                            .font(.caption)
                            .foregroundStyle(change < 0 ? .green : .red)
                            .accessibilityLabel(change < 0 ? Text("Up") : Text("Down"))
                    }
                    if let score = row.score {
                        Text(score)
                            .font(.subheadline.monospacedDigit().bold())
                            .accessibilityLabel(Int(score).map { Text("\($0) points") } ?? Text(score))
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var route: Route {
        if let id = row.athleteID {
            .athlete(id: id, name: row.name, circuit: circuit)
        } else {
            .nation(code: row.nation ?? row.name, category: category, circuit: circuit)
        }
    }
}

#if DEBUG
    #Preview("Standing rows, largest text size") {
        let rows = try? JSONDecoder().decode(
            [CupRow].self,
            from: Data(
                #"""
                [{"Rank":"1","Bibs":[{"Color":"yellow"}],"IBUId":"BTFRA1","Name":"PERROT Eric",
                  "ShortName":"PERROT E.","Nat":"FRA","Score":"1263"},
                 {"Rank":"3","IBUId":"BTNOR2","Name":"BOTN Johan-Olav Smoerdal","Nat":"NOR","Score":968,"RnkDiff":-1},
                 {"Rank":"1","Name":"France","Nat":"FRA","Score":"2900"}]
                """#.utf8))
        NavigationStack {
            List {
                ForEach(rows ?? []) { StandingRow(row: $0, category: .men, circuit: .worldCup) }
            }
        }
        .environment(\.dynamicTypeSize, .accessibility5)
    }
#endif
