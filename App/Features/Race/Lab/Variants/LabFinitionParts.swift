#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Finitions » parts: a track card whose height the race never changes, the range as a strip
    // of thirty lanes, a relay team's legs a line each, and the probe that measures what moves.

    // MARK: - The track card

    /// The track's card: its lines, then one line that tells the race or, once a dot is tapped, who it
    /// is, in the same room; what the dots mean behind a button. Its height never changes with the race.
    struct LabFinitionTrackCard: View {
        enum Form: Equatable {
            /// The laps the race is on, three lines at most.
            case folded
            /// Every lap, a line each.
            case full
            /// The whole race on one short line.
            case mini
        }

        let estimation: LabEstimation
        let form: Form
        /// The reader's pause: the race as it was when they asked.
        var paused = false
        /// Out of sight, its animation stopped: the stage's other views.
        var hidden = false
        /// The line beneath, and a tap on a dot naming it; without, a tap goes to what holds the card.
        var footer = true
        /// The dots placed by the « Piste juste » estimator these options make, rather than by
        /// `estimation`'s.
        var placing: LabTrueEstimator.Options?
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var frozen: LabTrackSnapshot?
        /// `--lab-select <bib>` taps one at launch, for a screenshot.
        @State private var selection = labLaunchArgument(after: "--lab-select")
        @State private var cache = LabTrackCache()
        @State private var estimators = LabEstimators()
        @State private var trueEstimators = LabTrueEstimators()
        @State private var showsLegend = false

        var body: some View {
            let course = LabTrackCourse(model: model)
            let snapshot = frozen ?? race(at: model.race.updatedAt ?? .now)
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    switch form {
                    case .folded:
                        canvas(
                            LabFoldedTrack(course: model.course, window: LabFoldedTrack.window(for: snapshot)),
                            course: course)
                    case .full:
                        canvas(LabFluidTrack(course: model.course), course: course)
                    case .mini:
                        canvas(LabMiniTrack(), course: course)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "Piste, un point par athlète"))
                .accessibilityValue(Text(verbatim: snapshot.fluidSummary))
                .accessibilityHint(Text(verbatim: footer ? "Touchez un point pour identifier l’athlète." : ""))
                if footer {
                    footerLine(snapshot)
                }
            }
            .onChange(of: paused, initial: true) { _, paused in
                frozen = paused ? race(at: raceDate(at: .now)) : nil
            }
        }

        /// The race at `date`, each dot where the card's estimator places it.
        private func race(at date: Date) -> LabTrackSnapshot {
            if let placing {
                let estimator = trueEstimators.estimator(placing, for: model)
                return LabJusteFrame(model: model, estimator: estimator, at: date).snapshot
            }
            return LabTrackSnapshot(model: model, estimator: estimators.estimator(estimation, for: model), at: date)
        }

        private func raceDate(at real: Date) -> Date {
            let date = model.clock.raceDate(at: real)
            return reduceMotion ? Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) : date
        }

        private func canvas<Drawing: LabTrackDrawing>(_ drawing: Drawing, course: LabTrackCourse) -> some View {
            ZStack {
                Canvas { context, size in
                    drawing.drawCourse(on: drawing.geometry(in: size, course: course), in: context)
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30, paused: frozen != nil || hidden))
                { timeline in
                    Canvas { context, size in
                        let geometry = drawing.geometry(in: size, course: course)
                        let snapshot = frozen ?? race(at: raceDate(at: timeline.date))
                        let placed = cache.glide(
                            drawing.place(snapshot, on: geometry), at: timeline.date,
                            animated: !reduceMotion && frozen == nil)
                        drawing.drawAthletes(
                            placed, snapshot: snapshot, selection: selection, on: geometry, in: context)
                    }
                }
            }
            .frame(height: drawing.height)
            .overlay(alignment: .bottomLeading) {
                if let frozen {
                    Label {
                        Text(verbatim: "En pause à \(frozen.date.formatted(.dateTime.hour().minute().second()))")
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
                    },
                isEnabled: footer)
        }

        /// The race in a phrase, or the athlete tapped, in the same room; the legend's button, or the
        /// one that lets the athlete go.
        private func footerLine(_ snapshot: LabTrackSnapshot) -> some View {
            let dot = selection.flatMap { id in snapshot.dots.first { $0.id == id } }
            return HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    // Its room kept, so that a count appearing never makes the card taller; at the
                    // largest sizes, four lines, the words a little smaller rather than cut where the
                    // counts need more.
                    let large = dynamicTypeSize.isAccessibilitySize
                    Text(verbatim: snapshot.status.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(large ? 4 : 2, reservesSpace: true)
                        .minimumScaleFactor(large ? 0.6 : 1)
                        .labShown(dot == nil)
                    HStack(spacing: 10) {
                        NationMark(code: dot?.athlete.nation)
                        VStack(alignment: .leading, spacing: 1) {
                            RowName(name: dot?.name ?? " ", highlighted: dot?.favorite ?? false)
                                .font(.subheadline)
                            Text(
                                verbatim: dot.map { (($0.leader ? "En tête · " : "") + snapshot.fluidDescription($0)) }
                                    ?? " "
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                    }
                    .labShown(dot != nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Button {
                        showsLegend = true
                    } label: {
                        Label {
                            Text(verbatim: "Légende")
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                    }
                    .labShown(dot == nil)
                    .allowsHitTesting(dot == nil)
                    Button {
                        selection = nil
                    } label: {
                        Label {
                            Text(verbatim: "Fermer")
                        } icon: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .labShown(dot != nil)
                    .allowsHitTesting(dot != nil)
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .buttonStyle(.borderless)
                .popover(isPresented: $showsLegend) {
                    VStack(alignment: .leading, spacing: 12) {
                        LabFluidLegend(
                            relay: model.course.isRelay,
                            overdue: placing.map { !$0.replay } ?? (estimation == .approach),
                            truth: false)
                        Text(verbatim: "Touchez un point pour identifier l’athlète.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .presentationCompactAdaptation(.popover)
                }
            }
        }
    }

    /// The track's card in a section, a pause in its header and, when `collapsed` is given, the
    /// reader's choice between every lap and one short line.
    struct LabFinitionTrackSection: View {
        let estimation: LabEstimation
        var collapsed: Binding<Bool>?
        var pausable = true
        /// Head to head, those on the range: their lanes as a strip in a row under the track.
        var lanes: [LabRelayTeam]?
        var lanesOpen: Binding<Bool> = .constant(false)
        /// The « Piste juste » estimator's options, folded or not, rather than `estimation`.
        var placing: LabTrueEstimator.Options?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        /// `--lab-paused` pauses the track at launch, for a screenshot.
        @State private var paused = ProcessInfo.processInfo.arguments.contains("--lab-paused")

        var body: some View {
            let form: LabFinitionTrackCard.Form =
                if let collapsed { collapsed.wrappedValue ? .mini : .full } else { .folded }
            Section {
                LabFinitionTrackCard(estimation: estimation, form: form, paused: paused, placing: placing)
                    .padding(.vertical, 4)
                if let lanes {
                    LabLaneSlot(shooting: lanes, expanded: lanesOpen)
                }
            } header: {
                HStack(spacing: 16) {
                    Text(verbatim: "Sur la piste")
                    Spacer()
                    // Their words would break a letter at a time at the largest sizes: icons then.
                    if dynamicTypeSize.isAccessibilitySize {
                        controls.labelStyle(.iconOnly)
                    } else {
                        controls
                    }
                }
            }
        }

        @ViewBuilder private var controls: some View {
            Group {
                if pausable {
                    LabPauseButton(paused: $paused)
                }
                if let collapsed {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                            collapsed.wrappedValue.toggle()
                        }
                    } label: {
                        Label {
                            Text(verbatim: collapsed.wrappedValue ? "Déplier" : "Replier")
                        } icon: {
                            Image(systemName: collapsed.wrappedValue ? "chevron.down" : "chevron.up")
                        }
                    }
                }
            }
            .font(.subheadline)
            .textCase(nil)
        }
    }

    /// Pauses the track, or lets it go on.
    struct LabPauseButton: View {
        @Binding var paused: Bool

        var body: some View {
            Button {
                paused.toggle()
            } label: {
                Label {
                    Text(verbatim: paused ? "Reprendre" : "Pause")
                } icon: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                }
            }
        }
    }

    // MARK: - The range as a strip

    /// The range's thirty lanes on one line, the five targets of each a column of dots: full once
    /// down, red once missed, faint to shoot; a free lane, faint. The favorite's lane underlined.
    /// Always the same height, whoever shoots.
    struct LabLaneStrip: View {
        let teams: [LabRelayTeam]
        @ScaledMetric(relativeTo: .caption2) private var dot = 3.5

        var body: some View {
            let byLane = Dictionary(
                teams.compactMap { team -> (Int, LabRelayTeam)? in
                    guard case .range(_, let lane?, _) = team.live else { return nil }
                    return (lane, team)
                }, uniquingKeysWith: { first, _ in first })
            Canvas { context, size in
                let step = size.width / 30
                let gap = max(1, dot / 4)
                for lane in 1...30 {
                    let team = byLane[lane]
                    let x = step * (Double(lane) - 0.5)
                    let targets = team?.onRange?.targets ?? Array(repeating: .standing, count: 5)
                    for (index, target) in targets.enumerated() {
                        let y = Double(index) * (dot + gap) + dot / 2
                        let rect = CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot)
                        let shading: GraphicsContext.Shading =
                            switch target {
                            case .hit, .cleared: .style(.tint)
                            case .missed: .color(.red)
                            case .standing: .style(team == nil ? .quaternary : .tertiary)
                            }
                        context.fill(Path(ellipseIn: rect), with: shading)
                    }
                    if team?.highlighted == true {
                        let y = 5 * (dot + gap) + 1
                        context.fill(
                            Path(
                                roundedRect: CGRect(x: x - step / 2 + 1, y: y, width: step - 2, height: 2),
                                cornerRadius: 1),
                            with: .style(.tint))
                    }
                }
            }
            .frame(height: 5 * dot + 4 * max(1, dot / 4) + 4)
            .accessibilityHidden(true)
        }
    }

    /// The range's row: how many shoot and their lanes as a strip, or, once the reader asks, the
    /// thirty lanes with their flags. Only the reader changes its height.
    struct LabLaneSlot: View {
        let shooting: [LabRelayTeam]
        @Binding var expanded: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { expanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "scope")
                            .foregroundStyle(.secondary)
                        Text(verbatim: "Pas de tir")
                        Text(
                            verbatim: shooting.isEmpty
                                ? "· personne" : "· \(labCount(shooting.count, "au tir", "au tir"))"
                        )
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .foregroundStyle(.tint)
                    }
                    .font(.subheadline)
                    .lineLimit(1)
                    if expanded {
                        LabRangeOverview(teams: shooting, style: .marked)
                    } else {
                        LabLaneStrip(teams: shooting)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: expanded ? .contain : .ignore)
            .accessibilityLabel(Text(verbatim: "Pas de tir"))
            .accessibilityValue(
                Text(verbatim: shooting.isEmpty ? "Personne au tir" : labCount(shooting.count, "au tir", "au tir"))
            )
            .accessibilityHint(Text(verbatim: expanded ? "Replie les couloirs" : "Affiche les trente couloirs"))
            .accessibilityAddTraits(.isButton)
        }
    }

    // MARK: - A relay team's legs

    /// One of a team's four legs on one line, whatever it has done: its number, the athlete, each
    /// shooting as the results write it, then its time and rank once over, what it does while under
    /// way, « À venir » before. Never taller as the leg goes on.
    struct LabFinitionLegLine: View {
        /// A leg of a team out of the race: the one it stopped on, or one after it.
        enum Out {
            /// The reason, in words: « Abandon », « Doublé ».
            case stopped(irm: String)
            case neverOff
        }

        let leg: LabRelayTeam.Leg
        let number: Int
        let highlighted: Bool
        /// In a team out of the race, from its leg out on: what that leg says rather than its state.
        var out: Out?
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            let shots = leg.shots.filter(\.done).map(\.notation).joined(separator: " · ")
            RowStack(spacing: 12) { columns in
                Text(verbatim: "\(number)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: rankWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    RowName(name: leg.athlete.shortName ?? leg.athlete.name, highlighted: highlighted)
                        .font(.subheadline)
                        .opacity(waiting ? 0.45 : 1)
                    Text(verbatim: shots.isEmpty ? " " : "Tirs \(shots)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: columns.trailingAlignment, spacing: 1) {
                    Text(verbatim: trailing)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(leg.time == nil ? .secondary : .primary)
                    Text(verbatim: leg.rank.map { $0 == 1 ? "meilleur temps" : "\($0)e temps" } ?? " ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                // Its words whole, « Doublé » as « 1:13:18.9 »: the name gives way.
                .fixedSize(horizontal: out != nil, vertical: false)
            }
            // Its own words rather than the texts combined, whose blanks VoiceOver would read as pauses.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(
                    verbatim: "Relayeur \(number), " + (leg.athlete.shortName ?? leg.athlete.name)
                        + (highlighted ? ", favori" : ""))
            )
            .accessibilityValue(
                Text(
                    verbatim: [
                        trailing, leg.rank.map { $0 == 1 ? "meilleur temps" : "\($0)e temps" },
                        shots.isEmpty ? nil : "tirs \(shots)",
                    ]
                    .compactMap(\.self).joined(separator: ", ")))
        }

        private var waiting: Bool {
            if case .waiting = leg.live { return true }
            return false
        }

        private var trailing: String {
            switch out {
            case .stopped(let irm): return LabOutText.reason(irm, team: false)
            case .neverOff: return "Ne part pas"
            case nil: break
            }
            if let time = leg.time { return time.raceTime }
            switch leg.live {
            case .waiting: return "À venir"
            case .course(let km, _): return LabText.km(km)
            case .range: return "Au tir"
            case .penaltyLoop(let loops, _): return LabText.penaltyLoop(loops)
            case .finished: return "Relayé"
            case .out(let irm): return irm
            }
        }
    }

    /// A team's four legs in a sheet, live: the list under it never moves.
    struct LabTeamSheet: View {
        let bib: String
        @Environment(LabModel.self) private var model
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            let board = LabRelayBoard(model: model)
            NavigationStack {
                List {
                    if let team = board.teams[bib] {
                        Section {
                            LabTeamRow(team: team, course: model.course, style: .marked)
                        }
                        Section {
                            ForEach(team.legs.indices, id: \.self) { index in
                                LabLegRow(
                                    leg: team.legs[index], number: index + 1, style: .marked, course: model.course,
                                    highlighted: model.favorites.contains(team.legs[index].athlete))
                            }
                        } header: {
                            Text(verbatim: "Relayeurs")
                        }
                    }
                }
                .navigationTitle(Text(verbatim: board.teams[bib]?.name ?? ""))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: - The board

    /// The rows of the standings in a single row of the list, one card that never parts. The list
    /// draws each of its rows as a card of its own while they slide, the grouped background showing
    /// between them; here a row slides inside the card, over a background of its own, and the place it
    /// leaves shows the card.
    struct LabBoard<Row: View>: View {
        let ids: [String]
        /// How the rows slide to their new places. The list hands its rows a change without the
        /// animation it came with, so the board animates its own order.
        var motion: Animation? = .snappy(duration: 0.35)
        /// Besides the order, what changes the rows' heights: a row folded, a team's legs disclosed.
        /// The board animates it as it does the order, the list handing it over without animation.
        var shape: AnyHashable?
        /// Rows that take their new places unseen, under Reduce Motion, to fade in there once shown.
        var hidden: Set<String> = []
        /// Whether the card's height follows its rows' in the same spring when a row leaves or folds.
        /// The list resizes a row at once, whatever the transaction, the rows still sliding inside: the
        /// board then steps its own height a frame at a time, which the list follows.
        var animatesHeight = false
        let fresh: (String) -> Bool
        @ViewBuilder let row: (String) -> Row
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var height = LabBoardHeight()

        var body: some View {
            if animatesHeight {
                // The card's height drawn a frame at a time, the rows over it: the list takes a new
                // height at each frame, where an animated one it would take at once.
                TimelineView(.animation(paused: !height.moving)) { context in
                    Color.clear
                        .frame(height: height.value(at: context.date))
                }
                .overlay(alignment: .top) {
                    rows
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: { new in
                            guard height.placed else {
                                height.aim(at: new, now: .now, animated: false)
                                return
                            }
                            // The rows' slide starts once the update that moves them is over, which
                            // may take a few frames: the card's sets off then too.
                            Task { @MainActor in
                                height.aim(at: new, now: .now, animated: !reduceMotion)
                            }
                        }
                }
                .task(id: height.since) {
                    guard height.moving else { return }
                    try? await Task.sleep(for: .seconds(LabBoardHeight.lasting))
                    if !Task.isCancelled { height.settle() }
                }
                .listRowInsets(EdgeInsets())
            } else {
                rows
                    .listRowInsets(EdgeInsets())
            }
        }

        private var rows: some View {
            VStack(spacing: 0) {
                ForEach(ids, id: \.self) { id in
                    row(id)
                        .opacity(hidden.contains(id) ? 0 : 1)
                        .background {
                            ZStack {
                                Color(.secondarySystemGroupedBackground)
                                if fresh(id) { Color.accentColor.opacity(0.12) }
                            }
                        }
                        .overlay(alignment: .top) {
                            Divider()
                                .padding(.leading, LabBoardCell.leading)
                                .opacity(id == ids.first ? 0 : 1)
                        }
                        // The row on its way to its new place passes over the others.
                        .zIndex(fresh(id) ? 1 : 0)
                }
            }
            .animation(reduceMotion ? nil : motion, value: ids)
            .animation(reduceMotion ? nil : motion, value: shape)
            .animation(.easeInOut(duration: 0.3), value: hidden)
        }
    }

    /// The board's height on its way to its rows', in the spring they slide in.
    private struct LabBoardHeight {
        /// The rows' slide's.
        static let spring = Spring.snappy(duration: 0.35)
        /// How far behind its rows' slide the card's shrinking sets off: two frames, as measured on
        /// a recording, so that the card never cuts its last row on the way.
        static let lag: TimeInterval = 0.04
        /// How long its frames are drawn after it sets off.
        static let lasting = lag + spring.settlingDuration

        private var from: CGFloat?
        private var to: CGFloat?
        /// When it set off for `to`.
        private(set) var since = Date.distantPast
        /// Whether it is still on its way, its frames drawn.
        private(set) var moving = false
        /// Whether it has had a height yet.
        var placed: Bool { to != nil }

        func value(at date: Date) -> CGFloat? {
            guard let to, let from, moving else { return to }
            // A timeline just resumed may give a date from before it set off.
            return from + Self.spring.value(target: to - from, time: max(0, date.timeIntervalSince(since)))
        }

        /// The rows' new height: the board gets there from where it is, at once the first time.
        mutating func aim(at height: CGFloat, now: Date, animated: Bool) {
            guard height != to else { return }
            let start = animated ? value(at: now) ?? height : height
            from = start
            to = height
            // A card that grows goes first, its rows then sliding into room already there.
            since = height < start ? now.addingTimeInterval(Self.lag) : now
            moving = animated && start != height
        }

        /// Once the spring has settled: its frames no longer drawn.
        mutating func settle() {
            moving = false
        }
    }

    /// A list row's room around a row of the board: its insets and least height, as measured on the
    /// list's own rows under iOS 27, so that a board row is as tall as the row it replaces.
    enum LabBoardCell {
        static let leading: CGFloat = 20
        static let vertical: CGFloat = 14.83
        static let height: CGFloat = 44
    }

    extension View {
        /// The room a list row gives its content, for a row of the board.
        func labBoardCell(indent: CGFloat = 0) -> some View {
            padding(.leading, LabBoardCell.leading + indent)
                .padding(.trailing, LabBoardCell.leading)
                .padding(.vertical, LabBoardCell.vertical)
                .frame(maxWidth: .infinity, minHeight: LabBoardCell.height, alignment: .leading)
                .contentShape(.rect)
        }
    }

    /// A row of the board that opens something: greyed while pressed, as a list row.
    struct LabBoardPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(configuration.isPressed ? Color(.systemGray4) : .clear)
        }
    }

    // MARK: - The probe

    /// `--lab-measure`: the standings' header and rows tell where they are, and the probe prints what
    /// moved and when, in race seconds. `LABTOP t=<s> y=<the header's y, or « hors » once gone below>`
    /// when the content above the standings changes height; `LABSHIFT t=<s> dy=<points>` when the
    /// places the rows stand in on screen move while the header stays, whoever stands in them: a row's
    /// own move to another place leaves the places where they were, a block pushed by another doesn't.
    /// `LABROWS` once, the bottoms of the rows on screen.
    @MainActor final class LabShiftProbe {
        static let shared = LabShiftProbe()
        static let enabled = ProcessInfo.processInfo.arguments.contains("--lab-measure")
        /// The standings' header's id.
        static let header = "header"
        /// The screen's bottom, the home indicator's room off: an iPhone 17 Pro's.
        static let bottom: CGFloat = 874 - 34

        var raceSeconds: () -> Double = { 0 }
        private var frames: [String: CGRect] = [:]
        private var places: [CGFloat] = []
        private var top: CGFloat?
        private var scheduled = false
        private var listed = false

        func report(_ id: String, frame: CGRect?) {
            frames[id] = frame
            guard !scheduled else { return }
            scheduled = true
            // Once the layout pass that moved them is over, every row's frame in.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                self.evaluate()
            }
        }

        private func evaluate() {
            scheduled = false
            let seconds = Int(raceSeconds())
            let header = frames[Self.header].map(\.minY)
            let rows = frames.filter { $0.key != Self.header }.values
                .filter { $0.maxY > 0 && $0.minY < Self.bottom }.sorted { $0.minY < $1.minY }
            let now = rows.map(\.minY)
            let headerMoved = header.map { y in top.map { abs($0 - y) > 0.5 } ?? true } ?? (top != nil)
            if headerMoved, seconds > 0 || top != nil {
                print("LABTOP t=\(seconds) y=\(header.map { String(format: "%.1f", $0) } ?? "hors")")
            } else {
                let shared = min(now.count, places.count)
                let moved = (0..<shared).map { abs(now[$0] - places[$0]) }.max() ?? 0
                if moved > 0.5 {
                    print("LABSHIFT t=\(seconds) dy=\(String(format: "%.1f", moved))")
                }
            }
            if !listed, seconds > 0, !rows.isEmpty {
                listed = true
                print("LABROWS " + rows.map { String(format: "%.1f", $0.maxY) }.joined(separator: " "))
            }
            top = header
            places = now
        }
    }

    extension View {
        /// A row of the standings, for `--lab-measure`; nothing otherwise.
        @ViewBuilder func labProbed(_ id: String) -> some View {
            if LabShiftProbe.enabled {
                onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { frame in
                    LabShiftProbe.shared.report(id, frame: frame)
                }
                .onDisappear { LabShiftProbe.shared.report(id, frame: nil) }
            } else {
                self
            }
        }
    }
#endif
