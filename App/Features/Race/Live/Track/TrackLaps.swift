import BiathlonKit
import SwiftUI

/// How the card draws the race: the whole leg on one short line, or a line for each lap.
enum TrackForm: Hashable {
    case folded
    case unfolded
}

/// Where the unfolded track puts things for a width: a line for each lap, one under the other, from
/// the lap's start on the left to its end on the right, its name before it; past a lap's end, its
/// range, those shooting there in a block, and its penalty loop beneath; past the last, the finish.
/// The lines as far apart as the laps leave room for: a mass start's five closer than a sprint's
/// three. The design lab's `LabFluidTrack`, the combinaison E card unfolded.
struct TrackLapsGeometry: Hashable {
    static let radius: CGFloat = 4.5
    /// How far apart two dots stand before they stack.
    static let rowSpacing: CGFloat = 2 * radius + 1
    /// The first line's height in the track: its dots' rows above it, the names above them.
    static let top: CGFloat = 54
    /// The room past a lap's end: its range, then the block of those shooting.
    static let trailing: CGFloat = 66
    /// The smallest a dot gets in a crowded range's block: still a dot to see.
    static let smallest: CGFloat = 2

    let width: CGFloat
    /// The room before the lines, for the laps' names.
    let lead: CGFloat
    let laps: Int
    let lapKm: Double

    var gap: CGFloat { laps > 3 ? 40 : 52 }
    var height: CGFloat { Self.top + gap * CGFloat(laps - 1) + 24 }
    /// The rows a stack of dots rises to over its line, clear of the line above.
    var maxRow: Int { max(1, Int((gap - 2 * Self.rowSpacing) / Self.rowSpacing)) }
    var left: CGFloat { lead }
    var right: CGFloat { width - Self.trailing }

    func x(inLap km: Double) -> CGFloat {
        left + (right - left) * CGFloat(min(max(km / lapKm, 0), 1))
    }

    func baseline(_ lap: Int) -> CGFloat {
        Self.top + CGFloat(min(max(lap, 1), laps) - 1) * gap
    }

    /// The line of `lap`, its dots stacked over it as high as `maxRow`.
    func line(_ lap: Int) -> TrackLine {
        TrackLine(y: baseline(lap), rowSpacing: Self.rowSpacing, maxRow: maxRow, radius: Self.radius, lap: lap)
    }

    /// The range at the end of `lap`, past its line; past the last, the finish.
    func range(_ lap: Int) -> CGPoint {
        CGPoint(x: right + 12, y: baseline(lap))
    }

    /// The penalty loop of the range at the end of `lap`, beneath the block of those shooting.
    func penaltyLoop(_ lap: Int) -> CGRect {
        CGRect(x: right + 26, y: baseline(lap) + 6, width: 24, height: 12)
    }

    /// Where `count` shooting on the range at the end of `lap` stand, in turn, and how large: a block
    /// past its mark, a column at a time from the bottom up, three high while that holds them all, the
    /// dots as large as on the line while there is room, then smaller, down to `smallest`, as far apart
    /// for their size. Its room runs to the card's edge, from the dots riding the range's own penalty
    /// loop beneath up to the loop of the lap above, or over the first lap to the count of those yet to
    /// start. More than that room holds at the smallest, the columns closer together, a dot over the
    /// edge of the one beside, each still in its own place.
    func block(_ count: Int, at lap: Int) -> (radius: CGFloat, points: [CGPoint]) {
        let left = range(lap).x + 14
        // Clear of the dots riding the loop beneath, as large as on a lap's line, which the bottom row
        // would meet whenever both are crowded; clear of the loop above, its line a point wide.
        let bottom = penaltyLoop(lap).minY - Self.radius - 1
        let top = (lap > 1 ? penaltyLoop(lap - 1).maxY : waitingFrame.maxY) + 2
        func step(_ radius: CGFloat) -> CGFloat { radius * Self.rowSpacing / Self.radius }
        func across(_ radius: CGFloat) -> Int { max(1, Int((width - 1 - left - radius) / step(radius)) + 1) }
        func high(_ radius: CGFloat) -> Int { max(1, Int((bottom - top - 2 * radius) / step(radius)) + 1) }
        let radius =
            stride(from: Self.radius, to: Self.smallest, by: -0.1).first { across($0) * high($0) >= count }
            ?? Self.smallest
        let rows = min(high(radius), max(3, (count + across(radius) - 1) / across(radius)))
        let columns = (count + rows - 1) / rows
        let apart =
            columns > across(radius) ? (width - 1 - left - radius) / CGFloat(columns - 1) : step(radius)
        let points = (0..<count).map { index in
            CGPoint(
                x: left + CGFloat(index / rows) * apart,
                y: bottom - radius - CGFloat(index % rows) * step(radius))
        }
        return (radius, points)
    }

