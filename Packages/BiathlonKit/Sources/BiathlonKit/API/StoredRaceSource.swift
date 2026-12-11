import Foundation

/// Where the app reads a race the server kept, to replay it (`RaceReplay`): the server
/// (`ServerClient.storedRaces`), or the sample's races in a Debug build.
public struct StoredRaceSource: Sendable {
    private let read: @Sendable (_ raceID: String) async throws -> LiveRace?

    public init(read: @escaping @Sendable (_ raceID: String) async throws -> LiveRace?) {
        self.read = read
    }

    /// The race as kept, `nil` for a race never kept.
    public func race(raceID: String) async throws -> LiveRace? {
        try await read(raceID)
    }
}

extension ServerClient {
    /// The races the server keeps.
    public var storedRaces: StoredRaceSource {
        StoredRaceSource { raceID in try await storedRace(raceID: raceID) }
    }
}
