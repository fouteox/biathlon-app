import BiathlonKit
import SwiftUI

/// The highlights of the reader's favourites, and of the athlete the screen is locked on, that the bar
/// under a race being run shows one at a time (`HighlightReel`): each shooting once fired, each finish,
/// about 4.5 seconds each whatever the replay's speed, then the next in a crossfade. None is ever
/// dropped: a badge says how many wait. A replay's jump empties the queue.
///
/// Its clock is the bar's alone: only the views of the bar read it, so that a highlight coming or going
/// draws nothing else of the screen again. It moves on at each race, which the bar gives it, and when
/// the one showing gives way (`nextChange`), never at a frame's pace.
@Observable final class HighlightBar {
    /// The highlight showing, `nil` while none is queued.
    private(set) var showing: RaceHighlight?
    /// How many wait after it.
    private(set) var waiting = 0
    /// When the one showing gives way to the next, or ends.
    private(set) var nextChange: Date?
    /// The favourites in the race, by bib, whose names the line stars.
    private(set) var favorites: Set<String> = []
    @ObservationIgnored private var reel: HighlightReel

    init(dwell: TimeInterval = HighlightReel.standardDwell) {
        reel = HighlightReel(dwell: dwell)
    }

    /// Notes `race` at `now`, as `HighlightReel.note` does: whether it queued a highlight, and the
    /// highlight that begins to show, if one does.
    @discardableResult
    func note(
        _ race: LiveRace, favorites: FavoriteSet, results: RaceResults?, locked: String?, jumps: Int, relay: Bool?,
        at now: Date
    ) -> (queued: Bool, began: RaceHighlight?) {
        let theirs = Set(race.athletes.filter(favorites.contains).map(\.bib))
        if theirs != self.favorites { self.favorites = theirs }
        let queued = reel.note(
            race, favorites: favorites, results: results, locked: locked, jumps: jumps, relay: relay, at: now)
        return (!queued.isEmpty, show(at: now))
    }

    /// Takes the reel at `now`: the highlight that begins to show then, if a new one does.
    @discardableResult
    func show(at now: Date) -> RaceHighlight? {
        reel.advance(to: now)
        let next = reel.showing(at: now)
        let began = next.flatMap { $0.id == showing?.id ? nil : $0 }
        if next != showing { showing = next }
        let waiting = reel.waiting(at: now)
        if waiting != self.waiting { self.waiting = waiting }
        let change = reel.nextChange(at: now)
        if change != nextChange { nextChange = change }
        return began
    }
}

/// What the line over the bar's point held, or head to head the bar of its own, shows: a favourite's
/// highlight while one shows; else the athlete the screen is locked on, or the favourite, while their
/// row is off screen that way; else nothing.
enum LiveBarLine: Equatable {
    case highlight(RaceHighlight)
    case athlete(FavoritePin)
    case none

    init(highlight: RaceHighlight?, pin: FavoritePin?) {
        if let highlight {
            self = .highlight(highlight)
        } else if let pin {
            self = .athlete(pin)
        } else {
            self = .none
        }
    }
}

/// What feeds the bar's highlights: the race as the screen has it, the reader's favourites, and the
/// results, which tell a relay team's legs.
struct LiveHighlights {
    let bar: HighlightBar
    let favorites: FavoriteSet
    let results: RaceResults?
    /// Whether the race is a relay, as its format tells; `nil` reads it from the race.
    let relay: Bool?
    /// In a replay, the reader's jumps through the race (`ReplaySession.jumps`).
    var jumps = 0
}

/// Keeps the bar's highlights going: takes each race as it comes, and the next highlight as the one
/// showing gives way. VoiceOver hears each once, as it begins to show; the subtitle, which tells an
/// update in words, gives way to a favourite's highlight of the same update (`LiveSubtitle.yield`).
/// Nothing of its own to show.
struct HighlightFeed: View {
    let highlights: LiveHighlights
    let race: LiveRace
    @Environment(\.liveLock) private var lock
    @Environment(LiveSubtitle.self) private var subtitle: LiveSubtitle?

