import BiathlonKit
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Biathlon

/// The navigation bar's subtitle of a race being run: when the race last changed, or a minute long what
/// an update the standings fade into did, in each language the app ships.
@MainActor struct LiveSubtitleTests {
    static let space = SubtitleText.zeroWidthSpace

    /// Under iOS 27.2 a subtitle set to a text as long as the one shown grows past the bar: a minute
    /// later the state takes an invisible space, which the next one, as long as the one shown without
    /// it, goes without. An update told and the state after it are of other lengths.
    @Test func neverShowsTwoTextsOfTheSameLengthInARow() {
        let subtitle = LiveSubtitle()
        let raws = [
            "Updated at 1:41 PM", "Updated at 1:42 PM", "Updated at 1:43 PM", "Updated at 1:43 PM",
            "MARTEL H. · 2 km +4", "Updated at 1:44 PM", "Updated at 9:59 PM", "Updated at 10:00 PM",
        ]
        var shown: [String] = []
        for raw in raws {
            subtitle.show(raw)
            shown.append(subtitle.shown ?? "")
        }
        #expect(shown.map { $0.replacing(Self.space, with: "") } == raws)
        #expect(shown[1] == raws[1] + Self.space)
        #expect(shown[2] == raws[2])
        // The same text again stays as shown.
        #expect(shown[3] == shown[2])
        for (before, after) in zip(shown, shown.dropFirst()) where before != after {
            #expect(before.utf16.count != after.utf16.count, "\(before) then \(after)")
        }
    }

