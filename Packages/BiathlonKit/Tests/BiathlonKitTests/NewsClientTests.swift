import Foundation
import Testing

@testable import BiathlonKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// `Fixtures/google-news.xml` has the shape of a Google News search feed (read on 2026-12-07),
/// with fictional headlines.
struct NewsClientTests {
    static let france = NewsEdition(preferring: ["fr-FR"])

    func fixture() throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "google-news", withExtension: "xml", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    /// A client answering every search with the fixture, which records the requests it was sent.
    func client(requested: Requested = Requested()) throws -> NewsClient {
        let body = try fixture()
        return NewsClient { request in
            await requested.add(request)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    actor Requested {
        private(set) var requests: [URLRequest] = []
        func add(_ request: URLRequest) { requests.append(request) }
    }

    /// The outlet's name leaves the title for a line of its own, whatever the title holds.
    @Test func readsTheTitleLinkDateAndOutletOfEachItemNewestFirst() async throws {
        let headlines = try await client().headlines(about: .biathlon, in: Self.france)
        #expect(
            headlines.map(\.title) == [
                "Ingrid Solberg & Hugo Martel, le duo de l'hiver",
                "Biathlon : Ingrid Solberg s'impose à domicile",
                "Relais - les Bleues devant Ingrid Solberg",
            ])
        #expect(headlines.map(\.source) == ["", "Nordic News", "L'Hebdo du Ski"])
        #expect(
            headlines.map(\.site) == [
                nil, URL(string: "https://news.example.com"), URL(string: "https://ski.example.com"),
            ])
        #expect(
            headlines.map(\.date) == [
                date("2026-12-06T12:35:32Z"), date("2026-12-05T11:59:52Z"), date("2026-12-04T08:02:37Z"),
            ])
        #expect(headlines[1].url == URL(string: "https://news.google.com/rss/articles/CBMiFictionalArticleOne?oc=5"))
    }

    /// Google's service finds the outlet's icon from its site's address; an outlet without a site
    /// goes without.
    @Test func asksGoogleForTheOutletsIcon() {
        let url = URL(string: "https://news.google.com/rss/articles/CBMiFictionalArticleOne?oc=5")!
        let site = URL(string: "https://www.nordic.example.com")
        let headline = Headline(title: "Biathlon", url: url, date: nil, source: "Nordic News", site: site)
        #expect(headline.icon == URL(string: "https://www.google.com/s2/favicons?domain=www.nordic.example.com&sz=64"))
        #expect(Headline(title: "Biathlon", url: url, date: nil, source: "Nordic News").icon == nil)
    }

    /// An agency's dispatch, which several outlets print under the same title, shows once: the
    /// newest, which the fixture's third item isn't.
    @Test func showsEachTitleOnce() async throws {
        let headlines = try await client().headlines(about: .biathlon, in: Self.france)
        #expect(!headlines.contains { $0.source == "Agence Fictive" })
    }

    /// An outlet with local editions signs some titles with one of them (`Caen.maville.com` for
    /// `maville.com`, read on 2026-12-07): the same article, from two editions, shows once.
    @Test func showsAnArticleOnceWhenALocalEditionSignsIt() async throws {
        let feed = """
            <?xml version="1.0" encoding="UTF-8"?>
            <rss version="2.0"><channel>
              <item>
                <title>Biathlon. Ingrid Solberg déclare forfait - Caen.maville.com</title>
                <link>https://news.google.com/rss/articles/CBMiFictionalCaen?oc=5</link>
                <pubDate>Mon, 07 Dec 2026 10:00:00 GMT</pubDate>
                <source url="https://www.maville.com">maville.com</source>
              </item>
              <item>
                <title>Biathlon. Ingrid Solberg déclare forfait - maville.com</title>
                <link>https://news.google.com/rss/articles/CBMiFictionalMaville?oc=5</link>
                <pubDate>Mon, 07 Dec 2026 09:00:00 GMT</pubDate>
                <source url="https://www.maville.com">maville.com</source>
              </item>
            </channel></rss>
            """
        let client = NewsClient { request in
            (
                Data(feed.utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            )
        }
        let headlines = try await client.headlines(about: .biathlon, in: Self.france)
        #expect(headlines.map(\.title) == ["Biathlon. Ingrid Solberg déclare forfait"])
        #expect(headlines.map(\.url) == [URL(string: "https://news.google.com/rss/articles/CBMiFictionalCaen?oc=5")])
    }

    /// Only the outlet's name, or one of its editions, leaves the title: a title's own last words
    /// after a dash stay.
    @Test(arguments: [
        ("Relais - les Bleues devant Ingrid Solberg - maville.com", "Relais - les Bleues devant Ingrid Solberg"),
        (
            "Relais - les Bleues devant Ingrid Solberg - Quimper.maville.com",
            "Relais - les Bleues devant Ingrid Solberg"
        ),
        ("Relais - les Bleues devant Ingrid Solberg", "Relais - les Bleues devant Ingrid Solberg"),
        ("Coupe du monde - le relais de maville.com", "Coupe du monde - le relais de maville.com"),
        ("Coupe du monde - Hochfilzen.com", "Coupe du monde - Hochfilzen.com"),
    ])
    func leavesOnlyTheOutletsSignatureOut(title: String, shown: String) {
        #expect(Headline.title(title, signedBy: "maville.com") == shown)
    }

    @Test func searchesTheEditionWithTheTopicsQuery() async throws {
        let requested = Requested()
        let name = AthleteName(given: "Ingrid", family: "SOLBERG")
        _ = try await client(requested: requested).headlines(about: .athlete(name), in: Self.france)
        let request = try #require(await requested.requests.first)
        let url = try #require(request.url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(request.url?.host() == "news.google.com")
        #expect(request.url?.path() == "/rss/search")
        #expect(
            items == [
                URLQueryItem(name: "q", value: #""Ingrid SOLBERG" biathlon"#), URLQueryItem(name: "hl", value: "fr"),
                URLQueryItem(name: "gl", value: "FR"), URLQueryItem(name: "ceid", value: "FR:fr"),
            ])
        #expect(request.timeoutInterval == 15)
    }

    @Test func aFailedSearchCarriesTheStatus() async {
        let client = NewsClient { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        let error = await #expect(throws: NewsError.self) {
            try await client.headlines(about: .biathlon, in: Self.france)
        }
        guard case .http(503)? = error else {
            Issue.record("Expected an HTTP error, got \(String(describing: error))")
            return
        }
    }

    /// What an edition Google doesn't have answers, after its redirect: a page, not a feed.
    @Test func aPageIsNoFeed() async {
        let client = NewsClient { request in
            (
                Data("<!doctype html><html><body><p>Not found</body></html>".utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            )
        }
        await #expect(throws: NewsError.self) { try await client.headlines(about: .biathlon, in: Self.france) }
    }

    /// Every edition is searched, and the articles show as one list, each title and each link
    /// once: here the three editions answer the same feed.
    @Test func searchesSeveralEditionsAsOne() async throws {
        let requested = Requested()
        let editions = NewsEdition.languages.map { NewsEdition(language: $0, region: nil) }
        let headlines = try await client(requested: requested).headlines(about: .biathlon, in: editions)
        let languages = await requested.requests.compactMap { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "hl" }?
                .value
        }
        #expect(Set(languages) == ["fr", "de", "en-US"])
        #expect(try await headlines == client().headlines(about: .biathlon, in: Self.france))
    }

    /// An edition that fails leaves the others' articles; when none answers, the failure shows.
    @Test func anEditionThatFailsLeavesTheOthers() async throws {
        let body = try fixture()
        let client = NewsClient { request in
            let german = request.url?.query()?.contains("hl=de") == true
            return (
                german ? Data() : body,
                HTTPURLResponse(url: request.url!, statusCode: german ? 503 : 200, httpVersion: nil, headerFields: nil)!
            )
        }
        let german = NewsEdition(language: "de", region: nil)
        let headlines = try await client.headlines(about: .biathlon, in: [german, Self.france])
        #expect(headlines.count == 3)
        await #expect(throws: NewsError.self) { try await client.headlines(about: .biathlon, in: [german]) }
    }

    // MARK: Editions

    /// The reader's first language that has an edition, for their country when it has one; else
    /// American English. Google names the Canadian French edition's language `fr-CA`.
    @Test(arguments: [
        (["fr-FR", "en-GB"], "fr", "FR", "fr"), (["fr-BE"], "fr", "BE", "fr"), (["fr-CA"], "fr", "CA", "fr-CA"),
        (["fr"], "fr", "FR", "fr"), (["fr-SN"], "fr", "FR", "fr"), (["de-AT"], "de", "AT", "de"),
        (["de-DE"], "de", "DE", "de"), (["it-IT", "de-CH"], "de", "CH", "de"), (["en-GB"], "en", "GB", "en-GB"),
        (["ja-JP"], "en", "US", "en-US"), ([], "en", "US", "en-US"),
    ])
    func picksTheEditionOfTheReadersLanguage(
        languages: [String], language: String, region: String, interfaceLanguage: String
    ) {
        let edition = NewsEdition(preferring: languages)
        #expect(edition.language == language)
        #expect(edition.region == region)
        #expect(edition.interfaceLanguage == interfaceLanguage)
    }

    /// A language the reader picks, for their country when it has an edition of it; else the
    /// language's first. A language without an edition reads American English.
    @Test(arguments: [
        ("de", "AT", "de", "AT"), ("de", "FR", "de", "DE"), ("de", nil, "de", "DE"), ("fr", "CA", "fr", "CA"),
        ("fr", "DE", "fr", "FR"), ("en", "GB", "en", "GB"), ("en", "FR", "en", "US"), ("it", "IT", "en", "US"),
    ])
    func picksTheEditionOfAPickedLanguage(language: String, region: String?, edition: String, country: String) {
        let picked = NewsEdition(language: language, region: region)
        #expect(picked.language == edition)
        #expect(picked.region == country)
    }

    // MARK: Queries

    @Test func biathlonIsSearchedAsAWord() {
        #expect(NewsTopic.biathlon.query(language: "de") == "biathlon")
    }

    /// The press mostly drops an athlete's second given name.
    @Test(arguments: [
        (AthleteName(given: "Julia", family: "SIMON"), #""Julia SIMON" biathlon"#),
        (
            AthleteName(given: "Johan-Olav Smoerdal", family: "BOTN"),
            #"("Johan-Olav Smoerdal BOTN" OR "Johan-Olav BOTN") biathlon"#
        ),
        (
            AthleteName(given: "Sturla Holm", family: "LAEGREID"),
            #"("Sturla Holm LAEGREID" OR "Sturla LAEGREID") biathlon"#
        ),
        (AthleteName(given: "Quentin", family: "FILLON MAILLET"), #""Quentin FILLON MAILLET" biathlon"#),
    ])
    func anAthleteIsSearchedByTheirNames(name: AthleteName, query: String) {
        #expect(NewsTopic.athlete(name).query(language: "fr") == query)
    }

    /// The nation's name in the edition's language, or any of its athletes.
    @Test(arguments: [
        ("fr", #"biathlon ("Norvège" OR "Aksel VANGEN" OR "Sturla Holm LAEGREID" OR "Sturla LAEGREID")"#),
        ("de", #"biathlon ("Norwegen" OR "Aksel VANGEN" OR "Sturla Holm LAEGREID" OR "Sturla LAEGREID")"#),
    ])
    func aTeamIsSearchedByItsNationOrItsAthletes(language: String, query: String) {
        let athletes = [
            AthleteName(given: "Aksel", family: "VANGEN"), AthleteName(given: "Sturla Holm", family: "LAEGREID"),
        ]
        #expect(NewsTopic.team(nation: "NOR", athletes: athletes).query(language: language) == query)
    }

    /// A team names its first ten athletes, the order of the standings.
    @Test func aTeamNamesItsLeaders() {
        let athletes = (1...12).map { AthleteName(given: "Athlete", family: "NUMBER\($0)") }
        let query = NewsTopic.team(nation: "FRA", athletes: athletes).query(language: "fr")
        #expect(query.contains(#""Athlete NUMBER10""#))
        #expect(!query.contains("NUMBER11"))
        #expect(query.hasPrefix(#"biathlon ("France" OR "#))
    }

    /// Individual Neutral Athletes have no country to name.
    @Test func aTeamWithoutACountryNameIsSearchedByItsAthletes() {
        let name = AthleteName(given: "Ivan", family: "IVANOV")
        #expect(NewsTopic.team(nation: "AIN", athletes: [name]).query(language: "fr") == #"biathlon "Ivan IVANOV""#)
        #expect(NewsTopic.team(nation: "AIN", athletes: []).query(language: "fr") == "biathlon")
    }

    /// The week before the first race, for the previews, to three days after the last; under the
    /// names the press gives the place.
    @Test(arguments: [
        ("Hochfilzen", #"biathlon "Hochfilzen" after:2026-11-24 before:2026-12-10"#),
        ("Antholz-Anterselva", #"biathlon ("Antholz" OR "Anterselva") after:2026-11-24 before:2026-12-10"#),
        ("Nove Mesto na Morave", #"biathlon "Nove Mesto" after:2026-11-24 before:2026-12-10"#),
    ])
    func anEventIsSearchedByItsPlaceAroundItsDates(place: String, query: String) {
        let topic = NewsTopic.event(
            place: place, start: date("2026-12-01T00:00:00Z"), end: date("2026-12-07T00:00:00Z"))
        #expect(topic.query(language: "de") == query)
    }
}
