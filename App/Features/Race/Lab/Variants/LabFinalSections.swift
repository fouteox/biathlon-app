#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The standings of `LabFinalScreen`, every design's: `combinaison-e`'s and `-f`'s, the « Favori »'s
    // and the « Écran final »'s. Each update is taken whole and shown in one transaction. The rows it
    // moves slide at once and are marked a moment, unless it moves more than the eye follows: then the
    // board dissolves to its new order and a line tells it, where the design puts that line. A jump
    // of the reader's, a seek, is shown at once; a feed silent a while is the race going on, told.

    /// How the standings take a new snapshot.
    enum LabFinalChange: Equatable {
        /// In place at once: the first, a seek, another point held, or only the rows' content.
        case still
        /// Every row moved slides to its place at once, in one spring; a row out of the race that folds
        /// or goes below in the same update, after it.
        case slide
        /// Under Reduce Motion: in place at once, each row moved dissolving into its new place as the
        /// one that stood there dissolves out, the board's own dissolve.
        case dissolve
        /// Told in words: in place at once, under the order before, which dissolves; no row travels.
        case told

        /// How long a row keeps the mark of its move, in seconds of the reader's.
        static let marked: TimeInterval = 3
        static let spring = Animation.snappy(duration: 0.35)
        static let dissolving = Animation.easeInOut(duration: 0.35)
        /// The least time between two résumés VoiceOver says, in seconds of the reader's.
        static let spokenEvery: TimeInterval = 8

        /// The reader's clock, for the marks.
        static var now: TimeInterval { Date.now.timeIntervalSinceReferenceDate }

        /// Whether the race went from `old` to `new` by the reader's hand: back, or a seek in between,
        /// as the clock counts them. A feed silent a while, or the app back in front after a minute,
        /// jumps as far, but is the race going on: told, never cut.
        static func jumped(from old: (date: Date, seeks: Int), to new: (date: Date, seeks: Int)) -> Bool {
            new.date < old.date || new.seeks != old.seeks
        }

        /// The clock's seeks an update at `date` takes as its own: those since the last update that
        /// moved the race, so that one that didn't, a change of rate, leaves them to the next.
        static func seeks(at date: Date, after shown: (date: Date, seeks: Int), clock: LabClock) -> Int {
            date == shown.date ? shown.seeks : clock.seeks
        }
    }

    /// A run of updates told in words a few seconds apart, as a range's exit tells one or two athletes
    /// at a time: one résumé, which grows, rather than one each that the next replaces.
    struct LabSummaryBurst {
        /// The lines in the race before its first update.
        let start: [String]
        /// When its last update was told, in seconds of the reader's.
        var at: TimeInterval

        /// How long after one update told another still joins it, in seconds of the reader's.
        static let joins: TimeInterval = 6
    }

    /// A row's move a moment ago: the places it gained, positive, or lost.
    struct LabFinalMark: Equatable {
        let places: Int
        /// When the row moved, in seconds of the reader's clock.
        let at: TimeInterval
    }

    // MARK: - Head to head

    /// The race order as the reader sees it at one update: every row's content, its place and rank,
    /// those out of the race folded or set aside, and the marks of the rows that just moved.
    struct LabFinalOrder {
        var layout = LabOutLayout()
        /// The main card's lines: `layout.main`, but in the « bloc » those on a range one line each.
        var lines: [String] = []
        /// Each range block's teams, in the order they came onto it.
        var members: [String: [String]] = [:]
        var teams: [String: LabRelayTeam] = [:]
        /// Head to head, the place in the race order among those still ranked.
        var ranks: [String: Int] = [:]
        var marks: [String: LabFinalMark] = [:]
        var fresh: Set<String> = []
        var shooting: [LabRelayTeam] = []
        /// The race's date it shows, and the clock's seeks then.
        var date = Date.distantPast
        var seeks = 0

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

        /// The rows out of the race that fold or go below from `old` to `self`.
        func outChanges(from old: LabFinalOrder) -> Set<String> {
            Set(layout.rows.filter { folded($0) != old.folded($0) })
                .union(Set(layout.aside).symmetricDifference(old.layout.aside))
        }

        /// `self` with the rows of `bibs` as `old` showed them: unfolded if they were, in the card
        /// above at the place they had there if they were. The rest moves on.
        func keeping(_ bibs: Set<String>, as old: LabFinalOrder) -> LabFinalOrder {
            var kept = self
            for bib in bibs {
                kept.teams[bib] = old.teams[bib] ?? kept.teams[bib]
                kept.ranks[bib] = old.ranks[bib]
                if old.fresh.contains(bib) { kept.fresh.insert(bib) } else { kept.fresh.remove(bib) }
            }
            for bib in old.layout.main where bibs.contains(bib) && !kept.layout.main.contains(bib) {
                kept.layout.aside.removeAll { $0 == bib }
                // After the row it followed, or first.
                let index = old.layout.main.firstIndex(of: bib) ?? 0
                let before = old.layout.main[..<index].last { kept.layout.main.contains($0) }
                let at = before.flatMap { kept.layout.main.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                kept.layout.main.insert(bib, at: at)
                if old.layout.held.contains(bib) { kept.layout.held.insert(bib) }
            }
            kept.lines = kept.layout.main
            return kept
        }
    }

    /// Everyone in race order, a row per athlete or relay team in one card: the rows an update moves
    /// slide at once, each marked three seconds, or the card dissolves to its order under the words
    /// of the design; a team out of the race folds in place, then ten seconds of the reader's later
    /// fades there and shows below, those lapped keeping their place. The range's thirty lanes above
    /// when the reader asks; a relay team's legs under it on a tap. The favourite's line tells `sight`
    /// where it stands, and takes VoiceOver's focus once a tap on the pin brought it.
    struct LabFinalOrderSections: View {
        let design: LabFinalDesign
        let sight: LabFavoriSight
        @Binding var rangeOpen: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var ledger = LabOutLedger()
        @State private var shown = LabFinalOrder()
        /// The order before an update told in words, over the new one while it dissolves.
        @State private var ghost: LabFinalOrder?
        @State private var ghostOpacity = 0.0
        /// The rows out of the race whose fold or move below the last update put off until its
        /// passes were over.
        @State private var deferred: Set<String> = []
        @State private var news: LabOutNews?
        /// Eight or more on the range at once, until fewer than three.
        @State private var crowded = false
        /// The relay teams and blocks disclosed: none until the reader taps one, but `--lab-open
        /// <bib>`'s, for a screenshot.
        @State private var expanded = Set([labLaunchArgument(after: "--lab-open")].compactMap(\.self))
        /// When VoiceOver last said a résumé, in seconds of the reader's.
        @State private var spokenAt: TimeInterval = 0
        @State private var burst: LabSummaryBurst?
        @AccessibilityFocusState private var focused: String?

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
                        Text(verbatim: LabRangeToggle.title(shooting.count))
                    }
                }
                Section {
                    if design.placement == .section {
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
                            .id(LabFinalScreen.standingsEnd)
                    }
                } header: {
                    header(shooting: shooting)
                }
                if !shown.layout.aside.isEmpty {
                    Section {
                        board(shown.layout.aside, in: shown)
                            .id(LabFinalScreen.asideEnd)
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
            .onChange(of: sight.focusing) {
                focused = sight.lineID
            }
            .task(id: shown.marks.isEmpty) { await clearMarks() }
        }

        private func board(_ ids: [String], in order: LabFinalOrder, ghost: Bool = false) -> some View {
            LabBoard(
                ids: ids, shape: order.shape(expanded: expanded), dissolves: true, animatesHeight: !ghost,
                folds: Set(ids.filter(order.folded)), fresh: order.fresh.contains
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
        @ViewBuilder private func row(_ team: LabRelayTeam, in order: LabFinalOrder, ghost: Bool) -> some View {
            let tracked = !ghost && order.favoriteLine == team.bib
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
                                : "Touchez deux fois pour afficher ses relayeurs.")
                    )
                    .accessibilityFocused($focused, equals: team.bib)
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
                .labFavoriTracked(team.bib, favorite: tracked, sight: sight)
            } else {
                line(team, in: order, ghost: ghost)
                    .labBoardCell()
                    .accessibilityFocused($focused, equals: team.bib)
                    .labFavoriTracked(team.bib, favorite: tracked, sight: sight)
            }
        }

        /// The team's own line: in the race, its rank in the race order and its mark a moment after it
        /// moved; lapped, dimmed in place with the reason; out otherwise, folded into one line.
        @ViewBuilder private func line(_ team: LabRelayTeam, in order: LabFinalOrder, ghost: Bool) -> some View {
            let rank = LabRankSource.order(order.ranks[team.bib])
            Group {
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
                    // In the card's margin, left of the rank: on its line once the columns stack. Still;
                    // VoiceOver says it after the rank.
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
            .modifier(LabProbedIf(id: team.bib, probed: !ghost))
        }

        /// A range's block in the « bloc »: one row while folded, its teams under it once disclosed.
        @ViewBuilder private func block(_ id: String, in order: LabFinalOrder, ghost: Bool) -> some View {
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
                            : "Touchez deux fois pour afficher leurs lignes.")
                )
                .accessibilityFocused($focused, equals: id)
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
                // Short, for the button beside it on one line.
                Text(verbatim: "Ordre de course")
                    .labProbed(LabShiftProbe.header)
                Spacer()
                LabRangeToggle(count: shooting.count, open: $rangeOpen)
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
            let seeks = LabFinalChange.seeks(at: now, after: (shown.date, shown.seeks), clock: model.clock)
            let jumped = first || LabFinalChange.jumped(from: (shown.date, shown.seeks), to: (now, seeks))
            let silence = now.timeIntervalSince(shown.date)
            let reader = LabFinalChange.now
            let previous = shown

            var next = LabFinalOrder()
            next.layout = layout
            next.seeks = seeks
            if design.blocks {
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
            // The marks still young; a seek leaves none.
            next.marks = jumped ? [:] : shown.marks.filter { reader - $0.value.at < LabFinalChange.marked }
            // The moves among the lines in the race: passing a row out of the race gains none. With the
            // ranges in one line, those leaving one come out of it rather than move: the race order's
            // moves tell how much changed.
            var move: LabFavoriMove?
            let racing = { (id: String) in order.out[id] == nil }
            if !jumped {
                let made = LabFavoriMove(from: shown.lines.filter(racing), to: next.lines.filter(racing))
                for (id, places) in made.places where !LabRangeBlocks.isBlock(id) && places != 0 {
                    next.marks[id] = LabFinalMark(places: places, at: reader)
                }
                move =
                    design.blocks
                    ? LabFavoriMove(from: shown.layout.main.filter(racing), to: next.layout.main.filter(racing))
                    : made
            }

            let count = board.shooting.count
            let crowds = crowded ? count >= LabPasDeTirDense.closesUnder : count >= LabPasDeTirDense.opensAt
            let reshaped =
                next.lines != shown.lines || next.layout != shown.layout
                || next.shape(expanded: []) != shown.shape(expanded: [])
            let tells = reshaped && (move.map(design.trigger.fires) ?? false)
            let change: LabFinalChange =
                jumped || !reshaped ? .still : tells ? .told : reduceMotion ? .dissolve : .slide
            if LabShiftProbe.enabled, change == .slide || change == .dissolve, let move {
                // `--lab-measure`: how many rows an update sets travelling, and how far.
                print(
                    "LABMOVE t=\(Int(now.timeIntervalSince(model.run.start))) moved=\(move.moved.count)"
                        + " farthest=\(move.farthest)")
            }
            if LabShiftProbe.enabled, !first,
                next.shape(expanded: []) != shown.shape(expanded: []) || next.layout.aside != shown.layout.aside
            {
                // `--lab-measure`: when a row folds or goes below, and what else the update moves.
                let folded = next.layout.rows.filter(next.folded)
                print(
                    "LABOUT t=\(Int(now.timeIntervalSince(model.run.start))) folded=\(folded.joined(separator: ","))"
                        + " aside=\(next.layout.aside.joined(separator: ",")) moved=\(move?.moved.count ?? 0)"
                        + " sliding=\(LabCrossingPlanner.sliding(from: shown.layout.main, to: layout.main).count)")
            }
            // A row that folds or goes below while others pass each other: the passes first, the
            // row on its own once their spring is over, so that it never moves among them. Once:
            // should a later update come first, it plays both.
            let outs = change == .slide && !design.blocks ? next.outChanges(from: shown) : []
            let passes =
                !outs.isEmpty
                && !LabCrossingPlanner.moved(
                    from: shown.layout.main.filter { !outs.contains($0) },
                    to: next.layout.main.filter { !outs.contains($0) }
                ).isEmpty
            if passes, outs.isDisjoint(with: deferred) {
                deferred = outs
                if LabShiftProbe.enabled {
                    print(
                        "LABSPLIT t=\(Int(now.timeIntervalSince(model.run.start))) outs=\(outs.sorted().joined(separator: ","))"
                    )
                }
                withAnimation(LabFinalChange.spring) {
                    shown = next.keeping(outs, as: shown)
                    crowded = crowds
                } completion: {
                    // A later update took over: it shows these rows as they are now.
                    guard shown.date == next.date else {
                        if LabShiftProbe.enabled { print("LABSPLIT overtaken") }
                        return
                    }
                    if LabShiftProbe.enabled { print("LABSPLIT then") }
                    withAnimation(LabFinalChange.spring) { shown = next }
                }
            } else {
                deferred = []
                play(change) {
                    shown = next
                    crowded = crowds
                }
            }
            sight.lineID = next.favoriteLine
            let favorite = next.teams.values.first(where: \.highlighted)
            sight.favorite = favorite.map { LabFavoriPin(team: $0, rank: next.ranks[$0.bib]) }

            if tells, let move {
                // One résumé for a run of them: what changed since the run began.
                let racingLines = { (order: LabFinalOrder) in
                    (design.blocks ? order.layout.main : order.lines).filter(racing)
                }
                var whole = move
                if let current = burst, reader - current.at < LabSummaryBurst.joins {
                    whole = LabFavoriMove(from: current.start, to: racingLines(next))
                    burst?.at = reader
                } else {
                    burst = LabSummaryBurst(start: racingLines(previous), at: reader)
                }
                let summary = LabFavoriSummaryWords.summary(
                    move: whole, teams: next.teams, ranks: next.ranks, race: race, relay: course.isRelay,
                    silence: silence, at: reader)
                sight.summary = summary
                if LabShiftProbe.enabled {
                    print(
                        "LABTELL t=\(Int(now.timeIntervalSince(model.run.start))) silence=\(Int(silence))"
                            + " moved=\(move.moved.count) farthest=\(move.farthest) run=\(whole.moved.count)"
                            + " « \(summary.text) » \(LabFinalChange.subtitleWidth(summary))")
                }
                // One phrase for the update, politely, and never more often than every few seconds:
                // the line keeps the latest for whoever looks for it.
                if reader - spokenAt >= LabFinalChange.spokenEvery {
                    spokenAt = reader
                    var announcement = AttributedString(summary.spoken)
                    announcement.accessibilitySpeechAnnouncementPriority = .default
                    AccessibilityNotification.Announcement(announcement).post()
                }
            }
            // One announcement for each batch out of the race, as the reader learns it, never as the
            // row moves.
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
        private func play(_ change: LabFinalChange, _ apply: () -> Void) {
            guard change == .told else {
                change.play(apply)
                return
            }
            // The order before stays over the new one, then dissolves: no row travels.
            let before = shown
            LabFinalChange.still.play {
                ghost = before
                ghostOpacity = 1
                apply()
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                withAnimation(LabFinalChange.dissolving) {
                    ghostOpacity = 0
                } completion: {
                    if ghostOpacity == 0 { ghost = nil }
                }
            }
        }

        /// Takes the marks off once old, a moment after each.
        private func clearMarks() async {
            while !shown.marks.isEmpty {
                let oldest = shown.marks.values.map(\.at).min() ?? LabFinalChange.now
                let wait = oldest + LabFinalChange.marked - LabFinalChange.now
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                }
                let now = LabFinalChange.now
                shown.marks = shown.marks.filter { now - $0.value.at < LabFinalChange.marked }
            }
        }
    }

    /// A row arriving from afar: its words fade in once the rows have made room for it, its tinted
    /// place open first, so that they never show over those of the row sliding out of it.
    struct LabArrivalFade: ViewModifier {
        let arriving: Bool
        @State private var shown = false

        func body(content: Content) -> some View {
            content
                .opacity(!arriving || shown ? 1 : 0)
                .onAppear {
                    guard arriving else { return }
                    withAnimation(.easeOut(duration: 0.2).delay(0.25)) { shown = true }
                }
        }
    }

    extension LabFinalChange {
        /// `--lab-measure`: the résumé's short form, and its width in points in the footnote's font, the
        /// navigation bar's subtitle's, as it comes and with its longest age.
        static func subtitleWidth(_ summary: LabFavoriSummary) -> String {
            let font = UIFont.preferredFont(forTextStyle: .footnote)
            let width = { (text: String) in
                Int((text as NSString).size(withAttributes: [.font: font]).width.rounded(.up))
            }
            let aged = width(summary.short + " · il y a 50 s")
            return "short=« \(summary.short) » w=\(width(summary.short)) aged=\(aged)"
        }

        /// Sets `apply`'s change as `self` plays it; `told` needs the board's order before, and plays
        /// as `still` here.
        func play(_ apply: () -> Void) {
            switch self {
            case .still, .told:
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still, apply)
            case .slide:
                withAnimation(Self.spring, apply)
            case .dissolve:
                withAnimation(LabBoard<EmptyView>.dissolve, apply)
            }
        }
    }

    // MARK: - Interval start

    /// The standings at the point held, as the reader sees them at one update.
    struct LabFinalHeld {
        var rows = LabShownRows()
        var lines: [String: LabStableLine] = [:]
        var point: LiveRace.Point.ID?
        var date = Date.distantPast
        var seeks = 0
        /// How many times each row arrived from afar: a row the board takes for another, so that it
        /// fades out of its place and into its new one rather than slide past every row between.
        var arrivals: [String: Int] = [:]

        func fresh(_ id: String) -> Bool { lines[Self.bib(of: id)]?.fresh == true }

        /// The board's id of `bib`'s row: its bib, then the arrivals it made.
        func id(of bib: String) -> String {
            arrivals[bib].map { "\(bib)#\($0)" } ?? bib
        }

        static func bib(of id: String) -> String {
            id.split(separator: "#").first.map(String.init) ?? id
        }

        /// The rows timed at the point that `move` takes farther than the rows on screen: they arrive,
        /// each a row of its own. At the point held, a time once given stands, and the rows timed
        /// there only make room a place at a time: only a row newly timed travels so far, or several
        /// at once once the reader's finger lifts.
        mutating func arrive(by move: LabFavoriMove) -> [String] {
            let far = move.places.filter { bib, places in
                abs(places) > LabSummaryTrigger.window && lines[bib]?.rank != nil
            }
            .keys.sorted()
            for bib in far { arrivals[bib, default: 0] += 1 }
            return far
        }
    }

    /// The standings at the point held: those timed there by rank, the others keeping their row until
    /// they pass it, those out of the race below once their row has stayed a moment in place, all in
    /// cards whose rows slide at once; a row newly timed that lands farther than the rows on screen
    /// fades into its place instead. Nothing moves under the reader's finger. A feed silent a while
    /// whose times would move more rows than the eye follows dissolves to them under words.
    struct LabFinalHeldSections: View {
        let design: LabFinalDesign
        let sight: LabFavoriSight
        @Binding var heldPointID: LiveRace.Point.ID?
        let scrolling: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var watch = LabOutWatch()
        @State private var shown = LabFinalHeld()
        @State private var ghost: LabFinalHeld?
        @State private var ghostOpacity = 0.0
        @State private var spokenAt: TimeInterval = 0
        @AccessibilityFocusState private var focused: String?

        private struct Trigger: Equatable {
            let date: Date?
            let point: LiveRace.Point.ID?
            let scrolling: Bool
        }

        /// `--lab-arrivals-slide`: a row newly timed slides to its place however far, as before; to
        /// measure against.
        private static let slidesArrivals = ProcessInfo.processInfo.arguments.contains("--lab-arrivals-slide")

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == shown.point }
            Group {
                Section {
                    if !shown.rows.main.isEmpty {
                        board(shown.rows.main, in: shown)
                            .overlay(alignment: .top) {
                                if let ghost {
                                    board(ghost.rows.main, in: ghost, ghost: true)
                                        .opacity(ghostOpacity)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                            }
                            .labFavoriBoard(sight: sight)
                            .listRowInsets(EdgeInsets())
                            .id(LabFinalScreen.standingsEnd)
                    }
                } header: {
                    // The point held is in the bar: the header names it. Always there, so that the
                    // section is from the start, and its updates with it, before any row.
                    Text(verbatim: held.map { "Classement \(LabText.at($0, in: race))" } ?? "Classement")
                        .labProbed(LabShiftProbe.header)
                }
                if !shown.rows.aside.isEmpty {
                    Section {
                        board(shown.rows.aside, in: shown)
                            .id(LabFinalScreen.asideEnd)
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
            .onChange(of: sight.focusing) {
                focused = sight.lineID
            }
        }

        private func board(_ bibs: [String], in held: LabFinalHeld, ghost: Bool = false) -> some View {
            LabBoard(ids: bibs.map(held.id(of:)), dissolves: true, animatesHeight: !ghost, fresh: held.fresh) { id in
                if let line = held.lines[LabFinalHeld.bib(of: id)] {
                    let favorite = model.favorites.contains(line.athlete)
                    let arriving = !ghost && !reduceMotion && id != line.athlete.bib && held.fresh(id)
                    LabStableRow(line: line, highlighted: favorite)
                        .modifier(LabArrivalFade(arriving: arriving))
                        .labBoardCell()
                        .accessibilityFocused($focused, equals: id)
                        .modifier(LabProbedIf(id: id, probed: !ghost))
                        .labFavoriTracked(id, favorite: favorite && !ghost, sight: sight)
                }
            }
        }

        /// Takes the standings as they are now, whole, and shows them in one transaction; while the
        /// reader's finger is on the list, the rows keep their places, their content new.
        private func update() {
            let race = model.race
            let now = model.raceNow
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            let content = LabStableContent(model: model, point: held, untimedByPrevious: false, watch: watch)
            let seeks = LabFinalChange.seeks(at: now, after: (shown.date, shown.seeks), clock: model.clock)
            var next = LabFinalHeld(
                rows: content.target, lines: content.lines, point: held?.id, date: now, seeks: seeks)
            let first = shown.rows.main.isEmpty && shown.rows.aside.isEmpty
            let jumped =
                first || held?.id != shown.point
                || LabFinalChange.jumped(from: (shown.date, shown.seeks), to: (now, seeks))
            if scrolling, !jumped {
                next.rows = shown.rows
            }
            // A feed silent a while, or the app back in front: the times it brings at once, told in
            // words when they move more rows than the eye follows.
            let silence = now.timeIntervalSince(shown.date)
            let timed = next.lines.values.filter { line in
                line.rank != nil && shown.lines[line.athlete.bib]?.rank == nil
            }
            let tells =
                !jumped && next.rows != shown.rows && silence >= LabFavoriSummaryWords.silent && !timed.isEmpty
                && design.trigger.fires(LabFavoriMove(from: shown.rows.main, to: next.rows.main))
            let change: LabFinalChange =
                jumped || next.rows == shown.rows ? .still : tells ? .told : reduceMotion ? .dissolve : .slide
            // A time the reader waits for at the point they hold: a row newly timed there that lands
            // farther than the rows on screen fades out of its row and into its place, the rows between
            // sliding a place each, as a list inserts a row; nearer, it slides, the eye following it.
            // Never told in words: one row, at the point the reader chose, tinted as it lands.
            let move = LabFavoriMove(from: shown.rows.main, to: next.rows.main)
            if !jumped { next.arrivals = shown.arrivals }
            let arriving = change == .slide && !Self.slidesArrivals ? next.arrive(by: move) : []
            if LabShiftProbe.enabled, change == .slide || change == .dissolve {
                // `--lab-measure`: how many rows an update sets travelling, how far the farthest that
                // slides, and how many fade into their place instead.
                let slid = move.places.filter { !arriving.contains($0.key) }.values.map(abs).max() ?? 0
                print(
                    "LABMOVE t=\(Int(now.timeIntervalSince(model.run.start))) moved=\(move.moved.count)"
                        + " farthest=\(slid) arriving=\(arriving.count) from=\(move.farthest)")
            }
            if change == .told {
                let before = shown
                LabFinalChange.still.play {
                    ghost = before
                    ghostOpacity = 1
                    shown = next
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    withAnimation(LabFinalChange.dissolving) {
                        ghostOpacity = 0
                    } completion: {
                        if ghostOpacity == 0 { ghost = nil }
                    }
                }
            } else {
                change.play { shown = next }
            }
            let favorite = race.athletes.first { model.favorites.contains($0) }
            sight.lineID = favorite.map { next.id(of: $0.bib) }
            sight.favorite = favorite.flatMap { next.lines[$0.bib] }.map(LabFavoriPin.init(line:))

            if tells, let held {
                let reader = LabFinalChange.now
                let summary = LabFavoriSummaryWords.summary(
                    timed: timed, favorite: timed.first { model.favorites.contains($0.athlete) }, at: held,
                    race: race, silence: silence, at: reader)
                sight.summary = summary
                if LabShiftProbe.enabled {
                    print(
                        "LABTELL t=\(Int(now.timeIntervalSince(model.run.start))) silence=\(Int(silence))"
                            + " timed=\(timed.count) « \(summary.text) » \(LabFinalChange.subtitleWidth(summary))")
                }
                if reader - spokenAt >= LabFinalChange.spokenEvery {
                    spokenAt = reader
                    var announcement = AttributedString(summary.spoken)
                    announcement.accessibilitySpeechAnnouncementPriority = .default
                    AccessibilityNotification.Announcement(announcement).post()
                }
            }
        }
    }
#endif
