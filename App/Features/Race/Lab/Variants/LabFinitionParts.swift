#if DEBUG
    import BiathlonKit
    import SwiftUI
    import UIKit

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
        /// Shown in the line's room while no dot is tapped, rather than the race in a phrase: the
        /// « Favori » mockups' favourite.
        var standIn: LabTrackStandIn?
        /// Shown in the line's room while no dot is tapped, over the rest: the « Écran final »'s
        /// résumé of an update told in words.
        var notice: LabFavoriSummary?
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
        /// The one-line track's labels and packs as drawn the frame before.
        @State private var miniMemory = LabMiniMemory()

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
                        let memory = LabMiniMemory.afresh ? nil : miniMemory
                        canvas(LabMiniTrack(memory: memory, fades: !reduceMotion && !paused), course: course)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "Piste, un point par athlète"))
                .accessibilityValue(
                    Text(verbatim: ([snapshot.fluidSummary] + margins(in: snapshot)).joined(separator: ". "))
                )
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

        /// « à 30 m près », under « Piste précise »'s placing: how sure the dot's place is.
        private func margin(of dot: LabTrackDot, at date: Date) -> String? {
            guard let placing else { return nil }
            return trueEstimators.estimator(placing, for: model).margin(of: dot.athlete, in: model.race, at: date)
        }

        /// What the athlete tapped is doing, and how sure their place is.
        private func tapLine(_ dot: LabTrackDot, in snapshot: LabTrackSnapshot) -> String {
            let said = (dot.leader ? "En tête · " : "") + snapshot.fluidDescription(dot)
            return margin(of: dot, at: snapshot.date).map { said + " · " + $0 } ?? said
        }

        /// The favourite and the athlete tapped, each with how sure their place is, for VoiceOver.
        private func margins(in snapshot: LabTrackSnapshot) -> [String] {
            snapshot.dots.filter { $0.favorite || $0.id == selection }.compactMap { dot in
                margin(of: dot, at: snapshot.date).map { "\(dot.name) \($0)" }
            }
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
                        .labShown(dot == nil && standIn == nil && notice == nil)
                    LabTrackStandInLine(standIn: dot == nil ? standIn : nil)
                        .labShown(dot == nil && standIn != nil && notice == nil)
                        .allowsHitTesting(dot == nil && standIn != nil && notice == nil)
                    if let notice {
                        LabTrackNoticeLine(notice: notice)
                            .labShown(dot == nil)
                    }
                    HStack(spacing: 10) {
                        NationMark(code: dot?.athlete.nation)
                        VStack(alignment: .leading, spacing: 1) {
                            RowName(name: dot?.name ?? " ", highlighted: dot?.favorite ?? false)
                                .font(.subheadline)
                            Text(verbatim: dot.map { tapLine($0, in: snapshot) } ?? " ")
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
        /// What the card's line shows while no dot is tapped, rather than the race in a phrase.
        var standIn: LabTrackStandIn?
        /// What the card's line shows over the rest while no dot is tapped.
        var notice: LabFavoriSummary?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        /// `--lab-paused` pauses the track at launch, for a screenshot.
        @State private var paused = ProcessInfo.processInfo.arguments.contains("--lab-paused")

        var body: some View {
            let form: LabFinitionTrackCard.Form =
                if let collapsed { collapsed.wrappedValue ? .mini : .full } else { .folded }
            Section {
                LabFinitionTrackCard(
                    estimation: estimation, form: form, paused: paused, placing: placing, standIn: standIn,
                    notice: notice
                )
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

    /// The standings header's button that opens the range's lanes: how many shoot, « Personne au
    /// tir » while none does, the lanes then waiting for the first to come. Always as wide, whatever it
    /// says: the header beside it never reflows as the count changes. At the largest sizes, the count
    /// alone, a badge by the range's symbol.
    struct LabRangeToggle: View {
        let count: Int
        @Binding var open: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            let large = dynamicTypeSize.isAccessibilitySize
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { open.toggle() }
            } label: {
                // The widest it ever says, unseen, gives its room; what it says now keeps to its end,
                // by the header's edge.
                ZStack(alignment: .trailing) {
                    Group {
                        label(large ? "30" : "30 au tir")
                        if !large { label("Personne au tir") }
                    }
                    .hidden()
                    label(words)
                }
                .lineLimit(1)
            }
            .font(.subheadline)
            .textCase(nil)
            .accessibilityLabel(Text(verbatim: open ? "Masquer le pas de tir" : "Afficher le pas de tir"))
            .accessibilityValue(Text(verbatim: LabRangeToggle.spoken(count)))
        }

        private func label(_ words: String) -> some View {
            HStack(spacing: 4) {
                Image(systemName: "scope")
                Text(verbatim: words)
                    .monospacedDigit()
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .imageScale(.small)
            }
        }

        private var words: String {
            if dynamicTypeSize.isAccessibilitySize { return "\(count)" }
            return count == 0 ? "Personne au tir" : "\(count) au tir"
        }

        /// "Personne au tir", "3 au tir".
        static func spoken(_ count: Int) -> String {
            count == 0 ? "Personne au tir" : labCount(count, "au tir", "au tir")
        }

        /// The lanes' header once open: "Pas de tir · personne", "Pas de tir · 3 au tir", as the
        /// range's row under the track says it.
        static func title(_ count: Int) -> String {
            "Pas de tir · " + (count == 0 ? "personne" : labCount(count, "au tir", "au tir"))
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
        /// Under Reduce Motion, whether each row an update moves dissolves into its new place as the
        /// row that stood there dissolves out, rather than appearing there at once.
        var dissolves = false
        /// Whether the card's height follows its rows' in the same spring when a row leaves or folds.
        /// The list resizes a row at once, whatever the transaction, the rows still sliding inside: the
        /// board then animates its own height in the rows' spring, laid out again at each frame, which
        /// the list follows. One board of the list at a time: see `LabBoardSprings`.
        var animatesHeight = false
        /// The rows shown folded into a line, out of the race. A row that folds or unfolds fades out
        /// then in, its two forms never over each other: crossfaded, the name would show twice.
        var folds: Set<String> = []
        let fresh: (String) -> Bool
        @ViewBuilder let row: (String) -> Row
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        /// The rows' height, once measured, on its way in `motion` when they change.
        @State private var height: CGFloat?
        /// The rows' height as last measured, for a change `LabBoardSprings` puts off.
        @State private var measured = LabBoardMeasure()
        /// How much of the card lies off screen, for where its rows sit while it waits to shrink.
        @State private var exposure = LabBoardExposure()
        /// Where the rows sit on the card while it is taller than they are: see `LabBoardHold`.
        @State private var hold = LabBoardHold()

        var body: some View {
            if animatesHeight {
                let _ = hold.note(
                    LabBoardHold.Rows(ids: ids, shape: shape, folds: folds),
                    fitted: height == nil || height == measured.height, exposure: exposure)
                Color.clear
                    .modifier(LabBoardHeightFrame(height: height))
                    .overlay {
                        LabBoardRowsPlacement(
                            footed: hold.footed, exposure: reduceMotion ? LabBoardExposure() : exposure
                        ) {
                            rows
                                .fixedSize(horizontal: false, vertical: true)
                                .onGeometryChange(for: CGFloat.self) {
                                    $0.size.height
                                } action: { new in
                                    // In the update that moves the rows, so in the same frame as their
                                    // slide, and in the same spring: the card's edge follows the last row's.
                                    // One board's height at a time, though: see `LabBoardSprings`.
                                    measured.height = new
                                    hold.sinking = false
                                    let motion = reduceMotion ? nil : motion
                                    let apply = { (springs: Bool) -> Bool in
                                        guard let old = height, old != measured.height else { return false }
                                        LabScrollProbe.board(from: old, to: measured.height, springs: springs)
                                        if springs { hold.springsUntil = .now + LabBoardSprings.settle }
                                        if hold.footed, measured.height < old {
                                            // The rows at the card's foot: the list scrolls back as much as
                                            // it shrinks. See `LabBoardHold`.
                                            hold.sinking = true
                                            LabBoardList.makeUp(
                                                old - measured.height, of: measured.cell,
                                                over: springs ? LabBoardSprings.settle : 0)
                                        }
                                        withAnimation(springs ? motion : nil) { height = measured.height }
                                        return true
                                    }
                                    guard let old = height else {
                                        LabScrollProbe.board(from: nil, to: new, springs: false)
                                        height = new
                                        return
                                    }
                                    if new < old {
                                        LabBoardSprings.shrinks(springs: motion != nil, apply)
                                    } else {
                                        LabBoardSprings.grows(springs: motion != nil, apply)
                                    }
                                }
                        }
                    }
                    // The list sizes its row a frame after the card asks, and centres it meanwhile:
                    // on top, the rows stay where they are while the card's edge moves. At the foot
                    // while the card shrinks with its rows there: see `LabBoardHold`.
                    .frame(maxHeight: .infinity, alignment: hold.sinking ? .bottom : .top)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { card in
                        guard let screen = LabBoardList.screen else { return }
                        let new = LabBoardExposure(card: card, screen: screen)
                        guard new != exposure else { return }
                        if LabScrollProbe.enabled { print("XEXPOSE above=\(new.above) below=\(new.below)") }
                        exposure = new
                    }
                    .modifier(LabBoardRowWatch())
                    .background { LabBoardList.Finder(measure: measured) }
                    .modifier(LabScrollProbeHook())
                    .listRowInsets(EdgeInsets())
            } else {
                rows
                    .modifier(LabScrollProbeHook())
                    .listRowInsets(EdgeInsets())
            }
        }

        private var rows: some View {
            VStack(spacing: 0) {
                if reduceMotion && dissolves {
                    // A place on the card per row, whoever stands in it: the one an update brings
                    // fades in once the one that was there has faded out, nothing sliding. Counted
                    // from the foot's side when the rows sit there: see `LabBoardHold.base`.
                    let base = hold.base
                    ForEach(ids.indices.map { $0 + base }, id: \.self) { place in
                        let index = place - base
                        let id = ids[index]
                        ZStack {
                            row(id)
                                .id(Form(id: id, folded: folds.contains(id)))
                                .transition(Self.fadeThrough)
                        }
                        .modifier(LabBoardRowBack(fresh: fresh(id), first: index == 0))
                    }
                } else {
                    ForEach(ids, id: \.self) { id in
                        // A row that folds or unfolds: one form fades out, then the other in, both
                        // on top of the row and within it as its height changes. A row's own content
                        // giving way to another goes the same way.
                        ZStack(alignment: .top) {
                            row(id)
                                .id(folds.contains(id))
                                .transition(Self.fadeThrough)
                        }
                        .clipped()
                        .opacity(hidden.contains(id) ? 0 : 1)
                        .modifier(LabBoardRowBack(fresh: fresh(id), first: id == ids.first))
                        // The row on its way to its new place passes over the others.
                        .zIndex(fresh(id) ? 1 : 0)
                    }
                }
            }
            .animation(reduceMotion ? (dissolves ? Self.dissolve : nil) : motion, value: ids)
            .animation(reduceMotion ? nil : motion, value: shape)
            .animation(.easeInOut(duration: 0.3), value: hidden)
        }

        /// Under Reduce Motion, a row's dissolve into its new place.
        static var dissolve: Animation { .easeInOut(duration: 0.3) }

        /// What a place on the card shows: a row, folded or not.
        private struct Form: Hashable {
            let id: String
            let folded: Bool
        }

        /// A row's content giving way to another in its place, the dissolve's time: the one there fades
        /// out, then the other fades in, text never over text. Crossfaded, two names would show
        /// one through the other halfway through.
        static var fadeThrough: AnyTransition {
            .asymmetric(
                insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.12)),
                removal: .opacity.animation(.easeIn(duration: 0.12)))
        }
    }

    /// A board's rows' height as last measured.
    final class LabBoardMeasure {
        var height: CGFloat = 0
        /// The list's row the board lies in.
        weak var cell: UICollectionViewCell?
    }

    /// Where a board's rows sit on its card while it is taller than they are, waiting to shrink
    /// (`LabBoardSprings`) or on its way, and how they keep still as it shrinks.
    ///
    /// When the first relay team out of the race went below, the list at its foot, the card kept the
    /// team's room half a second, a blank row at its foot, the rows below the team risen into their
    /// places; then the card shrank, the list scrolling 43 of its 50 points back, and every row came
    /// down 43 points. So the rows sit at the card's foot instead when its foot shows or lies less
    /// than 50 points below the screen and its top lies 600 points or more above it, room enough for
    /// any row gone: the rows above the team come down into its place, those below stay, the room
    /// above the screen. Decided as the card stops fitting its rows, for as long: decided at each pass
    /// from where the card lay, a reader scrolling its foot away during the wait sent every row 50
    /// points up at once (`--lab-board-undecided`, to measure against, Reduce Motion off).
    ///
    /// As the card shrinks, the board scrolls the list back as much, in the pass where the list takes
    /// each new height of its row (`LabBoardList.makeUp`), the card kept to its row's foot for the
    /// frame the list takes to follow: nothing on screen moves. On its own, the list made up a spring
    /// only at its very foot, where its end ran short, and not its first frames: the rows rose 6
    /// points; 150 points above its foot, none of it, the rows sliding up 50 points. Under Reduce
    /// Motion, where the card shrinks at once, none of it at all: the rows would rise 50 points in one
    /// frame, so they stayed at the card's top, a blank row at its foot half a second
    /// (`--lab-board-gap` keeps them there, under Reduce Motion or not, to measure against). Shrunk
    /// over 120 to 250 milliseconds instead, eased in or out, the list left 7 to 30 points of it, the
    /// rows sliding up as much. Under Reduce Motion too, the card's places, which a row dissolves into,
    /// are counted from its foot while the rows sit there, those below the team keeping theirs:
    /// `base`.
    @MainActor final class LabBoardHold {
        /// What sets the rows' heights: their order, their shapes, those folded.
        struct Rows: Equatable {
            let ids: [String]
            let shape: AnyHashable?
            let folds: Set<String>
        }

        /// `--lab-board-gap`, or `--lab-board-undecided`, which leaves the rows' place to
        /// `LabBoardRowsPlacement`: never at the foot here, nothing made up.
        private static let gap = ["--lab-board-gap", "--lab-board-undecided"].contains {
            ProcessInfo.processInfo.arguments.contains($0)
        }

        private var last: Rows?
        /// Whether the rows sit at the card's foot while it is taller than they are.
        private(set) var footed = false
        /// Under Reduce Motion, what the card's first place counts as: the rows gone from above the
        /// team while at the foot, the places below it keeping theirs.
        private(set) var base = 0
        /// Whether the card shrinks with its rows at its foot, the list a frame behind: the card keeps
        /// to the foot of its row meanwhile.
        var sinking = false
        /// Until when the card's height springs.
        var springsUntil = Date.distantPast

        /// The rows as an update leaves them, whether the card fitted them, and its place on screen.
        func note(_ rows: Rows, fitted: Bool, exposure: LabBoardExposure) {
            if fitted, springsUntil <= .now {
                footed = !Self.gap && exposure.below == 0 && exposure.above >= LabBoardExposure.most
            }
            guard rows != last else { return }
            if footed, let before = last?.ids.count, rows.ids.count < before {
                base += before - rows.ids.count
            }
            last = rows
        }
    }

    /// Places a board's rows on its card as `LabBoardHold` says. Off the main thread, at times.
    private struct LabBoardRowsPlacement: Layout {
        let footed: Bool
        /// The card's place on screen as the list moves, none under Reduce Motion: for
        /// `--lab-board-undecided`, the rows' place as before it was decided as the wait began.
        let exposure: LabBoardExposure
        private static let undecided = ProcessInfo.processInfo.arguments.contains("--lab-board-undecided")

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for rows in subviews {
                let size = rows.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                let spare = bounds.height - size.height
                let atFoot =
                    Self.undecided
                    ? spare > 0 && spare <= exposure.above && spare > exposure.below
                    : footed && spare > 0.5
                rows.place(
                    at: CGPoint(x: bounds.minX, y: atFoot ? bounds.maxY - size.height : bounds.minY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: size.height))
            }
        }
    }

    /// How much of a board's card lies off screen above and below, in steps of 50 points and up to
    /// 600, so that scrolling sets it now and then rather than at each frame.
    nonisolated struct LabBoardExposure: Equatable, Sendable {
        /// Above the screen, while the card's foot shows or lies near it; 0 otherwise.
        var above: CGFloat = 0
        /// Below the screen; 600 when the foot lies farther or the card is off screen.
        var below: CGFloat = Self.most

        private static let step: CGFloat = 50
        static let most: CGFloat = 600

        init() {}

        /// For a card at `card` on screen, in the list's `screen`, both in the window.
        init(card: CGRect, screen: CGRect) {
            let below = card.maxY - screen.maxY
            guard below < Self.most, card.maxY > screen.minY else { return }
            self.below = max(0, (below / Self.step).rounded(.down) * Self.step)
            above = min(Self.most, (max(0, screen.minY - card.minY) / Self.step).rounded(.down) * Self.step)
        }
    }

    /// The boards' heights, one at a time, and never while the list animates a section or a row coming
    /// in or going. Two rows of a list resizing in the same update send it to its top for that frame,
    /// wherever the reader had scrolled it: with both springing, the list showed its top every other
    /// frame, 17 to 31 frames each time, in 12 runs of 12 at its foot or in its middle. So a board
    /// springs only while no other does: one that shrinks waits for the other's spring to be over, its
    /// card a moment taller than its rows; one that grows takes its height at once instead, the frame
    /// after the update, its rows sliding into the room. Under Reduce Motion, where nothing springs,
    /// one that grows still waits for the frame after.
    ///
    /// The list's own updates count every row on screen at its estimate, 52 points, before measuring
    /// it again: a board, far taller than the screen, then leaves the content shorter than the screen,
    /// and the list sets itself at its top until the rows are measured, most often in the same pass,
    /// before anything is drawn. The resizes asked while the list animates a section coming in, though,
    /// come together in one update once the animation is over, 27 or 28 frames on, whose rows are
    /// measured a frame later or in the same: the first relay team out of the race went below as its
    /// row left the board above and the « Hors course » section came in, and the list set itself at
    /// its top again in each of 24 runs, showing it for a frame in 5, at its top, in its middle and at
    /// its foot, in 3 of 4 under Reduce Motion. So a board's height waits for that animation to be
    /// over, its card a moment taller or shorter than its rows: in none of 28 runs since did the list
    /// set itself at its top but within the pass that brings the section in, never drawn.
    ///
    /// Under Reduce Motion, a board that grows in an update where another shrinks waits three frames
    /// more: when the second pursuit athlete out of the race went below, « Hors course » on screen,
    /// his row leaving the board above for that one, both took their heights in the same pass and the
    /// list showed its top for a frame in 5 runs of 6; in none of 6 since. With the shrink springing,
    /// in none of 5 (`--lab-board-same-pass` resizes them in the same pass, to measure against).
    @MainActor enum LabBoardSprings {
        /// About how long `LabBoard`'s spring moves a height.
        static let settle: TimeInterval = 0.6
        /// About how long the list animates a section or a row coming in or going: 27 or 28 frames,
        /// measured.
        static let sectionSettle: TimeInterval = 0.5
        /// How long a board that grows waits for one that shrinks in the same update: three frames.
        private static let afterShrink: TimeInterval = 0.05
        /// `--lab-board-together`: every board's height on its way at once, to measure against.
        private static let together = ProcessInfo.processInfo.arguments.contains("--lab-board-together")
        /// `--lab-board-unsettled`: a board's height on its way while the list brings a section in, to
        /// measure against.
        private static let unsettled = ProcessInfo.processInfo.arguments.contains("--lab-board-unsettled")
        /// `--lab-board-same-pass`: a board that grows takes its height in the pass where another
        /// shrinks at once, to measure against.
        private static let samePass = ProcessInfo.processInfo.arguments.contains("--lab-board-same-pass")
        /// Until when a board's height springs.
        private static var busy = Date.distantPast
        /// Until when the list animates a section or a row coming in or going.
        private static var sectioning = Date.distantPast
        private static var shrank = false
        /// Whether a board of the update shrinks at once, which one that grows waits for.
        private static var shrankAtOnce = false
        private static var growing: [(springs: Bool, apply: (Bool) -> Bool)] = []
        private static var waiting = false

        /// A board shrinks: `apply(springs)` sets its height, and says whether it changed. Once the
        /// update is over, which may bring a section in.
        static func shrinks(springs: Bool, _ apply: @escaping (Bool) -> Bool) {
            if together {
                _ = apply(springs)
                return
            }
            shrank = true
            if !springs, !samePass { shrankAtOnce = true }
            endOfUpdate()
            let shrink = { @MainActor @Sendable in
                notesSections()
                if sectioning > .now { LabBoardList.dragIfAsked() }
                if springs { springWhenFree(apply) } else { once(after: sectioning) { _ = apply(false) } }
            }
            if unsettled { shrink() } else { DispatchQueue.main.async(execute: shrink) }
        }

        /// Once an update is over: whether it brought a section or a row of the list in or took one out,
        /// which the list then animates.
        private static func notesSections() {
            guard !unsettled, LabBoardList.reshaped() else { return }
            sectioning = .now + sectionSettle
        }

        /// A board grows: once the update is over, it springs if nothing else changed or springs,
        /// and takes its height at once otherwise.
        static func grows(springs: Bool, _ apply: @escaping (Bool) -> Bool) {
            if together {
                _ = apply(springs)
                return
            }
            growing.append((springs, apply))
            endOfUpdate()
        }

        private static func springWhenFree(_ apply: @escaping (Bool) -> Bool) {
            once(after: max(busy, sectioning)) {
                // Another board may have sprung meanwhile.
                guard busy <= .now else { return springWhenFree(apply) }
                if apply(true) { busy = .now + settle }
            }
        }

        private static func endOfUpdate() {
            guard !waiting else { return }
            waiting = true
            DispatchQueue.main.async {
                notesSections()
                once(after: sectioning) {
                    let alone = !shrank && growing.count == 1 && busy <= .now
                    let grown = growing
                    let waits = shrankAtOnce && !grown.isEmpty
                    shrank = false
                    shrankAtOnce = false
                    growing = []
                    waiting = false
                    let grow = {
                        for board in grown {
                            let springs = alone && board.springs
                            if board.apply(springs), springs { busy = .now + settle }
                        }
                    }
                    if waits { once(after: .now + afterShrink, grow) } else { grow() }
                }
            }
        }

        /// `action` now if `date` is past, else then, or later should the list bring another section
        /// in meanwhile.
        private static func once(after date: Date, _ action: @escaping () -> Void) {
            let wait = date.timeIntervalSinceNow
            guard wait > 0 else { return action() }
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                once(after: max(date, sectioning), action)
            }
        }
    }

    /// The list the boards lie in, as UIKit holds it: its sections and their rows, counted, which
    /// SwiftUI doesn't tell. The section of the rows out of the race comes in when the first team goes
    /// below, and may lie off screen, its board then never laid out.
    @MainActor enum LabBoardList {
        private static weak var list: UICollectionView?
        /// The rows of each section when last asked.
        private static var shape: [Int] = []

        /// The list's frame in its window: what of it shows, bars included.
        static var screen: CGRect? {
            list.map { $0.convert($0.bounds, to: nil) }
        }

        /// Whether the list's sections or their rows changed since last asked.
        static func reshaped() -> Bool {
            guard let list else { return false }
            let now = (0..<list.numberOfSections).map(list.numberOfItems(inSection:))
            defer { shape = now }
            return !shape.isEmpty && now != shape
        }

        /// What a board's card gives up that the list has yet to make up, the board's row, its height
        /// as the list last laid it out, and until when.
        private static var owed: CGFloat = 0
        private static weak var owing: UICollectionViewCell?
        private static var owingHeight: CGFloat = 0
        private static var owedUntil = Date.distantPast
        private static var sizes: NSKeyValueObservation?

        /// A board's card shrinks by `amount`, at once or in a spring `duration` long, the room it gives
        /// up above the screen: as the list takes each new height of the board's `cell`, a frame after
        /// the card's, it scrolls back as much, in the same pass, nothing on screen moving. See
        /// `LabBoardHold`.
        static func makeUp(_ amount: CGFloat, of cell: UICollectionViewCell?, over duration: TimeInterval) {
            guard let list, let cell, let height = laidOut(cell), amount > 0 else { return }
            owed = amount
            owing = cell
            owingHeight = height
            owedUntil = .now + duration + 0.25
            guard sizes == nil else { return }
            // Set as the list lays out its rows, before it draws them.
            sizes = list.observe(\.contentSize, options: [.old, .new]) { _, change in
                guard change.oldValue != change.newValue else { return }
                MainActor.assumeIsolated { LabBoardList.sized() }
            }
        }

        /// `cell`'s height as the list lays it out.
        private static func laidOut(_ cell: UICollectionViewCell) -> CGFloat? {
            guard let list, let path = list.indexPath(for: cell) else { return nil }
            return list.layoutAttributesForItem(at: path)?.size.height
        }

        /// The list's content took a new height: what the board's row gave up of what it owes, made up.
        private static func sized() {
            guard owed > 0, let list, let cell = owing, let height = laidOut(cell) else { return }
            guard Date.now < owedUntil else {
                owed = 0
                return
            }
            let step = min(owed, owingHeight - height)
            owingHeight = height
            guard step > 0 else { return }
            owed -= step
            let y = list.contentOffset.y
            if LabScrollProbe.enabled { print("XMAKEUP f=\(LabScrollProbe.frame) y=\(y) by=\(step)") }
            let target = CGPoint(x: list.contentOffset.x, y: max(-list.adjustedContentInset.top, y - step))
            if list.isTracking || list.isDecelerating {
                list.contentOffset = target
            } else {
                // Which also stops the scroll back the list starts, at its foot, as its content shrinks
                // at once: on top of what is made up here, it took the rows down 13 points after a row
                // folded, under Reduce Motion, 168 at accessibility extra large.
                list.setContentOffset(target, animated: false)
            }
        }

        /// `--lab-board-drag <points>`: the list scrolled that far, a tenth of a second into each wait
        /// for a section to come in, over a fifth, as a reader's finger would, to measure what the rows
        /// do then.
        private static let drag = labLaunchArgument(after: "--lab-board-drag").flatMap(Double.init)

        static func dragIfAsked() {
            guard let drag, let list else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                let start = list.contentOffset.y
                for step in 1...12 {
                    list.contentOffset.y = start + drag * Double(step) / 12
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        /// An empty view behind a board that hands the list holding it over, and the board its row.
        struct Finder: UIViewRepresentable {
            let measure: LabBoardMeasure

            func makeUIView(context: Context) -> FinderView {
                let view = FinderView()
                view.isUserInteractionEnabled = false
                view.measure = measure
                return view
            }

            func updateUIView(_ view: FinderView, context: Context) {
                view.measure = measure
            }

            final class FinderView: UIView {
                weak var measure: LabBoardMeasure?

                override func didMoveToWindow() {
                    super.didMoveToWindow()
                    var view = superview
                    var cell: UICollectionViewCell?
                    while let current = view, !(current is UICollectionView) {
                        cell = cell ?? current as? UICollectionViewCell
                        view = current.superview
                    }
                    if let cell { measure?.cell = cell }
                    guard let found = view as? UICollectionView, found !== LabBoardList.list else { return }
                    LabBoardList.list = found
                    LabBoardList.shape = []
                    LabBoardList.sizes = nil
                }
            }
        }
    }

    /// The board's row of the list, its size watched. Its height changes at each frame of the spring,
    /// and now and then, from one of those frames to the next, the list set itself at its top, for a
    /// frame or for good, wherever the reader had scrolled it: a row folding at the list's foot did it
    /// in 15 runs of 28. Watched, in none of 48, whether the size or the frame on screen is watched:
    /// what is watched goes nowhere, the watch is what counts, likely as it has the row sized in the
    /// pass that lays it out. `--lab-board-unwatched` leaves it out, to measure against.
    private struct LabBoardRowWatch: ViewModifier {
        static let unwatched = ProcessInfo.processInfo.arguments.contains("--lab-board-unwatched")

        func body(content: Content) -> some View {
            if Self.unwatched {
                content
            } else {
                content.onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { _ in
                }
            }
        }
    }

    /// A board row's background, tinted while it is fresh, and the line over it but the first's.
    private struct LabBoardRowBack: ViewModifier {
        let fresh: Bool
        let first: Bool

        func body(content: Content) -> some View {
            content
                .background {
                    ZStack {
                        Color(.secondarySystemGroupedBackground)
                        if fresh { Color.accentColor.opacity(0.12) }
                    }
                }
                .overlay(alignment: .top) {
                    Divider()
                        .padding(.leading, LabBoardCell.leading)
                        .opacity(first ? 0 : 1)
                }
        }
    }

    /// The board's height as a frame SwiftUI lays out again at each step of its animation, the value
    /// interpolated: an animated `frame` is laid out once, at its end, and the list would resize its
    /// row at once. Retargeted in flight, it keeps its velocity as the rows' slide does.
    private struct LabBoardHeightFrame: ViewModifier, Animatable {
        var height: CGFloat?

        var animatableData: CGFloat {
            get { height ?? 0 }
            set { height = newValue }
        }

        func body(content: Content) -> some View {
            content.frame(height: height)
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
