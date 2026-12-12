import BiathlonKit
import SwiftUI

/// What the track keeps from one frame to the next: what places the athletes, given each race the
/// screen gets, and the estimates each form of the card last drew, to glide from one to the next. The
/// athletes are placed anew twice a second, not at each frame, and at once on each race; in between,
/// the frames glide from the estimate before to the latest.
///
/// Replayed (`TrackPlayback`), the race's time is the player's, and the kit's `TrackReplay` places the
/// athletes from the whole race kept, at any date, back or forth. At a jump through the replay the
/// dots are drawn where they are at once, rather than glide there.
final class TrackModel {
    /// How long between two estimates.
    static let interval: TimeInterval = 0.5

    /// What places the athletes: live, the estimator, given each race the screen gets; replayed, the
    /// whole race kept, which keeps nothing from one date to the next. `update(_:favorites:jumps:at:)`
    /// gives it its race, and `place(at:)` and `placement(of:at:)` read where they are, nothing else.
    private let placing: any TrackPlacing
    /// The race replayed and the player's clock, `nil` live.
    let playback: TrackPlayback?
    /// The reader's jumps through the replay the race is as of.
    private var jumps = 0
    /// The leg's laps and a lap's length, in kilometres.
    let laps: Int
    let lapKm: Double
    /// The leg's length, in kilometres, and where its ranges are along it.
    let totalKm: Double
    let ranges: [Double]
    /// Whether a miss costs a penalty loop, rather than time.
    let penaltyLoops: Bool
    /// Where the race's splits are within a lap, in kilometres, each once.
    private(set) var splits: [Double] = []
    /// The shooting each range is for, by its place along the leg: in a mass start 60, the first at
    /// either of the first two, one for each half of the field.
    let shootings: [Double: Int]
    private(set) var race = LiveRace()
    /// The favourites in the race, by bib.
    private(set) var favorites: Set<String> = []
    /// The first at the last point anyone passed.
    private(set) var leader: String?
    /// Those the race has through the finish, by bib: finished, whatever the estimate, which may leave
    /// the last of them a hair short of the line.
    private(set) var through: Set<String> = []
    /// Whether no one is left to move: everyone through the finish or out of the race.
    private(set) var isOver = true
    /// The race's latest update, and when the screen got it.
    private var clock: (updatedAt: Date, received: Date)?
    /// Where everyone was at the latest estimate.
    private var placements: [String: TrackPlacement] = [:]
    /// When the screen made it: `nil` once the race changed since, for whoever asks next to place them
    /// anew.
    private var placed: Date?
    /// What each form last drew.
    private let drawings: [TrackForm: Drawing] = [.folded: Drawing(), .unfolded: Drawing()]
    /// How many each pill of the folded track stands for, from the start, as its latest estimate drew
    /// them: what the card's words say of its packs. Observed, unlike the rest: the drawing sets it
    /// after the card read its words, which then follow at once, even with the track standing still,
    /// as a replay paused after a jump has it.
    let packs = TrackPackCounts()

    /// What a form of the card last drew: the estimate before, to glide from, the latest, and the
    /// frame drawn, where a tap finds the dot under it; when the latest was drawn, and for what.
    private final class Drawing {
        var previous: TrackFrame?
        var current: TrackFrame?
        var drawn: TrackFrame?
        var estimate: (date: Date, width: CGFloat, lead: CGFloat, selection: String?, locked: String?)?
        let memory = TrackLabelMemory()

        /// Nothing drawn yet: the next frame draws the latest estimate at once, gliding from nothing.
        func reset() {
            previous = nil
            current = nil
            drawn = nil
            estimate = nil
        }
    }

