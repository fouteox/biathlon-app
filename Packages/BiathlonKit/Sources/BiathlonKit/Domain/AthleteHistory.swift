import Foundation

/// An athlete's results on the circuits the app follows, season by season, as their profile shows them.
public struct AthleteHistory: Sendable {
    /// The races of the circuits the app follows, newest first as `AllResults` lists them.
    public let results: [AthleteResult]
    /// The current season, then those with results, newest first.
    public let seasons: [SeasonID]
    /// The season the profile opens on: the newest with results, so that before the athlete's
    /// first race of the season it shows the last one, as the standings do.
    public let initialSeason: SeasonID

    public init(results: [AthleteResult], now: Date) {
        self.results = results.filter { $0.circuit != nil }
        let current = SeasonID.containing(now)
        let withResults = Set(self.results.compactMap(\.seasonID))
        seasons = [current] + withResults.subtracting([current]).sorted(by: >)
        initialSeason = withResults.max() ?? current
    }

    /// The circuits the athlete raced in `season`, in the app's order.
    public func circuits(in season: SeasonID) -> [Circuit] {
        Circuit.allCases.filter { circuit in results.contains { $0.seasonID == season && $0.circuit == circuit } }
    }

    public func results(in season: SeasonID, on circuit: Circuit) -> [AthleteResult] {
        results.filter { $0.seasonID == season && $0.circuit == circuit }
    }

    /// The circuit of the season the profile opens on, the World Cup when they raced both: the one
    /// their nation's screen opens on, wherever the profile was opened from. None before any result.
    public var latestCircuit: Circuit? { circuits(in: initialSeason).first }
}

extension IBUClient {
    /// The athlete's row in the overall standings of each of `circuits`, of `category` for `season`,
    /// requested together: none for a circuit they scored no points on.
    public func standings(
        of athleteID: String, on circuits: [Circuit], category: RaceCategory, season: SeasonID
    ) async throws -> [Circuit: CupRow] {
        try await withThrowingTaskGroup { group in
            for circuit in circuits {
                group.addTask {
                    (circuit, try await standing(of: athleteID, on: circuit, category: category, season: season))
                }
            }
            var rows: [Circuit: CupRow] = [:]
            for try await (circuit, row) in group {
                rows[circuit] = row
            }
            return rows
        }
    }

    /// The athlete's row in the overall standings of `circuit` and `category` for `season`, or `nil`
    /// when they scored no points.
    func standing(
        of athleteID: String, on circuit: Circuit, category: RaceCategory, season: SeasonID
    ) async throws -> CupRow? {
        try await standings(of: circuit, category: category, discipline: .total, season: season)
            .standings.rows.first { $0.athleteID == athleteID }
    }
}
