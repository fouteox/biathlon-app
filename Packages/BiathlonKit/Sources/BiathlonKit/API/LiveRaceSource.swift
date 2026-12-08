import Foundation

/// Where the app follows a race as it is run: the server (`ServerClient.liveRaces`), or the sample's
/// race in a Debug build.
public struct LiveRaceSource: Sendable {
    /// The race's messages over one connection, until it ends.
    private let connect: @Sendable (_ raceID: String) -> AsyncThrowingStream<LiveMessage, any Error>
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> ContinuousClock.Instant

    public init(
        connect: @escaping @Sendable (_ raceID: String) -> AsyncThrowingStream<LiveMessage, any Error>,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.connect = connect
        self.sleep = sleep
        self.now = now
    }

    /// How long a connection stays open to count as sound: the pauses before the next start over.
    /// A shorter one, even after its first message, as on a network that comes and goes, counts as
    /// a failure, which keeps the connections within the server's limit (30 a minute).
    static let soundConnection: Duration = .seconds(60)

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
                let opened = now()
                do {
                    for try await message in connect(raceID) {
                        race.apply(message)
                        continuation.yield(race)
                    }
                } catch {
                    if Task.isCancelled { break }
                    onFailure(error)
                }
                failures = now() - opened >= Self.soundConnection ? 1 : failures + 1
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

    /// The pause before connecting again after `failures` connections in a row ended too soon: one
    /// second, doubled each time, up to 30.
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
