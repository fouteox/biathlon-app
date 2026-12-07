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
        PressList(state: loader.state, retry: load)
            .refreshable { await load() }
            .navigationTitle(subject.title)
            .pressSubtitle(subject != .biathlon)
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
    }

    private func load() async {
        await loader.load { try await subject.headlines(ibu: ibu, news: news) }
    }
}

/// Articles of the press, newest first, each opening on its outlet's site: the press page, and the
/// News tab of an athlete's, a team's or an event's screen.
struct PressList: View {
    let state: Loadable<[Headline]>
    let retry: () async -> Void
    /// On an athlete's screen, the press of their team, above their own: below it, the link would
    /// come after every article.
    var team: NewsSubject?

    var body: some View {
        LoadableView(state: state, retry: retry, unavailable: "The news is temporarily unavailable.") { headlines in
            List {
                if let team {
                    Section {
                        NavigationLink(value: Route.news(team)) {
                            Text("Team news · \(team.title)")
                        }
                    }
                }
                Section {
                    ForEach(headlines) { HeadlineRow(headline: $0) }
                } footer: {
                    if !headlines.isEmpty {
                        Text("Headlines from Google News. Each article opens on its outlet's site.")
                    }
                }
            }
            .overlay {
                if headlines.isEmpty {
                    ContentUnavailableView("No articles", systemImage: "newspaper")
                }
            }
        }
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
