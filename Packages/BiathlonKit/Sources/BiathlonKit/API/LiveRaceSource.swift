import Foundation

/// Where the app follows a race as it is run: the server (`ServerClient.liveRaces`), or the sample's
/// race in a Debug build.
public struct LiveRaceSource: Sendable {
    /// The race's messages over one connection, until it ends.
    private let connect: @Sendable (_ raceID: String) -> AsyncThrowingStream<LiveMessage, any Error>
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        connect: @escaping @Sendable (_ raceID: String) -> AsyncThrowingStream<LiveMessage, any Error>,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.connect = connect
        self.sleep = sleep
    }

    /// The race after each message, until the iteration ends. A connection that ends or fails, as
    /// one does when the app leaves the foreground, is opened again after `retryDelay(after:)`: its
    /// first message, the whole race, makes up for what it missed. `onFailure` hears each failure.
    public func follow(raceID: String, onFailure: @escaping @Sendable (any Error) -> Void) -> AsyncStream<LiveRace> {
        // Each element is the whole race: one that waits only needs the latest.
        let (races, continuation) = AsyncStream.makeStream(of: LiveRace.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task {
            var race = LiveRace()
            var failures = 0
            while true {
                do {
                    for try await message in connect(raceID) {
                        failures = 0
                        race.apply(message)
                        continuation.yield(race)
                    }
                } catch {
                    if Task.isCancelled { break }
                    onFailure(error)
                }
                failures += 1
                do {
                    try await sleep(Self.retryDelay(after: failures))
                } catch {
                    break
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return races
    }

    /// The pause before connecting again after `failures` connections in a row ended without a
    /// message: one second, doubled each time, up to 30.
    static func retryDelay(after failures: Int) -> Duration {
        .seconds(min(1 << min(failures - 1, 5), 30))
    }
}

extension ServerClient {
    /// Follows races on the server.
    public var liveRaces: LiveRaceSource {
        LiveRaceSource { raceID in liveRace(raceID: raceID) }
    }
}
