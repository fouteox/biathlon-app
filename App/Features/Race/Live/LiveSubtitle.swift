import BiathlonKit
import SwiftUI

/// What the navigation bar's subtitle says of a race being run. When the race last changed, "Updated at
/// 2:31 PM"; for a minute after an update a board fades into rather than slides through, as it moves
/// more than the eye follows (`StandingsMove.isToldInWords`), what that update did, the athlete first:
/// "MARTEL H. ▼10 · Shooting 1". Always there while the race is live, so that the bar never changes
/// height, and in sight whatever the scroll, over no row. Nothing ticks: the subtitle changes only as
/// the race does, and once the minute is over.
///
/// The system's subtitle cannot measure its room, so the words are made to fit it: 231 points at the
/// default text size on the narrowest iPhone, 375 points wide, in each language, a long name such as
/// "LUNDQVIST E." included (`Words.room`). At larger sizes the tail gives way first, never the athlete.
/// The words say what the update did, never a rank, which a later update may change while the rows
/// show it as it is. VoiceOver hears the whole phrase in full once, after whatever it is saying, no
/// more than once every eight seconds: the subtitle keeps the short one for whoever looks for it, read
/// as shown, since the system's subtitle takes no label of its own.
///
/// A favourite's highlight in the bar (`HighlightBar`) wins over the subtitle: VoiceOver hears the
/// subtitle's words only after a short wait, which the highlight of the same update cuts short, and not
/// at all within a second of one (`yield(at:)`). The subtitle still shows them.
///
/// The system's subtitle, with one guard: under iOS 27.2 a subtitle set to a text as long as the one it
/// shows grows past the bar (`SubtitleText`).
@Observable final class LiveSubtitle {
    /// An update told in words, from when the reader learnt it.
    struct Told: Equatable {
        let words: Words
        let date: Date
    }

    /// The last update told, while the subtitle shows it.
    private(set) var told: Told?
    /// The text the bar shows, as `SubtitleText` guards it.
    private(set) var shown: String?
    /// The feed's last two updates, by its own clock.
    @ObservationIgnored private var heard: (before: Date?, last: Date?) = (nil, nil)
    /// When VoiceOver last heard an update told, by the reader's clock.
    @ObservationIgnored private var spokenAt = Date.distantPast
    /// When a favourite's highlight last came, by the reader's clock.
    @ObservationIgnored private var yieldedAt = Date.distantPast
    /// The words VoiceOver is about to hear, once `yields` is over, unless a highlight comes first.
    @ObservationIgnored private(set) var pending: String?
    @ObservationIgnored private var speaking: Task<Void, Never>?

    /// How long the subtitle shows an update told, in seconds of the reader's.
    static let holds: TimeInterval = 60
    /// The least time between two updates told VoiceOver hears, in seconds of the reader's.
    static let spokenEvery: TimeInterval = 8
    /// How long VoiceOver waits before it hears an update told, and how long after a favourite's
    /// highlight it hears none: the highlight and the board's words of one update come within it.
    static let yields: TimeInterval = 1

    /// Notes an update of the race, at `date` by the feed's clock.
    func hear(_ date: Date?) {
        guard let date, date != heard.last else { return }
        heard = (heard.last, date)
    }

    /// How long the feed said nothing before its last update, by its own clock.
    var silence: TimeInterval {
        guard let before = heard.before, let last = heard.last else { return 0 }
        return last.timeIntervalSince(before)
    }

