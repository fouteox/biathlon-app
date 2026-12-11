import BiathlonKit
import SwiftUI

/// Where everyone is on the course, above the standings: the whole leg on one short line, a dot for
/// each athlete placed by `TrackEstimator` between the timing points, the ranges marked beneath it with
/// how many shoot there. Where more ski together than three rows show apart, a numbered pill; the
/// leader and the favourite furthest along named above. A tap on a dot or a pill tells who it is and
/// how sure their place is, « estimé · à 20 m près », in the line beneath.
///
/// For every race whose format tells its laps: not a relay, nor a race the calendar gives no
/// distance. The course is taken as flat for now, its margin as wide as that makes it.
struct TrackSection: View {
    let race: LiveRace
    let favorites: FavoriteSet
    let format: RaceFormat
    let scheduledStart: Date
    /// Whose race it is, which a status agrees with in French.
    let women: Bool
    @State private var model: TrackModel

    /// `nil` when the track can't be drawn: no format, a relay, or no lap's length.
    init?(race: LiveRace, favorites: FavoriteSet, format: RaceFormat?, scheduledStart: Date, category: RaceCategory?) {
        guard let format, let model = TrackModel(format: format, scheduledStart: scheduledStart) else { return nil }
        self.race = race
        self.favorites = favorites
        self.format = format
        self.scheduledStart = scheduledStart
        women = category == .women
        _model = State(initialValue: model)
    }

    var body: some View {
        // Given the race before the card reads it: after, as `onChange` would, the card would show the
        // race before, and the last change of all never.
        let _ = model.update(race, favorites: favorites)
        Section {
            TrackCard(model: model, race: race, women: women)
                .padding(.vertical, 4)
        } header: {
            Text("On the track", comment: "Header of the live track, where every athlete is on the course.")
        }
        .onChange(of: format) {
            if let model = TrackModel(format: format, scheduledStart: scheduledStart) { self.model = model }
        }
    }
}

/// The track and its line: the race in a phrase, or the athlete tapped, in the same room, so that the
/// card never changes height. The dots glide from one estimate to the next, twice a second; under
/// Reduce Motion they step there. The words follow each estimate, and each race as it comes. Out of
/// sight, or once no one is left to move, the track stands still.
private struct TrackCard: View {
    let model: TrackModel
    /// What the card shows changes with it.
    let race: LiveRace
    let women: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selection: String?
    @State private var visible = false

    private var paused: Bool { !visible || scenePhase != .active || model.isOver }

