import BiathlonKit
import SwiftUI

/// What the track keeps from one frame to the next: the estimator, given each race the screen gets,
/// and the estimates it last drew, to glide from one to the next. The athletes are placed anew twice
/// a second, not at each frame, and at once on each race; in between, the frames glide from the
/// estimate before to the latest.
final class TrackModel {
    /// How long between two estimates.
    static let interval: TimeInterval = 0.5

    let estimator: TrackEstimator
    /// The leg's length, in kilometres, and where its ranges are along it.
    let totalKm: Double
    let ranges: [Double]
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
    private var previous: TrackFrame?
    private(set) var current: TrackFrame?
    /// The frame last drawn, where a tap finds the dot under it: on its way from the estimate before
    /// while it glides, those a pill stands for in it too.
    private(set) var drawn: TrackFrame?
    /// When the latest estimate was drawn, and for what.
    private var estimate: (date: Date, width: CGFloat, selection: String?)?
    private let memory = TrackLabelMemory()

    /// `nil` for a relay, or a race whose lap's length the format doesn't tell. `scheduledStart` is the
    /// race's start in the calendar, which a race head to head is timed from.
    init?(format: RaceFormat?, scheduledStart: Date?) {
        guard let format, let laps = format.laps.first, let lapKm = format.lapKm,
            let estimator = TrackEstimator(format: format, scheduledStart: scheduledStart)
        else { return nil }
        self.estimator = estimator
        totalKm = Double(laps) * lapKm
        // A mass start 60's ranges for either half of its field, each lap's the same shooting for both.
        var shootings: [Int: Int] = [:]
        for rangeLaps in [format.rangeLaps(), format.rangeLaps(skippingFirstRange: true)] {
            for (index, lap) in rangeLaps.enumerated() where lap < laps { shootings[lap] = index + 1 }
        }
        ranges = shootings.keys.sorted().map { Double($0) * lapKm }
        self.shootings = Dictionary(uniqueKeysWithValues: shootings.map { (Double($0.key) * lapKm, $0.value) })
    }

    /// The race as the screen now has it, `favorites` among its athletes.
    func update(_ race: LiveRace, favorites: FavoriteSet, at now: Date = .now) {
        if let updatedAt = race.updatedAt, clock?.updatedAt != updatedAt { clock = (updatedAt, now) }
        self.favorites = Set(race.athletes.filter(favorites.contains).map(\.bib))
        guard race != self.race else { return }
        let first = self.race.athletes.isEmpty
        estimator.update(race)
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
        if first || isOver { estimate = nil }
    }

    /// The race's time at `now`: as long since its latest update as the screen has had it, or the
    /// device's, whichever is later. A device whose clock runs behind the server's still moves the
    /// dots on between updates, and a race run faster than real time, as the sample can be, keeps up.
    func raceDate(at now: Date) -> Date {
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

    private func place(at now: Date) {
        placements = estimator.placements(at: raceDate(at: now))
        placed = now
    }

    /// The frame to draw at `now` for a track `width` wide: the athletes placed anew once the latest
    /// estimate is `interval` old, or drawn for another width or another athlete tapped; when it
    /// `glides`, on their way from the estimate before. Those out of sight in it are left to the
    /// drawing, which skips them, and to a tap, which finds one a pill stands for.
    func frame(
        at now: Date, width: CGFloat, selection: String?, glides: Bool, measure: (TrackLabelText) -> CGSize
    ) -> TrackFrame {
        let due = estimate.map { estimate in
            !(0..<Self.interval).contains(now.timeIntervalSince(estimate.date)) || estimate.width != width
                || estimate.selection != selection
        }
        if due ?? true {
            // From where the dots are drawn, unless the width changed under them.
            previous = estimate?.width == width ? shown(at: now, glides: glides) : nil
            place(at: now)
            let onTrack = placements.filter { !through.contains($0.key) }
            let leader = leader.flatMap { onTrack[$0]?.isRacing == true ? $0 : nil }
            let favorite = bestFavorite(in: placements)
            let labelled = [leader, favorite, selection].compactMap(\.self).reduce(into: [String]()) { names, bib in
                if !names.contains(bib) { names.append(bib) }
            }
            current = TrackFrame(
                placements: onTrack,
                names: Dictionary(race.athletes.map { ($0.bib, $0.shortName ?? $0.name) }) { first, _ in first },
                favorites: favorites, leader: leader, labelled: labelled, selection: selection,
                geometry: TrackGeometry(width: width, totalKm: totalKm), previous: current, memory: memory,
                measure: measure)
            estimate = (now, width, selection)
        }
        let frame = shown(at: now, glides: glides, trimmed: false) ?? TrackFrame()
        drawn = frame
        return frame
    }

    /// The latest estimate as drawn at `now`, on its way from the one before when it `glides`, without
    /// what is out of sight once `trimmed`, as a frame to glide from.
    private func shown(at now: Date, glides: Bool, trimmed: Bool = true) -> TrackFrame? {
        guard let current else { return nil }
        guard glides, let previous, let estimate else { return current }
        var frame = current.glided(from: previous, share: now.timeIntervalSince(estimate.date) / Self.interval)
        if trimmed {
            frame.dots.removeAll { $0.opacity < 0.01 }
            frame.packs.removeAll { $0.opacity < 0.01 }
        }
        return frame
    }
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
