#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - Hors course

    /// Head to head, everyone in race order as combination C has it, a relay's teams disclosing their
    /// legs, and those out of the race as `rule` treats them. VoiceOver hears each batch once, as the
    /// reader learns it, never as the row moves.
    struct LabHorsCourse: View {
        let rule: LabOutRule
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var ledger = LabOutLedger()
        @State private var shown = LabOutLayout()
        /// The teams disclosed: the favorite's at first, and `--lab-select <bib>`.
        @State private var expanded: Set<String>?

        /// The heading of those set aside, among the rows when they slide there.
        private static let asideHeading = "hors-course"

        var body: some View {
            let race = model.race
            let now = model.raceNow
            let board = LabRelayBoard(model: model)
            let order = LabOutOrder(race: race, course: model.course)
            let news = ledger.note(order.out, at: now)
            let grace = LabOutLayout.grace(rate: model.clock.rate)
            let target = LabOutLayout(order: order, told: ledger.told, now: now, grace: grace, rule: rule)
            let banner = rule == .banner ? news.flatMap { now < $0.date + grace ? $0 : nil } : nil
            let ids =
                rule == .slide && !shown.aside.isEmpty ? shown.main + [Self.asideHeading] + shown.aside : shown.main
            ScrollViewReader { proxy in
                List {
                    Section {
                        LabRaceHeader()
                    }
                    Section {
                        ForEach(ids, id: \.self) { id in
                            if id == Self.asideHeading {
                                Text(verbatim: "Hors course")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                            } else if let team = board.teams[id] {
                                row(team)
                                    .labFresh(team.fresh || justTold(id, now: now))
                            }
                        }
                    } header: {
                        Text(verbatim: model.course.isRelay ? "Équipes en ordre de course" : "Ordre de course")
                    } footer: {
                        Text(verbatim: footer)
                    }
                    if rule != .slide, !shown.aside.isEmpty {
                        Section {
                            ForEach(shown.aside, id: \.self) { bib in
                                if let team = board.teams[bib] {
                                    row(team)
                                }
                            }
                        } header: {
                            Text(verbatim: "Hors course")
                        } footer: {
                            Text(verbatim: "Sans rang, comme dans les résultats.")
                        }
                    }
                }
                .safeAreaBar(edge: .bottom) {
                    VStack {
                        if let banner {
                            let teams = banner.bibs.compactMap { board.teams[$0] }
                            LabOutBanner(
                                text: LabOutText.banner(teams, race: race),
                                spoken: LabOutText.announcement(teams, race: race)
                            ) {
                                show(banner.bibs[0], proxy: proxy)
                            }
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.25), value: banner)
                }
                .onChange(of: target, initial: true) { _, new in apply(new) }
                .onChange(of: news) { _, news in
                    guard let news else { return }
                    let teams = news.bibs.compactMap { board.teams[$0] }
                    var announcement = AttributedString(LabOutText.announcement(teams, race: race))
                    // Heard over what VoiceOver says, but a later one may cut it.
                    announcement.accessibilitySpeechAnnouncementPriority = .default
                    AccessibilityNotification.Announcement(announcement).post()
                }
                .onAppear {
                    if expanded == nil { expanded = Set(board.teams.values.filter(\.highlighted).map(\.bib)) }
                }
                .task {
                    guard let bib = labLaunchArgument(after: "--lab-select") else { return }
                    try? await Task.sleep(for: .milliseconds(600))
                    show(bib, proxy: proxy)
                }
            }
        }

        /// A team in the race as combination C shows it; one out of the race as the rule has it. The row
        /// tells it out as soon as the race does, its own look rather than combination C's even for a
        /// frame; it folds once the rows have taken it in. A relay team folded still discloses its legs.
        @ViewBuilder private func row(_ team: LabRelayTeam) -> some View {
            let out = team.out != nil
            let folded =
                out && rule == .fold && !LabOutOrder.keepsPlace(team.out ?? "")
                && (shown.held.contains(team.bib) || shown.aside.contains(team.bib))
            if folded, !team.isRelay {
                LabOutFoldedRow(team: team)
            } else if team.isRelay {
                DisclosureGroup(isExpanded: isExpanded(team.bib)) {
                    ForEach(team.legs.indices, id: \.self) { index in
                        let highlighted = model.favorites.contains(team.legs[index].athlete)
                        if out, index + 1 >= team.leg {
                            LabOutLegRow(team: team, number: index + 1, highlighted: highlighted)
                        } else {
                            LabLegRow(
                                leg: team.legs[index], number: index + 1, style: .marked, course: model.course,
                                highlighted: highlighted)
                        }
                    }
                } label: {
                    label(team, out: out, folded: folded)
                }
            } else {
                label(team, out: out, folded: false)
            }
        }

        @ViewBuilder private func label(_ team: LabRelayTeam, out: Bool, folded: Bool) -> some View {
            if folded {
                LabOutFoldedRow(team: team)
            } else if out {
                LabOutTeamRow(team: team, course: model.course)
            } else {
                LabTeamRow(team: team, course: model.course, style: .marked)
            }
        }

        /// The rows taking their new places: a single one that moves, or rows that only change their
        /// look, briefly; anything more at once, as combination C does, and always under Reduce Motion.
        private func apply(_ new: LabOutLayout) {
            guard new != shown else { return }
            let first = shown.rows.isEmpty
            let calm = shown.rows == new.rows || LabReorder.movesOneRow(from: shown.rows, to: new.rows)
            withAnimation(first || reduceMotion || !calm ? nil : .snappy(duration: 0.35)) { shown = new }
        }

        /// Scrolls to a team's row, disclosing its legs.
        private func show(_ bib: String, proxy: ScrollViewProxy) {
            if model.course.isRelay { expanded?.insert(bib) }
            withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(bib, anchor: .center) }
        }

        /// Whether the reader learnt a moment ago that the team is out: its row tinted, as one timed.
        private func justTold(_ bib: String, now: Date) -> Bool {
            ledger.told[bib].map { now.timeIntervalSince($0) < model.freshness } ?? false
        }

        private func isExpanded(_ bib: String) -> Binding<Bool> {
            Binding {
                expanded?.contains(bib) == true
            } set: { open in
                if open { expanded?.insert(bib) } else { expanded?.remove(bib) }
            }
        }

        private var footer: String {
            guard model.course.timesFromFirstStart else {
                return "Ces maquettes valent pour les courses en ligne : poursuite, mass start et relais."
            }
            let lapped =
                model.course.isRelay
                ? "Une équipe doublée garde sa place et son rang, là où elle a été doublée."
                : "Un athlète doublé garde sa place, à son dernier temps, sans rang."
            return switch rule {
            case .atOnce, .slide:
                "Qui sort de la course reste dix secondes à sa place, grisé, avec la raison, puis glisse sous Hors course. "
                    + lapped
            case .fold:
                "Qui sort de la course se replie sur une ligne à sa place, puis la quitte dix secondes plus tard sans traverser la liste. "
                    + lapped
            case .distance:
                "Chacun à son dernier point de passage, comme l’IBU classe une course interrompue. Qui sort de la course y reste, grisé, et descend à mesure que les autres passent plus loin. "
                    + lapped
            case .banner:
                "Qui sort de la course rejoint aussitôt Hors course, et un bandeau le dit dix secondes. " + lapped
            }
        }
    }

    // MARK: - Mesures

    /// Each rule on the sample's whole races, live at 1×: for each team out of the race, how far its row
    /// travels and how many rows it shifts, whether that moves alone and so slides, how long the row
    /// stays in place, and how the order ends against the IBU's results. Printed to the console too.
    struct LabHorsCourseMesures: View {
        @State private var lines: [String] = []
        @State private var done = false

        var body: some View {
            List {
                Section {
                    ForEach(lines.indices, id: \.self) { index in
                        Text(verbatim: lines[index])
                            .font(.caption.monospaced())
                    }
                } footer: {
                    Text(verbatim: done ? "Fini." : "Calcul en cours…")
                }
            }
            .task {
                guard lines.isEmpty else { return }
                for (format, more) in LabOutMeasure.scenarios {
                    let measured = await LabOutMeasure.run(format: format, moreOuts: more)
                    lines += measured
                    for line in measured { print(line) }
                }
                done = true
                print("Mesures hors course : fini")
            }
        }
    }

    /// The measurements, a second of the race at a time.
    enum LabOutMeasure {
        static let scenarios: [(SampleRaceRun.Format, Bool)] = [
            (.pursuit, false), (.massStart, false), (.relay, false), (.pursuit, true), (.massStart, true),
            (.relay, true),
        ]

        /// What happened to one row at one second: its team told out, or its row set aside.
        private struct Step {
            let bib: String
            let irm: String
            let at: TimeInterval
            /// Told, or set aside after being told.
            let told: Bool
            /// The rows the team's own row travels.
            let travel: Int
            /// The other rows whose place changes.
            let shifted: Int
            /// Whether the list changes only by that, so that the row slides rather than jumps.
            let alone: Bool
        }

        static func run(format: SampleRaceRun.Format, moreOuts: Bool) async -> [String] {
            let start = Date(timeIntervalSince1970: 1_000_000)
            let run = SampleRaceRun(start: start, format: format, moreOuts: moreOuts)
            let course = LabCourse(run: run)
            let rules = LabOutRule.allCases
            let length = Int(run.end.timeIntervalSince(start))
            let grace = LabOutLayout.grace(rate: 1)
            let ledgers = rules.map { _ in LabOutLedger() }
            var previous: [LabOutLayout?] = rules.map { _ in nil }
            var steps: [[Step]] = rules.map { _ in [] }
            /// For each rule, the seconds an in-race row stood below a row out of the race, and at most
            /// how many did.
            var under = rules.map { _ in (seconds: 0, most: 0) }
            var lastOrder: LabOutOrder?
            var lastRace: LiveRace?
            for second in 0...length {
                if second % 200 == 0 { await Task.yield() }
                let now = start + TimeInterval(second)
                let race = run.race(at: now)
                let order = LabOutOrder(race: race, course: course)
                for (index, rule) in rules.enumerated() {
                    _ = ledgers[index].note(order.out, at: now)
                    let layout = LabOutLayout(
                        order: order, told: ledgers[index].told, now: now, grace: grace, rule: rule)
                    if let before = previous[index], before != layout {
                        steps[index] += Self.steps(
                            from: before, to: layout, order: order, at: TimeInterval(second))
                    }
                    previous[index] = layout
                    let stuck = layout.main.firstIndex { bib in
                        order.out[bib].map { !LabOutOrder.keepsPlace($0) } ?? false
                    }
                    if let stuck {
                        let below = layout.main[(stuck + 1)...].count { order.out[$0] == nil }
                        if below > 0 {
                            under[index].seconds += 1
                            under[index].most = max(under[index].most, below)
                        }
                    }
                }
                lastOrder = order
                lastRace = race
            }
            var lines = ["== \(format.rawValue)" + (moreOuts ? " + sorties" : "") + " · \(length) s"]
            guard let lastOrder, let lastRace else { return lines }
            let results = Self.results(lastRace, course: course)
            for (index, rule) in rules.enumerated() {
                let final = previous[index]?.rows ?? []
                let misplaced = zip(final, results).count { $0 != $1 }
                lines.append(
                    "\(rule.name) : fin \(misplaced == 0 ? "= résultats" : "\(misplaced) lignes ≠ résultats")"
                        + (under[index].seconds > 0
                            ? ", une sortie au-dessus de coureurs \(under[index].seconds) s, jusqu’à \(under[index].most)"
                            : ""))
                for step in steps[index] {
                    let minutes = Int(step.at) / 60
                    let seconds = Int(step.at) % 60
                    let clock = "\(minutes):\(seconds < 10 ? "0" : "")\(seconds)"
                    let told = steps[index].first { $0.bib == step.bib && $0.told }?.at
                    let held = told.map { step.told ? "" : ", \(Int(step.at - $0)) s en place" } ?? ""
                    lines.append(
                        "  \(clock) \(step.bib) \(step.irm) \(step.told ? "annoncé" : "écarté") : trajet \(step.travel), "
                            + "\(step.shifted) décalées\(step.alone ? "" : ", saute")\(held)")
                }
                let neverLeft = lastOrder.out.keys.filter { bib in
                    steps[index].contains { $0.bib == bib && $0.told }
                        && !steps[index].contains { $0.bib == bib && !$0.told }
                        && previous[index]?.main.contains(bib) == true
                }
                if !neverLeft.isEmpty {
                    lines.append("  restés en place jusqu’au bout : " + neverLeft.sorted().joined(separator: ", "))
                }
            }
            return lines
        }

        /// What changed between two layouts, row by row: for each team whose row changed state, where it
        /// would be had only it stayed as it was.
        private static func steps(
            from before: LabOutLayout, to after: LabOutLayout, order: LabOutOrder, at second: TimeInterval
        ) -> [Step] {
            let alone = before.rows == after.rows || LabReorder.movesOneRow(from: before.rows, to: after.rows)
            func state(_ layout: LabOutLayout, _ bib: String) -> Int {
                layout.aside.contains(bib) ? 2 : layout.held.contains(bib) ? 1 : 0
            }
            return order.order.compactMap { bib in
                let old = state(before, bib)
                let new = state(after, bib)
                guard old != new, let irm = order.out[bib] else { return nil }
                // The same second, but the team as it was.
                let without = LabOutLayout(order: order) { other, _ in
                    other == bib ? old == 2 : after.aside.contains(other)
                }
                let from = without.rows
                let to = after.rows
                let travel = abs((from.firstIndex(of: bib) ?? 0) - (to.firstIndex(of: bib) ?? 0))
                let shifted = to.indices.count { to[$0] != bib && from.firstIndex(of: to[$0]) != $0 }
                return Step(
                    bib: bib, irm: irm, at: second, told: old == 0, travel: travel, shifted: shifted, alone: alone)
            }
        }

        /// The order of the IBU's results once the race is over: those who finish by time, then the
        /// lapped, then those who gave up or were disqualified, by how far they went, then those who
        /// never started.
        private static func results(_ race: LiveRace, course: LabCourse) -> [String] {
            let order = LabOutOrder(race: race, course: course)
            let started = Set(race.athletes.filter { !$0.passings.isEmpty }.map(course.team(of:)))
            func group(_ bib: String) -> Int {
                guard let irm = order.out[bib] else { return 0 }
                if irm == "LAP" { return 1 }
                return started.contains(bib) ? 2 : 3
            }
            return order.order.enumerated().sorted { a, b in
                (group(a.element), a.offset) < (group(b.element), b.offset)
            }
            .map(\.element)
        }
    }
#endif
