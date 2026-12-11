import BiathlonKit
import SwiftUI

/// Every article the press search finds about the subject, newest first: the list behind "All
/// articles", the press page when it is about biathlon as a whole.
struct NewsView: View {
    let subject: NewsSubject

    @Environment(\.ibu) private var ibu
    @Environment(\.news) private var news
    @State private var loader = Loader<[Headline]>()
    @AppStorage(PressLanguage.storageKey) private var language = PressLanguage.automatic

    var body: some View {
        PressList(state: loader.state, retry: load)
            .refreshable { await load() }
            .navigationTitle(Text(verbatim: subject.title).accessibilityLabel(subject.spokenTitle))
            .pressSubtitle(subject != .biathlon)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem { PressLanguageMenu() }
            }
            // The articles of another language replace the list, not follow it.
            .onChange(of: language) { loader.reset() }
            .task(id: language) { await load() }
    }

    private func load() async {
        await loader.loadPress { try await subject.headlines(ibu: ibu, news: news, in: $0) }
    }
}

/// Articles of the press, newest first, each opening on its outlet's site: the press page, and the
/// News tab of an athlete's, a team's or an event's screen.
struct PressList: View {
    let state: Loadable<[Headline]>
    let retry: () async -> Void
    /// On an athlete's screen, the press of their team, above their own: below it, the link would
    /// come after every article. It loads on its own: the link stays when the athlete's press fails.
    var team: NewsSubject?

    private static let unavailable: LocalizedStringKey = "The news is temporarily unavailable."

    var body: some View {
        if case .failed(let error) = state, let team {
            List {
                teamLink(team)
                Section { LoadFailure(error: error, unavailable: Self.unavailable, retry: retry) }
            }
        } else {
            LoadableView(state: state, retry: retry, unavailable: Self.unavailable) { headlines in
                List {
                    if let team {
                        teamLink(team)
                    }
                    Section {
                        ForEach(headlines) { HeadlineRow(headline: $0) }
                    } footer: {
                        if !headlines.isEmpty {
                            PressCredit()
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

    private func teamLink(_ team: NewsSubject) -> some View {
        Section {
            NavigationLink(value: Route.news(team)) {
                Text("Team news · \(team.title)")
                    .accessibilityLabel(Text("Team news · \(team.spokenTitle)"))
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
