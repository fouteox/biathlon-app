#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// A line per lap, one under the other, as a cycling race's situation draws its groups: each dot
    /// on the line of its lap, at its km in the lap, stacked where they would overlap; the range at
    /// the end of each lap but the last, its penalty loop beneath, the finish at the end of the last.
    struct LabLapsTrack: LabTrackDrawing {
        struct Geometry {
            let course: LabTrackCourse
            let size: CGSize
            /// Where the laps' lines begin and end.
            let left: CGFloat
            let right: CGFloat
            /// Each lap's line, from the first.
            let baselines: [CGFloat]
            /// From a lap's line to the next.
            let gap: CGFloat

            /// Where `km` into a lap is on its line.
            func x(inLap km: Double) -> CGFloat {
                left + (right - left) * CGFloat(km / course.course.lapKm)
            }

            func baseline(_ lap: Int) -> CGFloat {
                baselines[min(max(lap, 1), baselines.count) - 1]
            }

            /// Where the range of shooting `number` is, past the end of its lap's line.
            func range(_ number: Int) -> CGPoint {
                CGPoint(x: right + 12, y: baseline(number))
            }

            /// The penalty loop after shooting `number`, beside its range.
            func penaltyLoop(_ number: Int) -> CGRect {
                CGRect(x: right + 26, y: baseline(number) + 6, width: 24, height: 12)
            }
        }

        let height: CGFloat = 184
        let showsLap = false
        private let radius: CGFloat = 4.5
        private let spacing: CGFloat = 10

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry {
            let laps = course.course.laps
            let top: CGFloat = 52
            let gap = laps > 1 ? (size.height - 20 - top) / CGFloat(laps - 1) : 0
            return Geometry(
                course: course, size: size, left: 50, right: size.width - 62,
                baselines: (0..<laps).map { top + CGFloat($0) * gap }, gap: gap)
        }

        func drawCourse(on geometry: Geometry, in context: GraphicsContext) {
            let course = geometry.course.course
            func line(_ x: CGFloat, from top: CGFloat, to bottom: CGFloat, width: CGFloat = 1) {
                var path = Path()
                path.move(to: CGPoint(x: x, y: top))
                path.addLine(to: CGPoint(x: x, y: bottom))
                context.stroke(path, with: .color(LabTrackStyle.tick), lineWidth: width)
            }
            let lapSplits = Set(geometry.course.splits.map { $0.truncatingRemainder(dividingBy: course.lapKm) })
            for lap in 1...course.laps {
                let y = geometry.baseline(lap)
                context.drawCaption("Tour \(lap)", at: CGPoint(x: 0, y: y), anchor: .leading)
                var path = Path()
                path.move(to: CGPoint(x: geometry.left, y: y))
                path.addLine(to: CGPoint(x: geometry.right, y: y))
                context.stroke(
                    path, with: .color(LabTrackStyle.line), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                for km in 1..<Int(course.lapKm.rounded()) {
                    line(geometry.x(inLap: Double(km)), from: y + 3, to: y + 6)
                }
                for split in lapSplits {
                    line(geometry.x(inLap: split), from: y - 4, to: y + 4, width: 1.5)
                }
                line(geometry.right, from: y - 7, to: y + 7, width: 2)
                if lap < course.laps {
                    context.drawSymbol("target", at: geometry.range(lap), size: 11)
                    context.stroke(
                        Path(ellipseIn: geometry.penaltyLoop(lap)), with: .color(LabTrackStyle.line), lineWidth: 2)
                } else {
                    context.drawSymbol("flag.checkered", at: geometry.range(lap), size: 11)
                }
            }
            // The km of the lap, under the last line.
            let last = geometry.baseline(course.laps)
            for km in 1..<Int(course.lapKm.rounded()) {
                context.drawCaption(
                    "\(km) km", at: CGPoint(x: geometry.x(inLap: Double(km)), y: last + 14), faint: true)
            }
        }

        func place(_ snapshot: LabTrackSnapshot, on geometry: Geometry) -> [LabPlacedDot] {
            let course = snapshot.course
            var placed: [LabPlacedDot] = []
            for lap in 1...course.laps {
                let onLap = snapshot.onCourse.filter { course.lap(at: $0.position.km) == lap }
                func x(_ dot: LabTrackDot) -> CGFloat {
                    geometry.x(inLap: dot.position.km - Double(lap - 1) * course.lapKm)
                }
                let rows = labStackRows(
                    onLap.map { ($0, x($0)) }, spacing: spacing, maxRow: 4, highlightedOnTop: true)
                let y = geometry.baseline(lap)
                placed += onLap.map { dot in
                    LabPlacedDot(
                        dot: dot, point: CGPoint(x: x(dot), y: y - CGFloat(rows[dot.id] ?? 0) * spacing),
                        radius: radius)
                }
                guard lap < course.laps else { continue }
                // The shooters in a block past the range's marker, by lane, three high.
                let range = geometry.range(lap)
                for (index, dot) in snapshot.onRange(lap).enumerated() {
                    placed.append(
                        LabPlacedDot(
                            dot: dot,
                            point: CGPoint(
                                x: range.x + 14 + CGFloat(index / 3) * spacing,
                                y: range.y - CGFloat(index % 3) * spacing),
                            radius: radius))
                }
                let loop = geometry.penaltyLoop(lap)
                for dot in snapshot.onPenaltyLoop(after: lap) {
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
                context.drawDot(dot, selected: dot.id == selection)
            }
            for lap in 1..<course.laps {
                let count = snapshot.onRange(lap).count
                if count > 0 {
                    let range = geometry.range(lap)
                    context.drawCaption("\(count)", at: CGPoint(x: range.x, y: range.y + 13))
                }
            }
            let waiting = snapshot.waiting.count
            if waiting > 0 {
                context.drawCaption(
                    "\(waiting) au départ", at: CGPoint(x: 0, y: geometry.baseline(1) - 24), anchor: .leading,
                    faint: true)
            }
            let finished = snapshot.finished.count
            if finished > 0 {
                let finish = geometry.range(course.laps)
                context.drawCaption(
                    labCount(finished, "arrivé", "arrivés"), at: CGPoint(x: finish.x + 12, y: finish.y + 14))
            }
            // Each label over its dot's stack on its lap's line, or over the finish.
            let labelled = snapshot.labelled(selection: selection).compactMap { dot -> LabPlacedDot? in
                if let spot = placed.first(where: { $0.id == dot.id }) { return spot }
                guard dot.position.state == .finished else { return nil }
                return LabPlacedDot(dot: dot, point: geometry.range(course.laps), radius: 6)
            }
            // Clear of the ranges, their counts and penalty loops, the finish, and the km under the
            // last line.
            let last = geometry.baseline(course.laps)
            let markers =
                (1...course.laps).flatMap { lap in
                    let range = geometry.range(lap)
                    return [
                        CGRect(x: range.x - 8, y: range.y - 8, width: 16, height: 30), geometry.penaltyLoop(lap),
                    ]
                }
                + (1..<Int(course.lapKm.rounded())).map { km in
                    CGRect(x: geometry.x(inLap: Double(km)) - 18, y: last + 7, width: 36, height: 14)
                }
            // The line a dot is on: the one it is over, or over its penalty loop.
            func baseline(of spot: LabPlacedDot) -> CGFloat {
                geometry.baselines.first { spot.point.y <= $0 + spacing * 2 } ?? spot.point.y
            }
            context.drawStackedLabels(
                for: labelled, among: placed, avoiding: markers,
                in: CGRect(origin: .zero, size: geometry.size).insetBy(dx: 0, dy: 1)
            ) { spot in
                // The dots of its lap's line: from the line, and its penalty loop beneath, up.
                baseline(of: spot) - geometry.gap + radius + 2...baseline(of: spot) + spacing * 2
            } below: { spot in
                // Under the line's ticks, unless the dot is at the range.
                spot.point.x <= geometry.right ? baseline(of: spot) + 7 : nil
            }
        }
    }
#endif
