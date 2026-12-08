import Foundation
import Synchronization
import Testing

@testable import BiathlonKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Following a race over the server's WebSocket (`GET /v1/races/:raceId/live`), and again after
/// each lost connection.
struct LiveRaceSourceTests {
    static let race = #"{"type":"race","race":{"points":[{"id":"finish","kind":"finish"}],"athletes":[]}}"#
    static let athlete =
        #"{"type":"athletes","athletes":[{"bib":"7","name":"ROUX Paul","passings":[],"shootings":[]}],"updatedAt":1796908800000}"#

    /// A server whose WebSockets each give the messages `texts`, after recording their request.
    static func client(
        baseURL: URL = ServerStub.baseURL, requests: Recorded<[URLRequest]> = Recorded([]), texts: [String]
    ) -> ServerClient {
        let webSocket: WebSocketTransport = { request in
            requests.change { $0.append(request) }
            return AsyncThrowingStream { continuation in
                for text in texts { continuation.yield(text) }
                continuation.finish()
            }
        }
        return ServerClient(
            baseURL: baseURL, transport: { _ in throw StubError.unknownRoute("HTTP") }, webSocket: webSocket)
    }

    @Test func opensTheRacesWebSocketOnTheServer() async throws {
        let requests = Recorded<[URLRequest]>([])
        let client = Self.client(requests: requests, texts: [Self.race, Self.athlete])
        var messages: [LiveMessage] = []
        for try await message in client.liveRace(raceID: "BT2627SWRLCP01SMSP") { messages.append(message) }
        #expect(
            requests.value.map(\.url) == [URL(string: "wss://example.workers.dev/v1/races/BT2627SWRLCP01SMSP/live")])
        #expect(messages.count == 2)
        guard case .athletes(let athletes, _) = messages.last else {
            Issue.record("Unexpected message \(String(describing: messages.last))")
            return
        }
        #expect(athletes.map(\.name) == ["ROUX Paul"])
    }

    @Test func aLocalServerIsReachedWithoutTLS() async throws {
        let requests = Recorded<[URLRequest]>([])
        let client = Self.client(baseURL: URL(string: "http://localhost:8787")!, requests: requests, texts: [])
        for try await _ in client.liveRace(raceID: "R1") {}
        #expect(requests.value.first?.url == URL(string: "ws://localhost:8787/v1/races/R1/live"))
    }

    @Test func anUnreadableMessageNamesTheRoute() async {
        let client = Self.client(texts: ["not json"])
        let error = await #expect(throws: ServerError.self) {
            for try await _ in client.liveRace(raceID: "R1") {}
        }
        guard case .decoding("v1/races/R1/live", _) = error else {
            Issue.record("Unexpected error \(String(describing: error))")
            return
        }
    }

    /// Connections that each bring news then fail or end: the race carries over, and the pauses
    /// grow until a connection stays open a minute.
    @Test func connectsAgainAfterEachLostConnection() async throws {
        struct Lost: Error {}
        let first = try JSONDecoder().decode(LiveMessage.self, from: Data(Self.race.utf8))
        let second = try JSONDecoder().decode(LiveMessage.self, from: Data(Self.athlete.utf8))
        let connections = Recorded(0)
        let pauses = Recorded<[Duration]>([])
        let failures = Recorded(0)
        // The clock, read as each connection opens and ends: the third stays open a minute.
        let start = ContinuousClock.now
        let readings: [Duration] = [.zero, .seconds(1), .seconds(2), .seconds(3), .seconds(4), .seconds(64)]
        let reads = Recorded(0)
        let source = LiveRaceSource { raceID in
            #expect(raceID == "R1")
            let connection = connections.change { $0 += 1 }
            return AsyncThrowingStream { continuation in
                continuation.yield(connection == 1 ? first : second)
                if connection == 1 {
                    continuation.finish(throwing: Lost())
                } else {
                    continuation.finish()
                }
            }
        } sleep: { pause in
            // The third pause ends the test.
            if pauses.change({ $0.append(pause) }).count == 3 { throw CancellationError() }
        } now: {
            start + readings[reads.change { $0 += 1 } - 1]
        }
        var races: [LiveRace] = []
        for await race in source.follow(raceID: "R1", onFailure: { _ in failures.change { $0 += 1 } }) {
            races.append(race)
        }
        #expect(races.last?.athletes.map(\.bib) == ["7"])
        #expect(races.last?.points.map(\.id) == ["finish"])
        #expect(pauses.value == [.seconds(1), .seconds(2), .seconds(1)])
        #expect(failures.value == 1)
    }

    @Test func stoppingClosesTheConnection() async {
        let (closed, closing) = AsyncStream.makeStream(of: Void.self)
        let source = LiveRaceSource { _ in
            AsyncThrowingStream { continuation in
                continuation.yield(.race(LiveRace()))
                continuation.onTermination = { _ in closing.yield() }
            }
        }
        for await _ in source.follow(raceID: "R1", onFailure: { _ in }) { break }
        for await _ in closed { break }
    }

    @Test func pausesDoubleUpToHalfAMinute() {
        #expect((1...7).map(LiveRaceSource.retryDelay(after:)) == [1, 2, 4, 8, 16, 30, 30].map(Duration.seconds))
    }
}

/// What a synchronous double records, from any thread.
final class Recorded<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) {
        mutex = Mutex(value)
    }

    var value: Value { mutex.withLock { $0 } }

    /// Changes the value, and returns it changed.
    @discardableResult
    func change(_ change: (inout Value) -> Void) -> Value {
        mutex.withLock { value in
            change(&value)
            return value
        }
    }
}
