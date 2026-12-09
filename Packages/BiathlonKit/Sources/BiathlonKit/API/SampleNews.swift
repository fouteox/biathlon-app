#if DEBUG
    import Foundation

    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    extension NewsClient {
        /// A client answering without the network, in every edition, with fictional headlines about
        /// `IBUClient.sample`'s athletes and events, in the shape of Google News's feed. A search
        /// finds the headlines naming one of its phrases (`"Aksel VANGEN"`), or all of them when
        /// it has none (`biathlon`).
        public static func sample(now: Date) -> NewsClient {
            NewsClient { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let query =
                    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == "q" }?.value ?? ""
                let phrases = query.split(separator: "\"", omittingEmptySubsequences: false).enumerated().filter {
                    $0.offset % 2 == 1
                }
                .map { $0.element.lowercased() }
                let titles =
                    SampleCircuits.athleteNames.map {
                        "\($0.given) \($0.family.capitalized) prepares for the World Cup"
                    }
                    + SampleCircuits.places(of: .worldCup).map { "The World Cup comes to \($0)" }
                    + SampleCircuits.places(of: .ibuCup).map { "The IBU Cup comes to \($0)" }
                // Each article keeps its link and its date, an hour apart, whatever the search.
                let found = titles.enumerated().filter { _, title in
                    phrases.isEmpty || phrases.contains { title.lowercased().contains($0) }
                }
                // RFC 822, as RSS writes dates. The outlet goes without its site, whose icon would
                // come from the network.
                let dates = DateFormatter()
                dates.locale = Locale(identifier: "en_US_POSIX")
                dates.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
                let items = found.map { index, title in
                    """
                    <item><title>\(title) - Sample News</title>\
                    <link>https://news.example.com/\(index)</link>\
                    <pubDate>\(dates.string(from: now.addingTimeInterval(-3_600 * Double(index + 1))))</pubDate>\
                    <source>Sample News</source></item>
                    """
                }
                let feed = #"<?xml version="1.0"?><rss version="2.0"><channel>"# + items.joined() + "</channel></rss>"
                return (
                    Data(feed.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            }
        }
    }
#endif
