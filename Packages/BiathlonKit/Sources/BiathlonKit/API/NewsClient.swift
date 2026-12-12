import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if canImport(FoundationXML)
    import FoundationXML
#endif

/// Searches the press with Google News, whose RSS search (`news.google.com/rss/search`) lists up to
/// 100 articles of every outlet it reads, in one edition: a language and a country. The app shows
/// each article's headline, outlet and date, and opens it through Google News's link, which leads
/// to the outlet's site. A browser that never answered Google's cookie notice shows it once first.
///
/// Each device sends its own searches, without a key.
public struct NewsClient: Sendable {
    public static let endpoint = URL(string: "https://news.google.com/rss/search")!

    private let transport: HTTPTransport

    public init(transport: @escaping HTTPTransport = URLSession.shared.transport) {
        self.transport = transport
    }

    /// The articles about `topic` in `edition`, newest first, each title and each link once.
    public func headlines(about topic: NewsTopic, in edition: NewsEdition) async throws -> [Headline] {
        Self.newestFirst(try await search(topic, in: edition))
    }

    /// The articles about `topic` in every one of `editions`, searched together and listed as one,
    /// newest first, each title and each link once. Editions of different languages share almost
    /// no article: 3 titles of 259 about Franziska Preuß in French, German and English, none of 300
    /// about Lou Jeanmonnot (checked on 2026-12-08). An edition that fails leaves the others; the
    /// first failure surfaces only when none answers.
    public func headlines(about topic: NewsTopic, in editions: [NewsEdition]) async throws -> [Headline] {
        let answers = await withTaskGroup(of: (Int, Result<[Headline], any Error>).self) { group in
            for (index, edition) in editions.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await search(topic, in: edition)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var answers: [(Int, Result<[Headline], any Error>)] = []
            for await answer in group { answers.append(answer) }
            return answers.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let found = answers.compactMap { try? $0.get() }
        if found.isEmpty, let first = answers.first {
            _ = try first.get()
        }
        return Self.newestFirst(found.flatMap(\.self))
    }

    /// The edition's articles, in the feed's order.
    private func search(_ topic: NewsTopic, in edition: NewsEdition) async throws -> [Headline] {
        var request = URLRequest(url: Self.url(of: topic, in: edition))
        // Google News sometimes takes seconds to answer: the screens go without the press sooner.
        request.timeoutInterval = 15
        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw NewsError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw NewsError.http(http.statusCode) }
        return try RSSItems(data: data).items.compactMap(Headline.init(item:))
    }

    /// Newest first, each title and each link once: an agency's dispatch, which several outlets
    /// print under the same title, shows only in its newest print.
    private static func newestFirst(_ headlines: [Headline]) -> [Headline] {
        var titles = Set<String>()
        var links = Set<URL>()
        return headlines.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .filter { titles.insert($0.title.lowercased()).inserted && links.insert($0.url).inserted }
    }

    static func url(of topic: NewsTopic, in edition: NewsEdition) -> URL {
        endpoint.appending(queryItems: [URLQueryItem(name: "q", value: topic.query(language: edition.language))])
            .appending(queryItems: edition.queryItems)
    }
}

/// A Google News edition: the language of its articles and the country it picks them for.
public struct NewsEdition: Hashable, Sendable {
    /// A language code, `fr`.
    public let language: String
    /// An ISO 3166 code, `FR`.
    public let region: String
    /// Google's name for the edition's language, which differs from `language` in some editions
    /// (`fr-CA`): any other answers with a redirect, not a feed.
    let interfaceLanguage: String

    /// The editions the app reads, as Google names them (read on 2026-12-07): the first of each
    /// language is the one for a reader who gives no country, or one without an edition.
    static let all = [
        NewsEdition(language: "fr", region: "FR", interfaceLanguage: "fr"),
        NewsEdition(language: "fr", region: "BE", interfaceLanguage: "fr"),
        NewsEdition(language: "fr", region: "CH", interfaceLanguage: "fr"),
        NewsEdition(language: "fr", region: "CA", interfaceLanguage: "fr-CA"),
        NewsEdition(language: "de", region: "DE", interfaceLanguage: "de"),
        NewsEdition(language: "de", region: "AT", interfaceLanguage: "de"),
        NewsEdition(language: "de", region: "CH", interfaceLanguage: "de"),
        NewsEdition(language: "en", region: "US", interfaceLanguage: "en-US"),
        NewsEdition(language: "en", region: "GB", interfaceLanguage: "en-GB"),
    ]

