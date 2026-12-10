#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Finitions » tracks: the laps' lines folded to those the race is on, and the whole race on
    // one short line, for a card or a bar that never changes height.

    // MARK: - Folded laps

    /// `LabFluidTrack` drawing only the laps the race is on, three at most: a mass start's five laps
    /// take the height of a sprint's three, the lines named after the laps they stand for. Those still
    /// on an earlier lap are counted top left.
    struct LabFoldedTrack: LabTrackDrawing {
        let course: LabCourse
        /// The laps drawn, a line each.
        let window: ClosedRange<Int>
        let showsLap = false

        /// The most lines the card draws.
        static let lines = 3

        var radius: CGFloat { course.isRelay ? 5.5 : 4.5 }
        var spacing: CGFloat { radius * 2 + 1 }
        // As far apart as the whole race's lines would be: a stack reads the same.
        private var gap: CGFloat { course.isRelay ? 60 : course.laps > 3 ? 40 : 52 }
        private let top: CGFloat = 54
        var height: CGFloat { top + gap * CGFloat(window.count - 1) + 24 }
        private var maxRow: Int { max(1, Int((gap - 2 * spacing) / spacing)) }

        /// The laps to draw at `snapshot`: the three ending at the front of the race, from the first.
        static func window(for snapshot: LabTrackSnapshot) -> ClosedRange<Int> {
            let course = snapshot.course
            let count = min(course.laps, lines)
            guard course.laps > count else { return 1...course.laps }
            let laps = snapshot.dots.compactMap { dot -> Int? in
                switch dot.position.state {
                case .course: course.lap(at: dot.position.km)
                case .range(let number): number
                case .penaltyLoop: dot.athlete.shootings.count
                case .finished: course.isRelay ? nil : course.laps
                default: nil
                }
            }
            let front = laps.max() ?? 1
            let lower = min(max(1, front - count + 1), course.laps - count + 1)
            return lower...(lower + count - 1)
        }

        struct Geometry {
            let course: LabTrackCourse
            let window: ClosedRange<Int>
            let size: CGSize
            let left: CGFloat
            let right: CGFloat
            let top: CGFloat
            let gap: CGFloat

            func x(inLap km: Double) -> CGFloat {
                left + (right - left) * CGFloat(km / course.course.lapKm)
            }

            var baselines: [CGFloat] { window.map(baseline) }

            func baseline(_ lap: Int) -> CGFloat {
                top + CGFloat(min(max(lap, window.lowerBound), window.upperBound) - window.lowerBound) * gap
            }

            func range(_ number: Int) -> CGPoint {
                CGPoint(x: right + 12, y: baseline(number))
            }

            func penaltyLoop(_ number: Int) -> CGRect {
                CGRect(x: right + 26, y: baseline(number) + 6, width: 24, height: 12)
            }
        }

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry {
            Geometry(
                course: course, window: window, size: size, left: 50, right: size.width - 66, top: top, gap: gap)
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
            for lap in window {
                let y = geometry.baseline(lap)
                context.drawCaption("Tour \(lap)", at: CGPoint(x: 0, y: y), anchor: .leading)
                var path = Path()
                path.move(to: CGPoint(x: geometry.left, y: y))
                path.addLine(to: CGPoint(x: geometry.right, y: y))
                context.stroke(
                    path, with: .color(LabTrackStyle.line), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                for km in 1..<Int(course.lapKm.rounded(.up)) where Double(km) < course.lapKm {
                    line(geometry.x(inLap: Double(km)), from: y + 3, to: y + 6)
                }
                for split in lapSplits where split > 0.01 {
                    line(geometry.x(inLap: split), from: y - 4, to: y + 4, width: 1.5)
                }
                line(geometry.right, from: y - 7, to: y + 7, width: 2)
                if lap < course.laps {
                    context.drawSymbol("target", at: geometry.range(lap), size: 11)
                    if !course.penaltyMinute {
                        context.stroke(
                            Path(ellipseIn: geometry.penaltyLoop(lap)), with: .color(LabTrackStyle.line), lineWidth: 2)
                    }
                } else if !course.isRelay {
                    context.drawSymbol("flag.checkered", at: geometry.range(lap), size: 11)
                }
            }
            let last = geometry.baseline(window.upperBound)
            for km in 1..<Int(course.lapKm.rounded(.up)) where Double(km) < course.lapKm {
                context.drawCaption(
                    "\(km) km", at: CGPoint(x: geometry.x(inLap: Double(km)), y: last + 14), faint: true)
            }
        }

        /// A block of dots past a marker, by column of `rows`, tighter when there are many.
        private func block(_ dots: [LabTrackDot], at marker: CGPoint, room: CGFloat) -> [LabPlacedDot] {
            let crowded = dots.count > 9
            let rows = crowded ? 4 : 3
            let size: CGFloat = crowded ? 3.2 : radius
            let step = crowded ? size * 2 + 0.6 : spacing
            let columns = max(1, Int(room / step))
            return dots.enumerated().map { index, dot in
                let column = min(index / rows, columns - 1)
                return LabPlacedDot(
                    dot: dot,
                    point: CGPoint(
                        x: marker.x + 14 + CGFloat(column) * step, y: marker.y - CGFloat(index % rows) * step),
                    radius: size)
            }
        }

        func place(_ snapshot: LabTrackSnapshot, on geometry: Geometry) -> [LabPlacedDot] {
            let course = snapshot.course
            let room = geometry.size.width - geometry.right - 26
            var placed: [LabPlacedDot] = []
            for lap in window {
                let onLap = snapshot.onCourse.filter { course.lap(at: $0.position.km) == lap }
                func x(_ dot: LabTrackDot) -> CGFloat {
                    geometry.x(inLap: dot.position.km - Double(lap - 1) * course.lapKm)
                }
                let rows = labStackRows(
                    onLap.map { ($0, x($0)) }, spacing: spacing, maxRow: maxRow, highlightedOnTop: true)
                let y = geometry.baseline(lap)
                placed += onLap.map { dot in
                    LabPlacedDot(
                        dot: dot, point: CGPoint(x: x(dot), y: y - CGFloat(rows[dot.id] ?? 0) * spacing),
                        radius: radius)
                }
                guard lap < course.laps else {
                    placed += block(snapshot.tagging, at: geometry.range(lap), room: room)
                    continue
                }
                placed += block(snapshot.onRange(lap), at: geometry.range(lap), room: room)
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

        /// Those on a lap before the first line, on its course, range or penalty loop.
        private func behind(in snapshot: LabTrackSnapshot) -> Int {
            let course = snapshot.course
            return snapshot.dots.count { dot in
                switch dot.position.state {
                case .course: course.lap(at: dot.position.km) < window.lowerBound
                case .range(let number): number < window.lowerBound
                case .penaltyLoop: dot.athlete.shootings.count < window.lowerBound
                default: false
                }
            }
        }

        func drawAthletes(
            _ placed: [LabPlacedDot], snapshot: LabTrackSnapshot, selection: String?, on geometry: Geometry,
            in context: GraphicsContext
        ) {
            let course = snapshot.course
            let ordered = placed.sorted { !$0.dot.favorite && !$0.dot.leader && ($1.dot.favorite || $1.dot.leader) }
            for dot in ordered {
                context.drawFluidDot(
                    dot, selected: dot.id == selection, leg: course.isRelay ? dot.dot.position.leg : nil)
            }
            for lap in window where lap < course.laps {
                let count = snapshot.onRange(lap).count
                if count > 0 {
                    let range = geometry.range(lap)
                    context.drawCaption("\(count)", at: CGPoint(x: range.x, y: range.y + 13))
                }
            }
            let end = geometry.range(course.laps)
            if course.isRelay, window.contains(course.laps) {
                let last = snapshot.dots.contains { $0.position.leg == course.legs && $0.position.state != .waiting }
                context.drawSymbol(last ? "flag.checkered" : "arrow.left.arrow.right", at: end, size: 11)
            }
            // Who waits top right, who is still on an earlier lap top left.
            let waiting = snapshot.waiting.count
            let waitingFrame = CGRect(x: geometry.size.width - 120, y: 0, width: 120, height: 16)
            if waiting > 0 {
                context.drawCaption(
                    course.isRelay ? "\(waiting) en attente" : "\(waiting) au départ",
                    at: CGPoint(x: waitingFrame.maxX, y: waitingFrame.midY), anchor: .trailing, faint: true)
            }
            let behind = behind(in: snapshot)
            let behindFrame = CGRect(x: 0, y: 0, width: 150, height: 16)
            if behind > 0 {
                let earlier = window.lowerBound - 1
                let laps =
                    earlier == 1 ? "au tour 1" : earlier == 2 ? "aux tours 1 et 2" : "aux tours 1 à \(earlier)"
                context.drawCaption(
                    "\(behind) \(laps)", at: CGPoint(x: 0, y: behindFrame.midY), anchor: .leading, faint: true)
            }
            let arrived = snapshot.arrived.count
            if arrived > 0, window.contains(course.laps) {
                context.drawCaption(
                    course.isRelay ? labCount(arrived, "arrivée", "arrivées") : labCount(arrived, "arrivé", "arrivés"),
                    at: CGPoint(x: end.x + 12, y: end.y + 14))
            }
            let labelled = snapshot.labelled(selection: selection).compactMap { dot -> LabPlacedDot? in
                if let spot = placed.first(where: { $0.id == dot.id }) { return spot }
                guard dot.position.state == .finished, window.contains(course.laps),
                    !course.isRelay || dot.position.leg == course.legs
                else { return nil }
                return LabPlacedDot(dot: dot, point: end, radius: 6)
            }
            let last = geometry.baseline(window.upperBound)
            let markers =
                window.flatMap { lap in
                    let range = geometry.range(lap)
                    return [
                        CGRect(x: range.x - 8, y: range.y - 8, width: 16, height: 30), geometry.penaltyLoop(lap),
                    ]
                }
                + (1..<Int(course.lapKm.rounded(.up))).map { km in
                    CGRect(x: geometry.x(inLap: Double(km)) - 18, y: last + 7, width: 36, height: 14)
                } + (waiting > 0 ? [waitingFrame] : []) + (behind > 0 ? [behindFrame] : [])
            let baselines = geometry.baselines
            func baseline(of spot: LabPlacedDot) -> CGFloat {
                baselines.first { spot.point.y <= $0 + spacing * 2 } ?? spot.point.y
            }
            context.drawStackedLabels(
                for: labelled, among: placed, avoiding: markers,
                in: CGRect(origin: .zero, size: geometry.size).insetBy(dx: 0, dy: 1)
            ) { spot in
                baseline(of: spot) - geometry.gap + radius + 2...baseline(of: spot) + spacing * 2
            } below: { spot in
                spot.point.x <= geometry.right ? baseline(of: spot) + 7 : nil
            }
        }
    }

    // MARK: - The whole race on one short line

    /// The race from the start to the finish on one short bar, for a bar pinned over the list or a
    /// card folded away: the dots stacked two high at most, each range a mark beneath the bar with
    /// how many shoot there, the leader's and the favorites' names above. Where more ski together than
    /// three rows can show apart, a pack: a capsule as long as the group with its count, the leader,
    /// the favorites and the athlete tapped still dots on it.
    struct LabMiniTrack: LabTrackDrawing {
        struct Geometry {
            let course: LabTrackCourse
            let left: CGFloat
            let right: CGFloat
            let width: CGFloat
            let barY: CGFloat

            func x(_ km: Double) -> CGFloat {
                left + (right - left) * CGFloat(km / course.course.totalKm)
            }
        }

        let height: CGFloat = 76
        let showsLap = false
        private let radius: CGFloat = 3.5
        private let rowSpacing: CGFloat = 7.5
        /// What the track drew the frames before, so that a label or a pack changes only once clearly
        /// better or clearly over, a pack coming and going in a fade; without, each frame afresh.
        var memory: LabMiniMemory?
        /// Whether a pack fades in and out: not under Reduce Motion, nor paused, the track then drawn
        /// once a second or not at all.
        var fades = true

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry {
            Geometry(course: course, left: 6, right: size.width - 14, width: size.width, barY: 54)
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
            context.stroke(bar, with: .color(LabTrackStyle.line), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            line(geometry.left, from: barY - 5, to: barY + 5, width: 2)
            for number in 1..<course.laps {
                let x = geometry.x(course.rangeKm(number))
                line(x, from: barY - 5, to: barY + 5, width: 1.5)
                context.drawSymbol("target", at: CGPoint(x: x, y: barY + 13), size: 9)
            }
            context.drawSymbol(
                course.isRelay ? "arrow.left.arrow.right" : "flag.checkered",
                at: CGPoint(x: geometry.right, y: barY + 13),
                size: 9)
        }

        func place(_ snapshot: LabTrackSnapshot, on geometry: Geometry) -> [LabPlacedDot] {
            let course = snapshot.course
            // On the bar where they are; the shooters and the penalty loop's at their range.
            let racing = snapshot.dots.compactMap { dot -> (LabTrackDot, CGFloat)? in
                switch dot.position.state {
                case .course: (dot, geometry.x(dot.position.km))
                case .range(let number): (dot, geometry.x(course.rangeKm(number)))
                case .penaltyLoop: (dot, geometry.x(course.rangeKm(dot.athlete.shootings.count)) + 4)
                default: nil
                }
            }
            let rows = labStackRows(
                racing.map { ($0.0, $0.1) }, spacing: rowSpacing, maxRow: 2, highlightedOnTop: true)
            return racing.map { dot, x in
                LabPlacedDot(
                    dot: dot, point: CGPoint(x: x, y: geometry.barY - CGFloat(rows[dot.id] ?? 0) * rowSpacing),
                    radius: radius)
            }
        }

        func drawAthletes(
            _ placed: [LabPlacedDot], snapshot: LabTrackSnapshot, selection: String?, on geometry: Geometry,
            in context: GraphicsContext
        ) {
            let course = snapshot.course
            let packs = packs(of: placed, selection: selection, previous: memory?.packs.map(\.members) ?? [])
            let packed = Set(packs.flatMap(\.hidden))
            // Each pack's capsule and its dots in a fade: the capsule comes as its dots go, and back.
            let shown = memory?.show(packs, at: .now, fades: fades) ?? packs.map { LabMiniMemory.Shown(pack: $0) }
            var dotOpacity: [String: Double] = [:]
            for capsule in shown where capsule.opacity < 1 {
                for id in capsule.pack.hidden { dotOpacity[id] = 1 - capsule.opacity }
            }
            for capsule in shown {
                var faded = context
                faded.opacity = capsule.opacity
                draw(capsule.pack, on: geometry, in: faded)
            }
            let ordered = placed.filter { !packed.contains($0.id) || dotOpacity[$0.id] != nil }
                .sorted { !$0.dot.favorite && !$0.dot.leader && ($1.dot.favorite || $1.dot.leader) }
            for dot in ordered {
                var faded = context
                faded.opacity = dotOpacity[dot.id] ?? 1
                faded.drawFluidDot(dot, selected: dot.id == selection, leg: nil)
            }
            for number in 1..<course.laps {
                let count = snapshot.onRange(number).count
                if count > 0 {
                    let x = geometry.x(course.rangeKm(number))
                    context.drawCaption("\(count)", at: CGPoint(x: x + 8, y: geometry.barY + 13), anchor: .leading)
                }
            }
            let labelled = snapshot.labelled(selection: selection).compactMap { dot in
                placed.first { $0.id == dot.id }
            }
            var frames: [(LabPlacedDot, CGRect)] = []
            context.drawStackedLabels(
                for: labelled, among: placed,
                in: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.barY - 2 * rowSpacing - 2),
                untangled: true, memory: memory?.labels
            ) { _ in
                -.infinity...geometry.barY + 1
            } report: { spot, frame in
                frames.append((spot, frame))
            }
            LabMiniProbe.report(
                labels: frames, placed: placed.filter { !packed.contains($0.id) }, packs: packs, radius: radius)
        }

        /// Dots that ski together, more than three rows can show apart.
        struct Pack {
            let minX: CGFloat
            let maxX: CGFloat
            let count: Int
            /// Those drawn as the capsule, all but the leader, the favorites and the athlete tapped.
            let hidden: [String]
            /// Every dot of the group, by id: what tells it from one frame to the next.
            var members: Set<String> = []
        }

        /// The runs of dots each less than a dot from the next, when there are more of them than the
        /// rows hold, every place a dot's width apart holding three, and enough of them to call a pack:
        /// four or five at the range stay dots. A group that was a pack the frame before, in
        /// `previous`, stays one until clearly no longer: its dots up to half as far again apart, five
        /// of them, more than twice what the rows hold. A pack then never comes and goes as a dot
        /// creeps along its edge.
        func packs(of placed: [LabPlacedDot], selection: String?, previous: [Set<String>] = []) -> [Pack] {
            let sorted = placed.sorted { $0.point.x < $1.point.x }
            func runs(apart gap: CGFloat) -> [[LabPlacedDot]] {
                var runs: [[LabPlacedDot]] = []
                for dot in sorted {
                    if let last = runs.last?.last, dot.point.x - last.point.x <= gap {
                        runs[runs.count - 1].append(dot)
                    } else {
                        runs.append([dot])
                    }
                }
                return runs
            }
            func pack(_ run: [LabPlacedDot], least: Int, perPlace: Int) -> Pack? {
                guard let first = run.first, let last = run.last else { return nil }
                let places = Int((last.point.x - first.point.x) / rowSpacing) + 1
                guard run.count >= least, run.count > perPlace * places else { return nil }
                let hidden = run.filter { !$0.dot.leader && !$0.dot.favorite && $0.id != selection }.map(\.id)
                return Pack(
                    minX: first.point.x, maxX: last.point.x, count: run.count, hidden: hidden,
                    members: Set(run.map(\.id)))
            }
            var packs: [Pack] = []
            var taken = Set<String>()
            if !previous.isEmpty {
                for run in runs(apart: rowSpacing * 1.5) {
                    // Half its dots at least were a pack together.
                    let ids = Set(run.map(\.id))
                    guard previous.contains(where: { 2 * $0.intersection(ids).count >= $0.count }),
                        let kept = pack(run, least: 5, perPlace: 2)
                    else { continue }
                    packs.append(kept)
                    taken.formUnion(ids)
                }
            }
            for run in runs(apart: rowSpacing) where !run.contains(where: { taken.contains($0.id) }) {
                if let new = pack(run, least: 6, perPlace: 3) { packs.append(new) }
            }
            return packs.sorted { $0.minX < $1.minX }
        }

        /// A pack: a capsule three rows high along the group, its count in it, low enough that the
        /// dots on its top row leave it legible.
        private func draw(_ pack: Pack, on geometry: Geometry, in context: GraphicsContext) {
            let count = context.resolve(
                Text(verbatim: "\(pack.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LabTrackStyle.text))
            let height = 2 * rowSpacing + 2 * radius
            let width = max(
                pack.maxX - pack.minX + 2 * radius, count.measure(in: CGSize(width: 60, height: 20)).width + 10)
            let midX = min(max((pack.minX + pack.maxX) / 2, width / 2), geometry.width - width / 2)
            let frame = CGRect(x: midX - width / 2, y: geometry.barY + radius - height, width: width, height: height)
            let capsule = Path(roundedRect: frame, cornerRadius: radius + 1)
            context.fill(capsule, with: .color(LabTrackStyle.card))
            context.fill(capsule, with: .color(Color(uiColor: .systemGray).opacity(0.22)))
            context.stroke(capsule, with: .color(Color(uiColor: .systemGray).opacity(0.8)), lineWidth: 1.2)
            context.draw(count, at: CGPoint(x: midX, y: geometry.barY - 4.5), anchor: .center)
        }
    }

    /// What `LabMiniTrack` drew the frames before: where its labels went, and its packs, each with
    /// when it came or left, to fade it in or out.
    final class LabMiniMemory {
        /// A pack as drawn: its capsule's opacity, its dots' the rest.
        struct Shown {
            var pack: LabMiniTrack.Pack
            var opacity = 1.0
        }

        /// How long a pack takes to come or go, in seconds.
        static let fade: TimeInterval = 0.3
        /// `--lab-mini-afresh`: the one-line track placed afresh at each frame, as before it kept
        /// anything, to measure against.
        static let afresh = ProcessInfo.processInfo.arguments.contains("--lab-mini-afresh")

        let labels = LabLabelMemory()
        /// The packs drawn the frame before, those still fading out included.
        private(set) var packs: [LabMiniTrack.Pack] = []
        private var shown: [(pack: LabMiniTrack.Pack, came: Date, left: Date?)] = []

        /// `packs` as they show at `now`: a new one fading in, one over fading out where it last was.
        func show(_ packs: [LabMiniTrack.Pack], at now: Date, fades: Bool) -> [Shown] {
            let fade = fades ? Self.fade : 0
            var next: [(pack: LabMiniTrack.Pack, came: Date, left: Date?)] = []
            var matched = Set<Int>()
            for pack in packs {
                // The same pack as one drawn before, if they share most of their dots.
                let before = shown.indices.filter { !matched.contains($0) }.max { first, second in
                    shown[first].pack.members.intersection(pack.members).count
                        < shown[second].pack.members.intersection(pack.members).count
                }
                if let before, 2 * shown[before].pack.members.intersection(pack.members).count >= pack.members.count {
                    matched.insert(before)
                    // Back before it had faded out: on from where its fade had got to.
                    let came =
                        shown[before].left.map { left in
                            let gone = min(1, now.timeIntervalSince(left) / max(fade, 0.001))
                            return now - fade * (1 - gone)
                        } ?? shown[before].came
                    next.append((pack, came, nil))
                } else {
                    next.append((pack, now, nil))
                }
            }
            for index in shown.indices where !matched.contains(index) {
                let left = shown[index].left ?? now
                if now.timeIntervalSince(left) < fade { next.append((shown[index].pack, shown[index].came, left)) }
            }
            shown = next
            self.packs = packs
            return next.map { entry in
                let opacity: Double
                if fade == 0 {
                    opacity = 1
                } else if let left = entry.left {
                    // From where its fade in had got to, down.
                    let reached = min(1, left.timeIntervalSince(entry.came) / fade)
                    opacity = reached * max(0, 1 - now.timeIntervalSince(left) / fade)
                } else {
                    opacity = min(1, max(0, now.timeIntervalSince(entry.came) / fade))
                }
                return Shown(pack: entry.pack, opacity: opacity)
            }
        }
    }

    /// `--lab-measure`: what the one-line track hides, once a second of the race. `LABMINI t=<s>
    /// labels=<n> overlap=<label pairs that overlap> tie=<ties across another label> covered=<leader's
    /// or favorites' dots under a label> hidden=<dots drawn whose centre another dot covers>/<dots
    /// drawn> packs=<each pack's count> jumps=<labels that moved round their dot since the second
    /// before> rows=<of those, the ones that only rose or fell> pops=<packs that came or went since
    /// the second before>`.
    @MainActor enum LabMiniProbe {
        private static var second = -1
        /// Each label's place from its dot at the second before.
        private static var offsets: [String: CGPoint] = [:]
        /// The dots of each pack at the second before.
        private static var lastPacks: [Set<String>] = []

        static func report(
            labels: [(LabPlacedDot, CGRect)], placed: [LabPlacedDot], packs: [LabMiniTrack.Pack], radius: CGFloat
        ) {
            guard LabShiftProbe.enabled else { return }
            let now = Int(LabShiftProbe.shared.raceSeconds())
            guard now != second else { return }
            second = now
            var overlap = 0
            var tie = 0
            for (index, label) in labels.enumerated() {
                for other in labels[(index + 1)...] where label.1.insetBy(dx: 1, dy: 1).intersects(other.1) {
                    overlap += 1
                }
                guard let line = LabLabelPlacer.tie(from: label.0, to: label.1) else { continue }
                tie += labels.count { $0.0.id != label.0.id && LabLabelPlacer.segment(line, crosses: $0.1) }
            }
            let covered = placed.count { dot in
                (dot.dot.leader || dot.dot.favorite)
                    && labels.contains { $0.1.insetBy(dx: 1, dy: 1).contains(dot.point) }
            }
            // Drawn in that order, the leader's and the favorites' last: a dot whose centre one drawn
            // after it covers is lost in the pile.
            let ordered = placed.sorted {
                !$0.dot.favorite && !$0.dot.leader && ($1.dot.favorite || $1.dot.leader)
            }
            // A label that changed sides or rows since the second before: its place from its dot moved
            // by more than the dots move in a second.
            let current = Dictionary(
                labels.map { ($0.0.id, CGPoint(x: $0.1.minX - $0.0.point.x, y: $0.1.minY - $0.0.point.y)) },
                uniquingKeysWith: { first, _ in first })
            let jumps = current.count { id, offset in
                offsets[id].map { abs($0.x - offset.x) > 6 || abs($0.y - offset.y) > 6 } ?? false
            }
            // Of those, the ones that only rose or fell a row, on the same side.
            let rows = current.count { id, offset in
                offsets[id].map { abs($0.x - offset.x) <= 6 && abs($0.y - offset.y) > 6 } ?? false
            }
            offsets = current
            // The packs that came or went since the second before: one now that shares less than half
            // its dots with any then, and the other way round.
            func unmatched(_ these: [Set<String>], in those: [Set<String>]) -> Int {
                these.count { pack in !those.contains { 2 * $0.intersection(pack).count >= pack.count } }
            }
            let members = packs.map(\.members)
            let pops = unmatched(members, in: lastPacks) + unmatched(lastPacks, in: members)
            lastPacks = members
            var hidden = 0
            for (index, dot) in ordered.enumerated()
            where ordered[(index + 1)...].contains(where: {
                hypot($0.point.x - dot.point.x, $0.point.y - dot.point.y) < radius
            }) {
                hidden += 1
            }
            print(
                "LABMINI t=\(second) labels=\(labels.count) overlap=\(overlap) tie=\(tie) covered=\(covered)"
                    + " hidden=\(hidden)/\(placed.count) packs=\(packs.map { String($0.count) }.joined(separator: ","))"
                    + " jumps=\(jumps) rows=\(rows) pops=\(pops)")
        }
    }
#endif
