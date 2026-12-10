#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Favori » screens' standings: `combinaison-e`'s, each update taken whole, but that an update
    // whose moves the eye can't follow dissolves to its order under a line that tells it, and that the
    // favourite's line tells where it stands. In the « bloc », those on a range are one row.

    /// How the standings take a new snapshot.
    private enum LabFavoriChange {
        /// In place at once: the first, a seek, or only the rows' content.
        case still
        /// Every row moved slides to its place at once, in one spring.
        case slide
        /// Under Reduce Motion: in place at once, the rows moved fading in there.
        case fade(Set<String>)
        /// Told in words: in place at once, under the order before, which dissolves.
        case dissolve

        /// How long a row keeps the mark of its move, in seconds of the reader's.
        static let marked: TimeInterval = 3
        static let spring = Animation.snappy(duration: 0.35)
        static let dissolving = Animation.easeInOut(duration: 0.35)
        /// The least time between two résumés VoiceOver says, in seconds of the reader's.
        static let spokenEvery: TimeInterval = 8

        /// The reader's clock, for the marks.
        static var now: TimeInterval { Date.now.timeIntervalSinceReferenceDate }

        /// Whether the race went from `old` to `new` by the reader's seek rather than as the feed tells
        /// it: back, or farther than the feed's silence and the rate explain.
        static func seeked(from old: Date, to new: Date, rate: Double, feedEvery: Int) -> Bool {
            new < old || new.timeIntervalSince(old) > max(3, 3 * rate, 2 * Double(feedEvery))
        }
    }

    /// A row's move a moment ago: the places it gained, positive, or lost.
    private struct LabFavoriMark: Equatable {
        let places: Int
        /// When the row moved, in seconds of the reader's clock.
        let at: TimeInterval
    }

    // MARK: - Head to head

    /// The race order as the reader sees it at one update.
    private struct LabFavoriOrder {
        var layout = LabOutLayout()
        /// The main card's lines: `layout.main`, those on a range in one line each in the « bloc ».
        var lines: [String] = []
        /// Each range block's teams, in the order they came onto it.
        var members: [String: [String]] = [:]
        var teams: [String: LabRelayTeam] = [:]
        /// Head to head, the place in the race order among those still ranked.
        var ranks: [String: Int] = [:]
        var marks: [String: LabFavoriMark] = [:]
        var fresh: Set<String> = []
        var shooting: [LabRelayTeam] = []
        /// The race's date it shows.
        var date = Date.distantPast

        /// Out of the race but the lapped: a single line, in place then below.
        func folded(_ bib: String) -> Bool {
            teams[bib]?.out.map { !LabOutOrder.keepsPlace($0) } ?? false
        }

        /// What changes the rows' heights besides their order: the rows folded, the lines disclosed.
        func shape(expanded: Set<String>) -> [String] {
            layout.rows.filter(folded) + ["|"]
                + expanded.sorted().map { "\($0):\(members[$0]?.count ?? 0)" }
        }

        /// The line the favourite stands in: their row, or their range's block.
        var favoriteLine: String? {
            guard let bib = teams.values.first(where: \.highlighted)?.bib else { return nil }
            if lines.contains(bib) || layout.aside.contains(bib) { return bib }
            return members.first { $0.value.contains(bib) }?.key
        }
    }

    /// Everyone in race order, as `combinaison-e` shows them, with the style's rules.
    struct LabFavoriOrderSections: View {
        let style: LabFavoriStyle
        let sight: LabFavoriSight
        @Binding var rangeOpen: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var ledger = LabOutLedger()
        @State private var shown = LabFavoriOrder()
        /// The order before an update told in words, over the new one while it dissolves.
        @State private var ghost: LabFavoriOrder?
        @State private var ghostOpacity = 0.0
        @State private var news: LabOutNews?
        /// Eight or more on the range at once, until fewer than three.
        @State private var crowded = false
        @State private var expanded = Set([labLaunchArgument(after: "--lab-open")].compactMap(\.self))
        /// Under Reduce Motion, the rows moved a moment ago, until they fade in.
        @State private var fading: Set<String> = []
        /// When VoiceOver last said a résumé, in seconds of the reader's.
        @State private var spokenAt: TimeInterval = 0

        private struct Trigger: Equatable {
            let date: Date?
            let rate: Double
        }

        var body: some View {
            let shooting = shown.shooting
            Group {
                if rangeOpen {
                    Section {
                        LabRangeOverview(teams: shooting, style: .marked)
                            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    } header: {
                        Text(verbatim: "Pas de tir · \(labCount(shooting.count, "au tir", "au tir"))")
                    }
                }
                Section {
                    if style != .capsule {
                        LabFavoriSummaryText(summary: sight.summary)
                    }
                    if !shown.lines.isEmpty {
                        board(shown.lines, in: shown)
                            .overlay(alignment: .top) {
                                if let ghost {
                                    board(ghost.lines, in: ghost, ghost: true)
                                        .opacity(ghostOpacity)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                            }
                            .labFavoriBoard(sight: sight)
                            // The board's own insets don't pass the wrapping: the card's edges again.
                            .listRowInsets(EdgeInsets())
                            .id(LabFavori.standingsEnd)
                    }
                } header: {
                    header(shooting: shooting)
                }
                if !shown.layout.aside.isEmpty {
                    Section {
                        board(shown.layout.aside, in: shown)
                    } header: {
                        Text(verbatim: "Hors course")
                    } footer: {
                        Text(verbatim: "Sans rang, comme dans les résultats.")
                    }
                }
            }
            .onChange(of: Trigger(date: model.race.updatedAt, rate: model.clock.rate), initial: true) {
                update()
            }
            .task(id: shown.marks.isEmpty) { await clearMarks() }
        }

        private func board(_ ids: [String], in order: LabFavoriOrder, ghost: Bool = false) -> some View {
            LabBoard(
                ids: ids, shape: order.shape(expanded: expanded), hidden: ghost ? [] : fading,
                animatesHeight: !ghost, fresh: order.fresh.contains
            ) { id in
                if LabRangeBlocks.isBlock(id) {
                    block(id, in: order, ghost: ghost)
                } else if let team = order.teams[id] {
                    row(team, in: order, ghost: ghost)
                }
            }
        }

        // MARK: Rows

        /// A row of the card: a relay team opens its legs under it.
        @ViewBuilder private func row(_ team: LabRelayTeam, in order: LabFavoriOrder, ghost: Bool) -> some View {
            if team.isRelay {
                let open = expanded.contains(team.bib)
                VStack(spacing: 0) {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                            if open { expanded.remove(team.bib) } else { expanded.insert(team.bib) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            line(team, in: order, ghost: ghost)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(open ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        .labBoardCell()
                    }
                    .buttonStyle(LabBoardPress())
                    .accessibilityHint(
                        Text(
                            verbatim: open
                                ? "Relayeurs affichés. Touchez deux fois pour les masquer."
                                : "Touchez deux fois pour afficher ses relayeurs."))
                    if open {
                        ForEach(team.legs.indices, id: \.self) { index in
                            let leg = team.legs[index]
                            LabFinitionLegLine(
                                leg: leg, number: index + 1, highlighted: model.favorites.contains(leg.athlete),
                                out: legOut(team, number: index + 1)
                            )
                            .labBoardCell(indent: 20)
                            .overlay(alignment: .top) {
                                Divider().padding(.leading, LabBoardCell.leading + 20)
                            }
                        }
                    }
                }
                .labFavoriTracked(team.bib, favorite: !ghost && order.favoriteLine == team.bib, sight: sight)
            } else {
                line(team, in: order, ghost: ghost)
                    .labBoardCell()
                    .labFavoriTracked(team.bib, favorite: !ghost && order.favoriteLine == team.bib, sight: sight)
            }
        }

        /// The team's own line: in the race, its rank in the race order and its mark a moment after it
        /// moved; lapped, dimmed in place with the reason; out otherwise, folded into one line.
        @ViewBuilder private func line(_ team: LabRelayTeam, in order: LabFavoriOrder, ghost: Bool) -> some View {
            let rank = LabRankSource.order(order.ranks[team.bib])
            let content = Group {
                if order.folded(team.bib) {
                    LabOutFoldedRow(team: team)
                } else if team.out != nil {
                    LabOutTeamRow(team: team, course: model.course, rankSource: rank)
                } else {
                    let mark = order.marks[team.bib]?.places
                    LabTeamRow(
                        team: team, course: model.course, style: .marked, quiet: crowded && rangeOpen,
                        rankSource: rank, move: mark, steadyHeight: true
                    )
                    .overlay(alignment: dynamicTypeSize.isAccessibilitySize ? .topLeading : .leading) {
                        ZStack {
                            if let mark {
                                LabCrossingMarkView(places: mark)
                                    .frame(width: 16)
                                    .offset(x: -19)
                                    .transition(.opacity)
                            }
                        }
                        .animation(.easeInOut(duration: 0.2), value: mark)
                        .accessibilityHidden(true)
                    }
                }
            }
            if ghost {
                content
            } else {
                content.labProbed(team.bib)
            }
        }

        /// A range's block in the « bloc »: one row while folded, its teams under it once disclosed.
        @ViewBuilder private func block(_ id: String, in order: LabFavoriOrder, ghost: Bool) -> some View {
            let teams = (order.members[id] ?? []).compactMap { order.teams[$0] }
            let open = expanded.contains(id)
            VStack(spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                        if open { expanded.remove(id) } else { expanded.insert(id) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        LabRangeBlockRow(key: LabRangeKey(id: id), teams: teams, relay: model.course.isRelay)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .labBoardCell()
                }
                .buttonStyle(LabBoardPress())
                .accessibilityHint(
                    Text(
                        verbatim: open
                            ? "Lignes affichées. Touchez deux fois pour les replier."
                            : "Touchez deux fois pour afficher leurs lignes."))
                if open {
                    ForEach(teams, id: \.bib) { team in
                        line(team, in: order, ghost: true)
                            .labBoardCell(indent: 20)
                            .overlay(alignment: .top) {
                                Divider().padding(.leading, LabBoardCell.leading + 20)
                            }
                    }
                }
            }
            .modifier(LabProbedIf(id: id, probed: !ghost))
            .labFavoriTracked(id, favorite: !ghost && order.favoriteLine == id, sight: sight)
        }

        /// A leg of a team out of the race: the one it stopped on says why, those after it never set off.
        private func legOut(_ team: LabRelayTeam, number: Int) -> LabFinitionLegLine.Out? {
            guard let irm = team.out, number >= team.leg else { return nil }
            return number == team.leg ? .stopped(irm: irm) : .neverOff
        }

        @ViewBuilder private func header(shooting: [LabRelayTeam]) -> some View {
            HStack {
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
        }

        // MARK: Updates

        /// Takes the race as it is now, whole, and shows it in one transaction: in motion if the eye can
        /// follow it, else in words over a dissolve.
        private func update() {
            let race = model.race
            let course = model.course
            let now = model.raceNow
            let board = LabRelayBoard(model: model)
            let order = LabOutOrder(race: race, course: course)
            let told = ledger.note(order.out, at: now)
            let layout = LabOutLayout(
                order: order, told: ledger.told, now: now, grace: LabOutLayout.grace(rate: model.clock.rate),
                rule: .fold)
            let first = shown.layout.rows.isEmpty
            let silence = now.timeIntervalSince(shown.date)
            let seeked =
                first
                || LabFavoriChange.seeked(
                    from: shown.date, to: now, rate: model.clock.rate, feedEvery: model.feedEvery)
            let reader = LabFavoriChange.now

            var next = LabFavoriOrder()
            next.layout = layout
            if style.blocks {
                let stands = LabRangeBlocks.stands(race: race, course: course)
                let blocks = LabRangeBlocks.lines(main: layout.main, stands: stands)
                next.lines = blocks.lines
                next.members = blocks.members
            } else {
                next.lines = layout.main
            }
            next.teams = board.teams
            next.ranks = LabFinalRanks.ranks(
                of: layout.main, last: LabFinalRanks.lastPassings(of: race, course: course), out: order.out,
                relay: course.isRelay)
            next.shooting = board.shooting
            next.date = now
            next.fresh = Set(
                board.teams.values.filter { team in
                    team.fresh || ledger.told[team.bib].map { now.timeIntervalSince($0) < model.freshness } == true
                }
                .map(\.bib))
            next.marks = seeked ? [:] : shown.marks.filter { reader - $0.value.at < LabFavoriChange.marked }
            // The moves among the lines in the race: passing a row out of the race gains none. With the
            // ranges in one line, those leaving one come out of it rather than move: the race order's
            // moves tell how much changed.
            var move: LabFavoriMove?
            if !seeked {
                let racing = { (id: String) in order.out[id] == nil }
                let made = LabFavoriMove(from: shown.lines.filter(racing), to: next.lines.filter(racing))
                for (id, places) in made.places where !LabRangeBlocks.isBlock(id) && places != 0 {
                    next.marks[id] = LabFavoriMark(places: places, at: reader)
                }
                move =
                    style.blocks
                    ? LabFavoriMove(from: shown.layout.main.filter(racing), to: next.layout.main.filter(racing))
                    : made
            }

            let count = board.shooting.count
            let crowds = crowded ? count >= LabPasDeTirDense.closesUnder : count >= LabPasDeTirDense.opensAt
            let reshaped =
                next.lines != shown.lines || next.layout != shown.layout
                || next.shape(expanded: []) != shown.shape(expanded: [])
            let tells = reshaped && (move.map(style.trigger.fires) ?? false)
            let change: LabFavoriChange =
                seeked || !reshaped
                ? .still : tells ? .dissolve : reduceMotion ? .fade(Set(move?.moved ?? [])) : .slide
            play(change) {
                shown = next
                crowded = crowds
            }
            sight.lineID = next.favoriteLine
            let favorite = next.teams.values.first(where: \.highlighted)
            sight.favorite = favorite.map { LabFavoriPin(team: $0, rank: next.ranks[$0.bib]) }

            if tells, let move {
                let text = LabFavoriSummaryWords.text(
                    move: move, teams: next.teams, ranks: next.ranks, race: race, relay: course.isRelay,
                    silence: silence)
                sight.summary = LabFavoriSummary(text: text, at: reader)
                // One phrase for the update, politely, and never more often than every few seconds:
                // the line keeps the latest for whoever looks for it.
                if reader - spokenAt >= LabFavoriChange.spokenEvery {
                    spokenAt = reader
                    var announcement = AttributedString(LabFavoriSummaryWords.spoken(text))
                    announcement.accessibilitySpeechAnnouncementPriority = .default
                    AccessibilityNotification.Announcement(announcement).post()
                }
            }
            // One announcement for each batch out of the race, as the reader learns it.
            if told != news {
                news = told
                if let told, !first {
                    let teams = told.bibs.compactMap { board.teams[$0] }
                    var announcement = AttributedString(LabOutText.announcement(teams, race: race))
                    announcement.accessibilitySpeechAnnouncementPriority = .default
                    AccessibilityNotification.Announcement(announcement).post()
                }
            }
        }

        /// Sets `apply`'s change as `change` plays it.
        private func play(_ change: LabFavoriChange, _ apply: () -> Void) {
            var still = Transaction()
            still.disablesAnimations = true
            switch change {
            case .still:
                withTransaction(still, apply)
            case .slide:
                withAnimation(LabFavoriChange.spring, apply)
            case .fade(let moved):
                withTransaction(still) {
                    apply()
                    fading.formUnion(moved)
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    withAnimation(.easeInOut(duration: 0.3)) { fading.subtract(moved) }
                }
            case .dissolve:
                // The order before stays over the new one, then dissolves: no row travels.
                let before = shown
                withTransaction(still) {
                    ghost = before
                    ghostOpacity = 1
                    apply()
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    withAnimation(LabFavoriChange.dissolving) {
                        ghostOpacity = 0
                    } completion: {
                        if ghostOpacity == 0 { ghost = nil }
                    }
                }
            }
        }

        /// Takes the marks off once old, a moment after each.
        private func clearMarks() async {
            while !shown.marks.isEmpty {
                let oldest = shown.marks.values.map(\.at).min() ?? LabFavoriChange.now
                let wait = oldest + LabFavoriChange.marked - LabFavoriChange.now
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                }
                let now = LabFavoriChange.now
                shown.marks = shown.marks.filter { now - $0.value.at < LabFavoriChange.marked }
            }
        }
    }

    /// `labProbed`, on a condition.
    private struct LabProbedIf: ViewModifier {
        let id: String
        let probed: Bool

        func body(content: Content) -> some View {
            if probed {
                content.labProbed(id)
            } else {
                content
            }
        }
    }

    // MARK: - A range's block

    /// Those on a range, folded into one row as tall as a team's: the range and how many, then the
    /// favourite if they shoot there, else the first who came, their lane and targets, then the others
    /// in the order they came.
    private struct LabRangeBlockRow: View {
        let key: LabRangeKey?
        /// In the order they came onto the range.
        let teams: [LabRelayTeam]
        let relay: Bool
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            let named = teams.first(where: \.highlighted) ?? teams.first
            let others = teams.filter { $0.bib != named?.bib }
            RowStack(spacing: 12) { _ in
                HStack(spacing: 12) {
                    Image(systemName: "scope")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: named?.nation)
                }
                VStack(alignment: .leading, spacing: 2) {
                    line {
                        Text(verbatim: title)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    } trailing: {
                        if let named, let rounds = named.onRange {
                            LabShootingGlyph(rounds: rounds, style: .marked)
                        } else {
                            Text(verbatim: named.map { LabFavoriBlockText.state($0) } ?? " ")
                                .font(.subheadline)
                        }
                    }
                    Group {
                        line {
                            HStack(spacing: 4) {
                                if let named {
                                    RowName(name: named.name, highlighted: named.highlighted)
                                }
                            }
                        } trailing: {
                            Text(verbatim: named.map { LabFavoriBlockText.lane($0) } ?? " ")
                        }
                        line {
                            Text(
                                verbatim: others.isEmpty
                                    ? count : "\(count) · puis " + others.map(\.name).joined(separator: ", "))
                        } trailing: {
                            Text(verbatim: "")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spoken(named: named)))
        }

        /// « Au tir 1 », « Relais 2 · tir 1 ».
        private var title: String {
            guard let key else { return "Au tir" }
            return relay ? "Relais \(key.leg) · tir \(key.number)" : "Au tir \(key.number)"
        }

        /// « 18 athlètes », « 3 équipes ».
        private var count: String {
            relay ? labCount(teams.count, "équipe", "équipes") : labCount(teams.count, "athlète", "athlètes")
        }

        private func spoken(named: LabRelayTeam?) -> String {
            var parts = [title.replacingOccurrences(of: " · ", with: ", "), count]
            if let named {
                parts.append(
                    (named.highlighted ? "dont \(named.name), favori" : "en tête \(named.name)") + ", "
                        + LabFavoriBlockText.lane(named))
                if let rounds = named.onRange { parts.append(rounds.spokenValue) }
            }
            return parts.joined(separator: ", ")
        }

        /// A line of the row, its trailing part at its end; at the accessibility sizes, under it.
        private func line(@ViewBuilder _ leading: () -> some View, @ViewBuilder trailing: () -> some View)
            -> some View
        {
            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
            return layout {
                leading()
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
                    .fixedSize()
            }
        }
    }

    private enum LabFavoriBlockText {
        /// « couloir 2 », « Anneau ×1 ».
        static func lane(_ team: LabRelayTeam) -> String {
            switch team.live {
            case .range(_, let lane, _): lane.map { "couloir \($0)" } ?? "Au tir"
            case .penaltyLoop(let loops, _): LabText.penaltyLoop(loops)
            default: " "
            }
        }

        /// Off the targets: on the penalty loop.
        static func state(_ team: LabRelayTeam) -> String {
            if case .penaltyLoop = team.live { return "Anneau" }
            return " "
        }
    }

    // MARK: - Interval start

    /// The standings at the point held, as the reader sees them at one update.
    private struct LabFavoriHeld {
        var rows = LabShownRows()
        var lines: [String: LabStableLine] = [:]
        var point: LiveRace.Point.ID?
        var date = Date.distantPast

        func fresh(_ bib: String) -> Bool { lines[bib]?.fresh == true }
    }

    /// `combinaison-e`'s standings at the point held, the favourite's row telling where it stands.
    struct LabFavoriHeldSections: View {
        let sight: LabFavoriSight
        @Binding var heldPointID: LiveRace.Point.ID?
        let scrolling: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var watch = LabOutWatch()
        @State private var shown = LabFavoriHeld()
        @State private var fading: Set<String> = []

        private struct Trigger: Equatable {
            let date: Date?
            let point: LiveRace.Point.ID?
            let scrolling: Bool
        }

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == shown.point }
            Group {
                Section {
                    if !shown.rows.main.isEmpty {
                        board(shown.rows.main)
                            .labFavoriBoard(sight: sight)
                            // The board's own insets don't pass the wrapping: the card's edges again.
                            .listRowInsets(EdgeInsets())
                            .id(LabFavori.standingsEnd)
                    }
                } header: {
                    if let held {
                        Text(verbatim: "Classement \(LabText.at(held, in: race))")
                            .labProbed(LabShiftProbe.header)
                    }
                }
                if !shown.rows.aside.isEmpty {
                    Section {
                        board(shown.rows.aside)
                    } header: {
                        Text(verbatim: "Hors course")
                    } footer: {
                        Text(
                            verbatim:
                                "Une ligne reste un moment à sa place, grisée, avec la raison, avant de venir ici. Un athlète doublé garde sa place à son dernier temps."
                        )
                    }
                }
            }
            .onChange(of: race.latestPoint?.id, initial: true) { _, latest in
                if heldPointID == nil { heldPointID = latest ?? race.points.first?.id }
            }
            .onChange(of: Trigger(date: race.updatedAt, point: heldPointID, scrolling: scrolling), initial: true) {
                update()
            }
        }

        private func board(_ ids: [String]) -> some View {
            let shown = shown
            return LabBoard(ids: ids, hidden: fading, animatesHeight: true, fresh: shown.fresh) { bib in
                if let line = shown.lines[bib] {
                    let favorite = model.favorites.contains(line.athlete)
                    LabStableRow(line: line, highlighted: favorite)
                        .labBoardCell()
                        .labProbed(bib)
                        .labFavoriTracked(bib, favorite: favorite, sight: sight)
                }
            }
        }

        private func update() {
            let race = model.race
            let now = model.raceNow
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            let content = LabStableContent(model: model, point: held, untimedByPrevious: false, watch: watch)
            var next = LabFavoriHeld(rows: content.target, lines: content.lines, point: held?.id, date: now)
            let first = shown.rows.main.isEmpty && shown.rows.aside.isEmpty
            let jumped =
                first || held?.id != shown.point
                || LabFavoriChange.seeked(from: shown.date, to: now, rate: model.clock.rate, feedEvery: model.feedEvery)
            if scrolling, !jumped {
                next.rows = shown.rows
            }
            let moved = LabCrossingPlanner.moved(from: shown.rows.main, to: next.rows.main)
                .filter(shown.rows.main.contains)
            var still = Transaction()
            still.disablesAnimations = true
            if jumped || next.rows == shown.rows {
                withTransaction(still) { shown = next }
            } else if reduceMotion {
                withTransaction(still) {
                    shown = next
                    fading.formUnion(moved)
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    withAnimation(.easeInOut(duration: 0.3)) { fading.subtract(moved) }
                }
            } else {
                withAnimation(LabFavoriChange.spring) { shown = next }
            }
            let favorite = race.athletes.first { model.favorites.contains($0) }
            sight.lineID = favorite?.bib
            sight.favorite = favorite.flatMap { next.lines[$0.bib] }.map(LabFavoriPin.init(line:))
        }
    }
#endif
