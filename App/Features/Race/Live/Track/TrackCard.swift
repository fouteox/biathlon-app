import BiathlonKit
import SwiftUI
import os

/// Where everyone is on the course, above the standings: a dot for each athlete placed by
/// `TrackEstimator` between the timing points, the ranges marked with how many shoot there. Where more
/// ski together than a line's rows show apart, a numbered pill on that line; the leader, the
/// favourite furthest along and the athlete the screen is locked on (`LiveLock`) named above. A tap on a dot or a pill tells who it is and how sure their
/// place is, « estimé · à 20 m près », in the line beneath, with a button that opens their sheet over the
/// race (`openAthleteRace`).
///
/// Folded, as the screen opens, the whole leg on one short line. The button in the header unfolds it to
/// a line for each lap, each athlete on theirs, with what the marks mean beneath. The card grows under
/// the header, which holds still with the button where the reader tapped it, the laps unrolling from
/// the top; folding, the one line fades back in. The choice lasts while the screen is open, as the
/// design lab's combinaison E keeps it.
///
/// For every race whose format tells its laps: not a relay, nor a race the calendar gives no distance.
/// The venue's relief, loaded once the track shows, places the dots along the climbs and descents of
/// the loop the race skis, and narrows the margin told, where the server has that loop verified; the
/// legend then names its sources, as their licences ask. Without it, until it loads, or should it fail,
/// the course is taken as flat, its margin as wide as that makes it.
///
/// Replayed, the dots move as the player plays, and stand still while it pauses.
struct TrackSection: View {
    let race: LiveRace
    let favorites: FavoriteSet
    let format: RaceFormat
    let scheduledStart: Date
    /// Whose race it is, which a status agrees with in French.
    let women: Bool
    /// Where the race is held, its event's `Organizer`, which the server finds the venue's relief by.
    let venue: String?
    /// The race replayed and the player's clock, `nil` live.
    let playback: TrackPlayback?
    /// The reader's jumps through the replay `race` is as of (`ReplaySession.jumps`).
    let jumps: Int
    @Environment(\.courses) private var courses
    /// Where the screen holds the model for an athlete's sheet to read (`liveAthleteSheet`).
    @Environment(\.liveTrack) private var liveTrack
    @State private var model: TrackModel
    /// The venue's relief once loaded, and the venue it was loaded for.
    @State private var relief: TrackRelief?
    @State private var unfolded = false

    /// `nil` when the track can't be drawn: no format, a relay, or no lap's length.
    init?(
        race: LiveRace, favorites: FavoriteSet, format: RaceFormat?, scheduledStart: Date, category: RaceCategory?,
        venue: String?, playback: TrackPlayback? = nil, jumps: Int = 0
    ) {
        guard let format, let model = TrackModel(format: format, scheduledStart: scheduledStart, playback: playback)
        else { return nil }
        self.race = race
        self.favorites = favorites
        self.format = format
        self.scheduledStart = scheduledStart
        women = category == .women
        self.venue = venue
        self.playback = playback
        self.jumps = jumps
        _model = State(initialValue: model)
    }

    /// The loop the race skis, verified (`CourseRelief.verifiedLoop(for:)`): what places the dots.
    private var loop: CourseRelief.Loop? { relief?.loop(at: venue, for: format) }

    var body: some View {
        // Given the race before the card reads it: after, as `onChange` would, the card would show the
        // race before, and the last change of all never.
        let _ = model.update(race, favorites: favorites, jumps: jumps)
        let _ = liveTrack?.hold(model)
        Section {
            TrackCard(
                model: model, race: race, women: women, form: unfolded ? .unfolded : .folded,
                attribution: relief?.attribution(at: venue, for: format)
            )
            // The legend fading out as the card folds, which the list has made shorter at once, stays
            // within it.
            .clipped()
            .padding(.vertical, 4)
            .onChange(of: format) { rebuild() }
            .onChange(of: loop) { rebuild() }
            .task(id: venue) { await loadRelief() }
        } header: {
            TrackHeader(unfolded: $unfolded)
        }
    }

    /// The track drawn anew for the race's format and the loop it skis.
    private func rebuild() {
        if let model = TrackModel(format: format, scheduledStart: scheduledStart, relief: loop, playback: playback) {
            self.model = model
        }
    }

