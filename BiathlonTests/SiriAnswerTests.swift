import BiathlonKit
import Foundation
import Testing

@testable import Biathlon

/// What Siri says, on the sample World Cup: the men's pursuit in Nordvik is over, the women's is next.
/// The sentences are read in English, whatever the simulator's language; the race's name and its
/// start, which the answer takes as they are, stay in the simulator's.
struct SiriAnswerTests {
    private static let now = try! Date("2026-12-05T13:00:00Z", strategy: .iso8601)

    private static func english(_ answer: LocalizedStringResource) -> String {
        var answer = answer
        answer.locale = Locale(identifier: "en")
        return String(localized: answer)
    }

    private static func feed() async throws -> HomeFeed {
        try await IBUClient.sample(now: now).homeFeed(of: .worldCup, now: now)
    }

    @Test func nextRaceNamesItsPlaceAndStart() async throws {
        let start = try Date("2026-12-05T14:00:00Z", strategy: .iso8601)
            .formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
        let race = String(localized: RaceKind.womenPursuit.title)

        #expect(
            Self.english(SiriAnswer.nextRace(in: try await Self.feed()))
                == "Next race: \(race), Nordvik, \(start).")
    }

    @Test func nothingScheduled() {
        #expect(Self.english(SiriAnswer.nextRace(in: HomeFeed(events: [], races: []))) == "No race scheduled.")
    }

    /// Names as a voice reads them, not in capitals.
    @Test func latestResultReadsItsPodium() async throws {
        let race = String(localized: RaceKind.menPursuit.title)

        #expect(
            Self.english(SiriAnswer.latestResult(in: try await Self.feed()))
                == "\(race), Nordvik: Aksel Vangen wins, ahead of Hugo Martel and Lukas Brandt.")
    }

    @Test func noResultsYet() {
        #expect(Self.english(SiriAnswer.latestResult(in: HomeFeed(events: [], races: []))) == "No results yet.")
    }
}
