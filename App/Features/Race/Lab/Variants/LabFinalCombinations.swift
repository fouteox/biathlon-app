#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The combinations E and F: the screen the families put together, every format. The « repli »'s
    // layout, which only the reader changes: the track folded to one line, the range's lanes and a
    // relay team's legs on a tap, the point held in a bar under the list, the standings one card.
    // The crossings' motion: every row an update moves slides at once, each marked a moment with the
    // places it gained or lost. Those who leave the race fold in place, then go below without
    // crossing a row. The track's dots where « Piste réaliste » places them. The « Favori »'s pin,
    // which keeps the favourite's line at the edge their row left, with an interval start at the foot
    // the first line of the point's bar rather than a glass over it; and its rule that an update
    // moving more rows than the eye follows dissolves under words; those words in the navigation
    // bar's subtitle, the place the « Écran final » found for them: in sight whatever the scroll, over
    // no row, in a bar whose height never changes. They say what the update did, never a rank the
    // next may change, and how long ago.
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

    /// What a screen built on `combinaison-e` keeps of the favourite, and where and when it tells an
    /// update in words.
    struct LabFinalDesign: Equatable {
        /// How the favourite stays findable while their row is off screen.
        enum Keeper: Equatable {
            /// Their line in glass at the edge their row left; a tap brings the row.
            case pin
            /// Their line in the track card's, in the room it keeps.
            case track
            /// A bar under the list that never leaves.
            case capsule
            case none
        }

        /// Where the résumé of an update told in words shows.
        enum Placement: Equatable {
            /// A line of its own over the board, its room always kept: the « Favori »'s.
            case section
            /// The capsule's second line.
            case capsule
            /// A glass line under the navigation bar while fresh, which takes no room in the list.
            case toast
            /// The track card's line, in the room it keeps for the race in a phrase.
            case track
            /// The pin's second line, the pin shown while the résumé is.
            case pin
            /// The navigation bar's subtitle, under the race's name.
            case subtitle
        }

        var keeper = Keeper.pin
        var placement = Placement.subtitle
        var trigger = LabSummaryTrigger.travel
        /// Those on a range in one row, the « bloc »'s.
        var blocks = false
        /// The dots where « Piste réaliste » places them, else « Piste juste ».
        var realistic = true

        /// `combinaison-e`'s and `-f`'s: the placement the « Écran final » recommends.
        static let final = LabFinalDesign(keeper: .pin, placement: .subtitle)

        /// How often a résumé that stays tells its age, in seconds of the reader's.
        static let ageStep: TimeInterval = 10

        /// How long the résumé stays, in seconds of the reader's: a line of its own keeps the last; a
        /// glass over the list goes soon, a place shared with something else is given back later.
        var holds: TimeInterval? {
            switch placement {
            case .section, .capsule: nil
            case .toast: 6
            case .pin: 8
            case .track, .subtitle: 60
            }
        }
    }

    /// `combinaison-e`'s screen, live or replayed, with a design's pin and résumé.
    struct LabFinalScreen: View {
        let replay: Bool
        var design = LabFinalDesign.final
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var sight = LabFavoriSight()
        @State private var heldPointID: LiveRace.Point.ID?
        @State private var scrolling = false
        @State private var trackCollapsed = true
        @State private var rangeOpen = false
        /// The résumé the design's placement shows, until it gives its room back.
        @State private var showing: LabFavoriSummary?
        /// How long it has shown, in seconds of the reader's, by ten.
        @State private var age = 0

        /// The standings' card's id in the list.
        static let standingsEnd = "standings"
        /// The card of those out of the race's.
        static let asideEnd = "aside"

        private var headToHead: Bool { model.course.timesFromFirstStart }

        /// `--lab-pin-top`: the pin at the top edge whichever side the favourite's row left, the bar
        /// under the list alone at the foot; to measure against the pin in the bar.
        static let pinOnTop = ProcessInfo.processInfo.arguments.contains("--lab-pin-top")
        /// `--lab-bar-raised`: the bar under the list over the home indicator's room, as before, rather
        /// than in it as the system's floating bars; to measure against.
        static let barRaised = ProcessInfo.processInfo.arguments.contains("--lab-bar-raised")

        /// With an interval start, or replayed, the favourite's line at the foot is the first line of
        /// the bar under the list, which never leaves: one glass there rather than two, one over the
        /// other. Live head to head nothing else stands at the foot, and the pin keeps its own glass.
        private var pinInBar: Bool {
            design.keeper == .pin && design.placement != .pin && (!headToHead || replay) && !Self.pinOnTop
        }

        /// The favourite's line in the bar under the list, while their row is below.
        private var barFavorite: LabFavoriPin? {
            pinInBar && sight.placed && sight.side == .below ? sight.favorite : nil
        }

        /// « Piste précise » as `LabRealism.precis(for:replay:)` has it for the race's format, live or
        /// replayed, its band left undrawn and told in words; `juste-profil` and `juste-replay` for the
        /// « Favori »; `juste-arrivee` without the course's heights.
        private var placing: LabTrueEstimator.Options {
            guard design.realistic else {
                return LabTrueEstimator.Options(profile: !model.run.lapHeights().isEmpty, replay: replay)
            }
            guard !model.run.lapHeights().isEmpty else { return LabTrueEstimator.Options(profile: false) }
            return LabTrueEstimator.Options(
                profile: true, replay: replay, realism: .precis(for: model.run.format, replay: replay))
        }

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID }
            let offer = headToHead ? nil : LabPointOffer(race: race, held: held)
            ScrollViewReader { proxy in
                screen(offer: offer)
                    .onScrollGeometryChange(for: LabScrollRoom.self) { geometry in
                        LabScrollRoom(
                            top: geometry.contentInsets.top, bottom: geometry.contentInsets.bottom,
                            height: geometry.containerSize.height)
                    } action: { _, room in
                        sight.room = room
                        // `--lab-measure`: how much of the screen's foot the bars under the list take.
                        if LabShiftProbe.enabled { print("LABBARS bottom=\(String(format: "%.1f", room.bottom))") }
                    }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.safeAreaInsets.bottom
                    } action: { safe in
                        sight.safeBottom = safe
                    }
                    // An edge each, so that the pin fades from one to the other rather than cross
                    // the screen.
                    .overlay(alignment: .top) {
                        VStack(spacing: 8) {
                            if design.placement == .toast, let showing {
                                LabSummaryToast(summary: showing) { self.showing = nil }
                                    .transition(.opacity)
                            }
                            if design.keeper == .pin { pin(at: .above) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .animation(.easeInOut(duration: 0.25), value: showing)
                    }
                    .overlay(alignment: .bottom) {
                        if design.keeper == .pin, !pinInBar, !Self.pinOnTop {
                            pin(at: .below)
                                .padding(.horizontal, 12)
                                .padding(.bottom, sight.pinFoot)
                                .ignoresSafeArea(.container, edges: .bottom)
                        }
                    }
                    .modifier(
                        LabBarSubtitle(
                            forms: subtitle, spoken: subtitle?.first.map(LabFavoriSummaryWords.spoken),
                            layout: [AnyHashable(model.title), AnyHashable(LiveLabLaunch.pushed)])
                    )
                    .task(id: sight.bringing) {
                        guard sight.bringing > 0 else { return }
                        await bring(proxy)
                    }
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
                    .task {
                        // `--lab-bring <seconds>`: a tap on the favourite's pin that long after launch,
                        // for a recording.
                        guard let delay = labLaunchArgument(after: "--lab-bring").flatMap(Double.init) else { return }
                        try? await Task.sleep(for: .seconds(delay))
                        sight.bringing += 1
                    }
            }
            .task(id: sight.summary) {
                // The placement shows each résumé as it comes, its age every ten seconds, then gives
                // its room back.
                guard let summary = sight.summary else { return }
                showing = summary
                age = 0
                let holds = design.holds ?? .infinity
                while !Task.isCancelled, TimeInterval(age) + LabFinalDesign.ageStep < holds {
                    try? await Task.sleep(for: .seconds(LabFinalDesign.ageStep))
                    if !Task.isCancelled { age += Int(LabFinalDesign.ageStep) }
                }
                guard holds.isFinite else { return }
                try? await Task.sleep(for: .seconds(holds - TimeInterval(age)))
                if !Task.isCancelled, showing == summary { showing = nil }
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
                if LabFavoriMeasure.asked { LabFavoriMeasure.run() }
            }
        }

        @ViewBuilder private func screen(offer: LabPointOffer?) -> some View {
            if replay {
                // The point held the first line of the player's glass, over its moments, the favourite's
                // over it while their row is below: one bar under the list rather than two floating one
                // over the other; the capsule, a glass of its own.
                let inside = design.keeper != .capsule && (!headToHead || barFavorite != nil)
                LabChaptersPlayer(scrubs: true, accessoryInside: inside) {
                    sections
                } accessory: {
                    bottom(offer: offer, inside: inside)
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
                placing: placing, standIn: standIn, notice: design.placement == .track ? showing : nil)
            if headToHead {
                LabFinalOrderSections(design: design, sight: sight, rangeOpen: $rangeOpen)
            } else {
                LabFinalHeldSections(
                    design: design, sight: sight, heldPointID: $heldPointID, scrolling: replay ? false : scrolling)
            }
        }

        /// With the « piste », the favourite in the track card's line while their row is off screen.
        private var standIn: LabTrackStandIn? {
            guard design.keeper == .track, sight.placed, sight.side != .onScreen, let favorite = sight.favorite else {
                return nil
            }
            return LabTrackStandIn(pin: favorite, side: sight.side) { sight.bringing += 1 }
        }

        /// The navigation bar's subtitle, with that placement: the résumé while it holds, the race's
        /// state otherwise, so that the bar never changes height. The résumé in its short form, which
        /// says what an update did and no rank, and how long ago once it is no longer new: the pin and
        /// the rows say where everyone is now, and the subtitle never says otherwise. Where the bar has
        /// less room, who moved gives way first, their row's mark and the pin saying it besides; then
        /// the age; what the update did, last.
        private var subtitle: [String]? {
            guard design.placement == .subtitle else { return nil }
            guard let showing else { return [replay ? "Replay" : "En direct"] }
            let ago = age > 0 ? " · il y a \(age) s" : ""
            var forms = [showing.short + ago]
            for form in [showing.bare + ago, showing.bare] where form != forms.last {
                forms.append(form)
            }
            return forms
        }

        /// Under the list: the capsule's bar, then with an interval start the point held and the later
        /// one, in a bar that never leaves, the favourite's line over them while their row is below:
        /// live a glass of its own, replayed `inside` the player's, head to head the favourite alone.
        @ViewBuilder private func bottom(offer: LabPointOffer?, inside: Bool = false) -> some View {
            if design.keeper == .capsule {
                VStack(spacing: 8) {
                    LabFavoriCapsule(
                        favorite: sight.favorite, summary: headToHead ? sight.summary : nil,
                        reachable: sight.side != .onScreen
                    ) { sight.bringing += 1 }
                    if !headToHead {
                        LabPointBar(offer: offer, heldPointID: $heldPointID)
                    }
                }
            } else if inside {
                // The player's first lines, over its moments: the favourite, then with an interval
                // start the point held, each 44 points high and no more, the player being tall already.
                let favorite = barFavorite
                VStack(spacing: 0) {
                    if let favorite {
                        LabFavoriPinButton(favorite: favorite, side: .below) { sight.bringing += 1 }
                            .transition(.opacity)
                        if !headToHead { Divider() }
                    }
                    if !headToHead {
                        LabPointBar(offer: offer, heldPointID: $heldPointID, inside: true)
                    }
                }
                .animation(barMotion, value: favorite != nil)
            } else if !headToHead {
                footBar(favorite: barFavorite, offer: offer)
            }
        }

        /// The bar under the list taking or giving back the favourite's line: its glass grows or shrinks
        /// with it, at once under Reduce Motion.
        private var barMotion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.2) }

        /// Live, with an interval start: the point held in a glass that never leaves, the favourite's
        /// line over it in the same glass while their row is below. As low as the system's floating
        /// bars, in the home indicator's room, so that it covers as little of the rows as it can.
        private func footBar(favorite: LabFavoriPin?, offer: LabPointOffer?) -> some View {
            let foot = Self.barRaised ? 4 : sight.floatingFoot - sight.safeBottom
            return GlassEffectContainer {
                VStack(spacing: 0) {
                    if let favorite {
                        LabFavoriPinButton(favorite: favorite, side: .below) { sight.bringing += 1 }
                            .padding(.top, 2)
                            .transition(.opacity)
                        Divider()
                    }
                    LabPointBar(offer: offer, heldPointID: $heldPointID, inside: true)
                        .frame(minHeight: favorite == nil ? 48 : 44)
                }
                .padding(.horizontal, 20)
                // A capsule while alone, its corners the same once the favourite's line is over it.
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
                .modifier(LabPinProbe(side: .below, active: favorite != nil))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, foot)
            .animation(barMotion, value: favorite != nil)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }

        /// At `side`'s edge of the list, the favourite's line while their row is off screen that way;
        /// with the résumé's placement in the pin, the résumé too while it holds, in the pin at the top
        /// while the favourite is above, else at the foot. `--lab-pin-top`: at the top whichever way.
        private func pin(at side: LabFavoriSight.Side) -> some View {
            let away = Self.pinOnTop && side == .above ? sight.side != .onScreen : sight.side == side
            let favorite = sight.placed && away ? sight.favorite : nil
            let joins = design.placement == .pin && (sight.side == .above) == (side == .above)
            let summary = joins ? showing : nil
            let shown = favorite != nil || summary != nil
            return ZStack {
                if shown {
                    LabFavoriPinBar(favorite: favorite, side: Self.pinOnTop ? sight.side : side, summary: summary) {
                        sight.bringing += 1
                    }
                    .transition(.opacity)
                    .modifier(LabPinProbe(side: side))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: shown)
        }

        /// The favourite's line into view, at the reader's tap: its middle at the middle of what the
        /// list shows, or as near as the list's ends let it; then VoiceOver's focus on it. The board is
        /// one row of the list, where a scroll to an id stops at its top, middle or bottom: its scroll
        /// view, reached from inside, scrolls to the point.
        private func bring(_ proxy: ScrollViewProxy) async {
            if sight.bringDelta == nil {
                // Not laid out, the board's row out of the list's views: its edge nearest the line first.
                proxy.scrollTo(Self.standingsEnd, anchor: sight.side == .above ? .bottom : .top)
                try? await Task.sleep(for: .milliseconds(300))
            }
            let scrolled = sight.bringDelta.map { sight.scroller.scroll(by: $0, animated: !reduceMotion) } ?? false
            if !scrolled, let anchor = sight.bringingAnchor {
                withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(Self.standingsEnd, anchor: anchor) }
            }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 600))
            sight.focusing += 1
            if LabShiftProbe.enabled {
                // `--lab-measure`: where the line landed, and whether whole where nothing covers it.
                let frame = sight.lineFrame
                print(
                    "LABBRING t=\(Int(LabShiftProbe.shared.raceSeconds())) scrolled=\(scrolled)"
                        + " line=\(frame.map { "\(Int($0.minY))-\(Int($0.maxY))" } ?? "none")"
                        + " visible=\(Int(sight.visible.lowerBound))-\(Int(sight.visible.upperBound))"
                        + " full=\(frame.map(sight.fullyShown) ?? false) side=\(sight.side)")
            }
        }
    }

    /// `--lab-measure`: where the pin stands on screen, for what it covers of the rows. Nothing otherwise.
    struct LabPinProbe: ViewModifier {
        let side: LabFavoriSight.Side
        var active = true

        func body(content: Content) -> some View {
            if LabShiftProbe.enabled, active {
                content.onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { frame in
                    print(
                        "LABPIN side=\(side) top=\(String(format: "%.1f", frame.minY))"
                            + " bottom=\(String(format: "%.1f", frame.maxY))")
                }
            } else {
                content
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
