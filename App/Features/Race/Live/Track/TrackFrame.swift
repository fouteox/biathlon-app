import BiathlonKit
import SwiftUI

/// Where the folded track puts things for a width: the whole leg on one short line, from the start on
/// the left to the finish on the right, each range a mark beneath it, the names above the dots.
struct TrackGeometry: Equatable {
    static let height: CGFloat = 76
    /// The line's height in the track: the dots' three rows above it, the names above them.
    static let lineY: CGFloat = 54
    static let radius: CGFloat = 3.5
    /// How far apart two dots stand before they stack, and the rows, three at most.
    static let rowSpacing: CGFloat = 7.5
    static let maxRow = 2

    let width: CGFloat
    /// The leg's length, in kilometres.
    let totalKm: Double

    var left: CGFloat { 6 }
    var right: CGFloat { width - 14 }

    func x(_ km: Double) -> CGFloat {
        left + (right - left) * CGFloat(min(max(km / totalKm, 0), 1))
    }

    /// Where the names go: above the dots' rows.
    var labelBounds: CGRect {
        CGRect(x: 0, y: 0, width: width, height: Self.lineY - 2 * Self.rowSpacing - 2)
    }
}

/// An athlete on the track, as drawn.
struct TrackDot: Equatable {
    let id: String
    var point: CGPoint
    let favorite: Bool
    let leader: Bool
    /// Placed between two timing points rather than where the race timed or holds them: ringed.
    let estimated: Bool
    /// None while hidden in a pack.
    var opacity = 1.0
    var radius = TrackGeometry.radius
    /// The lap whose line it is drawn on, unfolded: a dot that changes line fades from one to the other
    /// rather than glide across the laps between. 0 on the folded line.
    var line = 0

    /// The leader and the favourites, drawn over the others and on top of their stack.
    var highlighted: Bool { favorite || leader }
}

/// A line the dots stand on, stacked over it where they would overlap: its height in the track, how far
/// apart its rows and how many, how large its dots. The lap it is for, unfolded; 0 for the folded line.
struct TrackLine: Equatable {
    let y: CGFloat
    let rowSpacing: CGFloat
    let maxRow: Int
    let radius: CGFloat
    var lap = 0

    /// The whole leg on one line, three rows high.
    static let folded = TrackLine(
        y: TrackGeometry.lineY, rowSpacing: TrackGeometry.rowSpacing, maxRow: TrackGeometry.maxRow,
        radius: TrackGeometry.radius)

    /// The height of the dots on `row`, from 0 on the line.
    func y(row: Int) -> CGFloat {
        y - CGFloat(row) * rowSpacing
    }
}

/// Dots that ski together, more than their line's rows show apart: a numbered pill as long as the
/// group, the leader, the favourites and the athlete tapped still dots on its top row.
struct TrackPack: Equatable {
    let members: Set<String>
    /// Those the pill stands for.
    let hidden: Set<String>
    /// The line it is on: a pack on one lap's line is never the same as one on another's.
    let line: TrackLine
    var minX: CGFloat
    var maxX: CGFloat
    var opacity = 1.0

    /// Its pill: along the group, `least` long at the least for its count, as high as its line's
    /// rows, within a track `width` wide.
    func frame(least: CGFloat, within width: CGFloat) -> CGRect {
        let height = CGFloat(line.maxRow) * line.rowSpacing + 2 * line.radius
        let length = max(maxX - minX + 2 * line.radius, least)
        let midX = min(max((minX + maxX) / 2, length / 2), width - length / 2)
        return CGRect(x: midX - length / 2, y: line.y + line.radius - height, width: length, height: height)
    }
}

/// What a name over the track says: "★ 1st BOE J.".
struct TrackLabelText: Hashable {
    let name: String
    let favorite: Bool
    let leader: Bool
}

/// A name over the track, on its pill.
struct TrackLabel: Equatable {
    let id: String
    let text: TrackLabelText
    var frame: CGRect
    var opacity = 1.0
}

/// The race at an estimate, as the track draws it: the dots, the packs and the names.
struct TrackFrame: Equatable {
    var dots: [TrackDot] = []
    var packs: [TrackPack] = []
    var labels: [TrackLabel] = []

