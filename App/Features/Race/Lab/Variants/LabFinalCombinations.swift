#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The combinations E and F: the screen the families put together, every format. The « repli »'s
    // layout, which only the reader changes: the track folded to one line, the range's lanes and a
    // relay team's legs on a tap, the point held in a bar under the list, the standings one card.
    // The crossings' motion: every row an update moves slides at once, each marked a moment with the
    // places it gained or lost. Those who leave the race fold in place, then go below without
    // crossing a row. The track's dots where « Piste réaliste » places them.
    //
    // A row's content and its place change in the same transaction: the standings show a snapshot of
    // the race, taken whole at each update, rather than the model's content in the order of the
    // update before.

    /// Live, any format.
    struct LabCombinaisonE: View {
        var body: some View {
            LabFinalScreen(replay: false)
        }
    }

    /// The same screen replayed, the player's moments under the list, the point held their bar's first
    /// line.
    struct LabCombinaisonF: View {
        var body: some View {
            LabFinalScreen(replay: true)
        }
    }

    private struct LabFinalScreen: View {
        let replay: Bool
        @Environment(LabModel.self) private var model
        @State private var heldPointID: LiveRace.Point.ID?
        @State private var scrolling = false
        @State private var trackCollapsed = true
        @State private var rangeOpen = false

        /// The standings' card's id in the list.
        static let standingsEnd = "standings"
        /// The card of those out of the race's.
        static let asideEnd = "aside"

        private var headToHead: Bool { model.course.timesFromFirstStart }

        /// `realiste-tir` live and `realiste-replay` replayed; `juste-arrivee` without the course's heights.
        private var placing: LabTrueEstimator.Options {
            guard !model.run.lapHeights().isEmpty else { return LabTrueEstimator.Options(profile: false) }
            return LabTrueEstimator.Options(profile: true, replay: replay, realism: replay ? .appris : .tir)
        }

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID }
            let offer = headToHead ? nil : LabPointOffer(race: race, held: held)
            ScrollViewReader { proxy in
                screen(offer: offer)
                    .task {
                        // `--lab-scroll-end`: the standings' last rows on screen at launch, for a recording;
                        // `--lab-scroll-out`, those out of the race below them.
                        let arguments = ProcessInfo.processInfo.arguments
                        let out = arguments.contains("--lab-scroll-out")
                        guard out || arguments.contains("--lab-scroll-end") else { return }
                        // Twice: the list knows the card's height only once it has drawn it.
                        for wait in [800, 1200] {
                            try? await Task.sleep(for: .milliseconds(wait))
                            proxy.scrollTo(out ? LabFinalScreen.asideEnd : LabFinalScreen.standingsEnd, anchor: .bottom)
                        }
                    }
                    .onScrollGeometryChange(for: CGFloat.self) {
                        $0.contentInsets.bottom
                    } action: { _, inset in
                        // `--lab-measure`: how much of the screen's foot the bars under the list take.
                        if LabShiftProbe.enabled { print("LABBARS bottom=\(String(format: "%.1f", inset))") }
                    }
            }
            .onChange(of: offer?.point.id) { _, id in
                guard let point = race.points.first(where: { $0.id == id }) else { return }
                AccessibilityNotification.Announcement("Nouveaux temps \(LabText.at(point, in: race))").post()
            }
            .onAppear {
                let model = model
                LabShiftProbe.shared.raceSeconds = { model.raceNow.timeIntervalSince(model.run.start) }
            }
            .task {
                if LabCrossingMeasure.asked { LabFinalMeasure.run(model: model) }
            }
        }

        @ViewBuilder private func screen(offer: LabPointOffer?) -> some View {
            if replay {
                // The point held the first line of the player's glass, over its moments: one bar under
                // the list rather than two floating one over the other.
                LabChaptersPlayer(scrubs: true, accessoryInside: !headToHead) {
                    sections
                } accessory: {
                    bottom(offer: offer, inside: true)
                }
            } else {
                List {
                    sections
                }
                .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
                .safeAreaBar(edge: .bottom) {
                    bottom(offer: offer)
                }
            }
        }

        @ViewBuilder private var sections: some View {
            Section {
                LabRaceHeader(state: replay ? "Replay" : "En direct")
            }
            LabFinitionTrackSection(
                estimation: replay ? .replay : .approach, collapsed: $trackCollapsed, pausable: !replay,
                placing: placing)
            if headToHead {
                LabFinalOrderSections(rangeOpen: $rangeOpen)
            } else {
                LabFinalHeldSections(heldPointID: $heldPointID, scrolling: replay ? false : scrolling)
            }
        }

        /// With an interval start, the point held and the later one, in a bar that never leaves: live a
        /// glass of its own, replayed `inside` the player's.
        @ViewBuilder private func bottom(offer: LabPointOffer?, inside: Bool = false) -> some View {
            if !headToHead {
                LabPointBar(offer: offer, heldPointID: $heldPointID, inside: inside)
            }
        }
    }

    // MARK: - How the standings change

    /// How the standings take a new snapshot.
    private enum LabFinalChange {
        /// In place at once: the first, a seek, another point held, or only the rows' content.
        case still
        /// Every row moved slides to its place at once, in one spring; a row out of the race that folds
        /// or goes below in the same update, after it.
        case slide
        /// Under Reduce Motion: in place at once, each row moved dissolving into its new place as the
        /// one that stood there dissolves out, the board's own dissolve.
        case dissolve

        /// How long a row keeps the mark of its move, in seconds of the reader's.
        static let marked: TimeInterval = 3
        static let spring = Animation.snappy(duration: 0.35)

        /// The reader's clock, for the marks.
        static var now: TimeInterval { Date.now.timeIntervalSinceReferenceDate }

        /// Whether the race went from `old` to `new` other than a second at a time at its rate: a seek,
        /// or the race played again.
        static func jumped(from old: Date, to new: Date, rate: Double) -> Bool {
            new < old || new.timeIntervalSince(old) > max(3, 3 * rate)
        }

        /// Sets `apply`'s change as `self` plays it.
        func play(_ apply: () -> Void) {
            switch self {
            case .still:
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

    /// A row's move a moment ago: the places it gained, positive, or lost.
    private struct LabFinalMark: Equatable {
        let places: Int
        /// When the row moved, in seconds of the reader's clock.
        let at: TimeInterval
    }

    // MARK: - Head to head

    /// The race order as the reader sees it at one update: every row's content, its place and rank,
    /// those out of the race folded or set aside, and the marks of the rows that just moved.
    private struct LabFinalOrder {
        var layout = LabOutLayout()
        var teams: [String: LabRelayTeam] = [:]
        /// Head to head, the place in the race order among those still ranked.
        var ranks: [String: Int] = [:]
        var marks: [String: LabFinalMark] = [:]
        var fresh: Set<String> = []
        var shooting: [LabRelayTeam] = []
        /// The race's date it shows.
        var date = Date.distantPast

        /// Out of the race but the lapped: a single line, in place then below.
        func folded(_ bib: String) -> Bool {
            teams[bib]?.out.map { !LabOutOrder.keepsPlace($0) } ?? false
        }

        /// What changes the rows' heights besides their order: the rows folded, the teams disclosed.
        func shape(expanded: Set<String>) -> [String] {
            layout.rows.filter(folded) + ["|"] + expanded.sorted()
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
            return kept
        }
    }

    /// Everyone in race order, a row per athlete or relay team in one card: the rows an update moves
    /// slide at once, each marked three seconds; a team out of the race folds in place, then ten
    /// seconds of the reader's later fades there and shows below, those lapped keeping their place.
    /// The range's thirty lanes above when the reader asks; a relay team's legs under it on a tap.
    private struct LabFinalOrderSections: View {
        @Binding var rangeOpen: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var ledger = LabOutLedger()
        @State private var shown = LabFinalOrder()
        /// The rows out of the race whose fold or move below the last update put off until its
        /// passes were over.
        @State private var deferred: Set<String> = []
        @State private var news: LabOutNews?
        /// Eight or more on the range at once, until fewer than three.
        @State private var crowded = false
        /// The relay teams disclosed: none until the reader taps one, but `--lab-open <bib>`'s, for a
        /// screenshot.
        @State private var expanded = Set([labLaunchArgument(after: "--lab-open")].compactMap(\.self))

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
                    if !shown.layout.main.isEmpty {
                        board(shown.layout.main)
                            .id(LabFinalScreen.standingsEnd)
                    }
                } header: {
                    header(shooting: shooting)
                }
                if !shown.layout.aside.isEmpty {
                    Section {
                        board(shown.layout.aside)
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
            .task(id: shown.marks.isEmpty) { await clearMarks() }
        }

        private func board(_ ids: [String]) -> some View {
            let shown = shown
            return LabBoard(
                ids: ids, shape: shown.shape(expanded: expanded), dissolves: true, animatesHeight: true,
                fresh: shown.fresh.contains
            ) { bib in
                if let team = shown.teams[bib] {
                    row(team, in: shown)
                }
            }
        }

        // MARK: Rows

        /// A row of the card: a relay team opens its legs under it.
        @ViewBuilder private func row(_ team: LabRelayTeam, in shown: LabFinalOrder) -> some View {
            if team.isRelay {
                let open = expanded.contains(team.bib)
                VStack(spacing: 0) {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                            if open { expanded.remove(team.bib) } else { expanded.insert(team.bib) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            line(team, in: shown)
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
            } else {
                line(team, in: shown)
                    .labBoardCell()
            }
        }

        /// The team's own line: in the race, its rank in the race order and its mark a moment after it
        /// moved; lapped, dimmed in place with the reason; out otherwise, folded into one line.
        @ViewBuilder private func line(_ team: LabRelayTeam, in shown: LabFinalOrder) -> some View {
            let rank = LabRankSource.order(shown.ranks[team.bib])
            Group {
                if shown.folded(team.bib) {
                    LabOutFoldedRow(team: team)
                } else if team.out != nil {
                    LabOutTeamRow(team: team, course: model.course, rankSource: rank)
                } else {
                    let mark = shown.marks[team.bib]?.places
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
            .labProbed(team.bib)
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

        /// Takes the race as it is now, whole, and shows it in one transaction.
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
            let jumped = first || LabFinalChange.jumped(from: shown.date, to: now, rate: model.clock.rate)
            let reader = LabFinalChange.now

            var next = LabFinalOrder()
            next.layout = layout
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
            var moved: [String] = []
            if !jumped {
                moved = LabCrossingPlanner.moved(from: shown.layout.main, to: layout.main)
                    .filter(shown.layout.main.contains)
                // The places among those in the race: passing a row out of the race gains none.
                func places(_ rows: [String]) -> [String: Int] {
                    let racing = rows.filter { order.out[$0] == nil }
                    return Dictionary(uniqueKeysWithValues: racing.enumerated().map { ($1, $0) })
                }
                let before = places(shown.layout.main)
                let after = places(layout.main)
                for bib in moved {
                    guard let from = before[bib], let to = after[bib], from != to else { continue }
                    next.marks[bib] = LabFinalMark(places: from - to, at: reader)
                }
            }

            let count = board.shooting.count
            let crowds = crowded ? count >= LabPasDeTirDense.closesUnder : count >= LabPasDeTirDense.opensAt
            let reshaped = next.layout != shown.layout || next.shape(expanded: []) != shown.shape(expanded: [])
            let change: LabFinalChange =
                jumped || !reshaped ? .still : reduceMotion ? .dissolve : .slide
            if LabShiftProbe.enabled, !first,
                next.shape(expanded: []) != shown.shape(expanded: []) || next.layout.aside != shown.layout.aside
            {
                // `--lab-measure`: when a row folds or goes below, and what else the update moves.
                let folded = next.layout.rows.filter(next.folded)
                print(
                    "LABOUT t=\(Int(now.timeIntervalSince(model.run.start))) folded=\(folded.joined(separator: ","))"
                        + " aside=\(next.layout.aside.joined(separator: ",")) moved=\(moved.count)"
                        + " sliding=\(LabCrossingPlanner.sliding(from: shown.layout.main, to: layout.main).count)")
            }
            // A row that folds or goes below while others pass each other: the passes first, the
            // row on its own once their spring is over, so that it never moves among them. Once:
            // should a later update come first, it plays both.
            let outs = change == .slide ? next.outChanges(from: shown) : []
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
                change.play {
                    shown = next
                    crowded = crowds
                }
            }
            // One announcement for each batch, as the reader learns it, never as the row moves.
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

    // MARK: - Ranks

    /// Head to head, the rank a row shows: its place in the race order among those still ranked. The
    /// IBU ranks a race stopped on the way by the further point, then the time there (ECR 9.2.8), the
    /// race order; a relay team lapped stays ranked where it was lapped (ECR 9.2.4.1.1); the others out
    /// of the race have no rank, nor those not yet timed. Numbered without gaps, but for teams tied at
    /// the same point, who share theirs. An athlete stopped but not yet told out sinks as the others
    /// pass further, and their rank with them: the rank at their own last point would stay, a « 14 »
    /// between 20 and 22.
    enum LabFinalRanks {
        /// Each team's last point, by index in the race's points, and its rank there.
        static func lastPassings(of race: LiveRace, course: LabCourse) -> [String: (point: Int, rank: Int)] {
            let indices = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            var last: [String: (point: Int, rank: Int)] = [:]
            for athlete in race.athletes {
                let team = course.team(of: athlete)
                for passing in athlete.passings {
                    guard let point = indices[passing.point], point > last[team]?.point ?? -1 else { continue }
                    last[team] = (point, passing.rank)
                }
            }
            return last
        }

        /// `main`, the race order, ranked.
        static func ranks(
            of main: [String], last: [String: (point: Int, rank: Int)], out: [String: String], relay: Bool
        ) -> [String: Int] {
            var ranks: [String: Int] = [:]
            var counted = 0
            var previous: (point: Int, rank: Int, shown: Int)?
            for bib in main {
                guard let passing = last[bib] else { continue }
                if let irm = out[bib], !LabOutOrder.keepsRank(irm, relay: relay) { continue }
                counted += 1
                let tied = previous.map { $0.point == passing.point && $0.rank == passing.rank } ?? false
                let shown = tied ? previous?.shown ?? counted : counted
                ranks[bib] = shown
                previous = (passing.point, passing.rank, shown)
            }
            return ranks
        }
    }

    // MARK: - Interval start

    /// The standings at the point held, as the reader sees them at one update.
    private struct LabFinalHeld {
        var rows = LabShownRows()
        var lines: [String: LabStableLine] = [:]
        var point: LiveRace.Point.ID?
        var date = Date.distantPast

        func fresh(_ bib: String) -> Bool { lines[bib]?.fresh == true }
    }

    /// The standings at the point held: those timed there by rank, the others keeping their row until
    /// they pass it, those out of the race below once their row has stayed a moment in place, all in
    /// cards whose rows slide at once. Nothing moves under the reader's finger.
    private struct LabFinalHeldSections: View {
        @Binding var heldPointID: LiveRace.Point.ID?
        let scrolling: Bool
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var watch = LabOutWatch()
        @State private var shown = LabFinalHeld()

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
                            .id(LabFinalScreen.standingsEnd)
                    }
                } header: {
                    if let held {
                        // The point held is in the bar: the header names it.
                        Text(verbatim: "Classement \(LabText.at(held, in: race))")
                            .labProbed(LabShiftProbe.header)
                    }
                }
                if !shown.rows.aside.isEmpty {
                    Section {
                        board(shown.rows.aside)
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
        }

        private func board(_ ids: [String]) -> some View {
            let shown = shown
            return LabBoard(ids: ids, dissolves: true, animatesHeight: true, fresh: shown.fresh) { bib in
                if let line = shown.lines[bib] {
                    LabStableRow(line: line, highlighted: model.favorites.contains(line.athlete))
                        .labBoardCell()
                        .labProbed(bib)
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
            var next = LabFinalHeld(rows: content.target, lines: content.lines, point: held?.id, date: now)
            let first = shown.rows.main.isEmpty && shown.rows.aside.isEmpty
            let jumped =
                first || held?.id != shown.point
                || LabFinalChange.jumped(from: shown.date, to: now, rate: model.clock.rate)
            if scrolling, !jumped {
                next.rows = shown.rows
            }
            let change: LabFinalChange =
                jumped || next.rows == shown.rows ? .still : reduceMotion ? .dissolve : .slide
            change.play { shown = next }
        }
    }

    // MARK: - Measures

    /// `-LabCrossingsMeasure YES` with `combinaison-e` or `-f`: the crossings' measures on the race order
    /// this screen shows, those out of the race folded in place then below, and its ranks against the
    /// IBU's, whole races of each format head to head a second at a time. The report goes to the
    /// console and to `Documents/final-measure.txt`.
    enum LabFinalMeasure {
        static func run(model: LabModel) {
            var lines: [String] = []
            for (format, more) in LabOutMeasure.scenarios {
                lines += ranks(format: format, moreOuts: more)
            }
            lines.append("")
            lines.append(LabCrossingMeasure.report { format in timeline(of: format) })
            let report = lines.joined(separator: "\n")
            print(report)
            let url = URL.documentsDirectory.appending(path: "final-measure.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }

        /// The race order the screen shows each second, at ×1: the main card's.
        static func timeline(of format: SampleRaceRun.Format) -> LabCrossingMeasure.Timeline {
            let start = Date(timeIntervalSinceReferenceDate: 0)
            let run = SampleRaceRun(start: start, format: format)
            let course = LabCourse(run: run)
            let ledger = LabOutLedger()
            var timeline = LabCrossingMeasure.Timeline()
            var passed = 0
            for second in 0...(Int(run.end.timeIntervalSince(start).rounded(.up)) + 1) {
                let now = start + TimeInterval(second)
                let race = run.race(at: now)
                let order = LabOutOrder(race: race, course: course)
                _ = ledger.note(order.out, at: now)
                let layout = LabOutLayout(
                    order: order, told: ledger.told, now: now, grace: LabOutLayout.grace(rate: 1), rule: .fold)
                let count = race.athletes.reduce(0) { $0 + $1.passings.count }
                timeline.orders.append(layout.main)
                timeline.passings.append(count - passed)
                passed = count
            }
            return timeline
        }

        /// Each second: whether the ranks shown run without gaps, how many rows the rank at their own
        /// last point would show otherwise, and at the end whether they are the results'.
        static func ranks(format: SampleRaceRun.Format, moreOuts: Bool) -> [String] {
            let start = Date(timeIntervalSinceReferenceDate: 0)
            let run = SampleRaceRun(start: start, format: format, moreOuts: moreOuts)
            let course = LabCourse(run: run)
            let ledger = LabOutLedger()
            let length = Int(run.end.timeIntervalSince(start).rounded(.up))
            var gapped = 0
            var rowSeconds = 0
            var differing = 0
            var oldGapped = 0
            var worst: (second: Int, bib: String, old: Int, new: Int)?
            var final: [String: Int] = [:]
            var finalLast: [String: (point: Int, rank: Int)] = [:]
            for second in 0...length {
                let now = start + TimeInterval(second)
                let race = run.race(at: now)
                let order = LabOutOrder(race: race, course: course)
                _ = ledger.note(order.out, at: now)
                let layout = LabOutLayout(
                    order: order, told: ledger.told, now: now, grace: LabOutLayout.grace(rate: 1), rule: .fold)
                let last = LabFinalRanks.lastPassings(of: race, course: course)
                let ranks = LabFinalRanks.ranks(of: layout.main, last: last, out: order.out, relay: course.isRelay)
                // Without gaps: each rank is one more than the one above, or the same for a tie.
                let shownRanks = layout.main.compactMap { ranks[$0] }
                if zip(shownRanks, shownRanks.dropFirst()).contains(where: { $1 != $0 && $1 != $0 + 1 })
                    || shownRanks.first.map({ $0 != 1 }) == true
                {
                    gapped += 1
                }
                // The rank at the row's own last point, as the other mockups show it.
                let old = layout.main.compactMap { bib -> Int? in
                    guard ranks[bib] != nil else { return nil }
                    return last[bib]?.rank
                }
                if zip(old, old.dropFirst()).contains(where: { $1 <= $0 }) { oldGapped += 1 }
                for bib in layout.main {
                    guard let new = ranks[bib], let before = last[bib]?.rank else { continue }
                    rowSeconds += 1
                    if new != before {
                        differing += 1
                        if abs(new - before) > abs((worst?.new ?? 0) - (worst?.old ?? 0)) {
                            worst = (second, bib, before, new)
                        }
                    }
                }
                final = ranks
                finalLast = last
            }
            // The results: those who finish by their rank there, the lapped relay teams after them.
            let finish = run.race(at: run.end).points.indices.last
            let finishers = final.keys.filter { bib in finalLast[bib].map { $0.point == finish } ?? false }
            let mismatched = finishers.count { final[$0] != finalLast[$0]?.rank }
            var lines = [
                "== ranks \(format.rawValue)\(moreOuts ? " + sorties" : ""): gaps in \(gapped) of \(length + 1) s;"
                    + " own-point rank out of order in \(oldGapped) s, differs on \(differing) of \(rowSeconds) row-seconds"
                    + (worst.map { ", most at \($0.second) s: bib \($0.bib) \($0.old) → \($0.new)" } ?? ""),
                "   end: \(finishers.count) finishers, \(mismatched) ranked otherwise than at the finish",
            ]
            if course.isRelay {
                let lapped = final.keys.filter { !finishers.contains($0) }.sorted { final[$0] ?? 0 < final[$1] ?? 0 }
                lines.append(
                    "   lapped relay teams ranked: " + lapped.map { "\($0) \(final[$0] ?? 0)e" }.joined(separator: ", ")
                )
            }
            return lines
        }
    }
#endif
