import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// The home feed of each circuit, which the app keeps for Home and for the live race shown at the
/// bottom of every tab.
struct HomeFeedStoreTests {
    @Test func loadsTheFeedOfEachCircuit() async {
        let store = HomeFeedStore(client: Self.calendars(live: []).client)

        await store.load()

        for circuit in Circuit.allCases {
            #expect(store.state(of: circuit).value?.event?.circuit == circuit)
        }
    }

    /// Should both circuits race at once, the World Cup's race is the one shown.
    @Test func showsTheWorldCupsLiveRaceFirst() async {
        let store = HomeFeedStore(client: Self.calendars(live: [.worldCup, .ibuCup]).client)

        await store.load()

        #expect(store.live?.race.id == Self.raceID(of: .worldCup))
    }

    /// The IBU Cup's live race shows when the World Cup has none, and the app then awaits the
    /// World Cup's next start alone, the IBU Cup's feed refreshing while its race is live.
    @Test func showsTheIBUCupsLiveRaceAndAwaitsTheWorldCupsStart() async {
        let calendars = Self.calendars(live: [.ibuCup])
        let store = HomeFeedStore(client: calendars.client)

        await store.load()

        #expect(store.live?.race.id == Self.raceID(of: .ibuCup))
        #expect(store.awaitedStart == calendars.start)
    }

    /// While a race is live, only its circuit's feed is fetched again.
    @Test func refreshesOnlyTheFeedsWithARaceLive() async {
        let calendars = Self.calendars(live: [.ibuCup])
        let store = HomeFeedStore(client: calendars.client)
        await store.load()
        await calendars.reads.clear()

        await store.refreshLive()

        #expect(await calendars.reads.levels == [Circuit.ibuCup.level])
    }

    /// Each circuit's calendar with an event under way and its men's sprint: live on the circuits
    /// of `live`, tomorrow at `start` on the others. Its results have no rows yet.
    private static func calendars(live: Set<Circuit>) -> (client: IBUClient, reads: CalendarReads, start: Date) {
        // To the second, as the IBU writes its dates.
        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let start = now.addingTimeInterval(86_400)
        let reads = CalendarReads()
        let client = IBUClient(baseURL: URL(string: "https://server.test/ibu/")) { request in
            let url = try #require(request.url)
            let query = Dictionary(
                (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map {
                    ($0.name, $0.value ?? "")
                },
                uniquingKeysWith: { $1 })
            let body: String
            switch url.lastPathComponent {
            case "Events":
                let circuit = try #require(query["Level"].flatMap(Circuit.init(level:)))
                await reads.record(circuit.level)
                body = """
                    [{"EventId":"\(eventID(of: circuit))","ShortDescription":"Kontiolahti","Nat":"FIN",\
                    "Level":\(circuit.level),"StartDate":"\(now.addingTimeInterval(-86_400).formatted(.iso8601))",\
                    "EndDate":"\(now.addingTimeInterval(3 * 86_400).formatted(.iso8601))"}]
                    """
            case "Competitions":
                let circuit = try #require(Circuit.allCases.first { eventID(of: $0) == query["EventId"] })
                let isLive = live.contains(circuit)
                body = """
                    [{"RaceId":"\(raceID(of: circuit))","catId":"SM","ShortDescription":"Men 10 km Sprint",\
                    "StartTime":"\((isLive ? now : start).formatted(.iso8601))","StatusId":1,\
                    "ScheduleStatus":"SCHEDULED","IsLive":\(isLive)}]
                    """
            default: body = "{}"
            }
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
        return (client, reads, start)
    }

    private nonisolated static func eventID(of circuit: Circuit) -> String {
        switch circuit {
        case .worldCup: "BT2627SWRLCP01"
        case .ibuCup: "BT2627SIBUCP01"
        }
    }

    private nonisolated static func raceID(of circuit: Circuit) -> String { eventID(of: circuit) + "SMSP" }
}

/// The levels of the calendars read, in order.
private actor CalendarReads {
    private(set) var levels: [String] = []

    func record(_ level: String) { levels.append(level) }

    func clear() { levels.removeAll() }
}
