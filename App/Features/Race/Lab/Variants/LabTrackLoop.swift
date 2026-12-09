#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// One lap as a stadium-shaped loop, from the start line at the bottom's middle, round the way a
    /// running track turns: each dot where it is in its lap, its lap inside it, since athletes of
    /// every lap share the loop. The range and the penalty loop stand in the stadium, by the line.
    struct LabLoopTrack: LabTrackDrawing {
        struct Geometry {
            let course: LabTrackCourse
            let size: CGSize
            /// The loop's bounds.
            let stadium: CGRect
            /// The loop as a polyline from the start line, with the length up to each of its points.
            let points: [CGPoint]
            let lengths: [CGFloat]
            /// The range, in the stadium.
            let range: CGRect
            let penaltyLoop: CGRect

            var length: CGFloat { lengths.last ?? 1 }
            var startLine: CGPoint { CGPoint(x: stadium.midX, y: stadium.maxY) }

            init(size: CGSize, course: LabTrackCourse) {
                self.course = course
                self.size = size
                let margin: CGFloat = 30
                stadium = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: size.height - 2 * margin)
                let radius = stadium.height / 2
                let right = CGPoint(x: stadium.maxX - radius, y: stadium.midY)
                let left = CGPoint(x: stadium.minX + radius, y: stadium.midY)
                var points: [CGPoint] = []
                let step: CGFloat = 3
                func line(from start: CGPoint, to end: CGPoint) {
                    let count = max(1, Int(hypot(end.x - start.x, end.y - start.y) / step))
                    for index in 0..<count {
                        let share = CGFloat(index) / CGFloat(count)
                        points.append(
                            CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share))
                    }
                }
                func arc(around center: CGPoint, from start: CGFloat, to end: CGFloat) {
                    let count = max(1, Int(abs(end - start) * radius / step))
                    for index in 0..<count {
                        let angle = start + (end - start) * CGFloat(index) / CGFloat(count)
                        points.append(CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle)))
                    }
                }
                let start = CGPoint(x: stadium.midX, y: stadium.maxY)
                line(from: start, to: CGPoint(x: right.x, y: stadium.maxY))
                arc(around: right, from: .pi / 2, to: -.pi / 2)
                line(from: CGPoint(x: right.x, y: stadium.minY), to: CGPoint(x: left.x, y: stadium.minY))
                arc(around: left, from: -.pi / 2, to: -3 * .pi / 2)
                line(from: CGPoint(x: left.x, y: stadium.maxY), to: start)
                points.append(start)
                self.points = points
                var lengths: [CGFloat] = [0]
                for index in points.indices.dropFirst() {
                    lengths.append(
                        lengths[index - 1]
                            + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y))
                }
                self.lengths = lengths
                range = CGRect(x: stadium.midX - 66, y: stadium.maxY - 62, width: 96, height: 26)
                penaltyLoop = CGRect(x: range.maxX + 12, y: range.minY + 2, width: 38, height: 22)
            }

            /// The point `fraction` of a lap from the start line, and the loop's outward normal there:
            /// the point found by its distance along the polyline, by binary search.
            func point(at fraction: Double) -> (point: CGPoint, normal: CGVector) {
                let target = CGFloat(min(max(fraction, 0), 1)) * length
                var low = 1
                var high = lengths.count - 1
                while low < high {
                    let middle = (low + high) / 2
                    if lengths[middle] < target { low = middle + 1 } else { high = middle }
                }
                let from = points[low - 1]
                let to = points[low]
                let segment = lengths[low] - lengths[low - 1]
                let share = segment > 0 ? (target - lengths[low - 1]) / segment : 0
                let point = CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
                let distance = hypot(to.x - from.x, to.y - from.y)
                let normal =
                    distance > 0
                    ? CGVector(dx: -(to.y - from.y) / distance, dy: (to.x - from.x) / distance)
                    : CGVector(dx: 0, dy: 1)
                return (point, normal)
            }
        }

        let height: CGFloat = 250
        let showsLap = true
        private let radius: CGFloat = 6.5
        private let spacing: CGFloat = 14
        /// How far each row of stacked dots stands from the loop: out, in, then further in and out.
        private let rowOffsets: [CGFloat] = [0, 1, -1, -2, 2, -3]

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry {
            Geometry(size: size, course: course)
        }

        func drawCourse(on geometry: Geometry, in context: GraphicsContext) {
            let course = geometry.course.course
            var loop = Path()
            loop.addLines(geometry.points)
            loop.closeSubpath()
            context.stroke(loop, with: .color(LabTrackStyle.line), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            // A notch across the loop at each km, longer at a split, named inside.
            func notch(at fraction: Double, length: CGFloat, width: CGFloat) {
                let (point, normal) = geometry.point(at: fraction)
                var path = Path()
                path.move(to: CGPoint(x: point.x - normal.dx * length, y: point.y - normal.dy * length))
                path.addLine(to: CGPoint(x: point.x + normal.dx * length, y: point.y + normal.dy * length))
                context.stroke(path, with: .color(LabTrackStyle.tick), lineWidth: width)
            }
            for km in 1..<Int(course.lapKm.rounded()) {
                notch(at: Double(km) / course.lapKm, length: 5, width: 1)
            }
            let lapSplits = Set(geometry.course.splits.map { $0.truncatingRemainder(dividingBy: course.lapKm) })
            for split in lapSplits.sorted() {
                let fraction = split / course.lapKm
                notch(at: fraction, length: 7, width: 1.5)
                let (point, normal) = geometry.point(at: fraction)
                context.drawCaption(
                    "\(split.formatted(.number.precision(.fractionLength(0...1)))) km",
                    at: CGPoint(x: point.x - normal.dx * 34, y: point.y - normal.dy * 34), faint: true)
            }
            // The start and finish line, where each lap begins and the range is: a checkered band
            // across the loop.
            let square: CGFloat = 3.5
            let start = geometry.startLine
            let band = CGRect(x: start.x - square, y: start.y - 2 * square, width: 2 * square, height: 4 * square)
            context.fill(Path(band), with: .color(LabTrackStyle.card))
            for column in 0..<2 {
                for row in 0..<4 where (column + row).isMultiple(of: 2) {
                    let cell = CGRect(
                        x: band.minX + CGFloat(column) * square, y: band.minY + CGFloat(row) * square, width: square,
                        height: square)
                    context.fill(Path(cell), with: .color(Color(uiColor: .label)))
                }
            }
            context.stroke(Path(band), with: .color(Color(uiColor: .label)), lineWidth: 0.5)
            context.drawSymbol("flag.checkered", at: CGPoint(x: start.x, y: start.y + 20), size: 11)
            // The range, and its penalty loop beside.
            let range = geometry.range
            context.fill(Path(roundedRect: range, cornerRadius: 6), with: .color(Color(uiColor: .tertiarySystemFill)))
            context.drawSymbol("target", at: CGPoint(x: range.minX + 12, y: range.midY), size: 12)
            context.stroke(Path(ellipseIn: geometry.penaltyLoop), with: .color(LabTrackStyle.line), lineWidth: 3)
            context.drawCaption("Pas de tir", at: CGPoint(x: range.midX, y: range.minY - 9), faint: true)
            context.drawCaption(
                "Pénalité", at: CGPoint(x: geometry.penaltyLoop.midX, y: range.minY - 9), faint: true)
        }

        func place(_ snapshot: LabTrackSnapshot, on geometry: Geometry) -> [LabPlacedDot] {
            let course = snapshot.course
            let onCourse = snapshot.onCourse
            func fraction(_ dot: LabTrackDot) -> Double {
                let lap = course.lap(at: dot.position.km)
                return (dot.position.km - Double(lap - 1) * course.lapKm) / course.lapKm
            }
            let rows = labStackRows(
                onCourse.map { ($0, CGFloat(fraction($0)) * geometry.length) }, spacing: spacing,
                maxRow: rowOffsets.count - 1)
            var placed = onCourse.map { dot in
                let (point, normal) = geometry.point(at: fraction(dot))
                let offset = rowOffsets[rows[dot.id] ?? 0] * spacing
                return LabPlacedDot(
                    dot: dot, point: CGPoint(x: point.x + normal.dx * offset, y: point.y + normal.dy * offset),
                    radius: radius, labelDirection: CGVector(dx: -normal.dx, dy: -normal.dy))
            }
            // The shooters of every shooting side by side on the range, by lane.
            let range = geometry.range
            let shooting = (1..<course.laps).flatMap { snapshot.onRange($0) }
            let columns = max(1, Int((range.width - 30) / spacing))
            for (index, dot) in shooting.enumerated() {
                let row = index / columns
                let column = index % columns
                placed.append(
                    LabPlacedDot(
                        dot: dot,
                        point: CGPoint(
                            x: range.minX + 30 + CGFloat(column) * spacing,
                            y: range.midY + CGFloat(row) * spacing - (shooting.count > columns ? 7 : 0)),
                        radius: radius))
            }
            // Round the penalty loop.
            let loop = geometry.penaltyLoop
            for dot in (1..<course.laps).flatMap({ snapshot.onPenaltyLoop(after: $0) }) {
                let turn = (dot.loopProgress ?? 0).truncatingRemainder(dividingBy: 1)
                let angle = .pi + 2 * .pi * turn
                placed.append(
                    LabPlacedDot(
                        dot: dot,
                        point: CGPoint(
                            x: loop.midX + loop.width / 2 * CGFloat(cos(angle)),
                            y: loop.midY + loop.height / 2 * CGFloat(sin(angle))),
                        radius: radius))
            }
            return placed
        }

        func drawAthletes(
            _ placed: [LabPlacedDot], snapshot: LabTrackSnapshot, selection: String?, on geometry: Geometry,
            in context: GraphicsContext
        ) {
            let course = snapshot.course
            let ordered = placed.sorted { !$0.dot.favorite && !$0.dot.leader && ($1.dot.favorite || $1.dot.leader) }
            for dot in ordered {
                context.drawDot(dot, selected: dot.id == selection, lap: lap(of: dot.dot, in: course))
            }
            let census = drawCensus(placed, snapshot: snapshot, on: geometry, in: context)
            // The labels inside the loop, facing their dots, clear of the range, the census and the
            // highlighted dots, tied to their dot when further in.
            let bounds = CGRect(origin: .zero, size: geometry.size).insetBy(dx: 2, dy: 2)
            // The range, the penalty loop and the census, their captions included, weigh as much as
            // four dots.
            let markers = [
                geometry.range.insetBy(dx: -2, dy: -14), geometry.penaltyLoop.insetBy(dx: -4, dy: -14), census,
            ]
            var placer = LabLabelPlacer(
                bounds: bounds,
                obstacles: LabLabelPlacer.dotFrames(placed) + Array(repeating: markers, count: 4).flatMap(\.self))
            for dot in snapshot.labelled(selection: selection) {
                guard let spot = placed.first(where: { $0.id == dot.id }) else {
                    if dot.position.state == .finished {
                        let start = geometry.startLine
                        context.drawLabel(
                            for: dot, at: CGPoint(x: start.x + 26, y: start.y + 14), anchor: .leading, in: bounds)
                    }
                    continue
                }
                // Inside the loop next to the dot, along it either way, outside, then further in.
                let inward = spot.labelDirection
                func frame(_ distance: CGFloat, toward direction: CGVector, slide: CGFloat = 0) -> CGRect {
                    let anchor = UnitPoint(
                        x: 0.5 - direction.dx / 2 - slide * direction.dy,
                        y: 0.5 - direction.dy / 2 + slide * direction.dx)
                    return context.labelFrame(
                        for: dot,
                        at: CGPoint(
                            x: spot.point.x + direction.dx * distance, y: spot.point.y + direction.dy * distance),
                        anchor: anchor, in: .infinite)
                }
                let outward = CGVector(dx: -inward.dx, dy: -inward.dy)
                let candidates =
                    [frame(radius + 4, toward: inward), frame(radius + 4, toward: inward, slide: 0.4)]
                    + [frame(radius + 4, toward: inward, slide: -0.4), frame(radius + 4, toward: outward)]
                    + [24, 40, 56, 72].flatMap { distance in
                        [0, 0.4, -0.4].map { frame(distance, toward: inward, slide: $0) }
                    }
                context.drawLabel(for: spot, in: placer.place(candidates))
            }
        }

        /// How many athletes are on each lap, as their dots show it, and who is still to start or in,
        /// in the middle of the stadium. Returns where it went.
        private func drawCensus(
            _ placed: [LabPlacedDot], snapshot: LabTrackSnapshot, on geometry: Geometry, in context: GraphicsContext
        ) -> CGRect {
            let course = snapshot.course
            let center = CGPoint(x: geometry.stadium.midX, y: geometry.stadium.midY - 12)
            let laps = (1...course.laps).map { lap in
                (lap: lap, count: placed.count { self.lap(of: $0.dot, in: course) == lap })
            }
            .filter { $0.count > 0 }
            let itemWidth: CGFloat = 46
            let start = center.x - CGFloat(laps.count) * itemWidth / 2
            for (index, item) in laps.enumerated() {
                let x = start + (CGFloat(index) + 0.5) * itemWidth
                let dot = CGPoint(x: x - 8, y: center.y)
                context.fill(
                    Path(
                        ellipseIn: CGRect(x: dot.x - radius, y: dot.y - radius, width: 2 * radius, height: 2 * radius)),
                    with: .color(LabTrackStyle.tick))
                context.draw(
                    context.resolve(
                        Text(verbatim: "\(item.lap)")
                            .font(.system(size: radius * 1.35, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(uiColor: .systemBackground))),
                    at: dot, anchor: .center)
                context.drawCaption("\(item.count)", at: CGPoint(x: x + 2, y: center.y), anchor: .leading)
            }
            var others: [String] = []
            if !snapshot.waiting.isEmpty { others.append("\(snapshot.waiting.count) au départ") }
            if !snapshot.finished.isEmpty {
                others.append(labCount(snapshot.finished.count, "arrivé", "arrivés"))
            }
            if !others.isEmpty {
                context.drawCaption(
                    others.joined(separator: " · "), at: CGPoint(x: center.x, y: center.y + 18))
            }
            return CGRect(x: center.x - 70, y: center.y - 10, width: 140, height: others.isEmpty ? 20 : 38)
        }

        /// The lap a dot is on: the one it ends at the range and on the penalty loop.
        private func lap(of dot: LabTrackDot, in course: LabCourse) -> Int {
            switch dot.position.state {
            case .range(let number): number
            case .penaltyLoop: dot.athlete.shootings.count
            default: course.lap(at: dot.position.km)
            }
        }
    }
#endif