    /// Each athlete where `placements` puts them, on the line, on the range, or a little past it on the
    /// penalty loop; those waiting, through or out of the race not drawn. `previous` keeps a pack
    /// until it clearly breaks up, and `memory` each name where it was until another place is clearly
    /// better. `labelled` tells the dots that get a name, from `names`, and `measure` a name's size.
    init(
        placements: [String: TrackPlacement], names: [String: String], favorites: Set<String>, leader: String?,
        labelled: [String], selection: String?, locked: String? = nil, geometry: TrackGeometry, previous: TrackFrame?,
        memory: TrackLabelMemory, measure: (TrackLabelText) -> CGSize
    ) {
        let racing = placements.compactMap { bib, placement -> (bib: String, x: CGFloat, placement: TrackPlacement)? in
            switch placement.state {
            case .course, .range: (bib, geometry.x(placement.km), placement)
            case .penaltyLoop: (bib, geometry.x(placement.km) + 4, placement)
            case .waiting, .finished, .out: nil
            }
        }
        let rows = Self.rows(racing.map { ($0.bib, $0.x, favorites.contains($0.bib) || $0.bib == leader) })
        let placed = racing.map { bib, x, placement in
            TrackDot(
                id: bib,
                point: CGPoint(
                    x: x, y: TrackGeometry.lineY - CGFloat(rows[bib] ?? 0) * TrackGeometry.rowSpacing),
                favorite: favorites.contains(bib), leader: bib == leader, estimated: placement.estimated)
        }
        packs = Self.packs(
            of: placed, selection: selection, locked: locked, previous: previous?.packs.map(\.members) ?? [])
        let dots = Self.dots(placed, on: packs)
        self.dots = dots
        let named = labelled.compactMap { id in dots.first { $0.id == id } }.map { dot in
            (dot: dot, text: TrackLabelText(name: names[dot.id] ?? dot.id, favorite: dot.favorite, leader: dot.leader))
        }
        labels = TrackLabelPlacer.labels(
            for: named, among: dots, in: geometry.labelBounds, memory: memory, measure: measure)
    }

    init() {}

    /// The row of each dot along `line`, from 0 on it, up to its highest: the lowest where it overlaps
    /// no other, by bib so that a dot keeps its row as long as its neighbours do; the leader and the
    /// favourites last, on top of their stack.
    static func rows(
        _ dots: [(id: String, x: CGFloat, highlighted: Bool)], on line: TrackLine = .folded
    ) -> [String: Int] {
        let spacing = line.rowSpacing
        let ordered = dots.sorted {
            ($0.highlighted ? 1 : 0, Int($0.id) ?? .max, $0.id) < ($1.highlighted ? 1 : 0, Int($1.id) ?? .max, $1.id)
        }
        var rows: [[CGFloat]] = []
        var result: [String: Int] = [:]
        for dot in ordered {
            var row = 0
            while row < rows.count, rows[row].contains(where: { abs($0 - dot.x) < spacing }) {
                row += 1
            }
            row = min(row, line.maxRow)
            if row == rows.count { rows.append([]) }
            rows[row].append(dot.x)
            result[dot.id] = row
        }
        return result
    }

    /// The runs of dots on `line` each less than a dot apart, more than its rows hold, every place a
    /// dot's width apart holding as many as it has rows: three on the folded line, so that four on one
    /// range already make a pack. A group that was a pack before, in `previous`, the packs of the same
    /// line, stays one until clearly no longer: its dots up to half as far again apart, more than a row
    /// short of its rows at each place, more than the rows hold all told. A pack then never comes and
    /// goes as a dot creeps along its edge.
    static func packs(
        of dots: [TrackDot], on line: TrackLine = .folded, selection: String?, locked: String? = nil,
        previous: [Set<String>]
    ) -> [TrackPack] {
        let sorted = dots.sorted { $0.point.x < $1.point.x }
        let rows = line.maxRow + 1
        func runs(apart gap: CGFloat) -> [[TrackDot]] {
            var runs: [[TrackDot]] = []
            for dot in sorted {
                if let last = runs.last?.last, dot.point.x - last.point.x <= gap {
                    runs[runs.count - 1].append(dot)
                } else {
                    runs.append([dot])
                }
            }
            return runs
        }
        func pack(_ run: [TrackDot], least: Int, perPlace: Int) -> TrackPack? {
            guard let first = run.first, let last = run.last else { return nil }
            let places = Int((last.point.x - first.point.x) / line.rowSpacing) + 1
            guard run.count >= least, run.count > perPlace * places else { return nil }
            return TrackPack(
                members: Set(run.map(\.id)),
                hidden: Set(run.filter { !$0.highlighted && $0.id != selection && $0.id != locked }.map(\.id)),
                line: line,
                minX: first.point.x, maxX: last.point.x)
        }
        var packs: [TrackPack] = []
        var taken = Set<String>()
        if !previous.isEmpty {
            for run in runs(apart: line.rowSpacing * 1.5) {
                // Half its dots at least were a pack together.
                let ids = Set(run.map(\.id))
                guard previous.contains(where: { 2 * $0.intersection(ids).count >= $0.count }),
                    let kept = pack(run, least: rows + 1, perPlace: rows - 1)
                else { continue }
                packs.append(kept)
                taken.formUnion(ids)
            }
        }
        for run in runs(apart: line.rowSpacing) where !run.contains(where: { taken.contains($0.id) }) {
            if let new = pack(run, least: rows + 1, perPlace: rows) { packs.append(new) }
        }
        return packs.sorted { $0.minX < $1.minX }
    }

