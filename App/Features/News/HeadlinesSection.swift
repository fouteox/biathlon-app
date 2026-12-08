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

/// An article's outlet, headline and age, which opens the article: the app shows nothing else of it.
/// The outlet with its icon above the headline, and the headline in bold on three lines at most,
/// set each article apart from the next.
struct HeadlineRow: View {
    let headline: Headline
    @ScaledMetric(relativeTo: .footnote) private var iconSize = 16.0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Link(destination: headline.url) {
            // The list's colors, not the link's tint: `.primary` would name the tint here.
            VStack(alignment: .leading, spacing: 4) {
                if !headline.source.isEmpty {
                    HStack(spacing: 6) {
                        OutletIcon(url: headline.icon)
                            .frame(width: iconSize, height: iconSize)
                        Text(verbatim: headline.source)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.secondary)
                }
                Text(verbatim: headline.title)
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    // At the accessibility sizes, three lines hold only a few words.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                if let date = headline.date {
                    Text(date, format: .relative(presentation: .named))
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        .accessibilityLabel(spokenLabel)
    }

    /// The headline first, then where and when it was published: VoiceOver reads the outlet after
    /// what the article is about.
    private var spokenLabel: String {
        let age = headline.date?.formatted(.relative(presentation: .named))
        return [headline.title, headline.source, age].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// An outlet's icon, or a newspaper while it loads and when there is none.
private struct OutletIcon: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Image(systemName: "newspaper").resizable().scaledToFit()
            }
        }
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}
