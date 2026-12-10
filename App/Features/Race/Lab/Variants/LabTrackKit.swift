#if DEBUG
    import BiathlonKit
    import SwiftUI

    // What the three track mockups share: the race at a date as dots, the screen around the track,
    // the card that animates it, and how a dot reads.

    /// One athlete on the track at a date.
    struct LabTrackDot: Identifiable {
        let athlete: LiveRace.Athlete
        let position: LabPosition
        let favorite: Bool
        /// First at the last point anyone passed.
        let leader: Bool
        /// Where the race timed them: on the range, at the start or finish, or a few seconds past a
        /// timing point. Elsewhere `position` is estimated from their pace.
        let timed: Bool
        /// The penalty laps run so far, with their fraction, while on the penalty loop.
        let loopProgress: Double?
        /// How far an estimated place can be trusted, from 1 just timed down to 0 once the athlete
        /// is due at the next point: the fill of the « Piste fluide » mockups' dots.
        var certainty = 1.0
        /// Past the date the athlete was due at the next point, which hasn't timed them yet.
        var overdue = false

        var id: String { athlete.bib }
        var name: String { athlete.shortName ?? athlete.name }

        /// For how long a passing counts as timed: then the dot is an estimate again.
        static let timedFor: TimeInterval = 4

        /// The dot's colour: the tint for a favorite, the label's for the leader, grey for the others.
        var style: AnyShapeStyle {
            if favorite { return AnyShapeStyle(.tint) }
            if leader { return AnyShapeStyle(Color(uiColor: .label)) }
            return AnyShapeStyle(Color(uiColor: .systemGray))
        }

        var shading: GraphicsContext.Shading { .style(style) }
    }

    /// The race at a date, as the track draws it.
    struct LabTrackSnapshot {
        let date: Date
        let course: LabCourse
        let dots: [LabTrackDot]

        init(model: LabModel, at date: Date) {
            self.date = date
            course = model.course
            let race = model.race
            let leader = Self.leader(in: race, course: model.course)
            dots = model.positions(at: date).map { athlete, position in
                let lastTimed = athlete.passings.last.flatMap { model.course.date(of: $0, by: athlete, in: race) }
                let sinceTimed = lastTimed.map { date.timeIntervalSince($0) } ?? .infinity
                var timed = !position.estimated
                var loopProgress: Double?
                switch position.state {
                case .course:
                    timed = sinceTimed < LabTrackDot.timedFor
                case .penaltyLoop:
                    // From the way off the range, which the feed's range exit would tell.
                    let exit = model.run.rangeVisit(of: athlete.bib, shooting: athlete.shootings.count)?.upperBound
                    loopProgress = max(0, exit.map { date.timeIntervalSince($0) } ?? 0) / LabCourse.penaltyLoopTime
                default:
                    break
                }
                return LabTrackDot(
                    athlete: athlete, position: position, favorite: model.favorites.contains(athlete),
                    leader: athlete.bib == leader, timed: timed, loopProgress: loopProgress)
            }
        }

        /// The bib of the athlete the track names « 1er »: the first at the last point anyone passed;
        /// in a relay, once that athlete has handed over, their team's next leg, who now leads on the
        /// track, rather than a dot gone from it until the next point.
        static func leader(in race: LiveRace, course: LabCourse) -> String? {
            guard let first = race.latestPoint.flatMap({ race.standings(at: $0).first?.athlete }) else { return nil }
            let leg = course.leg(of: first)
            guard course.isRelay, leg < course.legs, let end = course.points(ofLeg: leg, in: race).last,
                first.passing(at: end) != nil
            else { return first.bib }
            return "\(course.team(of: first))-\(leg + 1)"
        }

        var onCourse: [LabTrackDot] { dots.filter { $0.position.state == .course } }
        var waiting: [LabTrackDot] { dots.filter { $0.position.state == .waiting } }
        var finished: [LabTrackDot] { dots.filter { $0.position.state == .finished } }

        /// On the range of shooting `number`, by lane.
        func onRange(_ number: Int) -> [LabTrackDot] {
            dots.filter { $0.position.state == .range(number: number) }
                .sorted { ($0.athlete.shootings.last?.lane ?? .max) < ($1.athlete.shootings.last?.lane ?? .max) }
        }

        /// On the penalty loop after shooting `number`.
        func onPenaltyLoop(after number: Int) -> [LabTrackDot] {
            dots.filter { dot in
                guard case .penaltyLoop = dot.position.state else { return false }
                return dot.athlete.shootings.count == number
            }
        }

        /// The dots that get a label, in the order they choose where it goes: the leader's, the
        /// favorites', then `selection`'s.
        func labelled(selection: String?) -> [LabTrackDot] {
            func rank(_ dot: LabTrackDot) -> Int { dot.leader ? 0 : dot.favorite ? 1 : 2 }
            return dots.filter { $0.leader || $0.favorite || $0.id == selection }.sorted { rank($0) < rank($1) }
        }

        /// What the athlete is doing, in a phrase: "Tour 2 · km 5,3 · estimé", its parts apart by
        /// `separator`.
        func describe(_ dot: LabTrackDot, separator: String = " · ") -> String {
            var parts: [String]
            switch dot.position.state {
            case .waiting:
                parts = [
                    dot.athlete.start.map { "Départ à \($0.formatted(.dateTime.hour().minute().second()))" }
                        ?? "Pas encore parti"
                ]
            case .course:
                let lap = course.lap(at: dot.position.km)
                parts = ["Tour \(lap)", "km \(dot.position.km.labKm)", dot.timed ? "chronométré" : "estimé"]
            case .range(let number):
                parts = ["Au tir \(number)"] + (dot.athlete.shootings.last?.lane.map { ["couloir \($0)"] } ?? [])
            case .penaltyLoop(let laps):
                parts = ["Boucle de pénalité", labCount(laps, "tour", "tours")]
            case .finished:
                parts = ["Arrivé"] + (dot.athlete.passings.last.map { [$0.time.raceTime] } ?? [])
            case .out:
                parts = ["Hors course"] + (dot.athlete.irm.map { [$0] } ?? [])
            }
            return parts.joined(separator: separator)
        }

        /// The track for VoiceOver: the leader, who is on the range, the favorites.
        var summary: String {
            /// "tour 2, km 5,3, estimé".
            func phrase(_ dot: LabTrackDot) -> String {
                let described = describe(dot, separator: ", ")
                return described.prefix(1).lowercased() + described.dropFirst()
            }
            var parts: [String] = []
            if let leader = dots.first(where: \.leader) {
                parts.append("En tête : \(leader.name), \(phrase(leader))")
            }
            let shooting = dots.count { if case .range = $0.position.state { true } else { false } }
            let loop = dots.count { if case .penaltyLoop = $0.position.state { true } else { false } }
            parts.append("\(shooting) au tir, \(loop) en boucle de pénalité")
            parts.append("\(onCourse.count) sur la piste, \(waiting.count) au départ, \(finished.count) à l’arrivée")
            for favorite in dots where favorite.favorite && !favorite.leader {
                parts.append("Favori \(favorite.name) : \(phrase(favorite))")
            }
            return parts.joined(separator: ". ")
        }
    }

    extension Double {
        /// A distance in km to the tenth, as French writes it: "5,3".
        var labKm: String { formatted(.number.precision(.fractionLength(1))) }
    }

    /// The launch argument after `name`, if any.
    nonisolated func labLaunchArgument(after name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: name).flatMap { arguments.dropFirst($0 + 1).first }
    }

    /// "1 arrivé", "12 arrivés".
    func labCount(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count > 1 ? plural : singular)"
    }

    /// A dot where a mockup puts it, at the frame's date.
    struct LabPlacedDot: Identifiable {
        let dot: LabTrackDot
        var point: CGPoint
        let radius: CGFloat
        /// Which way the dot's label goes, a unit vector.
        var labelDirection = CGVector(dx: 0, dy: -1)

        var id: String { dot.id }
    }

    /// The course a mockup draws: its laps, and where its splits time the athletes.
    struct LabTrackCourse: Equatable {
        let course: LabCourse
        /// From the start.
        let splits: [Double]

        init(model: LabModel) {
            course = model.course
            splits = model.race.points.filter { $0.kind == .split }.compactMap(\.km)
        }
    }

    /// How a mockup draws the race: the course once, then the athletes at each frame.
    protocol LabTrackDrawing {
        /// Where everything goes for a size of the track, computed once for that size.
        associatedtype Geometry

        /// The track's height in its card.
        var height: CGFloat { get }
        /// Whether each dot tells its lap, for the legend.
        var showsLap: Bool { get }

        func geometry(in size: CGSize, course: LabTrackCourse) -> Geometry
        /// What doesn't move: the course, its ticks and markers.
        func drawCourse(on geometry: Geometry, in context: GraphicsContext)
        /// Where each athlete goes.
        func place(_ snapshot: LabTrackSnapshot, on geometry: Geometry) -> [LabPlacedDot]
        /// The athletes where `placed` puts them, with the counts and labels.
        func drawAthletes(
            _ placed: [LabPlacedDot], snapshot: LabTrackSnapshot, selection: String?, on geometry: Geometry,
            in context: GraphicsContext)
    }

    /// What the track last drew: to glide each dot to its new place, and to find the one tapped.
    final class LabTrackCache {
        private(set) var shown: [LabPlacedDot] = []
        private var lastFrame: Date?
        private var geometrySize: CGSize?
        private var geometryCourse: LabTrackCourse?
        private var geometryValue: Any?

        func geometry<Geometry>(
            in size: CGSize, course: LabTrackCourse, build: (CGSize, LabTrackCourse) -> Geometry
        ) -> Geometry {
            if size == geometrySize, course == geometryCourse, let value = geometryValue as? Geometry { return value }
            let value = build(size, course)
            geometrySize = size
            geometryCourse = course
            geometryValue = value
            return value
        }

        /// `placed`, each dot eased from where it was drawn last, a tenth of a second behind, so that
        /// a dot moved to another row or snapped to a timing point glides there. Not when `animated` is
        /// false: under Reduce Motion, or paused.
        func glide(_ placed: [LabPlacedDot], at date: Date, animated: Bool) -> [LabPlacedDot] {
            let previous = Dictionary(shown.map { ($0.id, $0.point) }) { first, _ in first }
            let elapsed = lastFrame.map { date.timeIntervalSince($0) } ?? .infinity
            let share = animated && elapsed < 0.5 ? 1 - exp(-max(0, elapsed) / 0.1) : 1
            let result = placed.map { placed in
                guard let from = previous[placed.id] else { return placed }
                var glided = placed
                glided.point = CGPoint(
                    x: from.x + (placed.point.x - from.x) * share, y: from.y + (placed.point.y - from.y) * share)
                return glided
            }
            shown = result
            lastFrame = date
            return result
        }

        /// The dot drawn nearest `location`, within a finger's reach.
        func nearest(to location: CGPoint, within reach: CGFloat = 22) -> LabPlacedDot? {
            shown.map { (placed: $0, distance: hypot($0.point.x - location.x, $0.point.y - location.y)) }
                .filter { $0.distance <= reach }
                .min { $0.distance < $1.distance }?.placed
        }
    }

    /// A mockup's screen: the race, the track, then the standings at the last point anyone passed.
    struct LabTrackScreen<Drawing: LabTrackDrawing>: View {
        let drawing: Drawing

        var body: some View {
            List {
                Section {
                    LabRaceHeader()
                }
                LabTrackSection(drawing: drawing)
                LabTrackStandings()
            }
        }
    }

    /// The track in a card, moving with the race, then the athlete tapped.
    struct LabTrackSection<Drawing: LabTrackDrawing>: View {
        let drawing: Drawing
        /// Whether the header offers to pause the track: not in a replay, whose player pauses it all.
        var pausable = true
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        /// The race as it was when the reader paused the track, `nil` while it moves.
        @State private var frozen: LabTrackSnapshot?
        /// The bib of the athlete tapped; `--lab-select <bib>` taps one at launch, for a screenshot.
        @State private var selection = labLaunchArgument(after: "--lab-select")
        @State private var cache = LabTrackCache()

        var body: some View {
            let course = LabTrackCourse(model: model)
            // To the second, as the standings: what VoiceOver and the athlete tapped tell.
            let snapshot = frozen ?? LabTrackSnapshot(model: model, at: model.race.updatedAt ?? .now)
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    track(course: course)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: "Piste, un point par athlète"))
                        .accessibilityValue(Text(verbatim: snapshot.summary))
                    LabTrackLegend(showsLap: drawing.showsLap)
                }
                .padding(.vertical, 4)
                selected(in: snapshot)
            } header: {
                HStack {
                    Text(verbatim: "Sur la piste")
                    Spacer()
                    if pausable {
                        Button {
                            frozen = frozen == nil ? LabTrackSnapshot(model: model, at: raceDate(at: .now)) : nil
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
                    frozen = LabTrackSnapshot(model: model, at: raceDate(at: .now))
                }
            }
        }

        private func raceDate(at real: Date) -> Date {
            let date = model.clock.raceDate(at: real)
            // Under Reduce Motion the dots step from second to second.
            return reduceMotion ? Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) : date
        }

        private func track(course: LabTrackCourse) -> some View {
            ZStack {
                Canvas { context, size in
                    drawing.drawCourse(
                        on: cache.geometry(in: size, course: course, build: drawing.geometry), in: context)
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30, paused: frozen != nil)) {
                    timeline in
                    Canvas { context, size in
                        let geometry = cache.geometry(in: size, course: course, build: drawing.geometry)
                        let snapshot = frozen ?? LabTrackSnapshot(model: model, at: raceDate(at: timeline.date))
                        let placed = cache.glide(
                            drawing.place(snapshot, on: geometry), at: timeline.date,
                            animated: !reduceMotion && frozen == nil)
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
            .contentShape(.rect)
            .gesture(
                SpatialTapGesture()
                    .onEnded { tap in
                        let tapped = cache.nearest(to: tap.location)?.id
                        selection = tapped == selection ? nil : tapped
                    })
        }

        /// The athlete tapped, as their row in the standings reads, with what they are doing.
        @ViewBuilder private func selected(in snapshot: LabTrackSnapshot) -> some View {
            if let selection, let dot = snapshot.dots.first(where: { $0.id == selection }) {
                HStack(spacing: 12) {
                    NationMark(code: dot.athlete.nation)
                    VStack(alignment: .leading, spacing: 2) {
                        RowName(name: dot.name, highlighted: dot.favorite)
                        Text(verbatim: (dot.leader ? "En tête · " : "") + snapshot.describe(dot))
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

    /// What the dots mean.
    struct LabTrackLegend: View {
        let showsLap: Bool

        var body: some View {
            HStack(spacing: 14) {
                item("Chronométré") {
                    Circle().fill(Color(uiColor: .systemGray))
                }
                item("Estimé") {
                    Circle().fill(Color(uiColor: .systemGray).opacity(0.3))
                        .strokeBorder(Color(uiColor: .systemGray), lineWidth: 1.2)
                }
                HStack(spacing: 4) {
                    Image(systemName: "star.fill").foregroundStyle(.tint)
                    Text(verbatim: "Favori")
                }
                if showsLap {
                    item("Tour") {
                        Circle().fill(Color(uiColor: .systemGray))
                            .overlay {
                                Text(verbatim: "2")
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                            }
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(
                    verbatim: "Point plein : position chronométrée. Point clair : position estimée."
                        + (showsLap ? " Le chiffre dans le point : son tour." : "")))
        }

        private func item(_ title: String, @ViewBuilder mark: () -> some View) -> some View {
            HStack(spacing: 4) {
                mark().frame(width: showsLap ? 12 : 9, height: showsLap ? 12 : 9)
                Text(verbatim: title)
            }
        }
    }

    /// The standings at the last point anyone passed, the first five then the favorites.
    struct LabTrackStandings: View {
        @Environment(LabModel.self) private var model

        var body: some View {
            let race = model.race
            if let point = race.latestPoint {
                let standings = race.standings(at: point)
                let shown = standings.prefix(5) + standings.dropFirst(5).filter { model.favorites.contains($0.athlete) }
                Section {
                    ForEach(shown) { standing in
                        ResultLine(standing: standing, highlighted: model.favorites.contains(standing.athlete))
                    }
                } header: {
                    Text(verbatim: "Classement · \(name(of: point, in: race))")
                } footer: {
                    if let updatedAt = race.updatedAt {
                        Text(verbatim: "Mis à jour à \(updatedAt.formatted(.dateTime.hour().minute().second()))")
                    }
                }
            }
        }

        private func name(of point: LiveRace.Point, in race: LiveRace) -> String {
            switch point.kind {
            case .split:
                point.km.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) km" } ?? "Intermédiaire"
            case .shooting: "Tir \(race.number(of: point))"
            case .finish: "Arrivée"
            }
        }
    }

    // MARK: - Drawing

    /// The look all three mockups share, so that a dot reads the same on each.
    enum LabTrackStyle {
        static let line = Color(uiColor: .systemGray4)
        static let tick = Color(uiColor: .systemGray3)
        static let text = Color(uiColor: .secondaryLabel)
        static let faintText = Color(uiColor: .tertiaryLabel)
        static let card = Color(uiColor: .secondarySystemGroupedBackground)
    }

    extension GraphicsContext {
        /// An athlete's dot: filled where the race timed it, lighter where it is an estimate; ringed
        /// when selected; with their lap inside when `lap` is given.
        func drawDot(_ placed: LabPlacedDot, selected: Bool, lap: Int? = nil) {
            let dot = placed.dot
            let radius = placed.radius
            let rect = CGRect(
                x: placed.point.x - radius, y: placed.point.y - radius, width: 2 * radius, height: 2 * radius)
            let circle = Path(ellipseIn: rect)
            if dot.timed {
                fill(circle, with: dot.shading)
            } else {
                // A card-coloured disc first, so that an estimate is as light over another dot.
                fill(circle, with: .color(LabTrackStyle.card))
                var light = self
                light.opacity = 0.3
                light.fill(circle, with: dot.shading)
                stroke(Path(ellipseIn: rect.insetBy(dx: 0.6, dy: 0.6)), with: dot.shading, lineWidth: 1.2)
            }
            if let lap {
                let digit = Text(verbatim: "\(lap)")
                    .font(.system(size: radius * 1.35, weight: .bold, design: .rounded))
                    .foregroundStyle(dot.timed ? AnyShapeStyle(Color(uiColor: .systemBackground)) : dot.style)
                draw(resolve(digit), at: placed.point, anchor: .center)
            }
            if selected {
                stroke(
                    Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(Color(uiColor: .label)), lineWidth: 1.5)
            }
        }

        /// The leader's, a favorite's or the selected athlete's name, on a pill of the card's colour
        /// so that it stays legible over the track. Returns where it went.
        @discardableResult
        func drawLabel(for dot: LabTrackDot, at point: CGPoint, anchor: UnitPoint, in bounds: CGRect) -> CGRect {
            let frame = labelFrame(for: dot, at: point, anchor: anchor, in: bounds)
            drawLabel(for: dot, in: frame)
            return frame
        }

        /// Where a label would go, kept within `bounds`.
        func labelFrame(for dot: LabTrackDot, at point: CGPoint, anchor: UnitPoint, in bounds: CGRect) -> CGRect {
            let size = resolve(label(for: dot)).measure(in: CGSize(width: 200, height: 40))
            var frame = CGRect(
                x: point.x - anchor.x * (size.width + 10), y: point.y - anchor.y * (size.height + 3),
                width: size.width + 10, height: size.height + 3)
            frame.origin.x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, bounds.minY), bounds.maxY - frame.height)
            return frame
        }

        func drawLabel(for dot: LabTrackDot, in frame: CGRect) {
            let pill = Path(roundedRect: frame, cornerRadius: frame.height / 2)
            fill(pill, with: .color(LabTrackStyle.card))
            stroke(pill, with: dot.favorite ? .style(.tint.opacity(0.5)) : .color(LabTrackStyle.line), lineWidth: 1)
            draw(resolve(label(for: dot)), at: CGPoint(x: frame.midX, y: frame.midY), anchor: .center)
        }

        /// "★ MARTEL H.", "1er BOE J.".
        private func label(for dot: LabTrackDot) -> Text {
            Text(verbatim: (dot.favorite ? "★ " : "") + (dot.leader ? "1er " : "") + dot.name)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(dot.favorite ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(uiColor: .label)))
        }

        /// A caption at a point: a count, a marker's name.
        func drawCaption(_ string: String, at point: CGPoint, anchor: UnitPoint = .center, faint: Bool = false) {
            let text = Text(verbatim: string)
                .font(.caption2)
                .foregroundStyle(faint ? LabTrackStyle.faintText : LabTrackStyle.text)
            draw(resolve(text), at: point, anchor: anchor)
        }

        /// An SF Symbol at a point, in the secondary text's colour.
        func drawSymbol(_ name: String, at point: CGPoint, size: CGFloat = 12, color: Color = LabTrackStyle.text) {
            let image = Text(Image(systemName: name))
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(color)
            draw(resolve(image), at: point, anchor: .center)
        }
    }

    /// Where `drawStackedLabels` put each label the frame before. The placer weighs every candidate
    /// afresh at each frame: two nearly as good, the label went back and forth between them as the
    /// dots crept by. Kept from frame to frame, the place a label has costs a little less than any
    /// other, which takes over only once clearly better: by about a dot it would no longer cover.
    final class LabLabelMemory {
        /// How much less the place a label has costs, in the placer's units: a dot's area, and some.
        static let margin: CGFloat = 60

        /// Each label's candidate, by its dot's id, and how many candidates it had.
        fileprivate var slots: [String: (index: Int, count: Int)] = [:]
        /// The order the labels chose their places in, by their dots' ids.
        fileprivate var order: [String] = []
    }

    /// Where the labels go: for each, the first of its candidate frames, in the order the mockup
    /// prefers them, unless a later one covers much less of the other labels and of the dots.
    struct LabLabelPlacer {
        let bounds: CGRect
        /// The dots and markers a label had better not cover.
        let obstacles: [CGRect]
        private(set) var labels: [CGRect] = []
        /// What the labels taken so far cost, all told.
        private(set) var spent: CGFloat = 0
        /// How many times a tie crosses a label among those taken so far, when `untangled`.
        private(set) var tangles = 0

        init(bounds: CGRect, obstacles: [CGRect]) {
            self.bounds = bounds
            self.obstacles = obstacles
        }

        /// The dots of `placed` as obstacles: the favorites' and the leader's as many times as it
        /// takes for a label never to hide them.
        static func dotFrames(_ placed: [LabPlacedDot]) -> [CGRect] {
            placed.flatMap { placed in
                let frame = CGRect(
                    x: placed.point.x - placed.radius, y: placed.point.y - placed.radius, width: 2 * placed.radius,
                    height: 2 * placed.radius)
                return Array(repeating: frame, count: placed.dot.favorite || placed.dot.leader ? 30 : 1)
            }
        }

        /// Whether a label's tie to its dot counts as much as a label covering another: ties never
        /// cross a label, which would read as tied to the wrong dot.
        var untangled = false
        /// The ties drawn so far, from the dot to its label, when `untangled`.
        private(set) var ties: [(from: CGPoint, to: CGPoint)] = []
        /// The dots whose labels come later, when `untangled`: a label had better leave the room over
        /// them, where their ties go should their labels have to rise.
        var later: [CGPoint] = []

        /// How many times a label in `frame`, tied by `tie`, would cross a label or a tie already there.
        private func crossings(_ frame: CGRect, tie: (from: CGPoint, to: CGPoint)?) -> Int {
            guard untangled else { return 0 }
            return (tie.map { tie in labels.count { LabLabelPlacer.segment(tie, crosses: $0) } } ?? 0)
                + ties.count { LabLabelPlacer.segment($0, crosses: frame) }
        }

        private func cost(_ frame: CGRect, preference: Int, tie: (from: CGPoint, to: CGPoint)?) -> CGFloat {
            func covered(_ rects: [CGRect]) -> CGFloat {
                rects.reduce(0) { sum, rect in
                    let common = rect.intersection(frame)
                    return sum + (common.isNull ? 0 : common.width * common.height)
                }
            }
            let overLater = later.count { $0.x > frame.minX + 1 && $0.x < frame.maxX - 1 && frame.maxY <= $0.y }
            return covered(labels) * 10 + covered(obstacles) + CGFloat(preference) * 12
                + CGFloat(crossings(frame, tie: tie)) * 2000 + CGFloat(overLater) * 600
        }

        /// Which of its candidates each label taken so far went to, in the order they were taken.
        private(set) var choices: [Int] = []

        /// The best of `candidates`, each kept within the bounds, now taken; with `dot`, its tie too.
        /// The candidate `keeping` is the one the label had the frame before: it costs `margin` less,
        /// so that another takes over only once clearly better; never while it covers a label.
        mutating func place(
            _ candidates: [CGRect], for dot: LabPlacedDot? = nil, keeping: Int? = nil, margin: CGFloat = 0
        ) -> CGRect {
            let kept = candidates.map { frame in
                var frame = frame
                frame.origin.x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
                frame.origin.y = min(max(frame.minY, bounds.minY), bounds.maxY - frame.height)
                return frame
            }
            let ties = kept.map { frame in dot.flatMap { LabLabelPlacer.tie(from: $0, to: frame) } }
            let costs = kept.indices.map { index in
                let clear = !labels.contains { kept[index].insetBy(dx: 1, dy: 1).intersects($0) }
                return cost(kept[index], preference: index, tie: ties[index])
                    - (index == keeping && clear ? margin : 0)
            }
            guard let best = kept.indices.min(by: { costs[$0] < costs[$1] }) else { return .null }
            spent += costs[best]
            tangles += crossings(kept[best], tie: ties[best])
            labels.append(kept[best])
            choices.append(best)
            if let tie = ties[best] { self.ties.append(tie) }
            return kept[best]
        }

        /// The line `drawLabel(for:in:)` draws from a dot to its label, `nil` when the label is next to it.
        static func tie(from placed: LabPlacedDot, to frame: CGRect) -> (from: CGPoint, to: CGPoint)? {
            let point = placed.point
            let nearest = CGPoint(
                x: min(max(point.x, frame.minX), frame.maxX), y: min(max(point.y, frame.minY), frame.maxY))
            let distance = hypot(nearest.x - point.x, nearest.y - point.y)
            guard distance > placed.radius + 6 else { return nil }
            return (point, nearest)
        }

        /// Whether a segment passes through a rectangle's inside, its ends on the edge not counting.
        static func segment(_ segment: (from: CGPoint, to: CGPoint), crosses rect: CGRect) -> Bool {
            let inner = rect.insetBy(dx: 1, dy: 1)
            guard !inner.isEmpty else { return false }
            // Sampled finely enough for a label a dozen points high.
            let steps = 24
            return (1..<steps).contains { step in
                let t = CGFloat(step) / CGFloat(steps)
                let point = CGPoint(
                    x: segment.from.x + (segment.to.x - segment.from.x) * t,
                    y: segment.from.y + (segment.to.y - segment.from.y) * t)
                return inner.contains(point)
            }
        }
    }

    extension GraphicsContext {
        /// A label's size, pill included.
        func labelSize(for dot: LabTrackDot) -> CGSize {
            labelFrame(for: dot, at: .zero, anchor: .topLeading, in: .infinite).size
        }

        /// A label in `frame`, tied to its dot by a thin line when it isn't next to it.
        func drawLabel(for placed: LabPlacedDot, in frame: CGRect) {
            let point = placed.point
            let nearest = CGPoint(
                x: min(max(point.x, frame.minX), frame.maxX), y: min(max(point.y, frame.minY), frame.maxY))
            let distance = hypot(nearest.x - point.x, nearest.y - point.y)
            if distance > placed.radius + 6 {
                var tie = Path()
                tie.move(
                    to: CGPoint(
                        x: point.x + (nearest.x - point.x) / distance * placed.radius,
                        y: point.y + (nearest.y - point.y) / distance * placed.radius))
                tie.addLine(to: nearest)
                stroke(tie, with: placed.dot.shading, lineWidth: 1)
            }
            drawLabel(for: placed.dot, in: frame)
        }

        /// Labels over a stack of dots, as the bar and the laps' lines have them: over the highest
        /// dot under the label, then under the line where `below` gives room there, beside, then
        /// higher, tied to its dot when it had to move. `band` tells which dots stack with one: those
        /// of its lap's line. With `untangled`, a label's tie never crosses another label: should it
        /// cross one, the labels placed again in every other order, up to four of them, each leaving
        /// room over the dots whose labels come later, the order with the fewest crossings then the
        /// least cost kept; only then, so that the labels stay put as the dots move. `report` is told
        /// where each label went. With `memory`, each label keeps the place and the order it had the
        /// frame before until another is clearly better, never over another label.
        func drawStackedLabels(
            for labelled: [LabPlacedDot], among placed: [LabPlacedDot], avoiding markers: [CGRect] = [],
            in bounds: CGRect, untangled: Bool = false, memory: LabLabelMemory? = nil,
            band: (LabPlacedDot) -> ClosedRange<CGFloat>, below: (LabPlacedDot) -> CGFloat? = { _ in nil },
            report: ((LabPlacedDot, CGRect) -> Void)? = nil
        ) {
            let ordered = labelled.sorted { $0.point.y > $1.point.y }
            let candidates = ordered.map { stackedLabelCandidates(for: $0, among: placed, band: band, below: below) }
            /// The candidate the label had the frame before, among as many.
            func kept(_ index: Int) -> Int? {
                guard let slot = memory?.slots[ordered[index].id], slot.count == candidates[index].count else {
                    return nil
                }
                return slot.index
            }
            typealias Arrangement = (placer: LabLabelPlacer, frames: [(Int, CGRect)])
            func arrange(_ order: [Int], leavingRoom: Bool, remembering: Bool) -> Arrangement {
                var placer = LabLabelPlacer(bounds: bounds, obstacles: LabLabelPlacer.dotFrames(placed) + markers)
                placer.untangled = untangled
                var frames: [(Int, CGRect)] = []
                for (step, index) in order.enumerated() {
                    if leavingRoom { placer.later = order[(step + 1)...].map { ordered[$0].point } }
                    let frame = placer.place(
                        candidates[index], for: ordered[index], keeping: remembering ? kept(index) : nil,
                        margin: remembering ? LabLabelMemory.margin : 0)
                    frames.append((index, frame))
                }
                return (placer, frames)
            }
            // The lowest dot's label first, nearest its dot; the order of the frame before, if another,
            // as long as no order is clearly better.
            func choose(remembering: Bool) -> (arrangement: Arrangement, order: [Int]) {
                var best = arrange(Array(ordered.indices), leavingRoom: false, remembering: remembering)
                var bestOrder = Array(ordered.indices)
                if remembering, let memory {
                    let previous = memory.order.compactMap { id in ordered.firstIndex { $0.id == id } }
                    if previous.count == ordered.count, previous != bestOrder {
                        let other = arrange(previous, leavingRoom: true, remembering: true)
                        if (other.placer.tangles, other.placer.spent) <= (best.placer.tangles, best.placer.spent) {
                            best = other
                            bestOrder = previous
                        }
                    }
                }
                if best.placer.tangles > 0, ordered.count <= 4 {
                    for order in labPermutations(Array(ordered.indices)) {
                        let other = arrange(order, leavingRoom: true, remembering: remembering)
                        if (other.placer.tangles, other.placer.spent) < (best.placer.tangles, best.placer.spent) {
                            best = other
                            bestOrder = order
                        }
                    }
                }
                return (best, bestOrder)
            }
            func overlaps(_ frames: [(Int, CGRect)]) -> Bool {
                frames.indices.contains { first in
                    frames[(first + 1)...].contains { frames[first].1.insetBy(dx: 1, dy: 1).intersects($0.1) }
                }
            }
            var (best, bestOrder) = choose(remembering: memory != nil)
            // Never a label over another for the sake of staying put: placed afresh then, if that
            // keeps them apart.
            if memory != nil, overlaps(best.frames) {
                let fresh = choose(remembering: false)
                if !overlaps(fresh.arrangement.frames) { (best, bestOrder) = fresh }
            }
            if let memory {
                memory.order = bestOrder.map { ordered[$0].id }
                memory.slots = Dictionary(
                    zip(best.frames, best.placer.choices).map { placed, choice in
                        (ordered[placed.0].id, (choice, candidates[placed.0].count))
                    },
                    uniquingKeysWith: { first, _ in first })
            }
            for (index, frame) in best.frames {
                drawLabel(for: ordered[index], in: frame)
                report?(ordered[index], frame)
            }
        }

        /// Where a label of `drawStackedLabels` may go, the likeliest first.
        private func stackedLabelCandidates(
            for spot: LabPlacedDot, among placed: [LabPlacedDot], band: (LabPlacedDot) -> ClosedRange<CGFloat>,
            below: (LabPlacedDot) -> CGFloat?
        ) -> [CGRect] {
            let size = labelSize(for: spot.dot)
            let rows = band(spot)
            // The highest dot under a label spanning from `minX` on.
            func top(from minX: CGFloat) -> CGFloat {
                let under = placed.filter {
                    $0.point.x > minX - $0.radius && $0.point.x < minX + size.width + $0.radius
                        && rows.contains($0.point.y)
                }
                return min(under.map { $0.point.y - $0.radius }.min() ?? spot.point.y, spot.point.y - spot.radius)
            }
            let sides = [spot.point.x - size.width / 2, spot.point.x - 8, spot.point.x + 8 - size.width]
            func above(raise: Int) -> [CGRect] {
                sides.map { minX in
                    let bottom = top(from: minX) - 3 - CGFloat(raise) * (size.height + 2)
                    return CGRect(x: minX, y: bottom - size.height, width: size.width, height: size.height)
                }
            }
            let beside = [spot.point.x + spot.radius + 3, spot.point.x - spot.radius - 3 - size.width].map {
                CGRect(x: $0, y: spot.point.y - size.height / 2, width: size.width, height: size.height)
            }
            let under = below(spot).map { top in
                sides.map { CGRect(x: $0, y: top, width: size.width, height: size.height) }
            }
            return above(raise: 0) + (under ?? []) + beside + above(raise: 1) + above(raise: 2)
        }
    }

    /// Every order of `items`, `items`' own first.
    func labPermutations<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let first = rest.remove(at: index)
            return labPermutations(rest).map { [first] + $0 }
        }
    }

    /// Dots along a line, stacked when they would overlap rather than hidden: each goes to the
    /// lowest row where it overlaps no other, by bib so that a dot keeps its row as long as its
    /// neighbours do; the favorites and the leader first, on the line, or last, on top of their stack.
    func labStackRows(
        _ dots: [(dot: LabTrackDot, along: CGFloat)], spacing: CGFloat, maxRow: Int, highlightedOnTop: Bool = false
    ) -> [String: Int] {
        let ordered = dots.sorted { first, second in
            let firstHighlighted = first.dot.favorite || first.dot.leader
            let secondHighlighted = second.dot.favorite || second.dot.leader
            if firstHighlighted != secondHighlighted { return firstHighlighted != highlightedOnTop }
            return (Int(first.dot.id) ?? 0) < (Int(second.dot.id) ?? 0)
        }
        var rows: [[CGFloat]] = []
        var result: [String: Int] = [:]
        for item in ordered {
            var row = 0
            while row < rows.count, rows[row].contains(where: { abs($0 - item.along) < spacing }) { row += 1 }
            row = min(row, maxRow)
            if row == rows.count { rows.append([]) }
            rows[row].append(item.along)
            result[item.dot.id] = row
        }
        return result
    }
#endif
