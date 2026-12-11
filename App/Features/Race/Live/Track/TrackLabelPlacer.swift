import SwiftUI

/// Where each name went the estimate before. Weighed afresh each time, two places nearly as good, a
/// name would go back and forth between them as the dots crept by: the place a name has costs a little
/// less than any other, which takes over only once clearly better, by about a dot it would no longer
/// cover.
final class TrackLabelMemory {
    /// Each name's candidate, by bib, and how many candidates it had.
    var slots: [String: (index: Int, count: Int)] = [:]
}

/// Where the names go over the track: for each, the first of its candidates, over the highest dot
/// beneath it, beside it, then higher, unless a later one covers much less of the other names and of
/// the dots, the leader's and the favourites' most of all. The line that ties a name to its dot never
/// crosses another name, which would read as tied to the wrong dot, and two names side by side keep
/// apart, which would read as one.
struct TrackLabelPlacer {
    /// How much less the place a name had costs, in the placer's units: a dot's area, and some.
    static let kept: CGFloat = 60
    /// How far apart two names side by side stand at least.
    static let gap: CGFloat = 4

    /// Whether a name in `frame` covers one in `other`, or stands closer to it side by side than
    /// `gap`; one just above the other, as names stack, doesn't.
    static func crowds(_ frame: CGRect, _ other: CGRect) -> Bool {
        frame.insetBy(dx: 0.5 - gap, dy: 1).intersects(other)
    }

    let bounds: CGRect
    /// What a name had better not cover, and how much each matters.
    let obstacles: [(rect: CGRect, weight: CGFloat)]
    private(set) var frames: [CGRect] = []
    private(set) var ties: [(from: CGPoint, to: CGPoint)] = []
    /// What the names taken so far cost, all told, and how many times a tie crosses a name.
    private(set) var spent: CGFloat = 0
    private(set) var tangles = 0
    /// Which of its candidates each name taken so far went to.
    private(set) var choices: [Int] = []

