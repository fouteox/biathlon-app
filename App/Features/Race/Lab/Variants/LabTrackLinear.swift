#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// The whole race on one bar, from the start to the finish: each dot at its km, stacked above the
    /// bar where they would overlap, each range a marker at the end of its lap with its shooters
    /// beneath and its penalty loop beside.
    struct LabLinearTrack: LabTrackDrawing {
        struct Geometry {
            let course: LabTrackCourse
            let left: CGFloat
            let right: CGFloat
            let width: CGFloat
            /// Where the bar is, the dots stacked above it, the markers below.
            let barY: CGFloat

            func x(_ km: Double) -> CGFloat {
                left + (right - left) * CGFloat(km / course.course.totalKm)
            }

            /// The penalty loop after shooting `number`, beside its range.
            func penaltyLoop(_ number: Int) -> CGRect {
                CGRect(x: x(course.course.rangeKm(number)) + 10, y: barY + 10, width: 20, height: 12)
            }
        }

        let height: CGFloat = 146
        let showsLap = false
        private let radius: CGFloat = 4
        private let rowSpacing: CGFloat = 9

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry {
            Geometry(course: course, left: 6, right: size.width - 6, width: size.width, barY: 100)
        }

        func drawCourse(on geometry: Geometry, in context: GraphicsContext) {
            let course = geometry.course.course
            let barY = geometry.barY
            func line(_ x: CGFloat, from top: CGFloat, to bottom: CGFloat, width: CGFloat = 1) {
                var path = Path()
                path.move(to: CGPoint(x: x, y: top))
                path.addLine(to: CGPoint(x: x, y: bottom))
                context.stroke(path, with: .color(LabTrackStyle.tick), lineWidth: width)
            }
            var bar = Path()
            bar.move(to: CGPoint(x: geometry.left, y: barY))
            bar.addLine(to: CGPoint(x: geometry.right, y: barY))
            context.stroke(bar, with: .color(LabTrackStyle.line), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            // A tick at each km, a notch through the bar at each split.
            for km in 1..<Int(course.totalKm.rounded()) {
                line(geometry.x(Double(km)), from: barY + 3, to: barY + 6)
            }
            for split in geometry.course.splits {
                line(geometry.x(split), from: barY - 4, to: barY + 4, width: 1.5)
            }
            // Each lap named, each range at its end with its penalty loop.
            for lap in 1...course.laps {
                let middle = geometry.x((Double(lap) - 0.5) * course.lapKm)
                context.drawCaption("Tour \(lap)", at: CGPoint(x: middle, y: barY + 16), faint: true)
            }
            for number in 1..<course.laps {
                let x = geometry.x(course.rangeKm(number))
                line(x, from: barY - 7, to: barY + 7, width: 2)
                context.drawSymbol("target", at: CGPoint(x: x, y: barY + 16), size: 11)
                context.stroke(
                    Path(ellipseIn: geometry.penaltyLoop(number)), with: .color(LabTrackStyle.line), lineWidth: 2)
            }
            line(geometry.left, from: barY - 7, to: barY + 7, width: 2)
            context.drawSymbol("flag.checkered", at: CGPoint(x: geometry.right - 5, y: barY + 16), size: 11)
        }

        func place(_ snapshot: LabTrackSnapshot, on geometry: Geometry) -> [LabPlacedDot] {
            let course = snapshot.course
            let onCourse = snapshot.onCourse
            let rows = labStackRows(
                onCourse.map { ($0, geometry.x($0.position.km)) }, spacing: rowSpacing, maxRow: 7,
                highlightedOnTop: true)
            var placed = onCourse.map { dot in
                LabPlacedDot(
                    dot: dot,
                    point: CGPoint(
                        x: geometry.x(dot.position.km), y: geometry.barY - CGFloat(rows[dot.id] ?? 0) * rowSpacing),
                    radius: radius)
            }
            for number in 1..<course.laps {
                // The shooters in a row beneath the range's marker, by lane.
                let shooting = snapshot.onRange(number)
                let x = geometry.x(course.rangeKm(number))
                for (index, dot) in shooting.enumerated() {
                    let row = index / 4
                    let inRow = min(4, shooting.count - row * 4)
                    let column = CGFloat(index % 4) - CGFloat(inRow - 1) / 2
                    placed.append(
                        LabPlacedDot(
                            dot: dot,
                            point: CGPoint(
                                x: x + column * rowSpacing, y: geometry.barY + 32 + CGFloat(row) * rowSpacing),
                            radius: radius))
                }
                // Around the penalty loop, from where it leaves the course.
                let loop = geometry.penaltyLoop(number)
                for dot in snapshot.onPenaltyLoop(after: number) {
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
            let barY = geometry.barY
            // The others first, then the favorites and the leader over them.
            let ordered = placed.sorted { !$0.dot.favorite && !$0.dot.leader && ($1.dot.favorite || $1.dot.leader) }
            for dot in ordered {
                context.drawDot(dot, selected: dot.id == selection)
            }
            for number in 1..<course.laps {
                let count = snapshot.onRange(number).count
                if count > 0 {
                    let x = geometry.x(course.rangeKm(number))
                    context.drawCaption("\(count)", at: CGPoint(x: x - 9, y: barY + 16), anchor: .trailing)
                }
            }
            let waiting = snapshot.waiting.count
            if waiting > 0 {
                context.drawCaption(
                    "\(waiting) au départ", at: CGPoint(x: geometry.left, y: barY + 34), anchor: .leading)
            }
            let finished = snapshot.finished
            if !finished.isEmpty {
                context.drawCaption(
                    labCount(finished.count, "arrivé", "arrivés"), at: CGPoint(x: geometry.right, y: barY + 34),
                    anchor: .trailing)
            }
            drawLabels(placed, snapshot: snapshot, selection: selection, on: geometry, in: context)
        }

        /// The leader's, the favorites' and the selected athlete's names over their stacks, or over
        /// the finish once there.
        private func drawLabels(
            _ placed: [LabPlacedDot], snapshot: LabTrackSnapshot, selection: String?, on geometry: Geometry,
            in context: GraphicsContext
        ) {
            let labelled = snapshot.labelled(selection: selection).compactMap { dot -> LabPlacedDot? in
                if let spot = placed.first(where: { $0.id == dot.id }) { return spot }
                guard dot.position.state == .finished else { return nil }
                return LabPlacedDot(dot: dot, point: CGPoint(x: geometry.right - 5, y: geometry.barY), radius: 3)
            }
            // The shooters and the penalty loop's athletes have theirs over the bar's stack too.
            context.drawStackedLabels(
                for: labelled, among: placed, in: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.barY - 6)
            ) { _ in -.infinity...geometry.barY + 1 }
        }
    }
#endif