    /// The venue's relief, once for the screen: the server's HTTP cache keeps it a day. The track never
    /// waits for it, and stays flat should it fail, until it shows again.
    private func loadRelief() async {
        guard let venue, let courses, relief?.venue != venue else { return }
        do {
            relief = TrackRelief(venue: venue, course: try await courses.course(venue: venue))
        } catch {
            guard !Task.isCancelled else { return }
            Logger.data.error("Loading the course's relief failed: \(String(describing: error), privacy: .public)")
        }
    }
}

/// A venue's relief as the track loaded it, and the venue it was loaded for: `course` `nil` for a venue
/// the server has no data for.
struct TrackRelief: Equatable {
    let venue: String
    let course: CourseRelief?

    /// The relief of `venue`, where the race is held: none if this one was loaded for another, whose
    /// loop would otherwise go on placing the dots once the screen moved to another venue, or to none,
    /// or the venue's own failed to load.
    func course(at venue: String?) -> CourseRelief? {
        venue == self.venue ? course : nil
    }

    /// The loop `format` skis at `venue`, verified (`CourseRelief.verifiedLoop(for:)`): what places the
    /// dots there.
    func loop(at venue: String?, for format: RaceFormat) -> CourseRelief.Loop? {
        course(at: venue)?.verifiedLoop(for: format)
    }

    /// What the sources of that loop ask the app to show: `nil` where it doesn't place the dots.
    func attribution(at venue: String?, for format: RaceFormat) -> [String]? {
        loop(at: venue, for: format) == nil ? nil : course(at: venue)?.attribution
    }
}

/// The track's header: its title, then the button that unfolds the card to every lap or folds it back
/// to one line, as wide whatever it says, so that it holds still under the finger. At once under
/// Reduce Motion. At the accessibility sizes, its chevron alone: its words would break a letter at a
/// time beside the title.
private struct TrackHeader: View {
    @Binding var unfolded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("On the track", comment: "Header of the live track, where every athlete is on the course.")
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { unfolded.toggle() }
            } label: {
                ZStack(alignment: .trailing) {
                    Group {
                        label(unfolded: false)
                        label(unfolded: true)
                    }
                    .hidden()
                    label(unfolded: unfolded)
                }
                // A finger's reach around its words, which the header doesn't grow for.
                .padding(.vertical, 12)
                .padding(.leading, 12)
                .contentShape(.rect)
            }
            .font(.subheadline)
            .textCase(nil)
            .fixedSize()
            .padding(.vertical, -12)
            .padding(.leading, -12)
            .accessibilityLabel(
                unfolded
                    ? Text(
                        "Fold the track", comment: "For VoiceOver, the button that folds the live track to one line.")
                    : Text(
                        "Unfold the track",
                        comment: "For VoiceOver, the button that unfolds the live track to every lap.")
            )
            .accessibilityValue(
                unfolded
                    ? Text("Every lap", comment: "For VoiceOver, the live track unfolded: a line for each lap.")
                    : Text("One line", comment: "For VoiceOver, the live track folded: the whole race on one line.")
            )
            .accessibilityIdentifier("track-toggle")
        }
    }

    private func label(unfolded: Bool) -> some View {
        HStack(spacing: 4) {
            if !dynamicTypeSize.isAccessibilitySize {
                if unfolded {
                    Text("Fold", comment: "The button over the live track that folds it to one line.")
                } else {
                    Text("Unfold", comment: "The button over the live track that unfolds it to every lap.")
                }
            }
            Image(systemName: unfolded ? "chevron.up" : "chevron.down")
                .imageScale(.small)
        }
    }
}