    /// The languages of the editions, in the order the app offers them.
    public static let languages = ["fr", "de", "en"]

    /// The American English edition, for a reader whose languages have none.
    private static let english = all.first { $0.language == "en" }!

    /// The edition of the reader's first language that has one (`Locale.preferredLanguages`, such
    /// as `de-AT`), for their country when it has one; else the American English edition.
    public init(preferring languages: [String]) {
        let editions = languages.lazy.compactMap { identifier -> NewsEdition? in
            let language = Locale.Language(identifier: identifier)
            guard let code = language.languageCode?.identifier, Self.languages.contains(code) else { return nil }
            return NewsEdition(language: code, region: language.region?.identifier)
        }
        self = editions.first ?? Self.english
    }

    /// The edition of `language` (`de`) for `region` (`AT`) when it has one, else the language's
    /// first; the American English edition for a language without one.
    public init(language: String, region: String?) {
        let editions = Self.all.filter { $0.language == language }
        self = editions.first { $0.region == region } ?? editions.first ?? Self.english
    }

    private init(language: String, region: String, interfaceLanguage: String) {
        self.language = language
        self.region = region
        self.interfaceLanguage = interfaceLanguage
    }

    var queryItems: [URLQueryItem] {
        [
            URLQueryItem(name: "hl", value: interfaceLanguage), URLQueryItem(name: "gl", value: region),
            URLQueryItem(name: "ceid", value: "\(region):\(language)"),
        ]
    }
}

/// What the press writes about.
public enum NewsTopic: Hashable, Sendable {
    /// Biathlon as a whole.
    case biathlon
    /// An athlete, by their names.
    case athlete(AthleteName)
    /// A nation's team (an IOC code, `FRA`): the nation, or any of its athletes.
    case team(nation: String, athletes: [AthleteName])
    /// A World Cup event, by the place the IBU names, in the week around its races.
    case event(place: String, start: Date, end: Date)

    /// The most athletes a team's search names: Google News answers longer searches, but its
    /// articles about a team name its leaders anyway.
    static let teamAthletes = 10

    /// The Google News search, in the edition's language for a nation's name.
    func query(language: String) -> String {
        switch self {
        case .biathlon:
            return "biathlon"
        case .athlete(let name):
            return "\(Self.anyOf(name.spellings)) biathlon"
        case .team(let nation, let athletes):
            let country = Nation.localizedName(nation, locale: Locale(identifier: language))
            // Without a name in that language, `localizedName` gives back the IOC code.
            let terms = (country == nation ? [] : [country]) + athletes.prefix(Self.teamAthletes).flatMap(\.spellings)
            return terms.isEmpty ? "biathlon" : "biathlon \(Self.anyOf(terms))"
        case .event(let place, let start, let end):
            // A week before the first race, for the previews, to a few days after the last.
            let after = start.addingTimeInterval(-7 * 86_400).formatted(Self.day)
            let before = end.addingTimeInterval(3 * 86_400).formatted(Self.day)
            return "biathlon \(Self.anyOf(Self.pressNames[place] ?? [place])) after:\(after) before:\(before)"
        }
    }

    /// The places the IBU names otherwise than the press does.
    private static let pressNames = [
        "Antholz-Anterselva": ["Antholz", "Anterselva"],
        "Nove Mesto na Morave": ["Nove Mesto"],
        "Oslo Holmenkollen": ["Holmenkollen"],
        "Otepaa": ["Otepää"],
    ]

    /// Google News's dates, `2026-12-07`, in UTC.
    private static let day = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()

    /// Each term as a phrase, any of them.
    private static func anyOf(_ terms: [String]) -> String {
        let phrases = terms.map { "\"\($0)\"" }
        return phrases.count == 1 ? phrases[0] : "(\(phrases.joined(separator: " OR ")))"
    }
}

/// An athlete's names, as the IBU writes them: `Johan-Olav Smoerdal`, `BOTN`.
public struct AthleteName: Hashable, Sendable {
    public let given: String
    public let family: String

