import BiathlonKit
import Foundation
import Observation

/// The home feed of each circuit, kept by the app rather than by the Home screen: the live race it
/// holds shows at the bottom of every tab, and it keeps refreshing while a race is live, whichever
/// tab is open.
@Observable
final class HomeFeedStore {
    private let client: IBUClient
    private let worldCup = Loader<HomeFeed>()
    private let ibuCup = Loader<HomeFeed>()

    init(client: IBUClient) {
        self.client = client
    }

    func state(of circuit: Circuit) -> Loadable<HomeFeed> { loader(of: circuit).state }

    /// The race being run, with its results as they stand: the World Cup's first, should both
    /// circuits race at once.
    var live: (race: Competition, results: RaceResults?)? {
        Circuit.allCases.lazy.compactMap { circuit -> (race: Competition, results: RaceResults?)? in
            guard let feed = self.state(of: circuit).value, let race = feed.live else { return nil }
            return (race, feed.liveResults)
        }.first
    }

    /// The start the app waits for to fetch the feeds again: the soonest next race of a circuit
    /// with none live, whose feed the app refreshes meanwhile.
    var awaitedStart: Date? {
        Circuit.allCases.compactMap { circuit in
            state(of: circuit).value.flatMap { $0.live == nil ? $0.next?.startTime : nil }
        }.min()
    }

    /// When to fetch the feeds again for the awaited start, `nil` without one.
    func nextStartRefreshDate(now: Date) -> Date? {
        Circuit.allCases.compactMap { state(of: $0).value?.nextStartRefreshDate(now: now) }.min()
    }

    /// Every circuit's feed, together.
    func load() async {
        await withTaskGroup { group in
            for circuit in Circuit.allCases {
                group.addTask { await self.load(circuit) }
            }
        }
    }

    /// The feeds with a race being run, which the app refreshes while it is.
    func refreshLive() async {
        await withTaskGroup { group in
            for circuit in Circuit.allCases where state(of: circuit).value?.live != nil {
                group.addTask { await self.load(circuit) }
            }
        }
    }

    func load(_ circuit: Circuit) async {
        await loader(of: circuit).load { try await client.homeFeed(of: circuit, now: .now) }
    }

    private func loader(of circuit: Circuit) -> Loader<HomeFeed> {
        switch circuit {
        case .worldCup: worldCup
        case .ibuCup: ibuCup
        }
    }
}