    /// `nil` for a relay, or a race whose lap's length the format doesn't tell. `scheduledStart` is the
    /// race's start in the calendar, which a race head to head is timed from. `relief` is the loop the
    /// race skis (`CourseRelief.verifiedLoop(for:)`): without it the course is taken as flat, and the
    /// margin told is wider. `playback`, the race replayed and the player's clock, live without.
    init?(
        format: RaceFormat?, scheduledStart: Date?, relief: CourseRelief.Loop? = nil, playback: TrackPlayback? = nil
    ) {
        guard let format, let laps = format.laps.first, let lapKm = format.lapKm else { return nil }
        let replayed: (any TrackPlacing)? = playback.flatMap {
            TrackReplay(replay: $0.replay, format: format, relief: relief)
        }
        guard
            let placing = replayed ?? TrackEstimator(format: format, scheduledStart: scheduledStart, relief: relief)
        else { return nil }
        self.placing = placing
        self.playback = playback
        self.laps = laps
        self.lapKm = lapKm
        totalKm = Double(laps) * lapKm
        if case .loop = format.penalty { penaltyLoops = true } else { penaltyLoops = false }
        // A mass start 60's ranges for either half of its field, each lap's the same shooting for both.
        var shootings: [Int: Int] = [:]
        for rangeLaps in [format.rangeLaps(), format.rangeLaps(skippingFirstRange: true)] {
            for (index, lap) in rangeLaps.enumerated() where lap < laps { shootings[lap] = index + 1 }
        }
        ranges = shootings.keys.sorted().map { Double($0) * lapKm }
        self.shootings = Dictionary(uniqueKeysWithValues: shootings.map { (Double($0.key) * lapKm, $0.value) })
    }

    /// The race as the screen now has it, `favorites` among its athletes; replayed, as of the reader's
    /// `jumps` through it.
    func update(_ race: LiveRace, favorites: FavoriteSet, jumps: Int = 0, at now: Date = .now) {
        if let updatedAt = race.updatedAt, clock?.updatedAt != updatedAt { clock = (updatedAt, now) }
        self.favorites = Set(race.athletes.filter(favorites.contains).map(\.bib))
        guard race != self.race || jumps != self.jumps else { return }
        // A jump through the replay: the dots where they are at once, as on the screen's first race.
        let first = self.race.athletes.isEmpty || jumps != self.jumps
        if jumps != self.jumps {
            for drawing in drawings.values { drawing.reset() }
        }
        self.jumps = jumps
        placing.update(race)
        if race.points != self.race.points {
            // To the metre, once each: a split halfway round every lap is one mark across each line.
            let inLap = race.points.filter { $0.kind == .split }.compactMap(\.km).map { km in
                ((km - (km / lapKm).rounded(.down) * lapKm) * 1_000).rounded() / 1_000
            }
            splits = Set(inLap.filter { $0 > 0.01 && $0 < lapKm - 0.01 }).sorted()
        }
        self.race = race
        leader = race.latestPoint.flatMap { race.standings(at: $0).first?.athlete.bib }
        let finish = race.points.last { $0.kind == .finish }
        through = Set(
            race.athletes.filter { athlete in
                athlete.irm == nil && finish.map { athlete.passing(at: $0) != nil } ?? false
            }
            .map(\.bib))
        isOver = race.athletes.allSatisfy { $0.irm != nil || through.contains($0.bib) }
        // Placed anew whoever asks next: the card's words at once, the dots at the next estimate.
        placed = nil
        // The first race the screen gets is drawn at the next frame, not the next estimate; so is the
        // race once over, which the track then stands still on.
        if first || isOver {
            for drawing in drawings.values { drawing.estimate = nil }
        }
    }

    /// The lap each range ends, from 1.
    var rangeLaps: [Int] { ranges.map { Int(($0 / lapKm).rounded()) } }

    /// The latest estimate `form` drew, as it will be once its dots are there.
    func current(_ form: TrackForm) -> TrackFrame? { drawings[form]?.current }

    /// The frame `form` last drew, where a tap finds the dot under it: on its way from the estimate
    /// before while it glides, those a pill stands for in it too.
    func drawn(_ form: TrackForm) -> TrackFrame? { drawings[form]?.drawn }

    /// The unfolded track for a width, `lead` before its lines for the laps' names.
    func lapsGeometry(width: CGFloat, lead: CGFloat) -> TrackLapsGeometry {
        TrackLapsGeometry(width: width, lead: lead, laps: laps, lapKm: lapKm)
    }

