#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Piste précise » mockups: the laps' lines, each dot placed by `LabTrueEstimator` under
    // `LabRealism.precis(for:replay:)`, the band where the athlete is eight times out of ten drawn for the
    // favourite and the athlete tapped only, and only once it outgrows the dot: on a phone's line the
    // dot already spans some 110 to 180 m of the lap, wider than the band nineteen times out of
    // twenty. `precis-trainee` fades a trail out from the dot to the band's ends, `precis-capsule`
    // stretches the dot into a capsule as long as the band; `precis-repliee` draws the capsule on the
    // three laps the race is on, as « Finitions » folds them; `precis-replay` replays the race under
    // the rule it tells. The athlete tapped is told « à 30 m près » in words either way.

    /// How the band of the favourite and of the athlete tapped is drawn.
    enum LabBandMark {
        /// A fill densest at the dot, fading out to the band's ends: no edge to take for a limit
        /// (MacEachren et al. 2012; Correll and Gleicher 2014 on gradients against error bars).
        case trail
        /// The dot stretched along the line into a capsule as long as the band, faintly filled and
        /// edged: its ends read at a glance, but an edge invites reading the capsule as a size or a
        /// hard limit (Padilla et al. 2017 and Ruginski et al. 2016 on hurricane cones).
        case capsule
    }

    /// Where a lap's metre is across a track's geometry: what the band needs of both tracks.
    protocol LabLapAxis {
        func x(inLap km: Double) -> CGFloat
    }

    extension LabFluidTrack.Geometry: LabLapAxis {}
    extension LabFoldedTrack.Geometry: LabLapAxis {}

    extension LabTrueEstimator {
        /// « à 30 m près »: half the band where the athlete is eight times out of ten, to 10 m, as
        /// `LabJusteFrame.precision` says it; only for « Piste précise »'s band, of an athlete
        /// estimated on the course.
        func margin(of athlete: LiveRace.Athlete, in race: LiveRace, at date: Date) -> String? {
            guard options.realism?.calibratedBand == true else { return nil }
            let placement = placement(of: athlete, in: race, at: date)
            guard placement.estimate.position.state == .course, !placement.estimate.timed,
                let band = placement.band
            else { return nil }
            let half = max(10, ((band.upperBound - band.lowerBound) * 500 / 10).rounded() * 10)
            return "à \(Int(half)) m près"
        }
    }

    /// A mockup's screen: the race, the track, then the standings at the last point anyone passed.
    struct LabPreciseScreen: View {
        let replay: Bool
        let mark: LabBandMark
        /// The three laps the race is on rather than every lap.
        var folded = false
        @Environment(LabModel.self) private var model

        var body: some View {
            List {
                Section {
                    LabRaceHeader(state: replay ? "Replay" : "En direct")
                }
                LabPreciseSection(
                    options: .init(
                        profile: true, replay: replay, realism: .precis(for: model.run.format, replay: replay)),
                    mark: mark, folded: folded)
                LabTrackStandings()
            }
        }
    }

    /// The track in a card, moving with the race, the race in a line beneath it, then the athlete
    /// tapped with how sure their place is, as `LabJusteSection` draws them; the band of the
    /// favourite and of the athlete tapped as `mark` has it.
    struct LabPreciseSection: View {
        let options: LabTrueEstimator.Options
        let mark: LabBandMark
        let folded: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme
        @State private var frozen: LabJusteFrame?
        @State private var selection = labLaunchArgument(after: "--lab-select")
        @State private var cache = LabTrackCache()
        @State private var estimators = LabTrueEstimators()
        private let showsTruth = ProcessInfo.processInfo.arguments.contains("--lab-truth")

        var body: some View {
            let course = LabTrackCourse(model: model)
            let estimator = estimators.estimator(options, for: model)
            let frame =
                frozen ?? LabJusteFrame(model: model, estimator: estimator, at: model.race.updatedAt ?? .now)
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Group {
                        if folded {
                            let window = LabFoldedTrack.window(for: frame.snapshot)
                            track(LabFoldedTrack(course: model.course, window: window), course: course)
                        } else {
                            track(LabFluidTrack(course: model.course), course: course)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "Piste, un point par athlète"))
                    .accessibilityValue(Text(verbatim: summary(of: frame)))
                    Text(verbatim: frame.snapshot.status.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    LabFluidLegend(relay: model.course.isRelay, overdue: !options.replay, truth: showsTruth)
                    LabPreciseLegend(mark: mark)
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

        /// The race in a phrase, then how sure the favourite's place is, for VoiceOver.
        private func summary(of frame: LabJusteFrame) -> String {
            let sure = frame.snapshot.dots.filter(\.favorite).compactMap { dot in
                frame.precision(of: dot).map { "\(dot.name) \($0)" }
            }
            return ([frame.snapshot.fluidSummary] + sure).joined(separator: ". ")
        }

        private func raceDate(at real: Date) -> Date {
            let date = model.clock.raceDate(at: real)
            // Under Reduce Motion the dots step from second to second.
            return reduceMotion ? Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) : date
        }

        private func track<Drawing: LabTrackDrawing>(_ drawing: Drawing, course: LabTrackCourse) -> some View
        where Drawing.Geometry: LabLapAxis {
            let estimator = estimators.estimator(options, for: model)
            return ZStack {
                Canvas { context, size in
                    drawing.drawCourse(on: drawing.geometry(in: size, course: course), in: context)
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30, paused: frozen != nil)) {
                    timeline in
                    Canvas { context, size in
                        let geometry = drawing.geometry(in: size, course: course)
                        let frame =
                            frozen ?? LabJusteFrame(model: model, estimator: estimator, at: raceDate(at: timeline.date))
                        let unglided = drawing.place(frame.snapshot, on: geometry)
                        let placed = cache.glide(unglided, at: timeline.date, animated: !reduceMotion && frozen == nil)
                        drawBands(
                            frame: frame, placed: placed, unglided: unglided, over: false, on: geometry, in: context)
                        if showsTruth {
                            drawTruth(
                                drawing.place(LabTrackSnapshot(truthOf: model, at: frame.snapshot.date), on: geometry),
                                against: placed, in: context)
                        }
                        drawing.drawAthletes(
                            placed, snapshot: frame.snapshot, selection: selection, on: geometry, in: context)
                        drawBands(
                            frame: frame, placed: placed, unglided: unglided, over: true, on: geometry, in: context)
                    }
                }
            }
            .frame(height: drawing.height)
            .overlay(alignment: .bottomLeading) {
                // Beneath the lines, clear of the names over the dots.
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
                    .background(.background)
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

        /// The band of the favourite and of the athlete tapped, around their dot as drawn, gliding:
        /// only where it reaches past the dot, which says the rest. Under the dots, the trail or the
        /// capsule's fill; `over` them, the capsule's edge, which a pack would hide.
        private func drawBands<Geometry: LabLapAxis>(
            frame: LabJusteFrame, placed: [LabPlacedDot], unglided: [LabPlacedDot], over: Bool, on geometry: Geometry,
            in context: GraphicsContext
        ) {
            if over, mark == .trail { return }
            let course = frame.snapshot.course
            let targets = Dictionary(unglided.map { ($0.id, $0.point) }) { first, _ in first }
            for spot in placed where spot.dot.favorite || spot.id == selection {
                guard spot.dot.position.state == .course, !spot.dot.timed, let band = frame.bands[spot.id],
                    let target = targets[spot.id]
                else { continue }
                let offset = Double(course.lap(at: spot.dot.position.km) - 1) * course.lapKm
                // From the dot as drawn, gliding, by what the band reaches before and past it.
                let low = min(
                    spot.point.x - spot.radius, spot.point.x - (target.x - geometry.x(inLap: band.lowerBound - offset)))
                let high = max(
                    spot.point.x + spot.radius, spot.point.x + (geometry.x(inLap: band.upperBound - offset) - target.x))
                guard high - low > 2 * spot.radius + 2 else { continue }
                let color = spot.dot.favorite ? Color.accentColor : Color(uiColor: .label)
                switch mark {
                case .trail:
                    let height = spot.radius * 2
                    let rect = CGRect(x: low, y: spot.point.y - height / 2, width: high - low, height: height)
                    func location(_ x: CGFloat) -> CGFloat { min(max((x - low) / (high - low), 0), 1) }
                    let ink = color.opacity(colorScheme == .dark ? 0.6 : 0.5)
                    let gradient = Gradient(stops: [
                        .init(color: ink.opacity(0), location: 0),
                        .init(color: ink, location: location(spot.point.x - spot.radius)),
                        .init(color: ink, location: location(spot.point.x + spot.radius)),
                        .init(color: ink.opacity(0), location: 1),
                    ])
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: height / 2),
                        with: .linearGradient(
                            gradient, startPoint: CGPoint(x: low, y: rect.midY),
                            endPoint: CGPoint(x: high, y: rect.midY)))
                case .capsule:
                    let height = spot.radius * 2 + 4
                    let rect = CGRect(x: low - 2, y: spot.point.y - height / 2, width: high - low + 4, height: height)
                    let capsule = Path(roundedRect: rect, cornerRadius: height / 2)
                    if over {
                        context.stroke(capsule, with: .color(color.opacity(0.8)), lineWidth: 1.25)
                    } else {
                        context.fill(capsule, with: .color(color.opacity(colorScheme == .dark ? 0.3 : 0.18)))
                    }
                }
            }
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

        /// The athlete tapped, as their row in the standings reads, with what they are doing, how
        /// sure their place is and when their next point is due.
        @ViewBuilder private func selected(in frame: LabJusteFrame) -> some View {
            if let selection, let dot = frame.snapshot.dots.first(where: { $0.id == selection }) {
                HStack(spacing: 12) {
                    NationMark(code: dot.athlete.nation)
                    VStack(alignment: .leading, spacing: 2) {
                        RowName(name: dot.name, highlighted: dot.favorite)
                        Text(verbatim: (dot.leader ? "En tête · " : "") + frame.description(dot, told: true))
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

    /// What the band means, in a frequency rather than a percentage (Kay et al. 2016).
    struct LabPreciseLegend: View {
        let mark: LabBandMark

        var body: some View {
            HStack(spacing: 6) {
                swatch
                    .frame(width: 26, height: 9)
                Text(verbatim: mark == .trail ? "Dans sa traînée 8 fois sur 10" : "Dans sa capsule 8 fois sur 10")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(
                    verbatim: (mark == .trail ? "Traînée" : "Capsule")
                        + " autour du favori et de l’athlète touché quand sa place est moins sûre que son point : "
                        + "il y est 8 fois sur 10."))
        }

        @ViewBuilder private var swatch: some View {
            switch mark {
            case .trail:
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.accentColor.opacity(0), location: 0),
                                .init(color: Color.accentColor.opacity(0.5), location: 0.4),
                                .init(color: Color.accentColor.opacity(0.5), location: 0.6),
                                .init(color: Color.accentColor.opacity(0), location: 1),
                            ], startPoint: .leading, endPoint: .trailing))
            case .capsule:
                Capsule()
                    .fill(Color.accentColor.opacity(0.18))
                    .stroke(Color.accentColor.opacity(0.75), lineWidth: 1)
            }
        }
    }
#endif
