import Foundation

/// The highlights the live screen's bar shows, one at a time, each for `dwell`, then the next: those of
/// the reader's favourites (`FavoriteSet`) and of the athlete they lock on, theirs first. None is ever
/// dropped, however long it waits. By the clock it is given, as `OutOfRaceLedger`: what shows at a
/// date (`showing(at:)`), what comes next (`next(at:)`) and when (`nextChange(at:)`).
///
/// The first race it notes tells nothing new: a screen opened mid-race starts quiet, as does a
/// replay after a jump, which empties the queue.
public struct HighlightReel: Hashable, Sendable {
    /// How long each highlight shows, the crossfade to the next included: long enough to read a name,
    /// a nation and a result twice.
    public static let standardDwell: TimeInterval = 4.5

    /// How long each highlight shows.
    public private(set) var dwell: TimeInterval
    /// The highlight showing at the last `note` or `advance`, then those waiting, in the order they
    /// show: those of the athlete locked on, then the others, each in the order they happened.
    public private(set) var queue: [RaceHighlight] = []
    /// When the first of `queue` began to show; `nil` while it is empty.
    private var headStart: Date?
    /// Every highlight the races noted told, shown or not, the reader's favourite or not: each once.
    private var told: Set<String> = []
    /// Whether the reel has noted a race with athletes: what the first tells was there before the
    /// reader looked.
    private var watching = false
    /// The reader's jumps through the replay the reel is as of.
    private var jumps = 0
    /// The bib locked on at the last `note`.
    private var locked: String?

    /// Each highlight showing for `dwell`, the standard one unless positive.
    public init(dwell: TimeInterval = standardDwell) {
        self.dwell = Self.isValid(dwell) ? dwell : Self.standardDwell
    }

    /// Whether a highlight can show for `dwell`: a time, longer than none.
    private static func isValid(_ dwell: TimeInterval) -> Bool { dwell > 0 && dwell.isFinite }

    /// Notes `race` at `now`, and queues the highlights it tells that no race before did, of the
    /// reader's `favorites` and of the athlete `locked` on, by bib: the latter's first. Returns those
    /// queued, in the order they happened.
    ///
    /// `results`, the race's results, tell a relay team's legs, which a race known from its results
    /// alone doesn't: a team is followed through any of them, as the results' favourites are
    /// (`RaceResults.isFavorite(_:in:)`).
    ///
    /// `jumps` are the reader's jumps through a replay the race is as of (`ReplaySession.jumps`): at
    /// another, the queue empties, and the race is the first again, as a screen opened then sees it.
    /// `relay` is whether the race is a relay, as its format tells; `nil` reads it from the race.
    @discardableResult
    public mutating func note(
        _ race: LiveRace, favorites: FavoriteSet, results: RaceResults? = nil, locked: String? = nil, jumps: Int = 0,
        relay: Bool? = nil, at now: Date
    ) -> [RaceHighlight] {
        if jumps != self.jumps {
            self.jumps = jumps
            queue = []
            headStart = nil
            told = []
            watching = false
        }
        advance(to: now)
        self.locked = locked
        guard !race.athletes.isEmpty else { return [] }
        let fresh = race.highlights(relay: relay).filter { !told.contains($0.id) }
        told.formUnion(fresh.map(\.id))
        guard watching else {
            watching = true
            return []
        }
        let teams = results.map { results in
            results.standings.filter { $0.isTeam && results.isFavorite($0, in: favorites) }.compactMap(\.bib)
        }
        let followed = Set(race.athletes.filter { favorites.contains($0) }.map(\.bib) + (teams ?? []))
        let queued = fresh.filter { followed.contains($0.bib) || locked.map($0.isOf) ?? false }
        if queue.isEmpty, !queued.isEmpty { headStart = now }
        queue += queued
        lockFirst(at: now)
        return queued
    }

    /// Takes off the highlights done showing at `now`: the next one shows as the one before ends.
    public mutating func advance(to now: Date) {
        guard let start = headStart else { return }
        let done = min(queue.count, max(0, Int((now.timeIntervalSince(start) / dwell).rounded(.down))))
        queue.removeFirst(done)
        headStart = queue.isEmpty ? nil : start + dwell * TimeInterval(done)
    }

    /// Shows each highlight from `now` on for `dwell`, a positive one, the one showing as well, from
    /// when it began: shorter, to catch up with the race without dropping any. The one showing that
    /// has shown that long already gives way to the next at `now`.
    public mutating func setDwell(_ dwell: TimeInterval, at now: Date) {
        guard Self.isValid(dwell), dwell != self.dwell else { return }
        advance(to: now)
        self.dwell = dwell
        guard let start = headStart, start + dwell <= now else { return }
        queue.removeFirst()
        headStart = queue.isEmpty ? nil : now
    }

    /// The highlight showing at `now`, `nil` once the queue is empty.
    public func showing(at now: Date) -> RaceHighlight? {
        index(at: now).flatMap { queue.indices.contains($0) ? queue[$0] : nil }
    }

    /// The highlight that shows after the one showing at `now`, for the crossfade.
    public func next(at now: Date) -> RaceHighlight? {
        index(at: now).flatMap { queue.indices.contains($0 + 1) ? queue[$0 + 1] : nil }
    }

    /// When the highlight showing at `now` gives way to the next, or ends: for the bar to change then.
    public func nextChange(at now: Date) -> Date? {
        guard let start = headStart, let index = index(at: now), index < queue.count else { return nil }
        return start + dwell * TimeInterval(index + 1)
    }

    /// How many highlights wait at `now` after the one showing: how far the bar runs behind the race.
    public func waiting(at now: Date) -> Int {
        index(at: now).map { max(0, queue.count - $0 - 1) } ?? 0
    }

    /// The place in `queue` of the highlight showing at `now`, the queue as of the last `note`.
    private func index(at now: Date) -> Int? {
        guard let start = headStart, now >= start else { return nil }
        return Int((now.timeIntervalSince(start) / dwell).rounded(.down))
    }

    /// The athlete locked on's highlights first, each group in its order: after the one showing, unless
    /// it only begins to at `now`.
    private mutating func lockFirst(at now: Date) {
        guard let locked else { return }
        let shown = headStart.map { $0 < now ? 1 : 0 } ?? 0
        let waiting = queue.dropFirst(shown)
        queue = queue.prefix(shown) + waiting.filter { $0.isOf(locked) } + waiting.filter { !$0.isOf(locked) }
    }
}