    var body: some View {
        let bar = highlights.bar
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(
                of: Input(race: race, favorites: highlights.favorites, locked: lock?.bib, jumps: highlights.jumps),
                initial: true
            ) {
                let now = Date.now
                let noted = bar.note(
                    race, favorites: highlights.favorites, results: highlights.results, locked: lock?.bib,
                    jumps: highlights.jumps, relay: highlights.relay, at: now)
                if noted.queued { subtitle?.yield(at: now) }
                announce(noted.began, at: now)
            }
            .task(id: bar.nextChange) {
                guard let change = bar.nextChange else { return }
                try? await Task.sleep(for: .seconds(max(0, change.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                let now = max(Date.now, change)
                announce(bar.show(at: now), at: now)
            }
    }

    /// Tells VoiceOver the highlight that begins to show, once.
    private func announce(_ highlight: RaceHighlight?, at now: Date) {
        guard let highlight else { return }
        subtitle?.yield(at: now)
        var announcement = AttributedString(highlight.spoken(women: lock?.women ?? false))
        announcement.accessibilitySpeechAnnouncementPriority = .default
        AccessibilityNotification.Announcement(announcement).post()
    }

    private struct Input: Equatable {
        let race: LiveRace
        let favorites: FavoriteSet
        let locked: String?
        let jumps: Int
    }
}

/// A favourite's highlight on one line of the bar, two lines high as the favourite's: the flag, the
/// name, what happened under it, and a badge of how many wait. A tap opens the athlete's sheet. The
/// next fades in over it, the bar's height kept; at once under Reduce Motion. VoiceOver reads it as one
/// element, its words already said as it began to show.
struct HighlightLine: View {
    let highlight: RaceHighlight
    let waiting: Int
    /// Whether the reader follows the athlete, whose name the line stars.
    let favorite: Bool
    @Environment(\.openAthleteRace) private var open
    @Environment(\.liveLock) private var lock
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    var body: some View {
        let women = lock?.women ?? false
        Button {
            open?(highlight.bib)
        } label: {
            HStack(spacing: 10) {
                mark
                    .frame(width: rankWidth, alignment: .leading)
                NationMark(code: highlight.nation)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        if lock?.bib.map(highlight.isOf) == true {
                            Image(systemName: "scope")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                        RowName(name: highlight.shortName ?? highlight.name, highlighted: favorite)
                    }
                    .lineLimit(1)
                    Text(verbatim: highlight.words(women: women))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if waiting > 0 {
                    Text(verbatim: "+\(waiting)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.15), in: .capsule)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: highlight.spoken(women: women)))
        .modifier(Waiting(count: waiting))
        .athleteRaceActions(name: highlight.name, athleteID: highlight.athleteID) { open?(highlight.bib) }
        .accessibilityIdentifier("highlight-bar")
    }

    /// The shooting's or the finish's mark, in the rank's column: green clean, orange with penalties.
    private var mark: some View {
        let symbol: String
        let color: Color
        switch highlight.kind {
        case .shooting(_, let misses, _):
            symbol = "target"
            color = misses == 0 ? .green : .orange
        case .finish:
            symbol = "flag.checkered"
            color = .primary
        }
        return Image(systemName: symbol)
            .font(.headline)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    /// "2 more waiting", after the line's words, while any wait.
    private struct Waiting: ViewModifier {
        let count: Int

        func body(content: Content) -> some View {
            if count > 0 {
                content.accessibilityValue(Text(LocalizedStringResource.highlightsWaiting(count)))
            } else {
                content
            }
        }
    }
}

extension EnvironmentValues {
    /// The highlights of the bar under a race being run (`liveRaceBars`), `nil` elsewhere.
    @Entry var highlightBar: HighlightBar? = nil
}

/// The line `line` of the bar under a race being run: a favourite's highlight, the athlete locked on's
/// or the favourite's line, or nothing. A highlight gives way to the next, or to the athlete's line, in
/// a crossfade that keeps the bar's height, at once under Reduce Motion.
struct LiveLine: View {
    let line: LiveBarLine
    /// Brings the athlete's row, at a tap on their line.
    let bring: () -> Void
    @Environment(\.highlightBar) private var bar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch line {
            case .highlight(let highlight):
                HighlightLine(
                    highlight: highlight, waiting: bar?.waiting ?? 0,
                    favorite: bar?.favorites.contains { highlight.isOf($0) } ?? false
                )
                .id(highlight.id)
                .transition(.opacity)
            case .athlete(let pin):
                FavoriteLine(pin: pin, side: .below, bring: bring)
                    .transition(.opacity)
            case .none:
                EmptyView()
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: shown)
    }

    /// What the line shows, for the crossfade: each highlight its own, the athlete's line one.
    private var shown: String? {
        switch line {
        case .highlight(let highlight): highlight.id
        case .athlete: ""
        case .none: nil
        }
    }
}

/// Head to head, the bar of its own under the list that takes the line of the bar (`LiveLine`), in
/// glass as the favourite's (`FavoriteBar`).
struct LiveLineBar: View {
    let line: LiveBarLine
    let bring: () -> Void

    var body: some View {
        LiveLine(line: line, bring: bring)
            .padding(.horizontal, 20)
            .padding(.vertical, 2)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            // A bar of two lines: at the largest sizes, its words would leave no room for the rows.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// Reads what the bar shows, the highlight's alone of the screen: hands the foot of `liveRaceBars` its
/// line, the highlight showing or else the athlete's `below`.
struct LiveBarFoot<Foot: View>: View {
    let below: FavoritePin?
    let holds: Bool
    /// Whether the bars show, the race being run.
    let shown: Bool
    let foot: (_ line: LiveBarLine, _ holds: Bool) -> Foot
    @Environment(\.highlightBar) private var bar

    var body: some View {
        foot(LiveBarLine(highlight: shown ? bar?.showing : nil, pin: below), holds)
    }
}
