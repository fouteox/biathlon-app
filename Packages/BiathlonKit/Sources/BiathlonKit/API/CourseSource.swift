import Foundation

/// Where the app finds a venue's relief: the server (`ServerClient.courses`), or the sample's venues in
/// a Debug build.
public struct CourseSource: Sendable {
    private let load: @Sendable (_ venue: String) async throws -> CourseRelief?

    public init(load: @escaping @Sendable (_ venue: String) async throws -> CourseRelief?) {
        self.load = load
    }

    /// The relief of the loops of `venue`, our key for it or its events' `Organizer`
    /// (`BiathlonEvent.organizer`); `nil` for a venue without data, whose course is taken as flat.
    public func course(venue: String) async throws -> CourseRelief? {
        try await load(venue)
    }
}

extension ServerClient {
    /// The reliefs the server serves (`course(venue:)`), which the HTTP cache keeps a day.
    public var courses: CourseSource {
        CourseSource { venue in try await course(venue: venue) }
    }
}
