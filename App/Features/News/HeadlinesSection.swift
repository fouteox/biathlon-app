import BiathlonKit
import SwiftUI

/// The latest articles about biathlon, below the home screen's races: the first few, then a link
/// to all of them. Hidden while they load, and when there are none or they fail. The other screens
/// keep their press in a tab of its own (`pressTabs`).
struct HeadlinesSection: View {
    let state: Loadable<[Headline]>
    let subject: NewsSubject
    /// The most it shows before the link to all of them.
    var limit = 5

    var body: some View {
        let headlines = state.value ?? []
        if !headlines.isEmpty {
            Section {
                ForEach(headlines.prefix(limit)) { HeadlineRow(headline: $0) }
                if headlines.count > limit {
                    NavigationLink("All articles", value: Route.news(subject))
                }
            } header: {
                Text("News")
            } footer: {
                Text("Headlines from Google News. Each article opens on its outlet's site.")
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