    /// The race's time at `now`: replayed, the player's, never the device's. Live, as long since its
    /// latest update as the screen has had it, or the device's, whichever is later. A device whose
    /// clock runs behind the server's still moves the dots on between updates, and a race run faster
    /// than real time, as the sample can be, keeps up.
    func raceDate(at now: Date) -> Date {
        if let playback { return playback.clock.raceDate(at: now) }
        guard let clock else { return now }
        return max(now, clock.updatedAt + now.timeIntervalSince(clock.received))
    }

    /// What the athlete of `bib` is doing as `placement` has it, or through the finish once the race
    /// has them there.
    func state(of bib: String, _ placement: TrackPlacement) -> TrackPlacement.State {
        through.contains(bib) ? .finished : placement.state
    }

    /// How many shoot at each range in `placements`, by the range's place along the leg, those gliding
    /// onto one counted there.
    func shooting(in placements: [String: TrackPlacement]) -> [Double: Int] {
        var counts: [Double: Int] = [:]
        for (bib, placement) in placements {
            guard case .range = state(of: bib, placement),
                let range = ranges.min(by: { abs($0 - placement.km) < abs($1 - placement.km) })
            else { continue }
            counts[range, default: 0] += 1
        }
        return counts
    }

    /// How many race on each lap in `placements`, by lap from 1: on its line, on the range that ends it
    /// or on its penalty loop, as the unfolded track draws them.
    func racing(byLap placements: [String: TrackPlacement]) -> [Int] {
        var counts = Array(repeating: 0, count: laps)
        for (bib, placement) in placements where placement.isRacing && !through.contains(bib) {
            counts[min(max(placement.lap, 1), laps) - 1] += 1
        }
        return counts
    }

    /// Those on the track in `placements`, the furthest along first, as the standings read, the lower
    /// bib first of two side by side: the order VoiceOver picks them in.
    func courseOrder(in placements: [String: TrackPlacement]) -> [String] {
        placements.filter { $0.value.isRacing && !through.contains($0.key) }
            .sorted { first, second in
                guard first.value.km == second.value.km else { return first.value.km > second.value.km }
                return (Int(first.key) ?? .max, first.key) < (Int(second.key) ?? .max, second.key)
            }
            .map(\.key)
    }

    /// The athlete `step` places down `courseOrder` from `selection`, no further than either end, a
    /// negative step up it. From no one, a step down picks the first, a step up the last.
    func selection(_ step: Int, from selection: String?, in placements: [String: TrackPlacement]) -> String? {
        let order = courseOrder(in: placements)
        guard let first = order.first, let last = order.last else { return selection }
        guard let selection, let index = order.firstIndex(of: selection) else { return step > 0 ? first : last }
        return order[min(max(index + step, 0), order.count - 1)]
    }

    /// The favourite furthest along among those racing in `placements`: the one the track names.
    func bestFavorite(in placements: [String: TrackPlacement]) -> String? {
        let racing: [(bib: String, km: Double)] = favorites.compactMap { bib in
            guard let placement = placements[bib], placement.isRacing, !through.contains(bib) else { return nil }
            return (bib, placement.km)
        }
        // The lower bib of two side by side.
        func behind(_ first: (bib: String, km: Double), _ second: (bib: String, km: Double)) -> Bool {
            guard first.km == second.km else { return first.km < second.km }
            return (Int(first.bib) ?? 0) > (Int(second.bib) ?? 0)
        }
        return racing.max(by: behind)?.bib
    }

    /// Where everyone is at `now`: as the latest estimate had them while under `interval` old and the
    /// race unchanged since, or placed anew.
    func placements(at now: Date) -> [String: TrackPlacement] {
        if let placed, (0..<Self.interval).contains(now.timeIntervalSince(placed)) { return placements }
        place(at: now)
        return placements
    }

    /// Where the athlete of `bib` is at `now`, as `placements(at:)` places them, but anew.
    func placement(of bib: String, at now: Date) -> TrackPlacement? {
        placing.placement(of: bib, at: raceDate(at: now))
    }

    /// Whether the dots stand still: no one left to move, or a replay paused.
    var standsStill: Bool { isOver || playback.map { !$0.clock.isPlaying } ?? false }

    private func place(at now: Date) {
        placements = placing.placements(at: raceDate(at: now))
        placed = now
    }