    /// The names of `labelled`, each placed among `dots` within `bounds`, clear of `markers` as of a
    /// dot: the lowest dot's first, nearest its dot, in every other order should a tie cross a name,
    /// the fewest crossings then the least cost kept. With `memory`, each name keeps the place it had
    /// until another is clearly better, never over another name. `stack` tells, for a dot, the heights
    /// of the dots its name stacks over, those of its lap's line on the unfolded track, all of them
    /// without; `below`, where a name may go under the dot's line, none without.
    static func labels(
        for labelled: [(dot: TrackDot, text: TrackLabelText)], among dots: [TrackDot], in bounds: CGRect,
        avoiding markers: [CGRect] = [], memory: TrackLabelMemory,
        stack: (TrackDot) -> ClosedRange<CGFloat>? = { _ in nil }, below: (TrackDot) -> CGFloat? = { _ in nil },
        measure: (TrackLabelText) -> CGSize
    ) -> [TrackLabel] {
        let ordered = labelled.sorted { $0.dot.point.y > $1.dot.point.y }
        let candidates = ordered.map {
            candidatesFor($0.dot, size: measure($0.text), among: dots, stack: stack($0.dot), below: below($0.dot))
        }
        let obstacles =
            dots.map { dot in
                let radius = dot.radius
                let rect = CGRect(
                    x: dot.point.x - radius, y: dot.point.y - radius, width: 2 * radius, height: 2 * radius)
                return (rect: rect, weight: CGFloat(dot.highlighted ? 30 : 1))
            } + markers.map { (rect: $0, weight: CGFloat(1)) }
        func arrange(_ order: [Int], remembering: Bool) -> (placer: TrackLabelPlacer, frames: [(Int, CGRect)]) {
            var placer = TrackLabelPlacer(bounds: bounds, obstacles: obstacles)
            let frames = order.map { index in
                let slot = memory.slots[ordered[index].dot.id]
                let keeping = remembering && slot?.count == candidates[index].count ? slot?.index : nil
                return (index, placer.place(candidates[index], for: ordered[index].dot, keeping: keeping))
            }
            return (placer, frames)
        }
        func choose(remembering: Bool) -> (placer: TrackLabelPlacer, frames: [(Int, CGRect)]) {
            var best = arrange(Array(ordered.indices), remembering: remembering)
            guard best.placer.tangles > 0, ordered.count <= 4 else { return best }
            for order in permutations(Array(ordered.indices)) {
                let other = arrange(order, remembering: remembering)
                if (other.placer.tangles, other.placer.spent) < (best.placer.tangles, best.placer.spent) {
                    best = other
                }
            }
            return best
        }
        func overlaps(_ frames: [(Int, CGRect)]) -> Bool {
            frames.indices.contains { first in
                frames[(first + 1)...].contains { crowds(frames[first].1, $0.1) }
            }
        }
        var best = choose(remembering: true)
        // Never a name over another for the sake of staying put.
        if overlaps(best.frames) {
            let fresh = choose(remembering: false)
            if !overlaps(fresh.frames) { best = fresh }
        }
        // Whether a name's tie crosses another name.
        func tangled(_ frames: [(Int, CGRect)]) -> Bool {
            frames.contains { index, frame in
                let dot = ordered[index].dot
                guard let tie = tie(from: dot.point, radius: dot.radius, to: frame)
                else { return false }
                return frames.contains { $0.0 != index && segment(tie, crosses: $0.1) }
            }
        }
        // A name placed first may have taken the only place left to a later one, which then covers it or
        // ties across it: each name in turn moves to its best place among the others as they stand, a few
        // rounds at most.
        var frames = best.frames
        var choices = best.placer.choices
        for _ in 0..<3 where overlaps(frames) || tangled(frames) {
            for position in frames.indices {
                var placer = TrackLabelPlacer(bounds: bounds, obstacles: obstacles)
                for other in frames.indices where other != position {
                    placer.take(frames[other].1, tiedTo: ordered[frames[other].0].dot)
                }
                let index = frames[position].0
                frames[position].1 = placer.place(candidates[index], for: ordered[index].dot, keeping: nil)
                choices[position] = placer.choices.last ?? choices[position]
            }
        }
        memory.slots = Dictionary(
            zip(frames, choices).map { placed, choice in
                (ordered[placed.0].dot.id, (choice, candidates[placed.0].count))
            },
            uniquingKeysWith: { first, _ in first })
        return frames.map { index, frame in
            TrackLabel(id: ordered[index].dot.id, text: ordered[index].text, frame: frame)
        }
    }

    /// Where a name of `size` may go, the likeliest first: over the highest dot beneath it within
    /// `stack`, centred on its dot or to either side; under the line from `below`; beside the dot; then
    /// one or two names higher.
    private static func candidatesFor(
        _ dot: TrackDot, size: CGSize, among dots: [TrackDot], stack: ClosedRange<CGFloat>?, below: CGFloat?
    ) -> [CGRect] {
        let radius = dot.radius
        let point = dot.point
        func top(from minX: CGFloat) -> CGFloat {
            let under = dots.filter { other in
                other.point.x > minX - other.radius && other.point.x < minX + size.width + other.radius
                    && stack?.contains(other.point.y) ?? true
            }
            return min(under.map { $0.point.y - $0.radius }.min() ?? point.y, point.y - radius)
        }
        let sides = [point.x - size.width / 2, point.x - 8, point.x + 8 - size.width]
        func above(raise: Int) -> [CGRect] {
            sides.map { minX in
                let bottom = top(from: minX) - 3 - CGFloat(raise) * (size.height + 2)
                return CGRect(x: minX, y: bottom - size.height, width: size.width, height: size.height)
            }
        }
        let beside = [point.x + radius + 3, point.x - radius - 3 - size.width].map {
            CGRect(x: $0, y: point.y - size.height / 2, width: size.width, height: size.height)
        }
        let under = below.map { top in sides.map { CGRect(x: $0, y: top, width: size.width, height: size.height) } }
        return above(raise: 0) + (under ?? []) + beside + above(raise: 1) + above(raise: 2)
    }

