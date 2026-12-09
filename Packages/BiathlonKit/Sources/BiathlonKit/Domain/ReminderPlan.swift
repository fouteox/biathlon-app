import Foundation

/// A local "N minutes before the start" reminder.
public struct Reminder: Hashable, Sendable {
    public let race: Competition
    public let fireDate: Date
}

public enum ReminderPlan {
    /// Only races in the coming week are scheduled; later ones are added on a later refresh.
    public static let horizon: TimeInterval = 7 * 24 * 60 * 60

    /// Reminders for the upcoming races of the chosen categories, skipping
    /// those that would fire in less than a second.
    public static func reminders(
        for races: [Competition], categories: Set<RaceCategory>, minutesBefore: Int, now: Date
    ) -> [Reminder] {
        races.compactMap { race in
            guard race.state == .scheduled, let category = race.category, categories.contains(category) else {
                return nil
            }
            let fireDate = race.startTime.addingTimeInterval(-TimeInterval(minutesBefore * 60))
            guard fireDate.timeIntervalSince(now) >= 1 else { return nil }
            return Reminder(race: race, fireDate: fireDate)
        }
    }
}

extension IBUClient {
    /// The races of `circuits` starting after `now` and within `horizon`.
    public func upcomingRaces(of circuits: Set<Circuit>, now: Date, horizon: TimeInterval) async throws
        -> [Competition]
    {
        let end = now.addingTimeInterval(horizon)
        let season = SeasonID.containing(now)
        // The calendars together, as the races of their events.
        let calendars = try await withThrowingTaskGroup { group in
            for circuit in circuits {
                group.addTask { try await events(season: season, circuit: circuit) }
            }
            return try await group.reduce(into: [BiathlonEvent]()) { $0 += $1 }
        }
        let events = calendars.filter { $0.endDate >= now && $0.startDate <= end }
        return try await competitions(of: events).filter { $0.startTime > now && $0.startTime <= end }
    }
}
