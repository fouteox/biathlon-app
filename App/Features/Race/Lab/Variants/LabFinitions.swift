#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Finitions »: the combination C's screen, every format, live and replayed, put right where
    // its layout still moves under the reader. Nothing the race does pushes the standings: what comes
    // and goes has its room kept, shares a stage, sits in a bar pinned over the list, or waits for the
    // reader's tap. And the standings are one card, `LabBoard`, whose rows slide inside it: none of the
    // grey gaps the list opens between its own rows while they move.

    /// How a « Finitions » screen lays out what comes and goes.
    enum LabFinition {
        /// The combination C as it is, measured: `combinaison-c` with `--lab-measure`'s probe, its rows
        /// the list's own.
        case temoin
        /// Everything in the list's flow, in room the race never resizes: the laps folded to three
        /// lines, the range a strip of thirty lanes, the later point a row of its own, a relay team's
        /// legs in a sheet.
        case reserve
        /// One stage of fixed height over the standings, « Piste », « Pas de tir » and, in a relay,
        /// « Équipe », which follows the race until the reader picks; the later point in the
        /// standings' header.
        case scene
        /// The race on one short line in a bar pinned over the list, with the range's count or the
        /// point held and the later one; the whole track, the lanes and a team's legs in sheets.
        case bandeau
        /// Only the reader changes the layout: the track folded to one line until they unfold it, the
        /// lanes when they ask, a relay team's legs when they disclose it; the point held and the
        /// later one in a bar that never leaves.
        case repli
    }

    /// What a « Finitions » screen opens in a sheet.
    enum LabFinitionSheet: Identifiable, Hashable {
        case team(String)
        case track
        case range

        var id: Self { self }
    }

    /// A « Finitions » screen, live or replayed.
    struct LabFinitionScreen: View {
        let finition: LabFinition
        var replay = false
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var heldPointID: LiveRace.Point.ID?
        @State private var scrolling = false
        /// Eight or more on the range at once, until fewer than three.
        @State private var crowded = false
        /// The lanes unfolded: in the strip's room, or in their own section.
        @State private var rangeOpen = false
        @State private var trackCollapsed = true
        /// The stage's page, `nil` while it follows the race.
        @State private var stageChoice: LabStagePage?
        @State private var stageTeam: String?
        @State private var sheet: LabFinitionSheet?

        private var estimation: LabEstimation { replay ? .replay : .approach }
        private var headToHead: Bool { model.course.timesFromFirstStart }

        var body: some View {
            let board = LabRelayBoard(model: model)
            let race = model.race
            let held = race.points.first { $0.id == heldPointID }
            let offer = headToHead ? nil : LabPointOffer(race: race, held: held)
            let page = stageChoice ?? (crowded ? .range : .track)
            pinned(screen(board: board, offer: offer, page: page), board: board, offer: offer)
                .onChange(of: board.shooting.count, initial: true) { _, count in
                    let next =
                        crowded ? count >= LabPasDeTirDense.closesUnder : count >= LabPasDeTirDense.opensAt
                    guard next != crowded else { return }
                    // The témoin's lanes open over the list as C's do; elsewhere nothing moves but in place.
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { crowded = next }
                }
                .onChange(of: offer?.point.id) { _, id in
                    guard let point = race.points.first(where: { $0.id == id }) else { return }
                    AccessibilityNotification.Announcement("Nouveaux temps \(LabText.at(point, in: race))").post()
                }
                .sheet(item: $sheet) { sheet in
                    sheetContent(sheet)
                        .environment(model)
                }
                .onAppear {
                    let model = model
                    LabShiftProbe.shared.raceSeconds = { model.raceNow.timeIntervalSince(model.run.start) }
                }
        }

        @ViewBuilder private func screen(board: LabRelayBoard, offer: LabPointOffer?, page: LabStagePage) -> some View {
            if replay {
                LabChaptersPlayer(scrubs: true) {
                    sections(board: board, page: page)
                } accessory: {
                    bottom(offer: offer)
                }
            } else {
                List {
                    sections(board: board, page: page)
                }
                .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
                .safeAreaBar(edge: .bottom) {
                    bottom(offer: offer)
                }
            }
        }

        /// The bar over the list, the « bandeau »'s only.
        @ViewBuilder private func pinned(_ content: some View, board: LabRelayBoard, offer: LabPointOffer?)
            -> some View
        {
            if finition == .bandeau {
                content
                    .safeAreaBar(edge: .top) {
                        LabFinitionBar(
                            estimation: estimation, board: board, offer: offer, heldPointID: $heldPointID,
                            sheet: $sheet)
                    }
            } else {
                content
            }
        }

        @ViewBuilder private func sections(board: LabRelayBoard, page: LabStagePage) -> some View {
            Section {
                LabRaceHeader(state: replay ? "Replay" : "En direct")
            }
            switch finition {
            case .temoin:
                LabFluidSection(estimation: estimation, drawing: LabFluidTrack(course: model.course), pausable: !replay)
            case .reserve:
                LabFinitionTrackSection(
                    estimation: estimation, pausable: !replay, lanes: headToHead ? board.shooting : nil,
                    lanesOpen: $rangeOpen)
            case .scene:
                LabStageSection(
                    estimation: estimation, board: board, page: page, pausable: !replay, choice: $stageChoice,
                    team: $stageTeam)
            case .bandeau:
                EmptyView()
            case .repli:
                LabFinitionTrackSection(estimation: estimation, collapsed: $trackCollapsed, pausable: !replay)
            }
            if headToHead {
                LabFinitionOrderSections(
                    finition: finition, board: board, crowded: crowded,
                    quiet: crowded && (finition != .scene || page == .range) && (finition != .repli || rangeOpen),
                    rangeOpen: $rangeOpen
                ) { bib in
                    if finition == .scene {
                        stageTeam = bib
                        stageChoice = .team
                    } else {
                        sheet = .team(bib)
                    }
                }
            } else {
                LabFinitionHeldSections(
                    finition: finition, heldPointID: $heldPointID, scrolling: replay ? false : scrolling)
            }
        }

        /// Under the list, with an interval start: the témoin's pill, which comes and goes; the « repli »'s
        /// bar, which stays.
        @ViewBuilder private func bottom(offer: LabPointOffer?) -> some View {
            if !headToHead {
                switch finition {
                case .temoin:
                    LabComingPill(offer: offer, race: model.race) { heldPointID = $0 }
                case .repli:
                    LabPointBar(offer: offer, heldPointID: $heldPointID)
                default:
                    EmptyView()
                }
            }
        }

        @ViewBuilder private func sheetContent(_ sheet: LabFinitionSheet) -> some View {
            switch sheet {
            case .team(let bib):
                LabTeamSheet(bib: bib)
            case .track:
                NavigationStack {
                    List {
                        LabFluidSection(estimation: estimation, drawing: LabFluidTrack(course: model.course))
                    }
                    .navigationTitle(Text(verbatim: "Sur la piste"))
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium, .large])
            case .range:
                LabRangeSheet()
            }
        }
    }

    // MARK: - Head to head

    /// Everyone in race order, a row per athlete or team that moves when it passes a point, the
    /// range's room above as the screen's form keeps it.
    private struct LabFinitionOrderSections: View {
        let finition: LabFinition
        let board: LabRelayBoard
        let crowded: Bool
        /// The rows give their targets up for a count, the range's lanes drawing them.
        let quiet: Bool
        @Binding var rangeOpen: Bool
        /// A relay team tapped.
        let onTeam: (String) -> Void
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var order: [String] = []
        /// The teams disclosed: the témoin's favorite at first, as C; none in the « repli ».
        @State private var expanded: Set<String>?

        var body: some View {
            let shooting = board.shooting
            Group {
                if finition == .temoin && crowded || finition == .repli && rangeOpen {
                    Section {
                        LabRangeOverview(teams: shooting, style: .marked)
                            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    } header: {
                        Text(verbatim: "Pas de tir · \(labCount(shooting.count, "au tir", "au tir"))")
                    }
                }
                Section {
                    if finition == .temoin {
                        ForEach(order, id: \.self) { bib in
                            if let team = board.teams[bib] {
                                row(team)
                                    .labFresh(team.fresh)
                            }
                        }
                    } else {
                        let ids = order.filter { board.teams[$0] != nil }
                        if !ids.isEmpty {
                            LabBoard(ids: ids, fresh: { board.teams[$0]?.fresh == true }) { bib in
                                if let team = board.teams[bib] {
                                    boardRow(team)
                                }
                            }
                        }
                    }
                } header: {
                    header(shooting: shooting)
                }
            }
            .onChange(of: board.order, initial: true) { old, new in
                if finition == .temoin {
                    LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
                } else {
                    // The motion the board must bear, the row-moves study's: every row of an update
                    // slides at once, in one spring.
                    withAnimation(reduceMotion || order.isEmpty ? nil : .snappy(duration: 0.35)) { order = new }
                }
                // `--lab-measure`: a team disclosed that changes place drags its legs, and every row
                // between its two places moves by their height.
                guard LabShiftProbe.enabled, model.course.isRelay else { return }
                for bib in expanded ?? [] {
                    guard let from = old.firstIndex(of: bib), let to = new.firstIndex(of: bib), from != to else {
                        continue
                    }
                    let seconds = Int(model.raceNow.timeIntervalSince(model.run.start))
                    print("LABOPEN t=\(seconds) from=\(from) to=\(to)")
                }
            }
            .onAppear {
                guard expanded == nil else { return }
                expanded =
                    finition == .temoin ? Set(board.teams.values.filter(\.highlighted).map(\.bib)) : []
            }
        }

        private var title: String {
            model.course.isRelay ? "Équipes en ordre de course" : "Ordre de course"
        }

        @ViewBuilder private func header(shooting: [LabRelayTeam]) -> some View {
            if finition == .repli {
                HStack {
                    // Short, for the button beside it on one line.
                    Text(verbatim: "Ordre de course")
                        .labProbed(LabShiftProbe.header)
                    Spacer()
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { rangeOpen.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "scope")
                            Text(
                                verbatim: dynamicTypeSize.isAccessibilitySize
                                    ? "\(shooting.count)" : "\(shooting.count) au tir"
                            )
                            .monospacedDigit()
                            Image(systemName: rangeOpen ? "chevron.up" : "chevron.down")
                                .imageScale(.small)
                        }
                    }
                    .font(.subheadline)
                    .textCase(nil)
                    .accessibilityLabel(Text(verbatim: rangeOpen ? "Masquer le pas de tir" : "Afficher le pas de tir"))
                    .accessibilityValue(Text(verbatim: labCount(shooting.count, "au tir", "au tir")))
                }
            } else {
                Text(verbatim: title)
                    .labProbed(LabShiftProbe.header)
            }
        }

        /// The témoin's row, C's: a row of the list, a relay team a disclosure group.
        @ViewBuilder private func row(_ team: LabRelayTeam) -> some View {
            if model.course.isRelay {
                DisclosureGroup(isExpanded: isExpanded(team.bib)) {
                    ForEach(team.legs.indices, id: \.self) { index in
                        let leg = team.legs[index]
                        LabLegRow(
                            leg: leg, number: index + 1, style: .marked, course: model.course,
                            highlighted: model.favorites.contains(leg.athlete))
                    }
                } label: {
                    teamRow(team, layout: .slot)
                }
            } else {
                teamRow(team, layout: .slot)
            }
        }

        /// A row of the board: a relay team opens its legs, below it in the « repli », in a sheet or
        /// above the list elsewhere.
        @ViewBuilder private func boardRow(_ team: LabRelayTeam) -> some View {
            if !model.course.isRelay {
                teamRow(team, layout: .slot)
                    .labBoardCell()
            } else if finition == .repli {
                let open = expanded?.contains(team.bib) == true
                VStack(spacing: 0) {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                            isExpanded(team.bib).wrappedValue.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            teamRow(team, layout: .slot)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(open ? 90 : 0))
                        }
                        .labBoardCell()
                    }
                    .buttonStyle(LabBoardPress())
                    .accessibilityValue(Text(verbatim: open ? "Relayeurs affichés" : "Relayeurs masqués"))
                    .accessibilityHint(Text(verbatim: open ? "Masque ses relayeurs" : "Affiche ses relayeurs"))
                    if open {
                        ForEach(team.legs.indices, id: \.self) { index in
                            let leg = team.legs[index]
                            LabFinitionLegLine(
                                leg: leg, number: index + 1, highlighted: model.favorites.contains(leg.athlete)
                            )
                            .labBoardCell(indent: 20)
                            .overlay(alignment: .top) {
                                Divider().padding(.leading, LabBoardCell.leading + 20)
                            }
                        }
                    }
                }
            } else {
                Button {
                    onTeam(team.bib)
                } label: {
                    teamRow(team, layout: finition == .scene ? .slot : .strip)
                        .labBoardCell()
                }
                .buttonStyle(LabBoardPress())
                .accessibilityHint(
                    Text(verbatim: finition == .scene ? "Montre ses relayeurs au-dessus" : "Ouvre ses relayeurs"))
            }
        }

        private func teamRow(_ team: LabRelayTeam, layout: LabTeamRow.Layout) -> some View {
            LabTeamRow(team: team, course: model.course, style: .marked, layout: layout, quiet: quiet)
                .labProbed(team.bib)
        }

        private func isExpanded(_ bib: String) -> Binding<Bool> {
            Binding {
                expanded?.contains(bib) == true
            } set: { open in
                if open { expanded?.insert(bib) } else { expanded?.remove(bib) }
            }
        }
    }

    // MARK: - Interval start

    /// The standings at the point held: those timed there by rank, the others keeping their row until
    /// they pass it, those out of the race below. The point held and the later one where the form
    /// puts them: picker and pill as C, a row each, the section's header, or a bar.
    private struct LabFinitionHeldSections: View {
        let finition: LabFinition
        @Binding var heldPointID: LiveRace.Point.ID?
        let scrolling: Bool
        @Environment(LabModel.self) private var model
        @State private var watch = LabOutWatch()
        @State private var shown = LabShownRows()

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            let content = LabStableContent(model: model, point: held, untimedByPrevious: false, watch: watch)
            let offer = LabPointOffer(race: race, held: held)
            Group {
                Section {
                    if let held, [.temoin, .reserve, .scene].contains(finition) {
                        LabPointPicker(race: race, point: held, picked: $heldPointID)
                            .labProbed(LabShiftProbe.header)
                    }
                    if finition == .reserve {
                        LabOfferRow(offer: offer, race: race) { heldPointID = offer?.point.id }
                    }
                    if finition == .temoin {
                        ForEach(shown.main, id: \.self) { bib in
                            if let line = content.lines[bib] {
                                LabStableRow(line: line, highlighted: model.favorites.contains(line.athlete))
                                    .labFresh(line.fresh)
                                    .labProbed(bib)
                            }
                        }
                    } else {
                        let ids = shown.main.filter { content.lines[$0] != nil }
                        if !ids.isEmpty {
                            LabBoard(ids: ids, fresh: { content.lines[$0]?.fresh == true }) { bib in
                                if let line = content.lines[bib] {
                                    LabStableRow(line: line, highlighted: model.favorites.contains(line.athlete))
                                        .labBoardCell()
                                        .labProbed(bib)
                                }
                            }
                        }
                    }
                } header: {
                    if finition == .scene {
                        LabOfferHeader(offer: offer, race: race) { heldPointID = offer?.point.id }
                    } else if let held, [.bandeau, .repli].contains(finition) {
                        // The point held is in the bar: the header names it.
                        Text(verbatim: "Classement \(LabText.at(held, in: race))")
                            .labProbed(LabShiftProbe.header)
                    }
                }
                LabAsideSection(ids: shown.aside, lines: content.lines)
            }
            .onChange(of: race.latestPoint?.id, initial: true) { _, latest in
                if heldPointID == nil { heldPointID = latest ?? race.points.first?.id }
            }
            .labStepped(content.target, in: $shown, reference: held?.id, cascades: false, held: scrolling)
        }
    }

    // MARK: - The later point

    /// C's pill under the list, which comes once a later point has times and goes once taken.
    private struct LabComingPill: View {
        let offer: LabPointOffer?
        let race: LiveRace
        let take: (LiveRace.Point.ID) -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack {
                if let offer {
                    LabOfferPill(offer: offer, race: race) { take(offer.point.id) }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.25), value: offer?.point.id)
            .onChange(of: offer != nil) { _, shown in
                // `--lab-measure`: when the pill comes over the last rows, and when it goes.
                guard LabShiftProbe.enabled else { return }
                print("LABPILL t=\(Int(LabShiftProbe.shared.raceSeconds())) \(shown ? "on" : "off")")
            }
        }
    }

    /// The offer as a row of its own under the picker, always there: the later point and its count of
    /// times to show, or that there is none.
    private struct LabOfferRow: View {
        let offer: LabPointOffer?
        let race: LiveRace
        let take: () -> Void

        var body: some View {
            Button(action: take) {
                ZStack(alignment: .leading) {
                    Label {
                        Text(
                            verbatim: offer.map {
                                "\(LabText.point($0.point, in: race)) · \($0.count) temps · Afficher"
                            } ?? " "
                        )
                        .monospacedDigit()
                    } icon: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .foregroundStyle(.tint)
                    .fontWeight(.semibold)
                    .labShown(offer != nil)
                    Text(verbatim: "Pas de temps plus loin pour l’instant")
                        .foregroundStyle(.secondary)
                        .labShown(offer == nil)
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(offer == nil)
            .accessibilityLabel(
                Text(
                    verbatim: offer.map {
                        "Afficher le classement \(LabText.at($0.point, in: race)), \($0.count) temps"
                    }
                        ?? "Pas de temps plus loin pour l’instant"))
        }
    }

    /// The standings' header with the offer at its end, always the same height.
    private struct LabOfferHeader: View {
        let offer: LabPointOffer?
        let race: LiveRace
        let take: () -> Void

        var body: some View {
            HStack {
                Text(verbatim: "Classement")
                Spacer()
                Button(action: take) {
                    Label {
                        Text(verbatim: offer.map { "\(LabText.point($0.point, in: race)) · \($0.count) temps" } ?? " ")
                            .monospacedDigit()
                    } icon: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .labShown(offer != nil)
                .disabled(offer == nil)
                .accessibilityLabel(
                    Text(
                        verbatim: offer.map {
                            "Afficher le classement \(LabText.at($0.point, in: race)), \($0.count) temps"
                        }
                            ?? ""))
            }
            .textCase(nil)
        }
    }

    /// A bar under the list that never leaves, as a toolbar: the point held, and the later one once it
    /// has times.
    struct LabPointBar: View {
        let offer: LabPointOffer?
        @Binding var heldPointID: LiveRace.Point.ID?
        /// Whether it is a line of another bar, the player's, rather than a glass of its own.
        var inside = false
        @Environment(LabModel.self) private var model

        var body: some View {
            if inside {
                line
                    .frame(minHeight: 44)
            } else {
                GlassEffectContainer {
                    line
                        .padding(.horizontal, 20)
                        .frame(minHeight: 48)
                        .glassEffect(.regular, in: .capsule)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }

        /// The point held, and the later one once it has times.
        private var line: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            return HStack(spacing: 12) {
                if let held {
                    LabPointMenu(race: race, point: held, picked: $heldPointID)
                }
                Spacer(minLength: 0)
                Button {
                    heldPointID = offer?.point.id
                } label: {
                    Label {
                        Text(
                            verbatim: offer.map { "\(LabText.point($0.point, in: race)) · \($0.count) temps" }
                                ?? "À jour"
                        )
                        .monospacedDigit()
                    } icon: {
                        Image(systemName: offer == nil ? "checkmark" : "arrow.up.arrow.down")
                    }
                    .font(.subheadline.weight(offer == nil ? .regular : .semibold))
                }
                .disabled(offer == nil)
                .accessibilityLabel(
                    Text(
                        verbatim: offer.map {
                            "Afficher le classement \(LabText.at($0.point, in: race)), \($0.count) temps"
                        } ?? "Classement au dernier point"))
            }
        }
    }

    /// The point held, as a menu: « Tir 2 ».
    private struct LabPointMenu: View {
        let race: LiveRace
        let point: LiveRace.Point
        @Binding var picked: LiveRace.Point.ID?

        var body: some View {
            Menu {
                Picker(
                    selection: Binding {
                        point.id
                    } set: {
                        picked = $0
                    }
                ) {
                    ForEach(race.points) { option in
                        Text(verbatim: LabText.point(option, in: race)).tag(option.id)
                    }
                } label: {
                    Text(verbatim: "Point de passage")
                }
            } label: {
                Label {
                    Text(verbatim: LabText.point(point, in: race))
                } icon: {
                    Image(systemName: "chevron.up.chevron.down")
                }
                .labelStyle(LabTrailingIconLabelStyle())
                .font(.subheadline.weight(.semibold))
            }
            .accessibilityLabel(Text(verbatim: "Point de passage"))
            .accessibilityValue(Text(verbatim: LabText.point(point, in: race)))
        }
    }

    /// A label its icon after its title.
    private struct LabTrailingIconLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.title
                configuration.icon.imageScale(.small)
            }
        }
    }

    // MARK: - The stage

    /// What the stage shows.
    enum LabStagePage: Hashable {
        case track
        case range
        case team
    }

    /// One stage over the standings, its height the tallest of its pages: the track, the range's
    /// thirty lanes, a relay team's legs. It follows the race, the lanes while eight or more shoot,
    /// until the reader picks a page; « Suivre » lets it follow again.
    private struct LabStageSection: View {
        let estimation: LabEstimation
        let board: LabRelayBoard
        let page: LabStagePage
        var pausable = true
        @Binding var choice: LabStagePage?
        @Binding var team: String?
        @Environment(LabModel.self) private var model
        @State private var paused = false

        var body: some View {
            let relay = model.course.isRelay
            let shooting = board.shooting
            Section {
                Picker(selection: Binding(get: { page }, set: { choice = $0 })) {
                    Text(verbatim: "Piste").tag(LabStagePage.track)
                    Text(verbatim: "Pas de tir").tag(LabStagePage.range)
                    if relay {
                        Text(verbatim: "Équipe").tag(LabStagePage.team)
                    }
                } label: {
                    Text(verbatim: "Vue")
                }
                .pickerStyle(.segmented)
                ZStack(alignment: .top) {
                    LabFinitionTrackCard(estimation: estimation, form: .folded, paused: paused, hidden: page != .track)
                        .labShown(page == .track)
                        .allowsHitTesting(page == .track)
                    VStack(alignment: .leading, spacing: 10) {
                        LabRangeOverview(teams: shooting, style: .marked)
                        Text(verbatim: "Couloir par couloir : plein, touchée ; anneau, manquée ; point, à tirer.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2, reservesSpace: true)
                    }
                    .labShown(page == .range)
                    if relay {
                        teamPage
                            .labShown(page == .team)
                            .allowsHitTesting(page == .team)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                HStack(spacing: 16) {
                    Text(verbatim: headline(shooting: shooting))
                        .monospacedDigit()
                    Spacer()
                    Group {
                        if choice != nil {
                            Button {
                                choice = nil
                            } label: {
                                Label {
                                    Text(verbatim: "Suivre")
                                } icon: {
                                    Image(systemName: "dot.radiowaves.left.and.right")
                                }
                            }
                            .accessibilityHint(
                                Text(verbatim: "La vue suit la course : le pas de tir quand il se remplit"))
                        }
                        if pausable && page == .track {
                            LabPauseButton(paused: $paused)
                        }
                    }
                    .font(.subheadline)
                    .textCase(nil)
                }
            }
        }

        private func headline(shooting: [LabRelayTeam]) -> String {
            switch page {
            case .track: "Sur la piste"
            case .range: "Pas de tir · \(labCount(shooting.count, "au tir", "au tir"))"
            case .team: "Relayeurs"
            }
        }

        /// The team tapped, the favorite's until then: its row, then its four legs a line each.
        @ViewBuilder private var teamPage: some View {
            let shown = team.flatMap { board.teams[$0] } ?? board.teams.values.first(where: \.highlighted)
            VStack(alignment: .leading, spacing: 8) {
                if let shown {
                    LabTeamRow(team: shown, course: model.course, style: .marked)
                    Divider()
                    ForEach(shown.legs.indices, id: \.self) { index in
                        LabFinitionLegLine(
                            leg: shown.legs[index], number: index + 1,
                            highlighted: model.favorites.contains(shown.legs[index].athlete))
                    }
                }
            }
        }
    }

    // MARK: - The bar

    /// The bar pinned over the list: the whole race on one line, which opens the track, then one line
    /// of controls: the range's count, which opens its lanes, or the point held and the later one.
    private struct LabFinitionBar: View {
        let estimation: LabEstimation
        let board: LabRelayBoard
        let offer: LabPointOffer?
        @Binding var heldPointID: LiveRace.Point.ID?
        @Binding var sheet: LabFinitionSheet?
        @Environment(LabModel.self) private var model

        var body: some View {
            let race = model.race
            let shooting = board.shooting
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    sheet = .track
                } label: {
                    LabFinitionTrackCard(estimation: estimation, form: .mini, footer: false)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(verbatim: "Ouvre la piste, tour par tour"))
                HStack(spacing: 12) {
                    if model.course.timesFromFirstStart {
                        Button {
                            sheet = .range
                        } label: {
                            Label {
                                Text(
                                    verbatim: shooting.isEmpty
                                        ? "Personne au tir" : labCount(shooting.count, "au tir", "au tir")
                                )
                                .monospacedDigit()
                            } icon: {
                                Image(systemName: "scope")
                            }
                        }
                        .accessibilityHint(Text(verbatim: "Ouvre les trente couloirs"))
                    } else if let held {
                        LabPointMenu(race: race, point: held, picked: $heldPointID)
                    }
                    Spacer(minLength: 0)
                    if !model.course.timesFromFirstStart {
                        Button {
                            heldPointID = offer?.point.id
                        } label: {
                            Label {
                                Text(
                                    verbatim: offer.map { "\(LabText.point($0.point, in: race)) · \($0.count) temps" }
                                        ?? " "
                                )
                                .monospacedDigit()
                            } icon: {
                                Image(systemName: "arrow.up.arrow.down")
                            }
                            .fontWeight(.semibold)
                        }
                        .labShown(offer != nil)
                        .disabled(offer == nil)
                    }
                    Button {
                        sheet = .track
                    } label: {
                        Label {
                            Text(verbatim: "Piste")
                        } icon: {
                            Image(systemName: "chevron.right")
                        }
                        .labelStyle(LabTrailingIconLabelStyle())
                    }
                }
                .font(.subheadline)
                .frame(minHeight: 32)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    /// The range's thirty lanes in a sheet, live.
    private struct LabRangeSheet: View {
        @Environment(LabModel.self) private var model
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            let shooting = LabRelayBoard(model: model).shooting
            NavigationStack {
                List {
                    Section {
                        LabRangeOverview(teams: shooting, style: .marked)
                            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    } header: {
                        Text(verbatim: labCount(shooting.count, "au tir", "au tir"))
                    } footer: {
                        Text(verbatim: "Couloir par couloir : plein, touchée ; anneau, manquée ; point, à tirer.")
                    }
                }
                .navigationTitle(Text(verbatim: "Pas de tir"))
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
#endif
