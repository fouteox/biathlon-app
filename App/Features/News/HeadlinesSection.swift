import BiathlonKit
import SwiftUI

/// The latest articles about biathlon, an athlete, a team or an event, on their screen: the first
/// few, then a link to all of them. Hidden while they load, and when there are none or they fail,
/// unless it also links to the athlete's team.
struct HeadlinesSection: View {
    let state: Loadable<[Headline]>
    let subject: NewsSubject
    /// The most it shows before the link to all of them.
    var limit = 5
    /// On an athlete's screen, the press of their team, below their own.
    var team: NewsSubject?

    var body: some View {
        let headlines = state.value ?? []
        if !headlines.isEmpty || (team != nil && !state.isLoading) {
            Section {
                ForEach(headlines.prefix(limit)) { HeadlineRow(headline: $0) }
                if headlines.count > limit {
                    NavigationLink("All articles", value: Route.news(subject))
                }
                if let team {
                    NavigationLink(value: Route.news(team)) {
                        Text("Team news · \(team.title)")
                    }
                }
            } header: {
                Text("News")
            } footer: {
                if !headlines.isEmpty {
                    Text("Headlines from Google News. Each article opens on its outlet's site.")
                }
            }
        }
    }
}

/// An article's headline, outlet and age, which opens the article: the app shows nothing else of it.
struct HeadlineRow: View {
    let headline: Headline

    var body: some View {
        Link(destination: headline.url) {
            // The list's colors, not the link's tint: `.primary` would name the tint here.
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: headline.title)
                    .foregroundStyle(Color.primary)
                byline
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    /// The outlet and how long ago it published the article, either one when the other is missing.
    private var byline: Text {
        let source = Text(verbatim: headline.source)
        guard let date = headline.date else { return source }
        let age = Text(date, format: .relative(presentation: .named))
        return headline.source.isEmpty ? age : Text("\(source) · \(age)")
    }
}

extension Loadable {
    var isLoading: Bool {
        if case .loading = self { true } else { false }
    }
}