    /// `dots` with `packs` drawn: those a pill stands for hidden, the others on it, the leader, the
    /// favourites and the athlete tapped, raised to its line's top row, over its count rather than
    /// across it, a dot's width apart at least: on one range they would stand on one another.
    static func dots(_ dots: [TrackDot], on packs: [TrackPack]) -> [TrackDot] {
        let hidden = Set(packs.flatMap(\.hidden))
        var raised: [String: CGPoint] = [:]
        for pack in packs {
            let shown = dots.filter { pack.members.contains($0.id) && !pack.hidden.contains($0.id) }
                .sorted { ($0.point.x, Int($0.id) ?? .max, $0.id) < ($1.point.x, Int($1.id) ?? .max, $1.id) }
            var xs = shown.map(\.point.x)
            for index in xs.indices.dropFirst() {
                xs[index] = max(xs[index], xs[index - 1] + pack.line.rowSpacing)
            }
            // Around where they were, as many either side.
            let shift = (shown.map(\.point.x).reduce(0, +) - xs.reduce(0, +)) / CGFloat(max(xs.count, 1))
            for (dot, x) in zip(shown, xs) {
                raised[dot.id] = CGPoint(x: x + shift, y: pack.line.y(row: pack.line.maxRow))
            }
        }
        return dots.map { dot in
            var dot = dot
            if hidden.contains(dot.id) { dot.opacity = 0 }
            if let point = raised[dot.id] { dot.point = point }
            return dot
        }
    }

    /// The frame `share` of the way from `previous`, each dot, pack and name gliding from where it was,
    /// those that come fading in and those that go fading out; a dot that changes line, and its name,
    /// fading out of the one and into the other, a pack never the same as one on another line.
    func glided(from previous: TrackFrame, share: Double) -> TrackFrame {
        guard share < 1 else { return self }
        let share = max(0, share)
        func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * CGFloat(share) }
        func mix(_ from: CGPoint, _ to: CGPoint) -> CGPoint { CGPoint(x: mix(from.x, to.x), y: mix(from.y, to.y)) }
        func fade(_ from: Double, _ to: Double) -> Double { from + (to - from) * share }
        var frame = self

        let dotsBefore = Dictionary(previous.dots.map { ($0.id, $0) }) { first, _ in first }
        let moved = Set(dots.filter { dot in dotsBefore[dot.id].map { $0.line != dot.line } ?? false }.map(\.id))
        frame.dots = dots.map { dot in
            var glided = dot
            if let before = dotsBefore[dot.id], !moved.contains(dot.id) {
                glided.point = mix(before.point, dot.point)
                glided.radius = mix(before.radius, dot.radius)
                glided.opacity = fade(before.opacity, dot.opacity)
            } else {
                glided.opacity = fade(0, dot.opacity)
            }
            return glided
        }
        let dotIDs = Set(dots.map(\.id))
        frame.dots += previous.dots.filter { !dotIDs.contains($0.id) || moved.contains($0.id) }.map { dot in
            var gone = dot
            gone.opacity = fade(dot.opacity, 0)
            return gone
        }

        // The same pack as one before on the same line, if they share most of their dots.
        var matched = Set<Int>()
        frame.packs = packs.map { pack in
            var glided = pack
            let before = previous.packs.indices.filter {
                !matched.contains($0) && previous.packs[$0].line.lap == pack.line.lap
            }
            .max {
                previous.packs[$0].members.intersection(pack.members).count
                    < previous.packs[$1].members.intersection(pack.members).count
            }
            if let before, 2 * previous.packs[before].members.intersection(pack.members).count >= pack.members.count {
                matched.insert(before)
                glided.minX = mix(previous.packs[before].minX, pack.minX)
                glided.maxX = mix(previous.packs[before].maxX, pack.maxX)
                glided.opacity = fade(previous.packs[before].opacity, pack.opacity)
            } else {
                glided.opacity = fade(0, pack.opacity)
            }
            return glided
        }
        frame.packs += previous.packs.indices.filter { !matched.contains($0) }.map { index in
            var gone = previous.packs[index]
            gone.opacity = fade(gone.opacity, 0)
            return gone
        }

        let labelsBefore = Dictionary(previous.labels.map { ($0.id, $0) }) { first, _ in first }
        frame.labels = labels.map { label in
            var glided = label
            if let before = labelsBefore[label.id], before.text == label.text, !moved.contains(label.id) {
                glided.frame = CGRect(
                    x: mix(before.frame.minX, label.frame.minX), y: mix(before.frame.minY, label.frame.minY),
                    width: label.frame.width, height: label.frame.height)
                glided.opacity = fade(before.opacity, label.opacity)
            } else {
                glided.opacity = fade(0, label.opacity)
            }
            return glided
        }
        return frame
    }

    /// The athlete drawn nearest `location`, packed or not, within a finger's reach.
    func athlete(near location: CGPoint, within reach: CGFloat = 22) -> String? {
        dots.map { (id: $0.id, distance: hypot($0.point.x - location.x, $0.point.y - location.y)) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }?.id
    }
}
