import Foundation

/// A circuit's standings of a season: by default the current one, or the previous
/// until the current one has its first race.
public struct SeasonStandings: Sendable {
    /// The season shown.
    public let season: SeasonID
    /// The season containing the request date.
    public let requestedSeason: SeasonID
    public let standings: CupStandings

    public var isFallback: Bool { season != requestedSeason }
}

extension IBUClient {
    /// The current season's standings, or the previous season's until the current one has its first race.
    public func standings(
        of circuit: Circuit, category: RaceCategory, discipline: StandingsDiscipline, now: Date
    ) async throws -> SeasonStandings {
        let current = try await standings(
            of: circuit, category: category, discipline: discipline, season: SeasonID.containing(now))
        guard current.standings.rows.isEmpty else { return current }
        let previous = try await standings(
            of: circuit, category: category, discipline: discipline, season: current.season.previous)
        return SeasonStandings(season: previous.season, requestedSeason: current.season, standings: previous.standings)
    }

    /// The standings of `season`, as they are, even empty before its first race or when the season
    /// has none of them.
    public func standings(
        of circuit: Circuit, category: RaceCategory, discipline: StandingsDiscipline, season: SeasonID
    ) async throws -> SeasonStandings {
        let cupID = try await cupID(of: circuit, season: season, category: category, discipline: discipline)
        let standings = if let cupID { try await cupStandings(cupID: cupID) } else { CupStandings() }
        return SeasonStandings(season: season, requestedSeason: season, standings: standings)
    }

    /// The ID of the standings, `nil` when the season lists none: the World Cup's are the same
    /// every season, the IBU Cup's are those its list names.
    func cupID(
        of circuit: Circuit, season: SeasonID, category: RaceCategory, discipline: StandingsDiscipline
    ) async throws -> String? {
        switch circuit {
        case .worldCup:
            Cup.worldCupID(season, category: category, discipline: discipline)
        case .ibuCup:
            Cup.listed(
                in: try await listedCups(season: season), circuit: circuit, category: category,
                discipline: discipline)
        }
    }
}