    /// The heights of the dots a name over a dot of `lap`'s line stacks over: its own line's, up to
    /// the line above.
    func stack(_ lap: Int) -> ClosedRange<CGFloat> {
        baseline(lap) - gap + Self.radius + 2...baseline(lap) + 2 * Self.rowSpacing
    }

    /// Where the count of those yet to start goes, top right, and of those through the finish, past it.
    var waitingFrame: CGRect { CGRect(x: width - 120, y: 0, width: 120, height: 16) }
    var finishedPoint: CGPoint { CGPoint(x: range(laps).x + 12, y: range(laps).y + 14) }

    /// The whole kilometres within a lap, marked under each line and named under the last.
    var kilometres: [Int] {
        Array(stride(from: 1, to: Int(lapKm.rounded(.up)), by: 1)).filter { Double($0) < lapKm }
    }

    /// What a name keeps clear of: the laps' names, each range's mark and count, the penalty loops, the
    /// kilometres named under the last line, and the counts of those yet to start and through.
    var markers: [CGRect] {
        let last = baseline(laps)
        return (1...laps).flatMap { lap in
            let range = range(lap)
            return [
                CGRect(x: 0, y: baseline(lap) - 8, width: lead, height: 16),
                CGRect(x: range.x - 8, y: range.y - 8, width: 16, height: 30), penaltyLoop(lap),
            ]
        }
            + kilometres.map { km in CGRect(x: x(inLap: Double(km)) - 18, y: last + 7, width: 36, height: 14) }
            + [waitingFrame, CGRect(x: finishedPoint.x - 40, y: finishedPoint.y - 8, width: 80, height: 16)]
    }
}

