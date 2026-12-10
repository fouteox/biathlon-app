#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Piste fluide » mockups: the laps' lines of `LabTours`, for every format, each placing a
    // dot between two timing points another way (`LabEstimation`). `--lab-truth` draws where the
    // sample says each athlete really is, a faint ring tied to their dot, to see each way's error.

    /// Today's estimate: the athlete's average pace since the set-off, stopped before the next point.
    struct LabFluideAllure: View {
        var body: some View {
            LabFluidScreen(estimation: .pace)
        }
    }

    /// The field's time on each stretch, scaled by the athlete's pace; each correction blended in.
    struct LabFluidePeloton: View {
        var body: some View {
            LabFluidScreen(estimation: .field)
        }
    }

    /// As the field's, slowing before a point the athlete isn't timed at yet, overdue dots dashed.
    struct LabFluideApproche: View {
        var body: some View {
            LabFluidScreen(estimation: .approach)
        }
    }

    /// In a replay, from each passing to the next, which the finished race knows.
    struct LabFluideReplay: View {
        var body: some View {
            LabFluidScreen(estimation: .replay)
        }
    }

    /// A mockup's screen: the race, the track, then the standings at the last point anyone passed.
    struct LabFluidScreen: View {
        let estimation: LabEstimation
        @Environment(LabModel.self) private var model

        var body: some View {
            List {
                Section {
                    LabRaceHeader(state: estimation == .replay ? "Replay" : "En direct")
                }
                LabFluidSection(estimation: estimation, drawing: LabFluidTrack(course: model.course))
                LabTrackStandings()
            }
        }
    }

    // MARK: - Snapshot

    extension LabTrackSnapshot {
        init(date: Date, course: LabCourse, dots: [LabTrackDot]) {
            self.date = date
            self.course = course
            self.dots = dots
        }

        /// The race at `date` as `estimator` places it.
        init(model: LabModel, estimator: LabEstimator, at date: Date) {
            let race = model.race
            let leader = race.latestPoint.flatMap { race.standings(at: $0).first?.athlete.bib }
            let dots = race.athletes.map { athlete in
                let estimate = estimator.estimate(of: athlete, in: race, at: date)
                return LabTrackDot(
                    athlete: athlete, position: estimate.position, favorite: model.favorites.contains(athlete),
                    leader: athlete.bib == leader, timed: estimate.timed,
                    loopProgress: Self.loopProgress(
                        of: athlete, state: estimate.position.state, model: model, at: date),
                    certainty: estimate.certainty, overdue: estimate.overdue)
            }
            self.init(date: date, course: model.course, dots: dots)
        }

        /// Where the sample says each athlete really is at `date`: the faint rings of `--lab-truth`.
        init(truthOf model: LabModel, at date: Date) {
            let course = model.course
            let dots = model.race.athletes.map { athlete in
                let truth = model.run.truth(of: athlete.bib, at: date)
                let state: LabPosition.State =
                    switch truth.state {
                    case .waiting: .waiting
                    case .course: .course
                    case .range(let number): .range(number: number)
                    case .penaltyLoop: .penaltyLoop(laps: 1)
                    case .finished: .finished
                    case .out: .out
                    }
                return LabTrackDot(
                    athlete: athlete,
                    position: LabPosition(state: state, km: truth.km, estimated: false, leg: course.leg(of: athlete)),
                    favorite: false, leader: false, timed: true,
                    loopProgress: Self.loopProgress(of: athlete, state: state, model: model, at: date))
            }
            self.init(date: date, course: course, dots: dots)
        }

        /// The penalty laps run so far, from the way off the range, which the feed's range exit would tell.
        private static func loopProgress(
            of athlete: LiveRace.Athlete, state: LabPosition.State, model: LabModel, at date: Date
        ) -> Double? {
            guard case .penaltyLoop = state else { return nil }
            let exit = model.run.rangeVisit(of: athlete.bib, shooting: athlete.shootings.count)?.upperBound
            return max(0, exit.map { date.timeIntervalSince($0) } ?? 0) / LabCourse.penaltyLoopTime
        }

        /// When a relay leg tagged the next one, from the first start as a relay's times count.
        func tag(of dot: LabTrackDot) -> Date? {
            guard course.isRelay, dot.position.state == .finished, dot.position.leg < course.legs,
                let passing = dot.athlete.passings.last
            else { return nil }
            return course.start + passing.time.seconds
        }

        /// The legs that tagged the next one a moment ago, shown at the exchange.
        var tagging: [LabTrackDot] {
            dots.filter { dot in tag(of: dot).map { date.timeIntervalSince($0) < LabFluidTrack.tagShown } ?? false }
        }

        /// The athletes through: in a relay, only the last legs.
        var arrived: [LabTrackDot] {
            finished.filter { !course.isRelay || $0.position.leg == course.legs }
        }

        /// What the athlete is doing, in a phrase: "2e relayeur · Tour 2 · km 3,3 · attendu".
        func fluidDescription(_ dot: LabTrackDot, separator: String = " · ") -> String {
            var parts: [String] = course.isRelay ? ["\(labOrdinal(dot.position.leg)) relayeur"] : []
            switch dot.position.state {
            case .waiting where course.isRelay:
                parts.append("Attend le relais")
            case .course:
                let km = dot.position.km
                parts += ["Tour \(course.lap(at: km))", "km \(km.labKm)"]
                if dot.overdue {
                    parts.append("attendu au prochain pointage")
                } else {
                    parts.append(dot.timed ? "chronométré" : "estimé")
                }
            case .finished where course.isRelay && dot.position.leg < course.legs:
                parts.append("A passé le relais")
            default:
                parts.append(describe(dot, separator: separator))
            }
            return parts.joined(separator: separator)
        }

        /// The track for VoiceOver: the leader, who is on the range, the favorites, and in a relay
        /// the legs under way.
        var fluidSummary: String {
            func phrase(_ dot: LabTrackDot) -> String {
                let described = fluidDescription(dot, separator: ", ")
                return described.prefix(1).lowercased() + described.dropFirst()
            }
            var parts: [String] = []
            if let leader = dots.first(where: \.leader) {
                parts.append("En tête : \(leader.name), \(phrase(leader))")
            }
            let shooting = dots.count { if case .range = $0.position.state { true } else { false } }
            let loop = dots.count { if case .penaltyLoop = $0.position.state { true } else { false } }
            parts.append("\(shooting) au tir, \(loop) en boucle de pénalité")
            parts.append(status.joined(separator: ", "))
            for favorite in dots where favorite.favorite && !favorite.leader {
                parts.append("Favori \(favorite.name) : \(phrase(favorite))")
            }
            return parts.joined(separator: ". ")
        }

        /// The race beside the track, in short phrases: who skis, who waits, who is out.
        var status: [String] {
            var parts: [String] = []
            let skiing = dots.filter {
                switch $0.position.state {
                case .course, .range, .penaltyLoop: true
                default: false
                }
            }
            if course.isRelay {
                let legs = Dictionary(grouping: skiing, by: \.position.leg).sorted { $0.key < $1.key }
                parts += legs.map { leg, dots in
                    "\(labCount(dots.count, "équipe", "équipes")) au \(labOrdinal(leg)) relayeur"
                }
                if !waiting.isEmpty {
                    parts.append(labCount(waiting.count, "relayeur attend son tour", "relayeurs attendent leur tour"))
                }
                if !arrived.isEmpty { parts.append(labCount(arrived.count, "arrivée", "arrivées")) }
            } else {
                parts.append(labCount(skiing.count, "en course", "en course"))
                if !waiting.isEmpty { parts.append("\(waiting.count) au départ") }
                if !finished.isEmpty { parts.append(labCount(finished.count, "arrivé", "arrivés")) }
            }
            let overdue = dots.count(where: \.overdue)
            if overdue > 0 {
                parts.append(labCount(overdue, "attendu à son pointage", "attendus à leur pointage"))
            }
            // Out of the race: in a relay, a team once, by its leg under way.
            let out = dots.filter { $0.position.state == .out }
            let lapped = out.filter { $0.athlete.irm == "LAP" }
            let lappedTeams = Set(lapped.map { course.team(of: $0.athlete) }).count
            if course.isRelay, lappedTeams > 0 {
                parts.append(labCount(lappedTeams, "équipe prise d’un tour", "équipes prises d’un tour"))
            } else if !lapped.isEmpty {
                parts.append(labCount(lapped.count, "pris d’un tour", "pris d’un tour"))
            }
            let gaveUp = out.count { $0.athlete.irm == "DNF" }
            if gaveUp > 0 { parts.append(labCount(gaveUp, "abandon", "abandons")) }
            let notStarted = out.count { $0.athlete.irm == "DNS" }
            if notStarted > 0 { parts.append(labCount(notStarted, "non-partant", "non-partants")) }
            return parts
        }
    }

    /// "1er", "2e".
    func labOrdinal(_ number: Int) -> String {
        number == 1 ? "1er" : "\(number)e"
    }

    // MARK: - Section

    /// The track in a card, moving with the race, the race in a line beneath it, then the athlete tapped.
    struct LabFluidSection<Drawing: LabTrackDrawing>: View {
        let estimation: LabEstimation
        let drawing: Drawing
        /// Whether its header pauses the track: not in a replay, whose player pauses the race.
        var pausable = true
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        /// The race as it was when the reader paused the track, `nil` while it moves.
        @State private var frozen: LabTrackSnapshot?
        /// The bib of the athlete tapped; `--lab-select <bib>` taps one at launch, for a screenshot.
        @State private var selection = labLaunchArgument(after: "--lab-select")
        @State private var cache = LabTrackCache()
        @State private var estimators = LabEstimators()
        /// `--lab-truth` draws where each athlete really is.
        private let showsTruth = ProcessInfo.processInfo.arguments.contains("--lab-truth")

        var body: some View {
            let course = LabTrackCourse(model: model)
            let estimator = estimators.estimator(estimation, for: model)
            // To the second, as the standings: what VoiceOver, the line beneath and the athlete tapped tell.
            let snapshot =
                frozen ?? LabTrackSnapshot(model: model, estimator: estimator, at: model.race.updatedAt ?? .now)
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    track(course: course, estimator: estimator)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: "Piste, un point par athlète"))
                        .accessibilityValue(Text(verbatim: snapshot.fluidSummary))
                    Text(verbatim: snapshot.status.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    LabFluidLegend(
                        relay: model.course.isRelay, overdue: estimation == .approach, truth: showsTruth)
                }
                .padding(.vertical, 4)
                selected(in: snapshot)
            } header: {
                HStack {
                    Text(verbatim: "Sur la piste")
                    Spacer()
                    if pausable {
                        Button {
                            frozen =
                                frozen == nil
                                ? LabTrackSnapshot(model: model, estimator: estimator, at: raceDate(at: .now)) : nil
                        } label: {
                            if frozen == nil {
                                Label {
                                    Text(verbatim: "Pause")
                                } icon: {
                                    Image(systemName: "pause.fill")
                                }
                            } else {
                                Label {
                                    Text(verbatim: "Reprendre")
                                } icon: {
                                    Image(systemName: "play.fill")
                                }
                            }
                        }
                        .font(.subheadline)
                        .textCase(nil)
                    }
                }
            }
            .onAppear {
                // `--lab-paused` pauses the track at launch, for a screenshot.
                if ProcessInfo.processInfo.arguments.contains("--lab-paused"), frozen == nil {
                    frozen = LabTrackSnapshot(model: model, estimator: estimator, at: raceDate(at: .now))
                }
            }
        }

        private func raceDate(at real: Date) -> Date {
            let date = model.clock.raceDate(at: real)
            // Under Reduce Motion the dots step from second to second.
            return reduceMotion ? Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) : date
        }

        private func track(course: LabTrackCourse, estimator: LabEstimator) -> some View {
            ZStack {
                Canvas { context, size in
                    drawing.drawCourse(
                        on: cache.geometry(in: size, course: course, build: drawing.geometry), in: context)
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30, paused: frozen != nil)) {
                    timeline in
                    Canvas { context, size in
                        let geometry = cache.geometry(in: size, course: course, build: drawing.geometry)
                        let snapshot =
                            frozen
                            ?? LabTrackSnapshot(model: model, estimator: estimator, at: raceDate(at: timeline.date))
                        let placed = cache.glide(
                            drawing.place(snapshot, on: geometry), at: timeline.date,
                            animated: !reduceMotion && frozen == nil)
                        if showsTruth {
                            drawTruth(
                                drawing.place(LabTrackSnapshot(truthOf: model, at: snapshot.date), on: geometry),
                                against: placed, in: context)
                        }
                        drawing.drawAthletes(
                            placed, snapshot: snapshot, selection: selection, on: geometry, in: context)
                    }
                }
            }
            .frame(height: drawing.height)
            .overlay(alignment: .topLeading) {
                if let frozen {
                    Label {
                        Text(verbatim: "En pause à \(frozen.date.formatted(.dateTime.hour().minute().second()))")
                    } icon: {
                        Image(systemName: "pause.circle.fill")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            // The track's captions and names no larger than its lines leave room for: the line
            // beneath and VoiceOver tell the race at any size.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .contentShape(.rect)
            .gesture(
                SpatialTapGesture()
                    .onEnded { tap in
                        let tapped = cache.nearest(to: tap.location)?.id
                        selection = tapped == selection ? nil : tapped
                    })
        }

        /// Where each athlete really is, a faint ring, tied to their dot when it is elsewhere.
        private func drawTruth(_ truth: [LabPlacedDot], against placed: [LabPlacedDot], in context: GraphicsContext) {
            let shown = Dictionary(placed.map { ($0.id, $0.point) }) { first, _ in first }
            let ink = GraphicsContext.Shading.color(Color(uiColor: .systemRed).opacity(0.55))
            for ghost in truth {
                if let dot = shown[ghost.id], hypot(dot.x - ghost.point.x, dot.y - ghost.point.y) > 3 {
                    var tie = Path()
                    tie.move(to: ghost.point)
                    tie.addLine(to: dot)
                    context.stroke(tie, with: ink, lineWidth: 0.8)
                }
                let rect = CGRect(x: ghost.point.x - 2.5, y: ghost.point.y - 2.5, width: 5, height: 5)
                context.stroke(Path(ellipseIn: rect), with: ink, lineWidth: 1)
            }
        }

        /// The athlete tapped, as their row in the standings reads, with what they are doing.
        @ViewBuilder private func selected(in snapshot: LabTrackSnapshot) -> some View {
            if let selection, let dot = snapshot.dots.first(where: { $0.id == selection }) {
                HStack(spacing: 12) {
                    NationMark(code: dot.athlete.nation)
                    VStack(alignment: .leading, spacing: 2) {
                        RowName(name: dot.name, highlighted: dot.favorite)
                        Text(verbatim: (dot.leader ? "En tête · " : "") + snapshot.fluidDescription(dot))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if case .range = dot.position.state, let targets = dot.athlete.shootings.last?.hitTargets {
                        Targets(hits: targets)
                    }
                    Button {
                        self.selection = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "Fermer"))
                }
                .frame(minHeight: 40)
            } else {
                Label {
                    Text(verbatim: "Touchez un point pour identifier l’athlète.")
                } icon: {
                    Image(systemName: "hand.tap")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 40)
            }
        }
    }

    /// The section's estimator, made once the model is at hand and kept across frames.
    final class LabEstimators {
        private var made: LabEstimator?

        func estimator(_ estimation: LabEstimation, for model: LabModel) -> LabEstimator {
            if let made, made.method == estimation, made.course == model.course { return made }
            let estimator = LabEstimator(
                method: estimation, course: model.course,
                finished: estimation == .replay ? model.run.race(at: model.run.end) : nil)
            made = estimator
            return estimator
        }
    }

    /// What the dots mean: timed, estimated and fading, overdue; in a relay, the leg inside.
    struct LabFluidLegend: View {
        let relay: Bool
        let overdue: Bool
        let truth: Bool

        var body: some View {
            // On one line where it fits, else the marks on one and the rest beneath.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    marks
                    others
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) { marks }
                    HStack(spacing: 12) { others }
                }
                VStack(alignment: .leading, spacing: 6) {
                    marks
                    others
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(
                    verbatim: "Point plein : position chronométrée. Point clair : position estimée, plus pâle à "
                        + "mesure que l’athlète s’éloigne du dernier pointage."
                        + (overdue
                            ? " Cercle pointillé : athlète attendu à son pointage, en retard sur l’estimation." : "")
                        + (relay ? " Le chiffre dans le point : le relayeur." : "")))
        }

        @ViewBuilder private var marks: some View {
            item("Chronométré") {
                Circle().fill(Color(uiColor: .systemGray))
            }
            item("Estimé") {
                Circle().fill(Color(uiColor: .systemGray).opacity(0.35))
                    .strokeBorder(Color(uiColor: .systemGray), lineWidth: 1.2)
            }
            if overdue {
                item("Attendu") {
                    Circle()
                        .strokeBorder(
                            Color(uiColor: .systemGray), style: StrokeStyle(lineWidth: 1.2, dash: [2, 1.6]))
                }
            }
        }

        @ViewBuilder private var others: some View {
            if relay {
                item("Relayeur") {
                    Circle().fill(Color(uiColor: .systemGray))
                        .overlay {
                            Text(verbatim: "2")
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .foregroundStyle(Color(uiColor: .systemBackground))
                        }
                }
            }
            HStack(spacing: 4) {
                Image(systemName: "star.fill").foregroundStyle(.tint)
                Text(verbatim: "Favori")
            }
            if truth {
                item("Réel") {
                    Circle().strokeBorder(Color(uiColor: .systemRed).opacity(0.55), lineWidth: 1)
                }
            }
        }

        private func item(_ title: String, @ViewBuilder mark: () -> some View) -> some View {
            HStack(spacing: 4) {
                mark().frame(width: relay ? 12 : 9, height: relay ? 12 : 9)
                Text(verbatim: title)
            }
        }
    }

    // MARK: - Drawing

    /// A line per lap, one under the other, as `LabLapsTrack` draws them, for every format: the
    /// lines as far apart as the laps leave room for, the range's shooters in a grid that tightens
    /// when the whole field shoots at once, no penalty loop in an individual; in a relay, each dot
    /// with its leg inside, the legs that just tagged at the exchange.
    struct LabFluidTrack: LabTrackDrawing {
        let course: LabCourse
        let showsLap = false
        /// How long a leg that tagged stays at the exchange, in seconds.
        static let tagShown: TimeInterval = 8

        var radius: CGFloat { course.isRelay ? 5.5 : 4.5 }
        var spacing: CGFloat { radius * 2 + 1 }
        private var gap: CGFloat { course.isRelay ? 60 : course.laps > 3 ? 40 : 52 }
        private let top: CGFloat = 54
        var height: CGFloat { top + gap * CGFloat(course.laps - 1) + 24 }
        /// The rows a stack of dots may rise to over its line, clear of the line above.
        private var maxRow: Int { max(1, Int((gap - 2 * spacing) / spacing)) }

        struct Geometry {
            let course: LabTrackCourse
            let size: CGSize
            let left: CGFloat
            let right: CGFloat
            let baselines: [CGFloat]
            let gap: CGFloat

            func x(inLap km: Double) -> CGFloat {
                left + (right - left) * CGFloat(km / course.course.lapKm)
            }

            func baseline(_ lap: Int) -> CGFloat {
                baselines[min(max(lap, 1), baselines.count) - 1]
            }

            /// The range of shooting `number`, past the end of its lap's line; the finish or the
            /// exchange past the last.
            func range(_ number: Int) -> CGPoint {
                CGPoint(x: right + 12, y: baseline(number))
            }

            func penaltyLoop(_ number: Int) -> CGRect {
                CGRect(x: right + 26, y: baseline(number) + 6, width: 24, height: 12)
            }
        }

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry {
            Geometry(
                course: course, size: size, left: 50, right: size.width - 66,
                baselines: (0..<course.course.laps).map { top + CGFloat($0) * gap }, gap: gap)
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
            let last = geometry.baseline(course.laps)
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
            for lap in 1...course.laps {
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
                    // The legs that just tagged, at the exchange.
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
            for lap in 1..<course.laps {
                let count = snapshot.onRange(lap).count
                if count > 0 {
                    let range = geometry.range(lap)
                    context.drawCaption("\(count)", at: CGPoint(x: range.x, y: range.y + 13))
                }
            }
            let end = geometry.range(course.laps)
            if course.isRelay {
                // The exchange, until a team is on the last leg: then the finish too.
                let last = snapshot.dots.contains { $0.position.leg == course.legs && $0.position.state != .waiting }
                context.drawSymbol(last ? "flag.checkered" : "arrow.left.arrow.right", at: end, size: 11)
            }
            // Who waits, top right, clear of the stacks over the first line and of the pause.
            let waiting = snapshot.waiting.count
            let waitingFrame = CGRect(x: geometry.size.width - 120, y: 0, width: 120, height: 16)
            if waiting > 0 {
                context.drawCaption(
                    course.isRelay ? "\(waiting) en attente" : "\(waiting) au départ",
                    at: CGPoint(x: waitingFrame.maxX, y: waitingFrame.midY), anchor: .trailing, faint: true)
            }
            let arrived = snapshot.arrived.count
            if arrived > 0 {
                context.drawCaption(
                    course.isRelay ? labCount(arrived, "arrivée", "arrivées") : labCount(arrived, "arrivé", "arrivés"),
                    at: CGPoint(x: end.x + 12, y: end.y + 14))
            }
            // Each label over its dot's stack on its lap's line, or over the finish.
            let labelled = snapshot.labelled(selection: selection).compactMap { dot -> LabPlacedDot? in
                if let spot = placed.first(where: { $0.id == dot.id }) { return spot }
                guard dot.position.state == .finished, !course.isRelay || dot.position.leg == course.legs else {
                    return nil
                }
                return LabPlacedDot(dot: dot, point: end, radius: 6)
            }
            let last = geometry.baseline(course.laps)
            let markers =
                (1...course.laps).flatMap { lap in
                    let range = geometry.range(lap)
                    return [
                        CGRect(x: range.x - 8, y: range.y - 8, width: 16, height: 30), geometry.penaltyLoop(lap),
                    ]
                }
                + (1..<Int(course.lapKm.rounded(.up))).map { km in
                    CGRect(x: geometry.x(inLap: Double(km)) - 18, y: last + 7, width: 36, height: 14)
                } + (waiting > 0 ? [waitingFrame] : [])
            func baseline(of spot: LabPlacedDot) -> CGFloat {
                geometry.baselines.first { spot.point.y <= $0 + spacing * 2 } ?? spot.point.y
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

    extension GraphicsContext {
        /// An athlete's dot: solid where the race timed it; where estimated, ringed, its fill paler
        /// the longer since the last timing point; dashed and empty when overdue at the next one.
        /// The leg inside in a relay; ringed again when selected.
        func drawFluidDot(_ placed: LabPlacedDot, selected: Bool, leg: Int?) {
            let dot = placed.dot
            let radius = placed.radius
            let rect = CGRect(
                x: placed.point.x - radius, y: placed.point.y - radius, width: 2 * radius, height: 2 * radius)
            let circle = Path(ellipseIn: rect)
            let ring = Path(ellipseIn: rect.insetBy(dx: 0.6, dy: 0.6))
            if dot.timed {
                fill(circle, with: dot.shading)
            } else {
                // A card-coloured disc first, so that an estimate is as pale over another dot.
                fill(circle, with: .color(LabTrackStyle.card))
                if dot.overdue {
                    stroke(ring, with: dot.shading, style: StrokeStyle(lineWidth: 1.3, dash: [2, 1.6]))
                } else {
                    var pale = self
                    pale.opacity = 0.15 + 0.55 * min(max(dot.certainty, 0), 1)
                    pale.fill(circle, with: dot.shading)
                    stroke(ring, with: dot.shading, lineWidth: 1.2)
                }
            }
            if let leg, radius >= 5 {
                let digit = Text(verbatim: "\(leg)")
                    .font(.system(size: radius * 1.35, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        dot.timed
                            ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(Color(uiColor: .label)))
                draw(resolve(digit), at: placed.point, anchor: .center)
            }
            if selected {
                stroke(
                    Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(Color(uiColor: .label)), lineWidth: 1.5)
            }
        }
    }
#endif