    var body: some View {
        // The words follow the estimate the dots are drawn from, twice a second, and each race at once.
        TimelineView(.animation(minimumInterval: TrackModel.interval, paused: paused)) { _ in
            let placements = model.placements(at: .now)
            VStack(alignment: .leading, spacing: 8) {
                // The counts beside the ranges from the same estimate as the value: the drawing never
                // says what the value doesn't.
                track(shooting: model.shooting(in: placements))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        Text(
                            "Track, one dot per athlete",
                            comment: "For VoiceOver, the live track, a drawing of the course.")
                    )
                    .accessibilityValue(
                        Text(
                            verbatim: TrackWords.summary(
                                of: model, placements: placements, selection: selection, women: women))
                    )
                    // A dot tapped without seeing it: a swipe up picks the next athlete down the field
                    // from the front, a swipe down the one before, the value then telling them first.
                    .accessibilityAdjustableAction { direction in
                        let step = direction == .increment ? 1 : -1
                        selection = model.selection(step, from: selection, in: placements)
                    }
                    .accessibilityIdentifier("track")
                line(placements)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    /// The course, `shooting` at its ranges by their place along the leg, and the athletes on it.
    private func track(shooting: [Double: Int]) -> some View {
        ZStack {
            Canvas { context, size in
                context.drawCourse(
                    TrackGeometry(width: size.width, totalKm: model.totalKm), ranges: model.ranges, shooting: shooting)
            }
            TimelineView(.animation(minimumInterval: reduceMotion ? TrackModel.interval : 1.0 / 30, paused: paused)) {
                timeline in
                Canvas { context, size in
                    let frame = model.frame(
                        at: paused ? .now : timeline.date, width: size.width, selection: selection,
                        glides: !reduceMotion && !paused
                    ) { text in
                        TrackCardLabel.size(of: text, women: women, in: context)
                    }
                    context.drawAthletes(frame, width: size.width, selection: selection, women: women)
                }
            }
        }
        .frame(height: TrackGeometry.height)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .contentShape(.rect)
        .onTapGesture { location in
            // Where the dots are drawn, on their way to the latest estimate.
            let tapped = model.drawn?.athlete(near: location)
            selection = tapped == selection ? nil : tapped
        }
    }

    /// The race in a phrase, or the athlete tapped, the button that lets them go beside.
    private func line(_ placements: [String: TrackPlacement]) -> some View {
        let athlete = selection.flatMap { bib in race.athletes.first { $0.bib == bib } }
        // Its room kept, so that a count appearing never makes the card taller; at the largest sizes,
        // four lines, the words a little smaller rather than cut.
        let large = dynamicTypeSize.isAccessibilitySize
        return HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                Text(verbatim: TrackWords.status(of: placements, in: model).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(large ? 4 : 2, reservesSpace: true)
                    .minimumScaleFactor(large ? 0.6 : 1)
                    .opacity(athlete == nil ? 1 : 0)
                    // The track's value says it.
                    .accessibilityHidden(true)
                // At each estimate while someone is tapped.
                TimelineView(.periodic(from: .now, by: athlete == nil ? 3_600 : TrackModel.interval)) { timeline in
                    selected(athlete, at: timeline.date)
                }
                .opacity(athlete == nil ? 0 : 1)
                .accessibilityHidden(athlete == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Its room kept, the button there only for an athlete tapped: a button hidden would still
            // be found, and read as the sheet's own "Close".
            ZStack {
                Image(systemName: "xmark.circle.fill")
                    .hidden()
                    .accessibilityHidden(true)
                if let athlete {
                    Button {
                        selection = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(
                        Text(
                            "Deselect \(athlete.shortName ?? athlete.name)",
                            comment: "On the live track, the button that lets the athlete tapped go.")
                    )
                    .accessibilityIdentifier("track-deselect")
                }
            }
            .font(.title3)
        }
    }

    /// The athlete tapped, as their row reads, and where they are now.
    private func selected(_ athlete: LiveRace.Athlete?, at date: Date) -> some View {
        let placement = athlete.flatMap { model.estimator.placement(of: $0.bib, at: model.raceDate(at: date)) }
        let parts = athlete.flatMap { athlete in
            placement.map {
                TrackWords.parts(
                    of: $0, state: model.state(of: athlete.bib, $0), athlete: athlete,
                    leader: athlete.bib == model.leader, women: women)
            }
        }
        return HStack(spacing: 10) {
            NationMark(code: athlete?.nation)
            VStack(alignment: .leading, spacing: 1) {
                RowName(
                    name: athlete.map { $0.shortName ?? $0.name } ?? " ",
                    highlighted: athlete.map { model.favorites.contains($0.bib) } ?? false
                )
                .font(.subheadline)
                Text(verbatim: parts?.joined(separator: " · ") ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // Its margin last, a little smaller rather than cut.
                    .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("track-selection")
    }
}

/// The track's look, so that a dot reads the same everywhere on it.
private enum TrackStyle {
    static let line = Color(uiColor: .systemGray4)
    static let tick = Color(uiColor: .systemGray3)
    static let text = Color(uiColor: .secondaryLabel)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let others = Color(uiColor: .systemGray)
}

extension GraphicsContext {
    /// The course: the line from the start to the finish, each range a mark beneath it, how many
    /// `shooting` there, by its place along the leg, beside the mark, clear of it.
    fileprivate func drawCourse(_ geometry: TrackGeometry, ranges: [Double], shooting: [Double: Int]) {
        let y = TrackGeometry.lineY
        func tick(_ x: CGFloat, width: CGFloat) {
            var path = Path()
            path.move(to: CGPoint(x: x, y: y - 5))
            path.addLine(to: CGPoint(x: x, y: y + 5))
            stroke(path, with: .color(TrackStyle.tick), lineWidth: width)
        }
        var line = Path()
        line.move(to: CGPoint(x: geometry.left, y: y))
        line.addLine(to: CGPoint(x: geometry.right, y: y))
        stroke(line, with: .color(TrackStyle.line), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        tick(geometry.left, width: 2)
        for km in ranges {
            let x = geometry.x(km)
            tick(x, width: 1.5)
            drawSymbol("target", at: CGPoint(x: x, y: y + 13))
            if let count = shooting[km] { drawCaption("\(count)", at: CGPoint(x: x + 10, y: y + 13), anchor: .leading) }
        }
        drawSymbol("flag.checkered", at: CGPoint(x: geometry.right, y: y + 13))
    }

    /// The athletes as `frame` has them: the packs, the dots over them, the leader's and the favourites'
    /// last, then the names, each tied to its dot when apart from it.
    fileprivate func drawAthletes(_ frame: TrackFrame, width: CGFloat, selection: String?, women: Bool) {
        let radius = TrackGeometry.radius
        for pack in frame.packs where pack.opacity >= 0.01 {
            var faded = self
            faded.opacity = pack.opacity
            faded.drawPack(pack, within: width)
        }
        let dots = frame.dots.filter { $0.opacity >= 0.01 }.sorted { !$0.highlighted && $1.highlighted }
        for dot in dots {
            var faded = self
            faded.opacity = dot.opacity
            let rect = CGRect(x: dot.point.x - radius, y: dot.point.y - radius, width: 2 * radius, height: 2 * radius)
            let circle = Path(ellipseIn: rect)
            let shading = dot.shading
            if dot.estimated {
                // A card-coloured disc first, so that an estimate is as pale over another dot.
                faded.fill(circle, with: .color(TrackStyle.card))
                var pale = faded
                pale.opacity *= 0.35
                pale.fill(circle, with: shading)
                faded.stroke(Path(ellipseIn: rect.insetBy(dx: 0.6, dy: 0.6)), with: shading, lineWidth: 1.2)
            } else {
                faded.fill(circle, with: shading)
            }
            if dot.id == selection {
                faded.stroke(
                    Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(Color(uiColor: .label)), lineWidth: 1.5)
            }
        }
        let points = Dictionary(dots.map { ($0.id, $0) }) { first, _ in first }
        for label in frame.labels {
            var faded = self
            faded.opacity = label.opacity
            let pill = Path(roundedRect: label.frame, cornerRadius: label.frame.height / 2)
            if let dot = points[label.id],
                let tie = TrackLabelPlacer.tie(from: dot.point, radius: radius, to: label.frame)
            {
                let distance = hypot(tie.to.x - tie.from.x, tie.to.y - tie.from.y)
                var path = Path()
                path.move(
                    to: CGPoint(
                        x: tie.from.x + (tie.to.x - tie.from.x) / distance * radius,
                        y: tie.from.y + (tie.to.y - tie.from.y) / distance * radius))
                path.addLine(to: tie.to)
                faded.stroke(path, with: dot.shading, lineWidth: 1)
            }
            faded.fill(pill, with: .color(TrackStyle.card))
            faded.stroke(
                pill, with: label.text.favorite ? .style(.tint.opacity(0.5)) : .color(TrackStyle.line), lineWidth: 1)
            faded.draw(
                resolve(TrackCardLabel.text(label.text, women: women)),
                at: CGPoint(x: label.frame.midX, y: label.frame.midY), anchor: .center)
        }
    }

    /// A pack: a pill three rows high along the group, within the track `trackWidth` wide, its count in
    /// it, low enough that the dots on its top row leave it legible.
    private func drawPack(_ pack: TrackPack, within trackWidth: CGFloat) {
        let radius = TrackGeometry.radius
        let lineY = TrackGeometry.lineY
        let count = resolve(
            Text(verbatim: "\(pack.members.count)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(TrackStyle.text))
        let height = 2 * TrackGeometry.rowSpacing + 2 * radius
        let width = max(pack.maxX - pack.minX + 2 * radius, count.measure(in: CGSize(width: 60, height: 20)).width + 10)
        let midX = min(max((pack.minX + pack.maxX) / 2, width / 2), trackWidth - width / 2)
        let frame = CGRect(x: midX - width / 2, y: lineY + radius - height, width: width, height: height)
        let pill = Path(roundedRect: frame, cornerRadius: radius + 1)
        fill(pill, with: .color(TrackStyle.card))
        fill(pill, with: .color(TrackStyle.others.opacity(0.22)))
        stroke(pill, with: .color(TrackStyle.others.opacity(0.8)), lineWidth: 1.2)
        draw(count, at: CGPoint(x: frame.midX, y: lineY - 4.5), anchor: .center)
    }

    private func drawCaption(_ string: String, at point: CGPoint, anchor: UnitPoint) {
        draw(
            resolve(Text(verbatim: string).font(.caption2).foregroundStyle(TrackStyle.text)), at: point,
            anchor: anchor)
    }

    private func drawSymbol(_ name: String, at point: CGPoint) {
        draw(
            resolve(
                Text(Image(systemName: name)).font(.system(size: 9, weight: .medium)).foregroundStyle(TrackStyle.text)),
            at: point, anchor: .center)
    }
}

/// A name over the track, as drawn and as measured: the favourite's in the tint, on a pill a little
/// larger than its words, so that two names side by side never run into one another.
private enum TrackCardLabel {
    static func text(_ text: TrackLabelText, women: Bool) -> Text {
        Text(verbatim: TrackWords.label(text, women: women))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(text.favorite ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(uiColor: .label)))
    }

    /// The pill's size: the words', 5 points more either side and a point and a half above and below.
    static func size(of text: TrackLabelText, women: Bool, in context: GraphicsContext) -> CGSize {
        let words = context.resolve(Self.text(text, women: women)).measure(in: CGSize(width: 200, height: 40))
        return CGSize(width: words.width + 10, height: words.height + 3)
    }
}

extension TrackDot {
    /// The tint for a favourite, the label's colour for the leader, grey for the others.
    fileprivate var shading: GraphicsContext.Shading {
        if favorite { return .style(.tint) }
        if leader { return .color(Color(uiColor: .label)) }
        return .color(TrackStyle.others)
    }
}