    /// The best of `candidates`, each kept within the bounds, now taken, with its tie to `dot`. The
    /// candidate `keeping` is the one the name had before: it costs `kept` less while clear of the
    /// other names, `gap` away.
    mutating func place(_ candidates: [CGRect], for dot: TrackDot, keeping: Int?) -> CGRect {
        let inside = candidates.map { frame in
            var frame = frame
            frame.origin.x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, bounds.minY), bounds.maxY - frame.height)
            return frame
        }
        let ties = inside.map { Self.tie(from: dot.point, radius: dot.radius, to: $0) }
        let costs = inside.indices.map { index in
            let clear = !frames.contains { Self.crowds(inside[index], $0) }
            return cost(inside[index], preference: index, tie: ties[index])
                - (index == keeping && clear ? Self.kept : 0)
        }
        guard let best = inside.indices.min(by: { costs[$0] < costs[$1] }) else { return .null }
        spent += costs[best]
        tangles += crossings(inside[best], tie: ties[best])
        frames.append(inside[best])
        choices.append(best)
        if let tie = ties[best] { self.ties.append(tie) }
        return inside[best]
    }

    /// A name already in `frame`, tied to `dot`: what the next names are weighed against.
    mutating func take(_ frame: CGRect, tiedTo dot: TrackDot) {
        frames.append(frame)
        if let tie = Self.tie(from: dot.point, radius: dot.radius, to: frame) { ties.append(tie) }
    }

    private func cost(_ frame: CGRect, preference: Int, tie: (from: CGPoint, to: CGPoint)?) -> CGFloat {
        func covered(_ rect: CGRect, by frame: CGRect) -> CGFloat {
            let common = rect.intersection(frame)
            return common.isNull ? 0 : common.width * common.height
        }
        // The other names as near as `gap` count as covered.
        let near = frame.insetBy(dx: -Self.gap, dy: 0)
        return frames.reduce(0) { $0 + covered($1, by: near) } * 10
            + obstacles.reduce(0) { $0 + covered($1.rect, by: frame) * $1.weight }
            + CGFloat(preference) * 12 + CGFloat(crossings(frame, tie: tie)) * 2_000
    }

    /// How many times a name in `frame`, tied by `tie`, would cross a name or a tie already there.
    private func crossings(_ frame: CGRect, tie: (from: CGPoint, to: CGPoint)?) -> Int {
        (tie.map { tie in frames.count { Self.segment(tie, crosses: $0) } } ?? 0)
            + ties.count { Self.segment($0, crosses: frame) }
    }

    /// The line from a dot to its name, `nil` when the name is next to it.
    static func tie(from dot: CGPoint, radius: CGFloat, to frame: CGRect) -> (from: CGPoint, to: CGPoint)? {
        let nearest = CGPoint(x: min(max(dot.x, frame.minX), frame.maxX), y: min(max(dot.y, frame.minY), frame.maxY))
        guard hypot(nearest.x - dot.x, nearest.y - dot.y) > radius + 6 else { return nil }
        return (dot, nearest)
    }

    /// Whether a segment passes through a rectangle's inside, its ends on the edge not counting.
    static func segment(_ segment: (from: CGPoint, to: CGPoint), crosses rect: CGRect) -> Bool {
        let inner = rect.insetBy(dx: 1, dy: 1)
        guard !inner.isEmpty else { return false }
        // Sampled finely enough for a name a dozen points high.
        let steps = 24
        return (1..<steps).contains { step in
            let share = CGFloat(step) / CGFloat(steps)
            return inner.contains(
                CGPoint(
                    x: segment.from.x + (segment.to.x - segment.from.x) * share,
                    y: segment.from.y + (segment.to.y - segment.from.y) * share))
        }
    }

    /// Every order of `items`, `items`' own first.
    private static func permutations(_ items: [Int]) -> [[Int]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let first = rest.remove(at: index)
            return permutations(rest).map { [first] + $0 }
        }
    }
}