    /// The frame `form` draws at `now` for a track `width` wide, `lead` before its lines unfolded: the
    /// athletes placed anew once the latest estimate is `interval` old, or drawn for another width or
    /// another athlete tapped; when it `glides`, on their way from the estimate before. Those out of
    /// sight in it are left to the drawing, which skips them, and to a tap, which finds one a pill
    /// stands for.
    func frame(
        _ form: TrackForm = .folded, at now: Date, width: CGFloat, lead: CGFloat = 0, selection: String?,
        locked: String? = nil, glides: Bool, measure: (TrackLabelText) -> CGSize
    ) -> TrackFrame {
        guard let drawing = drawings[form] else { return TrackFrame() }
        let due = drawing.estimate.map { estimate in
            !(0..<Self.interval).contains(now.timeIntervalSince(estimate.date)) || estimate.width != width
                || estimate.lead != lead || estimate.selection != selection || estimate.locked != locked
        }
        if due ?? true {
            // From where the dots are drawn, unless the track changed under them.
            let same = drawing.estimate.map { $0.width == width && $0.lead == lead } ?? false
            drawing.previous = same ? shown(drawing, at: now, glides: glides) : nil
            place(at: now)
            let onTrack = placements.filter { !through.contains($0.key) }
            let leader = leader.flatMap { onTrack[$0]?.isRacing == true ? $0 : nil }
            let favorite = bestFavorite(in: placements)
            let labelled = [leader, favorite, locked, selection].compactMap(\.self).reduce(into: [String]()) {
                names, bib in
                if !names.contains(bib) { names.append(bib) }
            }
            let names = Dictionary(race.athletes.map { ($0.bib, $0.shortName ?? $0.name) }) { first, _ in first }
            switch form {
            case .folded:
                let current = TrackFrame(
                    placements: onTrack, names: names, favorites: favorites, leader: leader, labelled: labelled,
                    selection: selection, locked: locked, geometry: TrackGeometry(width: width, totalKm: totalKm),
                    previous: drawing.current, memory: drawing.memory, measure: measure)
                drawing.current = current
                packs.update(current.packs)
            case .unfolded:
                drawing.current = TrackFrame(
                    laps: onTrack, names: names, favorites: favorites, leader: leader, labelled: labelled,
                    selection: selection, locked: locked, geometry: lapsGeometry(width: width, lead: lead),
                    previous: drawing.current, memory: drawing.memory, measure: measure)
            }
            drawing.estimate = (now, width, lead, selection, locked)
        }
        let frame = shown(drawing, at: now, glides: glides, trimmed: false) ?? TrackFrame()
        drawing.drawn = frame
        return frame
    }

    /// The latest estimate of `drawing` as drawn at `now`, on its way from the one before when it
    /// `glides`, without what is out of sight once `trimmed`, as a frame to glide from.
    private func shown(_ drawing: Drawing, at now: Date, glides: Bool, trimmed: Bool = true) -> TrackFrame? {
        guard let current = drawing.current else { return nil }
        guard glides, let previous = drawing.previous, let estimate = drawing.estimate else { return current }
        var frame = current.glided(from: previous, share: now.timeIntervalSince(estimate.date) / Self.interval)
        if trimmed {
            frame.dots.removeAll { $0.opacity < 0.01 }
            frame.packs.removeAll { $0.opacity < 0.01 }
        }
        return frame
    }
}

/// A race kept, as the track replays it: the race whole, which places the athletes at any date
/// (`TrackReplay`), and the player's clock, which gives the race's time.
struct TrackPlayback {
    let replay: RaceReplay
    let clock: ReplayClock
}

extension TrackPlacement {
    /// On the course, the range or the penalty loop: on the track.
    var isRacing: Bool {
        switch state {
        case .course, .range, .penaltyLoop: true
        case .waiting, .finished, .out: false
        }
    }
}

/// How many each pill of the folded track stands for, from the start (`TrackModel.packs`): set only
/// when they change, so that the card's words, which read them, are read anew then and only then.
@Observable final class TrackPackCounts {
    private(set) var counts: [Int] = []

    func update(_ packs: [TrackPack]) {
        let counts = packs.sorted { $0.minX < $1.minX }.map(\.members.count)
        if counts != self.counts { self.counts = counts }
    }
}
