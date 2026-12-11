import BiathlonKit
import Foundation

/// What a list of the press is about, as a screen opens it.
enum NewsSubject: Hashable {
    /// Biathlon as a whole: the press page, from the home screen.
    case biathlon
    /// An athlete, with the name their screen is titled with.
    case athlete(AthleteName, title: String)
    /// A nation's team: the nation, or any of its athletes in the standings of `circuit` and `category`.
    case team(nation: String, category: RaceCategory, circuit: Circuit)
    /// An event, in the week around its races.
    case event(BiathlonEvent)

    /// The screen's title: who or what the articles are about.
    var title: String {
        switch self {
        case .biathlon: String(localized: "News")
        case .athlete(_, let title): title
        case .team(let nation, _, _): Nation.namedTitle(nation)
        case .event(let event): Nation.titled(event.shortDescription, nation: event.nation)
        }
    }

    /// The title as VoiceOver reads it: a team's by its nation's name alone, whose flag would say the
    /// name twice. An event's flag tells the country of its place, which its name doesn't.
    var spokenTitle: String {
        switch self {
        case .team(let nation, _, _): Nation.localizedName(nation)
        default: title
        }
    }

    /// The articles, in the language picked for the press. A team's search names the athletes of
    /// its nation in the standings, which it loads first.
    func headlines(ibu: IBUClient, news: NewsClient, in language: PressLanguage) async throws -> [Headline] {
        let topic: NewsTopic =
            switch self {
            case .biathlon: .biathlon
            case .athlete(let name, _): .athlete(name)
            case .team(let nation, let category, let circuit):
                .team(
                    nation: nation,
                    standings: try await ibu.standings(of: circuit, category: category, discipline: .total, now: .now)
                )
            case .event(let event): .event(place: event.shortDescription, start: event.startDate, end: event.endDate)
            }
        return try await news.headlines(about: topic, in: language.editions)
    }
}

extension NewsTopic {
    /// The nation's team, with its athletes in the order of the standings.
    static func team(nation: String, standings: SeasonStandings) -> NewsTopic {
        .team(nation: nation, athletes: standings.standings.athletes(of: nation).compactMap(\.athleteName))
    }
}
