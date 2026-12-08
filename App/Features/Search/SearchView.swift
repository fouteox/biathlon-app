import BiathlonKit
import SwiftData
import SwiftUI

/// Athletes, active or former, from the server's index, searched on the device as one types
/// (`AthleteIndex`): the copy kept on the device answers at once, then the server's.
struct SearchView: View {
    @Environment(\.athletes) private var athletes
    @Query(sort: \Favorite.addedAt) private var favorites: [Favorite]
    @State private var text = ""
    @State private var loader = Loader<AthleteIndex>()

    /// The text without its surrounding spaces: a space typed after a word searches nothing new.
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if query.isEmpty {
                ContentUnavailableView(
                    "Search for a biathlete", systemImage: "magnifyingglass",
                    description: Text("Type the start of a first or last name."))
            } else {
                LoadableView(state: loader.state, retry: retry) { index in
                    let found = index.search(query)
                    if found.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        List(found) { athlete in
                            NavigationLink(value: Route.athlete(id: athlete.id, name: athlete.name)) {
                                HStack(spacing: 12) {
                                    NationMark(code: athlete.nation)
                                    Text(athlete.name)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Search")
        .searchable(text: $text, prompt: "Biathletes")
        // Before anything is typed, the favorite athletes (HIG Searching: suggestions), who open
        // their profile; while typing, the results take the whole screen.
        .searchSuggestions {
            if query.isEmpty {
                ForEach(favorites.filter { $0.kind == .athlete }) { favorite in
                    NavigationLink(value: Route.athlete(id: favorite.key, name: favorite.name)) {
                        Label {
                            Text(favorite.title)
                        } icon: {
                            NationMark(code: favorite.nation)
                        }
                    }
                }
            }
        }
        .task { await load() }
    }

    /// The index kept on the device, at once, then the server's.
    private func load() async {
        guard let athletes else {
            await loader.load { throw SearchUnavailable() }
            return
        }
        if loader.state.value == nil, let saved = await athletes.savedIndex() {
            await loader.load { saved }
        }
        await loader.load { try await athletes.latestIndex() }
    }

    private func retry() async {
        loader.reset()
        await load()
    }
}

/// A build without a server has no index to search.
private struct SearchUnavailable: Error {}