extension TrackFrame {
    /// Each athlete where `placements` puts them on the unfolded track: on their lap's line, stacked
    /// where they would overlap, the leader and the favourites on top, more than its rows show apart a
    /// pack on that line, as on the folded one; on a range in a block past its mark, by bib, smaller
    /// the more shoot there; on a penalty loop around it. Those waiting, through or out of the
    /// race not drawn. `previous` keeps each lap's packs until they clearly break up. `labelled` tells
    /// the dots that get a name, from `names`, over their stack on their lap's line or under it, clear
    /// of the course's marks and of the pills, of the count of those yet to start while anyone waits;
    /// `memory` keeps each name where it was until another place is clearly better, and `measure` a
    /// name's size.
    init(
        laps placements: [String: TrackPlacement], names: [String: String], favorites: Set<String>, leader: String?,
        labelled: [String], selection: String?, locked: String? = nil, geometry: TrackLapsGeometry,
        previous: TrackFrame?,
        memory: TrackLabelMemory, measure: (TrackLabelText) -> CGSize
    ) {
        func dot(_ bib: String, _ placement: TrackPlacement, at point: CGPoint, radius: CGFloat) -> TrackDot {
            TrackDot(
                id: bib, point: point, favorite: favorites.contains(bib), leader: bib == leader,
                estimated: placement.estimated, radius: radius, line: placement.lap)
        }
        var onCourse: [Int: [(bib: String, placement: TrackPlacement)]] = [:]
        var onRange: [Int: [(bib: String, placement: TrackPlacement)]] = [:]
        var onLoop: [Int: [(bib: String, placement: TrackPlacement)]] = [:]
        for (bib, placement) in placements {
            switch placement.state {
            case .course: onCourse[placement.lap, default: []].append((bib, placement))
            case .range: onRange[placement.lap, default: []].append((bib, placement))
            case .penaltyLoop: onLoop[placement.lap, default: []].append((bib, placement))
            case .waiting, .finished, .out: break
            }
        }
        typealias Placed = (bib: String, placement: TrackPlacement)
        func byBib(_ first: Placed, _ second: Placed) -> Bool {
            (Int(first.bib) ?? .max, first.bib) < (Int(second.bib) ?? .max, second.bib)
        }
        var dots: [TrackDot] = []
        var packs: [TrackPack] = []
        for lap in 1...geometry.laps {
            let line = geometry.line(lap)
            let course = onCourse[lap] ?? []
            let rows = Self.rows(
                course.map {
                    ($0.bib, geometry.x(inLap: $0.placement.kmInLap), favorites.contains($0.bib) || $0.bib == leader)
                },
                on: line)
            let placed = course.map { bib, placement in
                let point = CGPoint(x: geometry.x(inLap: placement.kmInLap), y: line.y(row: rows[bib] ?? 0))
                return dot(bib, placement, at: point, radius: line.radius)
            }
            // A lap's packs from its own before: one on the lap ahead is never the same.
            let packed = Self.packs(
                of: placed, on: line, selection: selection, locked: locked,
                previous: previous?.packs.filter { $0.line.lap == lap }.map(\.members) ?? [])
            packs += packed
            dots += Self.dots(placed, on: packed)
            // A block past the range's mark, every one shooting there in it.
            let shooting = (onRange[lap] ?? []).sorted(by: byBib)
            let block = geometry.block(shooting.count, at: lap)
            dots += zip(shooting, block.points).map { athlete, point in
                dot(athlete.bib, athlete.placement, at: point, radius: block.radius)
            }
            // Around the loop, from its near end, as many apart: the feed doesn't tell how far round.
            let looping = (onLoop[lap] ?? []).sorted(by: byBib)
            let loop = geometry.penaltyLoop(lap)
            dots += looping.enumerated().map { index, athlete in
                let angle = Double.pi + 2 * Double.pi * Double(index) / Double(looping.count)
                let point = CGPoint(
                    x: loop.midX + loop.width / 2 * CGFloat(cos(angle)),
                    y: loop.midY + loop.height / 2 * CGFloat(sin(angle)))
                return dot(athlete.bib, athlete.placement, at: point, radius: TrackLapsGeometry.radius)
            }
        }
        self.init()
        self.dots = dots
        self.packs = packs
        let named = labelled.compactMap { id in dots.first { $0.id == id } }.map { dot in
            (dot: dot, text: TrackLabelText(name: names[dot.id] ?? dot.id, favorite: dot.favorite, leader: dot.leader))
        }
        // Clear of the pills too, whose count a name would hide, two digits and their margin at the
        // least; the corner kept for the count of those yet to start free once no one waits.
        let pills = packs.map { $0.frame(least: 24, within: geometry.width) }
        let waiting = placements.values.contains { $0.state == .waiting }
        let markers = geometry.markers.filter { waiting || $0 != geometry.waitingFrame }
        labels = TrackLabelPlacer.labels(
            for: named, among: dots,
            in: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height).insetBy(dx: 0, dy: 1),
            avoiding: markers + pills, memory: memory,
            stack: { geometry.stack($0.line) },
            below: { $0.point.x <= geometry.right ? geometry.baseline($0.line) + 7 : nil }, measure: measure)
    }
}