    public init(given: String, family: String) {
        self.given = given
        self.family = family
    }

    /// How the press writes the athlete: their full name, and with their first given name only
    /// when they have several, as most articles drop the others (`Johan-Olav Botn`). Google News
    /// ignores case, and finds `Lægreid` and `Öberg` from the IBU's `LAEGREID` and `OEBERG`.
    var spellings: [String] {
        let givenNames = given.split(separator: " ")
        let full = "\(given) \(family)"
        guard givenNames.count > 1, let first = givenNames.first else { return [full] }
        return [full, "\(first) \(family)"]
    }
}

/// An article's headline, which opens the article.
public struct Headline: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let title: String
    /// Google News's link to the article, which leads to the outlet's site.
    public let url: URL
    public let date: Date?
    /// The outlet's name.
    public let source: String
    /// The outlet's site, whose icon shows beside its name.
    public let site: URL?

    public init(title: String, url: URL, date: Date?, source: String, site: URL? = nil) {
        self.title = title
        self.url = url
        self.date = date
        self.source = source
        self.site = site
    }

    /// The outlet's icon, 64 pixels wide, from the service that shows sites' icons in Google's own
    /// pages. Google News's feed names the outlet's site but not its icon, and few sites publish one
    /// where iOS looks for it (`apple-touch-icon.png`: 4 of the 10 outlets most often found, checked
    /// on 2026-12-08). The service isn't documented: when it fails, the row shows a generic icon.
    public var icon: URL? {
        guard let host = site?.host(), !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/s2/favicons"
        components.queryItems = [URLQueryItem(name: "domain", value: host), URLQueryItem(name: "sz", value: "64")]
        return components.url
    }

    /// Google News ends each title with its outlet's name (`… - L'Équipe`), which the app shows
    /// apart. An outlet with local editions may sign with one of them instead (`… - Caen.maville.com`
    /// for `maville.com`, read on 2026-12-07): the same article then comes from two editions, and
    /// only the outlet's name leaves both titles alike.
    init?(item: RSSItems.Item) {
        guard let url = URL(string: item.link), !item.title.isEmpty else { return nil }
        let title = Self.title(item.title, signedBy: item.source)
        self.init(title: title, url: url, date: item.date, source: item.source, site: item.site)
    }

    /// `title` without its last ` - …` when that names `source`, or one of its local editions: a
    /// single word that ends with `.` and the outlet's name.
    static func title(_ title: String, signedBy source: String) -> String {
        guard !source.isEmpty else { return title }
        if title.hasSuffix(" - \(source)") { return String(title.dropLast(" - \(source)".count)) }
        guard let dash = title.range(of: " - ", options: .backwards) else { return title }
        let signature = title[dash.upperBound...]
        let isEdition = !signature.contains(" ") && signature.lowercased().hasSuffix(".\(source.lowercased())")
        return isEdition ? String(title[..<dash.lowerBound]) : title
    }
}

/// Failures of a search. The screens then go without the press.
public enum NewsError: Error {
    case invalidResponse
    case http(Int)
    case unreadableFeed
}

/// The items of an RSS 2.0 feed (https://www.rssboard.org/rss-specification): only what the app shows.
final class RSSItems: NSObject, XMLParserDelegate {
    struct Item {
        var title = ""
        var link = ""
        var date: Date?
        /// The `source` element's text, the outlet's name.
        var source = ""
        /// The `source` element's `url`, the outlet's site.
        var site: URL?
    }

    private(set) var items: [Item] = []
    private var item: Item?
    private var text = ""
    /// RFC 822 dates, as the RSS specification requires: `Sat, 05 Dec 2026 18:53:33 GMT` or `… +0000`.
    private let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter
    }()

    init(data: Data) throws {
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse() else { throw NewsError.unreadableFeed }
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        if elementName == "item" { item = Item() }
        if elementName == "source" { item?.site = attributes["url"].flatMap(URL.init(string:)) }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        text += String(decoding: block, as: UTF8.self)
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?
    ) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "title": item?.title = value
        case "link": item?.link = value
        case "pubDate": item?.date = dates.date(from: value)
        case "source": item?.source = value
        case "item":
            if let item { items.append(item) }
            item = nil
        default: break
        }
    }
}
