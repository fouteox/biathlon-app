#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Piste juste » mockups: the laps' lines of « Piste fluide », each dot placed by
    // `LabTrueEstimator`. `juste-arrivee` times the stretch to a range at the arrival on it and puts
    // the dot where the athlete most likely is; `juste-profil` reads the course's heights too;
    // `juste-bande` draws, behind each estimated dot, the trail where the athlete is eight times out
    // of ten; `juste-replay` skis each stretch of a replay as the heights have it. The « Piste
    // réaliste » mockups are the same screen, their estimator reading the heights as a skier skis
    // them (`LabTerrainReading`). `--lab-truth` draws where the sample says each athlete really is.

    /// A mockup's screen: the race, the track, then the standings at the last point anyone passed.
    struct LabJusteScreen: View {
        let options: LabTrueEstimator.Options
        /// Whether a trail behind each estimated dot shows where the athlete likely is.
        var band = false

        var body: some View {
            List {
                Section {
                    LabRaceHeader(state: options.replay ? "Replay" : "En direct")
                }
                LabJusteSection(options: options, band: band)
                LabTrackStandings()
            }
        }
    }

    /// The race at a date as `LabTrueEstimator` places it, with each estimated dot's band and the
    /// point it skis to.
    struct LabJusteFrame {
        let snapshot: LabTrackSnapshot
        /// By bib, in km of the leg.
        let bands: [String: ClosedRange<Double>]
        /// By bib.
        let nexts: [String: LabNextPoint]

        init(model: LabModel, estimator: LabTrueEstimator, at date: Date) {
            let race = model.race
            let leader = race.latestPoint.flatMap { race.standings(at: $0).first?.athlete.bib }
            var bands: [String: ClosedRange<Double>] = [:]
            var nexts: [String: LabNextPoint] = [:]
            let dots = race.athletes.map { athlete in
                let placement = estimator.placement(of: athlete, in: race, at: date)
                let estimate = placement.estimate
                bands[athlete.bib] = placement.band
                nexts[athlete.bib] = placement.next
                var loopProgress: Double?
                if case .penaltyLoop = estimate.position.state {
                    // From the way off the range, which the feed's range exit would tell.
                    let exit = model.run.rangeVisit(of: athlete.bib, shooting: athlete.shootings.count)?.upperBound
                    loopProgress = max(0, exit.map { date.timeIntervalSince($0) } ?? 0) / LabCourse.penaltyLoopTime
                }
                return LabTrackDot(
                    athlete: athlete, position: estimate.position, favorite: model.favorites.contains(athlete),
                    leader: athlete.bib == leader, timed: estimate.timed, loopProgress: loopProgress,
                    certainty: estimate.certainty, overdue: estimate.overdue)
            }
            snapshot = LabTrackSnapshot(date: date, course: model.course, dots: dots)
            self.bands = bands
            self.nexts = nexts
        }

        /// "à 40 m près": half the band, to 10 m.
        func precision(of dot: LabTrackDot) -> String? {
            guard dot.position.state == .course, !dot.timed, let band = bands[dot.id] else { return nil }
            let half = max(10, ((band.upperBound - band.lowerBound) * 500 / 10).rounded() * 10)
            return "à \(Int(half)) m près"
        }

        /// "au tir dans 35 à 48 s": when the next point should time the athlete, eight times out of ten.
        func window(of dot: LabTrackDot) -> String? {
            guard dot.position.state == .course, !dot.timed, let next = nexts[dot.id] else { return nil }
            let low = max(0, Int(next.window.lowerBound.timeIntervalSince(snapshot.date).rounded(.down)))
            let high = max(1, Int(next.window.upperBound.timeIntervalSince(snapshot.date).rounded(.up)))
            func lapse(_ seconds: Int) -> String {
                seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min " + String(format: "%02d", seconds % 60)
            }
            let span =
                low == 0
                ? "moins de \(lapse(high))"
                : low == high ? lapse(high) : high < 60 ? "\(low) à \(high) s" : "\(lapse(low)) à \(lapse(high))"
            return (next.shooting == nil ? "au pointage dans " : "au tir dans ") + span
        }

        /// What the athlete is doing, as « Piste fluide » tells it; with `told`, how sure the place
        /// is and when the next point should time them.
        func description(_ dot: LabTrackDot, told: Bool, separator: String = " · ") -> String {
            let said = snapshot.fluidDescription(dot, separator: separator)
            guard told else { return said }
            return ([said] + [precision(of: dot), window(of: dot)].compactMap(\.self)).joined(separator: separator)
        }
    }

    /// The section's estimator, made once the model is at hand and kept across frames.
    final class LabTrueEstimators {
        private var made: LabTrueEstimator?

        func estimator(_ options: LabTrueEstimator.Options, for model: LabModel) -> LabTrueEstimator {
            if let made, made.options == options, made.course == model.course { return made }
            let estimator = LabTrueEstimator(options: options, run: model.run, course: model.course)
            made = estimator
            return estimator
        }
    }

    /// The track in a card, moving with the race, the race in a line beneath it, then the athlete
    /// tapped, as `LabFluidSection` draws it; with `band`, a trail behind each estimated dot wider
    /// than it, and how sure the place of the athlete tapped is and when their next point is due.
    struct LabJusteSection: View {
        let options: LabTrueEstimator.Options
        let band: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme
        @State private var frozen: LabJusteFrame?
        @State private var selection = labLaunchArgument(after: "--lab-select")
        @State private var cache = LabTrackCache()
        @State private var estimators = LabTrueEstimators()
        private let showsTruth = ProcessInfo.processInfo.arguments.contains("--lab-truth")

        var body: some View {
            let drawing = LabFluidTrack(course: model.course)
            let course = LabTrackCourse(model: model)
            let estimator = estimators.estimator(options, for: model)
            let frame =
                frozen ?? LabJusteFrame(model: model, estimator: estimator, at: model.race.updatedAt ?? .now)
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    track(drawing: drawing, course: course, estimator: estimator)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: "Piste, un point par athlète"))
                        .accessibilityValue(Text(verbatim: frame.snapshot.fluidSummary))
                    Text(verbatim: frame.snapshot.status.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    LabFluidLegend(relay: model.course.isRelay, overdue: !options.replay, truth: showsTruth)
                    if band { LabBandLegend() }
                }
                .padding(.vertical, 4)
                selected(in: frame)
            } header: {
                HStack {
                    Text(verbatim: "Sur la piste")
                    Spacer()
                    if !options.replay {
                        Button {
                            frozen =
                                frozen == nil
                                ? LabJusteFrame(model: model, estimator: estimator, at: raceDate(at: .now)) : nil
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
                if ProcessInfo.processInfo.arguments.contains("--lab-paused"), frozen == nil {
                    frozen = LabJusteFrame(model: model, estimator: estimator, at: raceDate(at: .now))
                }
            }
        }

        private func raceDate(at real: Date) -> Date {
            let date = model.clock.raceDate(at: real)
            // Under Reduce Motion the dots step from second to second.
            return reduceMotion ? Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) : date
        }

        private func track(drawing: LabFluidTrack, course: LabTrackCourse, estimator: LabTrueEstimator) -> some View {
            ZStack {
                Canvas { context, size in
                    drawing.drawCourse(
                        on: cache.geometry(in: size, course: course, build: drawing.geometry), in: context)
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30, paused: frozen != nil)) {
                    timeline in
                    Canvas { context, size in
                        let geometry = cache.geometry(in: size, course: course, build: drawing.geometry)
                        let frame =
                            frozen ?? LabJusteFrame(model: model, estimator: estimator, at: raceDate(at: timeline.date))
                        let unglided = drawing.place(frame.snapshot, on: geometry)
                        let placed = cache.glide(unglided, at: timeline.date, animated: !reduceMotion && frozen == nil)
                        if band {
                            drawBands(frame: frame, placed: placed, unglided: unglided, on: geometry, in: context)
                        }
                        if showsTruth {
                            drawTruth(
                                drawing.place(LabTrackSnapshot(truthOf: model, at: frame.snapshot.date), on: geometry),
                                against: placed, in: context)
                        }
                        drawing.drawAthletes(
                            placed, snapshot: frame.snapshot, selection: selection, on: geometry, in: context)
                    }
                }
            }
            .frame(height: drawing.height)
            .overlay(alignment: .topLeading) {
                if let frozen {
                    Label {
                        Text(
                            verbatim:
                                "En pause à \(frozen.snapshot.date.formatted(.dateTime.hour().minute().second()))")
                    } icon: {
                        Image(systemName: "pause.circle.fill")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .contentShape(.rect)
            .gesture(
                SpatialTapGesture()
                    .onEnded { tap in
                        let tapped = cache.nearest(to: tap.location)?.id
                        selection = tapped == selection ? nil : tapped
                    })
        }

        /// Behind each estimated dot on a lap's line, the trail where the athlete is eight times out
        /// of ten: densest at the dot's edges, fading out to the slowest tenth's place and the
        /// fastest's. A band narrower than the dot doesn't show: the dot is as sure as it looks.
        private func drawBands(
            frame: LabJusteFrame, placed: [LabPlacedDot], unglided: [LabPlacedDot], on geometry: LabFluidTrack.Geometry,
            in context: GraphicsContext
        ) {
            let course = frame.snapshot.course
            let targets = Dictionary(unglided.map { ($0.id, $0.point) }) { first, _ in first }
            for spot in placed {
                guard spot.dot.position.state == .course, let band = frame.bands[spot.id],
                    let target = targets[spot.id]
                else { continue }
                let lap = course.lap(at: spot.dot.position.km)
                let offset = Double(lap - 1) * course.lapKm
                // From the dot as drawn, gliding, by what the band reaches before and past it.
                let low = spot.point.x - (target.x - geometry.x(inLap: band.lowerBound - offset))
                let high = spot.point.x + (geometry.x(inLap: band.upperBound - offset) - target.x)
                guard high - low > 2 * spot.radius else { continue }
                let height = spot.radius * 2
                let rect = CGRect(x: low, y: spot.point.y - height / 2, width: high - low, height: height)
                func location(_ x: CGFloat) -> CGFloat { min(max((x - low) / (high - low), 0), 1) }
                let color = bandColor(of: spot.dot).opacity(colorScheme == .dark ? 0.6 : 0.5)
                let gradient = Gradient(stops: [
                    .init(color: color.opacity(0), location: 0),
                    .init(color: color, location: location(spot.point.x - spot.radius)),
                    .init(color: color, location: location(spot.point.x + spot.radius)),
                    .init(color: color.opacity(0), location: 1),
                ])
                context.fill(
                    Path(roundedRect: rect, cornerRadius: height / 2),
                    with: .linearGradient(
                        gradient, startPoint: CGPoint(x: low, y: rect.midY), endPoint: CGPoint(x: high, y: rect.midY)))
            }
        }

        private func bandColor(of dot: LabTrackDot) -> Color {
            if dot.favorite { return .accentColor }
            if dot.leader { return Color(uiColor: .label) }
            return Color(uiColor: .systemGray)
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

        /// The athlete tapped, as their row in the standings reads, with what they are doing and how
        /// sure their place is.
        @ViewBuilder private func selected(in frame: LabJusteFrame) -> some View {
            if let selection, let dot = frame.snapshot.dots.first(where: { $0.id == selection }) {
                HStack(spacing: 12) {
                    NationMark(code: dot.athlete.nation)
                    VStack(alignment: .leading, spacing: 2) {
                        RowName(name: dot.name, highlighted: dot.favorite)
                        Text(verbatim: (dot.leader ? "En tête · " : "") + frame.description(dot, told: band))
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

    /// What the trail and the ranges of the athlete tapped mean, in a frequency rather than a
    /// percentage.
    struct LabBandLegend: View {
        var body: some View {
            HStack(spacing: 6) {
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(uiColor: .systemGray).opacity(0), location: 0),
                                .init(color: Color(uiColor: .systemGray).opacity(0.5), location: 0.5),
                                .init(color: Color(uiColor: .systemGray).opacity(0), location: 1),
                            ], startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: 26, height: 7)
                Text(verbatim: "Traînée et fourchettes : justes 8 fois sur 10")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(
                    verbatim: "Traînée derrière un point estimé, fourchettes de l’athlète touché : "
                        + "justes 8 fois sur 10. Plus elles sont larges, moins sa place est sûre."))
        }
    }
#endif