    /// Tells `words` from `date`, by the reader's clock: the subtitle shows them for `holds`, and
    /// VoiceOver hears them `yields` later, unless it heard another less than `spokenEvery` ago, or a
    /// favourite's highlight comes within `yields` of them (`yield(at:)`).
    func tell(_ words: Words, at date: Date) {
        told = Told(words: words, date: date)
        guard date.timeIntervalSince(spokenAt) >= Self.spokenEvery,
            abs(date.timeIntervalSince(yieldedAt)) >= Self.yields
        else { return }
        spokenAt = date
        pending = words.spoken
        speaking?.cancel()
        speaking = Task {
            try? await Task.sleep(for: .seconds(Self.yields))
            guard !Task.isCancelled, let pending else { return }
            self.pending = nil
            var announcement = AttributedString(pending)
            // After what VoiceOver is saying rather than cutting it: the state, not imposed.
            announcement.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    /// A favourite's highlight comes at `date`, by the reader's clock, which VoiceOver hears: the words
    /// of an update told about to be heard are not, nor those told within `yields`.
    func yield(at date: Date) {
        yieldedAt = date
        speaking?.cancel()
        speaking = nil
        pending = nil
    }

    /// Forgets the updates heard and the one told, as a replay jumps through the race: what they said
    /// was of another moment, and the time between them no silence of the feed. The words about to be
    /// heard go too: VoiceOver would say them of a moment the reader has left.
    func forget() {
        told = nil
        heard = (nil, nil)
        speaking?.cancel()
        speaking = nil
        pending = nil
    }

    /// Gives the subtitle back to the race's state once the update told is `holds` old at `date`, by
    /// the reader's clock.
    func expire(at date: Date) {
        if let told, date >= told.date + Self.holds { self.told = nil }
    }

    /// Shows `raw`, never as long as the text shown unless it is that text.
    func show(_ raw: String) {
        let next = SubtitleText.next(previous: shown, raw: raw)
        if next != shown { shown = next }
    }
}

extension LiveSubtitle {
    /// An update told in words: short for the subtitle, whole for VoiceOver.
    struct Words: Equatable {
        /// The athlete first, then where: "MARTEL H. ▼10 · Shooting 1", "STRAND O. leads · 10 km +1".
        let text: String
        /// "Shooting 1: 10 moved. MARTEL H., loses 10 places", "10 km: 4 new times in 43 seconds.
        /// MARTEL H., rank 7".
        let spoken: String

        /// The subtitle's room at the default text size on the narrowest iPhone, 375 points wide: the
        /// bar's width but 72 points each side, for its buttons, measured under iOS 27.2. The words
        /// are made to fit it.
        static let room: CGFloat = 231
        /// From this silence of the feed on, the subtitle says how long it was rather than where: the
        /// update then tells what the reader missed. Shorter, the feed only paused.
        static let longSilence: TimeInterval = 60

        /// `summary` in words, in `locale`'s language: the rows its ids name as `names` has them, at the
        /// point held at the ranks of `ranks`. `nil` for rows out of the race and a later point with
        /// times, which the screen tells otherwise, and for an update that moved no row.
        init?(
            _ summary: UpdateSummary, in race: LiveRace, names: [String: String], ranks: [String: Int] = [:],
            locale: Locale = .current
        ) {
            func point(_ id: String?) -> String? {
                race.points.first { $0.id == id }.map { race.name(of: $0, locale: locale) }
            }
            func duration(_ silence: TimeInterval, _ width: Duration.UnitsFormatStyle.UnitWidth) -> String {
                Duration.seconds(silence.rounded()).formatted(
                    .units(allowed: [.hours, .minutes, .seconds], width: width).locale(locale))
            }
            /// A long silence of the feed, in minutes: "2 min".
            func long(_ silence: TimeInterval?) -> String? {
                guard let silence, silence >= Self.longSilence else { return nil }
                return Duration.seconds(silence).formatted(
                    .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 1).locale(locale))
            }
            switch summary {
            case .reordered(let count, let id, let silence, let standout):
                guard count > 0 else { return nil }
                let point = point(id)
                let who = standout.flatMap { standout in names[standout.id].map { (standout, $0) } }
                let spoken = String(
                    localized: .moved(count, at: point, after: silence.map { duration($0, .wide) }, locale: locale))
                let spokenWho = who.map { Self.moved($1, $0.role, places: $0.places, spoken: true, locale: locale) }
                // The athlete and their move, then where, or how long the feed said nothing; without
                // one, how many moved.
                let text: String
                if let who {
                    let when = long(silence).map { String(localized: .during($0, locale: locale)) }
                    text = Self.joined(
                        Self.moved(who.1, who.0.role, places: who.0.places, spoken: false, locale: locale),
                        when ?? point)
                } else {
                    text = String(localized: .moved(count, at: point, after: long(silence), locale: locale))
                }
                self.init(text: text, spoken: Self.sentences(spoken, spokenWho))
            case .timed(let count, let id, let silence, let standout):
                guard count > 0, let point = point(id) else { return nil }
                let name = standout.flatMap { names[$0.id] }
                // Who leads at the point, or the favourite among the new times; the best placed of the
                // others only aloud. Then the point and how many new times, or how long the feed said
                // nothing, the point held being on screen.
                let who: String? =
                    switch standout?.role {
                    case .favorite: name
                    case .leader: name.map { String(localized: .leads($0, locale: locale)) }
                    case .mover, nil: nil
                    }
                let what = String(localized: .briefNewTimes(count, at: point, after: long(silence), locale: locale))
                let spoken = String(
                    localized: .newTimes(count, at: point, after: silence, width: .wide, locale: locale))
                // Aloud, their rank there, said at once.
                let rank = standout.flatMap { ranks[$0.id] }
                let spokenWho = name.flatMap { name in
                    rank.map { String(localized: .ranked(name, rank: $0, locale: locale)) }
                }
                self.init(text: Self.joined(who, what), spoken: Self.sentences(spoken, spokenWho))
            case .out, .newPoint:
                return nil
            }
        }

        private init(text: String, spoken: String) {
            self.text = text
            self.spoken = spoken
        }

        /// "MARTEL H. ▼10 · Shooting 1".
        private static func joined(_ parts: String?...) -> String {
            parts.compactMap(\.self).joined(separator: " · ")
        }

        /// "Shooting 1: 10 moved. MARTEL H., loses 10 places".
        private static func sentences(_ what: String, _ who: String?) -> String {
            who.map { "\(what). \($0)" } ?? what
        }

        /// Head to head, who an update moved: "MARTEL H. ▼10", aloud "MARTEL H., loses 10 places"; a
        /// new leader "BØ J. leads".
        private static func moved(
            _ name: String, _ role: UpdateSummary.Standout.Role, places: Int?, spoken: Bool, locale: Locale
        ) -> String {
            if role == .leader { return String(localized: .leads(name, locale: locale)) }
            guard let places, places != 0 else { return name }
            guard spoken else {
                return "\(name) \(places > 0 ? "▲" : "▼")\(abs(places).formatted(.number.locale(locale)))"
            }
            var move =
                places > 0
                ? LocalizedStringResource("gains \(places) places") : LocalizedStringResource("loses \(-places) places")
            move.locale = locale
            return "\(name), \(String(localized: move))"
        }
    }
}

extension View {
    /// The navigation bar's subtitle of a race, while it is live: `subtitle`'s update told while it
    /// holds, else `state`, the race's. None while `state` is `nil`.
    func liveSubtitle(_ subtitle: LiveSubtitle, state: String?) -> some View {
        modifier(LiveSubtitleModifier(subtitle: subtitle, state: state))
    }
}

/// See `View.liveSubtitle(_:state:)`.
private struct LiveSubtitleModifier: ViewModifier {
    let subtitle: LiveSubtitle
    let state: String?

