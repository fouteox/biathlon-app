import BiathlonKit
import SwiftUI

/// Every article the press search finds about the subject, newest first: the list behind "All
/// articles", the press page when it is about biathlon as a whole.
struct NewsView: View {
    let subject: NewsSubject

    @Environment(\.ibu) private var ibu
    @Environment(\.news) private var news
    @State private var loader = Loader<[Headline]>()

    var body: some View {
        LoadableView(state: loader.state, retry: load, unavailable: "The news is temporarily unavailable.") {
            headlines in
            List {
                Section {
                    ForEach(headlines) { HeadlineRow(headline: $0) }
                } footer: {
                    if !headlines.isEmpty {
                        Text("Headlines from Google News. Each article opens on its outlet's site.")
                    }
                }
            }
            .refreshable { await load() }
            .overlay {
                if headlines.isEmpty {
                    ContentUnavailableView("No articles", systemImage: "newspaper")
                }
            }
        }
        .navigationTitle(subject.title)
        .pressSubtitle(subject != .biathlon)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        await loader.load { try await subject.headlines(ibu: ibu, news: news) }
    }
}

extension View {
    /// Under the name of an athlete, a team or an event, the subtitle says the list is its press;
    /// the press page's own title says it already.
    @ViewBuilder
    fileprivate func pressSubtitle(_ isShown: Bool) -> some View {
        if isShown {
            navigationSubtitle(Text("News"))
        } else {
            self
        }
    }
}
