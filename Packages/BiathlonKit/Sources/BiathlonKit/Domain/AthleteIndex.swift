import Foundation

/// An athlete the server's archive keeps, as its index lists them (`GET /v1/athletes`,
/// `server/src/archiver.ts`).
public struct IndexedAthlete: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let familyName: String
    public let givenName: String
    public let nation: String?
    /// Their World Cup, World Championships and Olympic results (`AthleteResult.isWorldCupCircuit`),
    /// as their profile lists them: the better known come first among equal matches.
    public let results: Int

    /// As the athlete's profile names them: `Julia SIMON`.
    public var name: String { "\(givenName) \(familyName)" }
}

/// Finds athletes as one types, on the device, with Typesense's defaults
/// (https://typesense.org/docs/29.0/api/search.html): each word typed must be a word of the
/// athlete's names, in any order, whatever its case and accents, and the last one may be its start
/// (`prefix`). Only when no athlete matches does a word of 4 letters or more allow a typo, and one of
/// 7 or more two (`typo_tokens_threshold`, `min_len_1typo`, `min_len_2typo`). The fewest typos
/// come first, then whole words (`prioritize_exact_match`), then the most results.
public struct AthleteIndex: Sendable {
    private let entries: [Entry]

    public init(_ athletes: [IndexedAthlete]) {
        entries = athletes.map { Entry(athlete: $0, words: Self.words(of: $0.name)) }
    }

    /// The athletes `text` names, best first.
    public func search(_ text: String) -> [IndexedAthlete] {
        let query = Self.words(of: text)
        guard !query.isEmpty else { return [] }
        for typos in 0...Self.maxTypos {
            let found = entries.compactMap { $0.match(query, typos: typos) }
            guard found.isEmpty else { return found.sorted { $0.rank < $1.rank }.map(\.athlete) }
        }
        return []
    }

    private static let maxTypos = 2

    /// The typos a word of the query may have, at most `typos`: none under 4 letters, one under 7.
    private static func typos(allowedIn word: Word, atMost typos: Int) -> Int {
        min(typos, word.count >= 7 ? 2 : word.count >= 4 ? 1 : 0)
    }

    private typealias Word = [Unicode.Scalar]

    /// The words of `text`, in Latin letters without accents, lowercased: "Bjørn Anne-Sophie" reads
    /// "bjorn", "anne", "sophie".
    private static func words(of text: String) -> [Word] {
        let folded = text.applyingTransform(StringTransform(Self.folding), reverse: false) ?? text.lowercased()
        return folded.split { !$0.isLetter && !$0.isNumber }.map { Array($0.unicodeScalars) }
    }

    /// ICU's transliteration to Latin, then to ASCII ("ø" to "o", "æ" to "ae"), then to lowercase.
    private static let folding = "Any-Latin; Latin-ASCII; Any-Lower"

    private struct Entry: Sendable {
        let athlete: IndexedAthlete
        let words: [Word]

        /// How the athlete's names match `query` with up to `typos` in each of its words.
        func match(_ query: [Word], typos: Int) -> Match? {
            var match = Match(athlete: athlete)
            for (index, word) in query.enumerated() {
                let allowed = AthleteIndex.typos(allowedIn: word, atMost: typos)
                let prefix = index == query.count - 1
                guard
                    let best = words.compactMap({ name in Self.match(word, name, prefix: prefix, allowed: allowed) })
                        .min(by: { ($0.typos, $0.whole ? 0 : 1) < ($1.typos, $1.whole ? 0 : 1) })
                else { return nil }
                match.typos += best.typos
                match.wholeWords += best.whole ? 1 : 0
            }
            return match
        }

        /// How `word` matches `name`, or its start when `prefix`, with at most `allowed` typos.
        private static func match(_ word: Word, _ name: Word, prefix: Bool, allowed: Int)
            -> (typos: Int, whole: Bool)?
        {
            if allowed == 0 {
                if word == name { return (0, true) }
                return prefix && name.starts(with: word) ? (0, false) : nil
            }
            let distances = distances(word, name)
            guard let whole = distances.last else { return nil }
            let typos = prefix ? distances.min() ?? whole : whole
            return typos <= allowed ? (typos, whole == typos) : nil
        }

        /// The fewest insertions, deletions and substitutions that turn `word` into each start of
        /// `name`, from the empty one to `name` itself (Levenshtein).
        private static func distances(_ word: Word, _ name: Word) -> [Int] {
            var previous = Array(0...name.count)
            for (row, letter) in word.enumerated() {
                var current = [row + 1] + Array(repeating: 0, count: name.count)
                for (column, other) in name.enumerated() {
                    current[column + 1] = Swift.min(
                        previous[column + 1] + 1, current[column] + 1, previous[column] + (letter == other ? 0 : 1))
                }
                previous = current
            }
            return previous
        }
    }

    private struct Match {
        let athlete: IndexedAthlete
        var typos = 0
        /// The words of the query that are whole words of the names, not only their start.
        var wholeWords = 0

        /// The fewest typos first, then the most whole words, then the most results.
        var rank: (Int, Int, Int, String, String, String) {
            (typos, -wholeWords, -athlete.results, athlete.familyName, athlete.givenName, athlete.id)
        }
    }
}

/// Where the search finds its athletes: the server's index, kept in a file for the next launch, so
/// that the search answers at once, and without the network.
public struct AthleteDirectory: Sendable {
    private let saved: @Sendable () -> [IndexedAthlete]?
    private let download: @Sendable () async throws -> [IndexedAthlete]

    /// The index of `server`, kept in `file`.
    public init(server: ServerClient, file: URL) {
        self.init(
            saved: {
                // A copy that can't be read is one the next download replaces.
                guard let data = try? Data(contentsOf: file) else { return nil }
                return try? JSONDecoder().decode([IndexedAthlete].self, from: data)
            },
            download: {
                let athletes = try await server.athletes()
                // For the next launch: this one searches the download either way.
                try? JSONEncoder().encode(athletes).write(to: file, options: .atomic)
                return athletes
            })
    }

    init(
        saved: @escaping @Sendable () -> [IndexedAthlete]?,
        download: @escaping @Sendable () async throws -> [IndexedAthlete]
    ) {
        self.saved = saved
        self.download = download
    }

    /// The index the last download kept, `nil` before the first one or once the system purged it.
    @concurrent public func savedIndex() async -> AthleteIndex? {
        saved().map(AthleteIndex.init)
    }

    /// The server's index, kept for the next launch.
    @concurrent public func latestIndex() async throws -> AthleteIndex {
        AthleteIndex(try await download())
    }
}