    func body(content: Content) -> some View {
        let told = subtitle.told
        let raw = state.map { told?.words.text ?? $0 }
        content
            // Empty, the bar sets its title as it does without a subtitle.
            .navigationSubtitle(Text(verbatim: raw.map { subtitle.shown ?? $0 } ?? ""))
            .onChange(of: raw, initial: true) {
                if let raw { subtitle.show(raw) }
            }
            .task(id: told?.date) {
                guard let told else { return }
                try? await Task.sleep(for: .seconds(max(0, (told.date + LiveSubtitle.holds).timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                subtitle.expire(at: .now)
            }
    }
}

extension LocalizedStringResource {
    /// How many rows an update told in words moved, head to head: "Shooting 1: 10 moved", where most of
    /// them were last timed; after a silence of the feed, how long it was rather than where, "In 30
    /// sec: 12 moved". In `locale`'s language.
    static func moved(_ count: Int, at point: String?, after silence: String?, locale: Locale = .current)
        -> LocalizedStringResource
    {
        var moved = LocalizedStringResource(
            "\(count) moved",
            comment:
                "In a race being run, head to head, in the navigation bar's subtitle and to VoiceOver, as an update moves more rows than the eye follows: how many rows changed place."
        )
        moved.locale = locale
        let counted = String(localized: moved)
        var resource: LocalizedStringResource
        if let silence {
            resource = LocalizedStringResource(
                "moved.afterSilence", defaultValue: "In \(silence): \(counted)",
                comment:
                    "In a race being run, head to head, in the navigation bar's subtitle and to VoiceOver, as an update after the feed said nothing a while moves more rows than the eye follows. The arguments are how long the feed said nothing and how many rows moved: 30 sec, 12 moved."
            )
        } else if let point {
            resource = LocalizedStringResource(
                "moved.atPoint", defaultValue: "\(point): \(counted)",
                comment:
                    "In a race being run, head to head, in the navigation bar's subtitle and to VoiceOver, as an update moves more rows than the eye follows. The arguments are the point most of them were last timed at and how many rows moved: Shooting 1, 10 moved."
            )
        } else {
            return moved
        }
        resource.locale = locale
        return resource
    }

    /// Who leads after an update told in words, in the navigation bar's subtitle and to VoiceOver: "BØ
    /// J. leads". In `locale`'s language.
    static func leads(_ name: String, locale: Locale = .current) -> LocalizedStringResource {
        var resource = LocalizedStringResource(
            "\(name) leads",
            comment:
                "In a race being run, in the navigation bar's subtitle and to VoiceOver, after an update told in words: who is first since. The argument is the athlete."
        )
        resource.locale = locale
        return resource
    }

    /// When the feed said nothing a long while, how long, in place of a point in the navigation bar's
    /// subtitle: "MARTEL H. ▼10 · in 2 min". In `locale`'s language.
    static func during(_ silence: String, locale: Locale = .current) -> LocalizedStringResource {
        var resource = LocalizedStringResource(
            "subtitle.during", defaultValue: "in \(silence)",
            comment:
                "In the navigation bar's subtitle of a race being run, head to head, after an athlete and their move, as an update after the feed said nothing a long while moves more rows than the eye follows. Short. The argument is how long the feed said nothing: 2 min."
        )
        resource.locale = locale
        return resource
    }

    /// New times at the point held told in words, in the navigation bar's subtitle: the point and how
    /// many, "10 km +4"; after the feed said nothing a long while, how long rather than the point, on
    /// screen already, "+4 in 2 min". In `locale`'s language.
    static func briefNewTimes(_ count: Int, at point: String, after silence: String?, locale: Locale = .current)
        -> LocalizedStringResource
    {
        var resource =
            if let silence {
                LocalizedStringResource(
                    "subtitle.newTimesAfterSilence", defaultValue: "+\(count) in \(silence)",
                    comment:
                        "In the navigation bar's subtitle of an interval start being run, as new times at the point held move more rows than the eye follows, after the feed said nothing a long while. Short. The arguments are how many new times and how long the feed said nothing: +4 in 2 min."
                )
            } else {
                LocalizedStringResource(
                    "subtitle.newTimes", defaultValue: "\(point) +\(count)",
                    comment:
                        "In the navigation bar's subtitle of an interval start being run, as new times at the point held move more rows than the eye follows. Short. The arguments are the point and how many new times: 10 km +4."
                )
            }
        resource.locale = locale
        return resource
    }
}