/// The track and its line: the race in a phrase, or the athlete tapped, in the same room, so that the
/// race never changes the card's height. Unfolded, what the marks mean beneath. The dots glide from
/// one estimate to the next, twice a second; under Reduce Motion they step there. The words follow
/// each estimate, and each race as it comes. Out of sight, or once no one is left to move, the track
/// stands still. The athlete tapped stays tapped as the card folds or unfolds.
private struct TrackCard: View {
    let model: TrackModel
    /// What the card shows changes with it.
    let race: LiveRace
    let women: Bool
    let form: TrackForm
    /// What the sources of the relief placing the dots ask the app to show: `nil` on a flat course.
    let attribution: [String]?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openAthleteRace) private var open
    @Environment(\.liveLock) private var lock
    @State private var selection: String?
    @State private var visible = false

    private var paused: Bool { !visible || scenePhase != .active || model.standsStill }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The words follow the estimate the dots are drawn from, twice a second, and each race at once.
            TimelineView(.animation(minimumInterval: TrackModel.interval, paused: paused)) { _ in
                let placements = model.placements(at: .now)
                VStack(alignment: .leading, spacing: 8) {
                    // The counts beside the ranges from the same estimate as the value: the drawing
                    // never says what the value doesn't.
                    track(placements)
                        .accessibilityHidden(true)
                    line(placements)
                }
                // The drawing and the line beneath one element, which the line's words read with
                // wherever a finger finds them; the athlete tapped and the button beside, over it,
                // their own.
                .background {
                    Color.clear
                        .accessibilityElement()
                        .accessibilityLabel(
                            Text(
                                "Track, one dot per athlete",
                                comment: "For VoiceOver, the live track, a drawing of the course.")
                        )
                        .accessibilityValue(
                            Text(
                                verbatim: TrackWords.summary(
                                    of: model, placements: placements, selection: selection, women: women,
                                    form: form))
                        )
                        // A dot tapped without seeing it: a swipe up picks the next athlete down the field
                        // from the front, a swipe down the one before, the value then telling them first.
                        .accessibilityAdjustableAction { direction in
                            let step = direction == .increment ? 1 : -1
                            selection = model.selection(step, from: selection, in: placements)
                        }
                        .accessibilityIdentifier("track")
                }
            }
            if form == .unfolded {
                TrackLegend(attribution: attribution, replayed: model.playback != nil)
                    .transition(.opacity.animation(change))
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    /// How the card changes form: at once under Reduce Motion.
    private var change: Animation? { reduceMotion ? nil : .snappy(duration: 0.3) }

    /// The track in its form, the counts of `placements` at its ranges, and the athletes on it. The list
    /// gives the card its new height at once: unfolding, the laps then unroll from the top, down to the
    /// last; folding, the one line fades in over them as they fade out.
    private func track(_ placements: [String: TrackPlacement]) -> some View {
        let height =
            switch form {
            case .folded: TrackGeometry.height
            case .unfolded: model.lapsGeometry(width: 0, lead: 0).height
            }
        return ZStack(alignment: .top) {
            switch form {
            case .folded:
                drawing(.folded, placements).transition(.opacity.animation(change))
            case .unfolded:
                drawing(.unfolded, placements)
                    .transition(
                        .asymmetric(
                            insertion: .modifier(active: TrackUnroll(shown: 0), identity: TrackUnroll(shown: 1)),
                            removal: .opacity
                        )
                        .animation(change))
            }
        }
        .frame(height: height, alignment: .top)
        // Its height as the list's, at once.
        .animation(nil, value: form)
        .clipped()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .contentShape(.rect)
        .onTapGesture { location in
            // Where the dots are drawn, on their way to the latest estimate.
            let tapped = model.drawn(form)?.athlete(near: location)
            selection = tapped == selection ? nil : tapped
        }
    }

    /// The track in `form`, the counts of `placements` at its ranges, and the athletes on it.
    private func drawing(_ form: TrackForm, _ placements: [String: TrackPlacement]) -> some View {
        let shooting = model.shooting(in: placements)
        var waiting = 0
        var finished = 0
        if form == .unfolded {
            for (bib, placement) in placements {
                switch model.state(of: bib, placement) {
                case .waiting: waiting += 1
                case .finished: finished += 1
                default: break
                }
            }
        }
        return ZStack {
            Canvas { context, size in
                switch form {
                case .folded:
                    context.drawCourse(
                        TrackGeometry(width: size.width, totalKm: model.totalKm), ranges: model.ranges,
                        shooting: shooting)
                case .unfolded:
                    let geometry = model.lapsGeometry(
                        width: size.width, lead: TrackCardLabel.lead(laps: model.laps, in: context))
                    context.drawLaps(
                        geometry, ranges: model.rangeLaps, penaltyLoops: model.penaltyLoops, splits: model.splits,
                        shooting: Dictionary(shooting.map { (Int(($0.key / model.lapKm).rounded()), $0.value) }) {
                            $0 + $1
                        },
                        waiting: waiting, finished: finished)
                }
            }
            TimelineView(.animation(minimumInterval: reduceMotion ? TrackModel.interval : 1.0 / 30, paused: paused)) {
                timeline in
                Canvas { context, size in
                    let frame = model.frame(
                        form, at: paused ? .now : timeline.date, width: size.width,
                        lead: form == .unfolded ? TrackCardLabel.lead(laps: model.laps, in: context) : 0,
                        selection: selection, locked: lock?.bib, glides: !reduceMotion && !paused
                    ) { text in
                        TrackCardLabel.size(of: text, women: women, in: context)
                    }
                    context.drawAthletes(frame, width: size.width, selection: selection, women: women)
                }
            }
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
            // The athlete tapped's sheet, over the race; its room kept as the button beside's.
            if let open {
                ZStack {
                    Image(systemName: "info.circle")
                        .hidden()
                        .accessibilityHidden(true)
                    if let athlete {
                        Button {
                            open(athlete.bib)
                        } label: {
                            Image(systemName: "info.circle")
                                .symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text.openAthleteRace(athlete.name))
                        .accessibilityIdentifier("track-open")
                    }
                }
                .font(.title3)
            }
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
        let placement = athlete.flatMap { model.placement(of: $0.bib, at: date) }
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
enum TrackStyle {
    static let line = Color(uiColor: .systemGray4)
    static let tick = Color(uiColor: .systemGray3)
    static let text = Color(uiColor: .secondaryLabel)
    static let faintText = Color(uiColor: .tertiaryLabel)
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

    /// The course unfolded: each lap's line, its name before it, its kilometres marked beneath and its
    /// splits across it; past its end, the range of each lap of `ranges`, with how many `shooting` there
    /// by lap, its penalty loop beneath with `penaltyLoops`, or after the last lap the finish, how many
    /// are `finished` beside it. The kilometres named under the last line, how many are `waiting` to
    /// start top right.
    fileprivate func drawLaps(
        _ geometry: TrackLapsGeometry, ranges: [Int], penaltyLoops: Bool, splits: [Double], shooting: [Int: Int],
        waiting: Int, finished: Int
    ) {
        func tick(_ x: CGFloat, from top: CGFloat, to bottom: CGFloat, width: CGFloat = 1) {
            var path = Path()
            path.move(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: bottom))
            stroke(path, with: .color(TrackStyle.tick), lineWidth: width)
        }
        for lap in 1...geometry.laps {
            let y = geometry.baseline(lap)
            drawCaption(String(localized: "Lap \(lap)"), at: CGPoint(x: 0, y: y), anchor: .leading)
            var line = Path()
            line.move(to: CGPoint(x: geometry.left, y: y))
            line.addLine(to: CGPoint(x: geometry.right, y: y))
            stroke(line, with: .color(TrackStyle.line), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            for km in geometry.kilometres { tick(geometry.x(inLap: Double(km)), from: y + 3, to: y + 6) }
            for split in splits { tick(geometry.x(inLap: split), from: y - 4, to: y + 4, width: 1.5) }
            tick(geometry.right, from: y - 7, to: y + 7, width: 2)
            let mark = geometry.range(lap)
            if ranges.contains(lap) {
                drawSymbol("target", at: mark, size: 11)
                if penaltyLoops {
                    stroke(Path(ellipseIn: geometry.penaltyLoop(lap)), with: .color(TrackStyle.line), lineWidth: 2)
                }
                if let count = shooting[lap] {
                    drawCaption("\(count)", at: CGPoint(x: mark.x, y: mark.y + 13), anchor: .center)
                }
            } else if lap == geometry.laps {
                drawSymbol("flag.checkered", at: mark, size: 11)
            }
        }
        let last = geometry.baseline(geometry.laps)
        for km in geometry.kilometres {
            drawCaption(
                Measurement(value: Double(km), unit: UnitLength.kilometers).formatted(
                    .measurement(width: .abbreviated, usage: .asProvided)),
                at: CGPoint(x: geometry.x(inLap: Double(km)), y: last + 14), anchor: .center, faint: true)
        }
        if waiting > 0 {
            let frame = geometry.waitingFrame
            drawCaption(
                TrackWords.yetToStart(waiting), at: CGPoint(x: frame.maxX, y: frame.midY), anchor: .trailing,
                faint: true)
        }
        if finished > 0 {
            drawCaption(TrackWords.finished(finished), at: geometry.finishedPoint, anchor: .center)
        }
    }

    /// The athletes as `frame` has them: the packs, the dots over them, the leader's and the favourites'
    /// last, then the names, each tied to its dot when apart from it.
    fileprivate func drawAthletes(_ frame: TrackFrame, width: CGFloat, selection: String?, women: Bool) {
        for pack in frame.packs where pack.opacity >= 0.01 {
            var faded = self
            faded.opacity = pack.opacity
            faded.drawPack(pack, within: width)
        }
        let dots = frame.dots.filter { $0.opacity >= 0.01 }.sorted { !$0.highlighted && $1.highlighted }
        for dot in dots {
            var faded = self
            faded.opacity = dot.opacity
            let radius = dot.radius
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
                let tie = TrackLabelPlacer.tie(from: dot.point, radius: dot.radius, to: label.frame)
            {
                let distance = hypot(tie.to.x - tie.from.x, tie.to.y - tie.from.y)
                var path = Path()
                path.move(
                    to: CGPoint(
                        x: tie.from.x + (tie.to.x - tie.from.x) / distance * dot.radius,
                        y: tie.from.y + (tie.to.y - tie.from.y) / distance * dot.radius))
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

    /// A pack: a pill on its line as high as the line's rows along the group, within the track
    /// `trackWidth` wide, its count in it, low enough that the dots on its top row leave it legible.
    private func drawPack(_ pack: TrackPack, within trackWidth: CGFloat) {
        let line = pack.line
        let radius = line.radius
        let count = resolve(
            Text(verbatim: "\(pack.members.count)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(TrackStyle.text))
        let frame = pack.frame(least: count.measure(in: CGSize(width: 60, height: 20)).width + 10, within: trackWidth)
        let rows = CGFloat(line.maxRow) * line.rowSpacing
        let pill = Path(roundedRect: frame, cornerRadius: radius + 1)
        fill(pill, with: .color(TrackStyle.card))
        fill(pill, with: .color(TrackStyle.others.opacity(0.22)))
        stroke(pill, with: .color(TrackStyle.others.opacity(0.8)), lineWidth: 1.2)
        // Halfway between the top row's dots and the pill's foot, a hair higher.
        draw(count, at: CGPoint(x: frame.midX, y: line.y + radius - rows / 2 - 0.5), anchor: .center)
    }

    private func drawCaption(_ string: String, at point: CGPoint, anchor: UnitPoint, faint: Bool = false) {
        draw(
            resolve(
                Text(verbatim: string).font(.caption2).foregroundStyle(faint ? TrackStyle.faintText : TrackStyle.text)),
            at: point, anchor: anchor)
    }

    private func drawSymbol(_ name: String, at point: CGPoint, size: CGFloat = 9) {
        draw(
            resolve(
                Text(Image(systemName: name)).font(.system(size: size, weight: .medium))
                    .foregroundStyle(TrackStyle.text)),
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

    /// The room before the unfolded track's lines: the widest of the laps' names, `laps` of them, and
    /// some, as `drawLaps` draws them.
    static func lead(laps: Int, in context: GraphicsContext) -> CGFloat {
        let widths = (1...max(laps, 1)).map { lap in
            context.resolve(Text(verbatim: String(localized: "Lap \(lap)")).font(.caption2))
                .measure(in: CGSize(width: 200, height: 40)).width
        }
        return ((widths.max() ?? 0) + 8).rounded(.up)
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

/// The unfolded track as it unrolls, `shown` of it from the top: from none to all as the card unfolds.
private struct TrackUnroll: ViewModifier, Animatable {
    var shown: CGFloat

    var animatableData: CGFloat {
        get { shown }
        set { shown = newValue }
    }

    func body(content: Content) -> some View {
        content.mask(alignment: .top) {
            GeometryReader { proxy in
                Rectangle().frame(height: proxy.size.height * shown)
            }
        }
    }
}