    /// An update told stays a minute, then gives the subtitle back to the race's state.
    @Test func holdsAnUpdateToldAMinute() throws {
        let race = try Self.race()
        let subtitle = LiveSubtitle()
        let told = Date(timeIntervalSinceReferenceDate: 1_000)
        let words = try #require(
            LiveSubtitle.Words(
                .reordered(count: 4, point: "ST1", silence: nil, standout: nil), in: race, names: [:]))
        subtitle.tell(words, at: told)
        subtitle.expire(at: told + 59)
        #expect(subtitle.told?.words == words)
        subtitle.expire(at: told + LiveSubtitle.holds)
        #expect(subtitle.told == nil)
    }

    /// The words of an update wait a moment before VoiceOver hears them: a favourite's highlight of the
    /// same update cuts them short, and keeps those told just after it from being heard. The subtitle
    /// shows them all the same.
    @Test func yieldsToAFavoritesHighlight() throws {
        let race = try Self.race()
        let told = Date(timeIntervalSinceReferenceDate: 1_000)
        let words = try #require(
            LiveSubtitle.Words(
                .reordered(count: 4, point: "ST1", silence: nil, standout: nil), in: race, names: [:]))
        let subtitle = LiveSubtitle()
        subtitle.tell(words, at: told)
        #expect(subtitle.pending == words.spoken)
        subtitle.yield(at: told + 0.2)
        #expect(subtitle.pending == nil)
        #expect(subtitle.told?.words == words)

        let later = LiveSubtitle()
        later.yield(at: told)
        later.tell(words, at: told + 0.5)
        #expect(later.pending == nil)
        #expect(later.told?.words == words)
        // Long after the highlight, heard.
        later.tell(words, at: told + 20)
        #expect(later.pending == words.spoken)
    }

    /// A replay's jump drops the words about to be heard: they were of the moment the reader left.
    @Test func aJumpDropsTheWordsAboutToBeHeard() throws {
        let race = try Self.race()
        let told = Date(timeIntervalSinceReferenceDate: 1_000)
        let words = try #require(
            LiveSubtitle.Words(
                .reordered(count: 4, point: "ST1", silence: nil, standout: nil), in: race, names: [:]))
        let subtitle = LiveSubtitle()
        subtitle.tell(words, at: told)
        #expect(subtitle.pending == words.spoken)
        subtitle.forget()
        #expect(subtitle.pending == nil)
        #expect(subtitle.told == nil)
    }

    /// How long the feed said nothing, by its own clock, from one update of the race to the next.
    @Test func hearsHowLongTheFeedSaidNothing() {
        let subtitle = LiveSubtitle()
        let first = Date(timeIntervalSinceReferenceDate: 1_000)
        subtitle.hear(first)
        #expect(subtitle.silence == 0)
        subtitle.hear(nil)
        subtitle.hear(first)
        subtitle.hear(first + 30)
        #expect(subtitle.silence == 30)
        subtitle.hear(first + 31)
        #expect(subtitle.silence == 1)
    }

    /// Head to head, the favourite, whose place changed, with a mark as their row's, then where most of
    /// those moved were last timed; aloud, how many moved, and the places in words. Seven of eight swap
    /// ends.
    @Test(arguments: [
        ("en", "MARTEL H. ▼7 · Shooting 1", "Shooting 1: 7 moved. MARTEL H., loses 7 places"),
        ("fr", "MARTEL H. ▼7 · Tir 1", "Tir 1 : 7 changent. MARTEL H., perd 7 places"),
        ("de", "MARTEL H. ▼7 · Schießen 1", "Schießen 1: 7 Platzwechsel. MARTEL H., verliert 7 Plätze"),
    ])
    func saysWhoMovedAndWhere(language: String, text: String, spoken: String) throws {
        let race = try Self.race()
        let order = ["12", "1", "2", "3", "4", "5", "6", "7"]
        let summary = UpdateSummary(
            told: StandingsMove(from: order, to: order.reversed()), lastPoints: Self.lastTimed(order, at: "ST1"),
            favorite: "12", silence: 2)
        let words = try #require(
            LiveSubtitle.Words(summary, in: race, names: Self.names, locale: Locale(identifier: language)))
        #expect(words.text == text)
        #expect(words.spoken == spoken)
    }

    /// After the feed said nothing two minutes, the new leader, then how long rather than where: what the
    /// reader missed. Aloud, how long to the second. Six of seven swap ends, the fourth staying.
    @Test(arguments: [
        ("en", "RIVAL L. leads · in 2 min", "In %@: 6 moved. RIVAL L. leads"),
        ("fr", "RIVAL L. en tête · en 2\u{00A0}min", "En %@ : 6 changent. RIVAL L. en tête"),
        ("de", "RIVAL L. führt · in 2 Min.", "In %@: 6 Platzwechsel. RIVAL L. führt"),
    ])
    func saysALongSilenceOfTheFeed(language: String, text: String, spoken: String) throws {
        let race = try Self.race()
        let locale = Locale(identifier: language)
        let order = ["1", "2", "3", "4", "5", "6", "7"]
        let summary = UpdateSummary(
            told: StandingsMove(from: order, to: order.reversed()), lastPoints: Self.lastTimed(order, at: "ST1"),
            favorite: nil, silence: 120)
        let words = try #require(LiveSubtitle.Words(summary, in: race, names: Self.names, locale: locale))
        #expect(words.text == text)
        #expect(words.spoken == spoken.replacing("%@", with: Self.duration(120, .wide, locale)))
    }

    /// A shorter silence, the feed only paused: the subtitle says where, VoiceOver still how long.
    @Test func leavesOutAShortSilence() throws {
        let race = try Self.race()
        let order = ["1", "2", "3", "4", "5", "6", "7"]
        let summary = UpdateSummary(
            told: StandingsMove(from: order, to: order.reversed()), lastPoints: Self.lastTimed(order, at: "ST1"),
            favorite: nil, silence: 30)
        let words = try #require(
            LiveSubtitle.Words(summary, in: race, names: Self.names, locale: Locale(identifier: "en")))
        #expect(words.text == "RIVAL L. leads · Shooting 1")
        #expect(words.spoken == "In 30 seconds: 6 moved. RIVAL L. leads")
        let unnamed = try #require(
            LiveSubtitle.Words(summary, in: race, names: [:], locale: Locale(identifier: "en")))
        #expect(unnamed.text == "Shooting 1: 6 moved")
    }

    /// At the point held, the favourite among new times, without a rank a later time may change, then
    /// the point and how many; aloud, how long the feed said nothing, and their rank there.
    @Test(arguments: [
        ("en", "MARTEL H. · Finish +4", "Finish: 4 new times in %@. MARTEL H., rank 7"),
        ("fr", "MARTEL H. · Arrivée +4", "Arrivée : 4 nouveaux temps en %@. MARTEL H., rang 7"),
        ("de", "MARTEL H. · Ziel +4", "Ziel: 4 neue Zeiten in %@. MARTEL H., Platz 7"),
    ])
    func saysTheFavouriteAmongTheNewTimes(language: String, text: String, spoken: String) throws {
        let race = try Self.race()
        let locale = Locale(identifier: language)
        let summary = UpdateSummary(
            timed: ["9", "10", "11", "12"], at: "finish", order: ["9", "1", "10", "2", "11", "3", "12", "4"],
            favorite: "12", silence: 43)
        let words = try #require(
            LiveSubtitle.Words(summary, in: race, names: Self.names, ranks: ["12": 7], locale: locale))
        #expect(words.text == text)
        #expect(words.spoken == spoken.replacing("%@", with: Self.duration(43, .wide, locale)))
    }

    /// Of new times, the subtitle names who leads at the point, or the favourite: not the best placed of
    /// the others, whom VoiceOver still names with their rank. After a long silence, how long rather
    /// than the point, which the screen shows.
    @Test func namesTheLeaderAtThePointButNotAnotherNewTime() throws {
        let race = try Self.race()
        let english = Locale(identifier: "en")
        let first = UpdateSummary(timed: ["7"], at: "I1", order: ["7", "1"], favorite: nil, silence: 2)
        let leader = try #require(
            LiveSubtitle.Words(first, in: race, names: Self.names, ranks: ["7": 1], locale: english))
        #expect(leader.text == "RIVAL L. leads · 2 km +1")
        #expect(leader.spoken == "2 km: 1 new time. RIVAL L., rank 1")
        let later = UpdateSummary(
            timed: ["7", "8", "9", "10", "11"], at: "I1", order: ["1", "2", "7", "8", "9", "10", "11"],
            favorite: nil, silence: 2)
        let mover = try #require(
            LiveSubtitle.Words(later, in: race, names: Self.names, ranks: ["7": 3], locale: english))
        #expect(mover.text == "2 km +5")
        #expect(mover.spoken == "2 km: 5 new times. RIVAL L., rank 3")
        let silent = UpdateSummary(timed: ["7"], at: "I1", order: ["7", "1"], favorite: nil, silence: 180)
        let back = try #require(LiveSubtitle.Words(silent, in: race, names: Self.names, locale: english))
        #expect(back.text == "RIVAL L. leads · +1 in 3 min")
    }

    /// The subtitle cannot measure its room: each typical update, in each language, fits the narrowest
    /// iPhone's at the default text size, the system's caption at 12 points, with a long name and two
    /// digits wherever a number goes.
    @Test(arguments: ["en", "fr", "de"])
    func typicalUpdatesFitTheNarrowestBar(language: String) throws {
        let race = try Self.race()
        let locale = Locale(identifier: language)
        let font = UIFont.preferredFont(
            forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let rows = ["F"] + (1...12).map(String.init)
        let names = Dictionary(uniqueKeysWithValues: rows.map { ($0, "LUNDQVIST E.") })
        let move = StandingsMove(from: rows, to: rows.reversed())
        var summaries: [(UpdateSummary, [String: String])] = []
        for silence in [2.0, 120] {
            for point in ["ST4", "I2", "finish"] {
                // The favourite twelve places down; the new leader; no one named.
                let last = Self.lastTimed(rows, at: point)
                summaries.append((UpdateSummary(told: move, lastPoints: last, favorite: "F", silence: silence), names))
                summaries.append((UpdateSummary(told: move, lastPoints: last, favorite: nil, silence: silence), names))
                summaries.append((UpdateSummary(told: move, lastPoints: last, favorite: nil, silence: silence), [:]))
                // Twelve new times, the leader's or the favourite's among them.
                let timed = Set(rows.prefix(12))
                summaries.append(
                    (UpdateSummary(timed: timed, at: point, order: rows, favorite: nil, silence: silence), names))
                summaries.append(
                    (UpdateSummary(timed: timed, at: point, order: rows, favorite: "5", silence: silence), names))
            }
        }
        for (summary, names) in summaries {
            let words = try #require(LiveSubtitle.Words(summary, in: race, names: names, locale: locale))
            let width = (words.text as NSString).size(withAttributes: [.font: font]).width
            #expect(width <= LiveSubtitle.Words.room, "\(words.text): \(width) points")
        }
    }

    /// Rows out of the race and a later point with times, the screen tells otherwise; an update that
    /// moved no row says nothing.
    @Test func tellsOnlyWhatMoved() throws {
        let race = try Self.race()
        let summaries: [UpdateSummary] = [
            .out(["12"]), .newPoint("ST1"), .reordered(count: 0, point: "I1", silence: nil, standout: nil),
            .timed(count: 0, point: "I1", silence: nil, standout: nil),
        ]
        for summary in summaries {
            #expect(LiveSubtitle.Words(summary, in: race, names: Self.names) == nil)
        }
    }

    /// Head to head, the race order fades as four athletes leave the range past the favourite, who
    /// loses four places: the subtitle says it, from the board to the words, and where.
    @Test func theRaceOrderTellsTheSubtitleWhatItFadedInto() async throws {
        let before = try Self.headToHead(at: 0, past: [])
        let after = try Self.headToHead(at: 2, past: [6, 5, 4, 3])
        let favorites = FavoriteSet(athleteIDs: ["IBU1"], nations: [])
        let subtitle = try await Self.host(before, after) { race in
            RaceOrderSection(
                race: race, favorites: favorites, category: nil, sight: FavoriteSight())
        }
        // The screen speaks the simulator's language, whatever it is: the words in each are tested above.
        let shooting = try #require(after.points.first { $0.id == "ST1" })
        #expect(subtitle.told?.words.text == "ATHLETE 1 ▼4 · \(after.name(of: shooting))")
    }

    /// At the point held, four new times after a silence of the feed fade the standings: the subtitle
    /// names the favourite among them, then the point and how many.
    @Test func theStandingsAtThePointHeldTellTheSubtitleWhatTheyFadedInto() async throws {
        let before = try Self.sprint(at: 0, timed: Array(1...8))
        let after = try Self.sprint(at: 6, timed: [9, 10, 11, 12] + Array(1...8))
        let favorites = FavoriteSet(athleteIDs: ["IBU11"], nations: [])
        let held = HeldPoint()
        held.picked = "I1"
        let subtitle = try await Self.host(before, after) { race in
            HeldPointSection(
                race: race, favorites: favorites, category: nil, held: held, sight: FavoriteSight())
        }
        // In the simulator's language, as above.
        let split = try #require(after.points.first { $0.id == "I1" })
        let times = String(localized: .briefNewTimes(4, at: after.name(of: split), after: nil))
        #expect(subtitle.told?.words.text == "ATHLETE 11 · \(times)")
    }

    // MARK: - Races

    static let names = ["12": "MARTEL H.", "7": "RIVAL L."]

    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Each of `rows` last timed at `point`.
    static func lastTimed(_ rows: [String], at point: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0, point) })
    }

    static func duration(_ seconds: TimeInterval, _ width: Duration.UnitsFormatStyle.UnitWidth, _ locale: Locale)
        -> String
    {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: width).locale(locale))
    }

    /// Six athletes head to head `seconds` into the race, all timed at 2 km in bib order, those of `past`
    /// out of the first shooting since, in that order.
    static func headToHead(at seconds: TimeInterval, past: [Int]) throws -> LiveRace {
        let athletes = (1...6).map { bib in
            var passings = [passing(at: "I1", rank: bib)]
            if let index = past.firstIndex(of: bib) { passings.append(passing(at: "ST1", rank: index + 1)) }
            return athlete(bib, passings: passings)
        }
        return try race(athletes, at: seconds)
    }

    /// Fourteen athletes of an interval start 30 s apart, `seconds` into the race, those of `timed` timed
    /// at 2 km in that order.
    static func sprint(at seconds: TimeInterval, timed: [Int]) throws -> LiveRace {
        let athletes = (1...14).map { bib in
            let start = Int64((Self.start.timeIntervalSince1970 + TimeInterval(bib * 30)) * 1_000)
            let passings = timed.firstIndex(of: bib).map { [passing(at: "I1", rank: $0 + 1)] } ?? []
            return athlete(bib, start: start, passings: passings)
        }
        return try race(athletes, at: seconds)
    }

    /// A split at 2 km, a shooting, a split at 12.5 km, three more shootings, the finish, and `athletes`
    /// as JSON, `seconds` into the race.
    static func race(_ athletes: [String] = [], at seconds: TimeInterval = 0) throws -> LiveRace {
        let points = #"""
            [{"id": "I1", "kind": "split", "km": 2}, {"id": "ST1", "kind": "shooting"},
             {"id": "I2", "kind": "split", "km": 12.5}, {"id": "ST2", "kind": "shooting"},
             {"id": "ST3", "kind": "shooting"}, {"id": "ST4", "kind": "shooting"},
             {"id": "finish", "kind": "finish"}]
            """#
        let json = #"{"points": \#(points), "athletes": [\#(athletes.joined(separator: ", "))]}"#
        var race = try JSONDecoder().decode(LiveRace.self, from: Data(json.utf8))
        race.updatedAt = start + seconds
        return race
    }

    private static func athlete(_ bib: Int, start: Int64? = nil, passings: [String]) -> String {
        let started = start.map { #", "start": \#($0)"# } ?? ""
        return #"""
            {"bib": "\#(bib)", "ibuId": "IBU\#(bib)", "name": "ATHLETE \#(bib)"\#(started),
             "passings": [\#(passings.joined(separator: ", "))], "shootings": []}
            """#
    }

    /// Ranked `rank` at `point`, a second behind the one before.
    private static func passing(at point: String, rank: Int) -> String {
        let behind = (rank - 1) * 1_000
        return #"{"point": "\#(point)", "time": \#(300_000 + behind), "rank": \#(rank), "behind": \#(behind)}"#
    }

    /// Shows `section` of `before` in a list, then of `after`, as the race screen does, and returns its
    /// subtitle once it tells an update, or after three seconds.
    private static func host<Content: View>(
        _ before: LiveRace, _ after: LiveRace, section: @escaping (LiveRace) -> Content
    ) async throws -> LiveSubtitle {
        let subtitle = LiveSubtitle()
        let feed = Feed(race: before)
        subtitle.hear(before.updatedAt)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack {
                List { FeedView(feed: feed, section: section) }
            }
            .environment(subtitle))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))

        subtitle.hear(after.updatedAt)
        feed.race = after
        let end = Date.now + 3
        while subtitle.told == nil, Date.now < end {
            try await Task.sleep(for: .milliseconds(50))
        }
        return subtitle
    }

    @Observable final class Feed {
        var race: LiveRace

        init(race: LiveRace) { self.race = race }
    }

    struct FeedView<Content: View>: View {
        let feed: Feed
        let section: (LiveRace) -> Content

        var body: some View { section(feed.race) }
    }
}
