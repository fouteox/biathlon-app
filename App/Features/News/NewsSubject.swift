import BiathlonKit
import Foundation

/// What a list of the press is about, as a screen opens it.
enum NewsSubject: Hashable {
    /// Biathlon as a whole: the press page, from the home screen.
    case biathlon
    /// An athlete, with the name their screen is titled with.
    case athlete(AthleteName, title: String)
    /// A nation's team: the nation, or any of its athletes in the standings of `category`.
    case team(nation: String, category: RaceCategory)
    /// A World Cup event, in the week around its races.
    case event(BiathlonEvent)

    /// The screen's title: who or what the articles are about.
    var title: String {
        switch self {
        case .biathlon: String(localized: "News")
        case .athlete(_, let title): title
        case .team(let nation, _): Nation.namedTitle(nation)
        case .event(let event): Nation.titled(event.shortDescription, nation: event.nation)
        }
    }

    /// The articles, in the edition of the reader's language. A team's search names the athletes
    /// of its nation in the standings, which it loads first.
    func headlines(ibu: IBUClient, news: NewsClient) async throws -> [Headline] {
        let topic: NewsTopic =
            switch self {
            case .biathlon: .biathlon
            case .athlete(let name, _): .athlete(name)
            case .team(let nation, let category):
                .team(
                    nation: nation,
                    standings: try await ibu.worldCupStandings(category: category, discipline: .total, now: .now))
            case .event(let event): .event(place: event.shortDescription, start: event.startDate, end: event.endDate)
            }
        return try await news.headlines(about: topic, in: .reader)
    }
}

extension NewsEdition {
    /// The edition of the reader's languages, in the order of their settings.
    static var reader: NewsEdition { NewsEdition(preferring: Locale.preferredLanguages) }
}

extension NewsTopic {
    /// The nation's team, with its athletes in the order of the standings.
    static func team(nation: String, standings: SeasonStandings) -> NewsTopic {
        .team(nation: nation, athletes: standings.standings.athletes(of: nation).compactMap(\.athleteName))
    }
}
