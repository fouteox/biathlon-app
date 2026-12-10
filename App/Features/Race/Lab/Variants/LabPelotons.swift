#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// A « Pelotons » screen: the « repli »'s, head to head, its standings one card whose rows move as
    /// `style` has it (`LabPackStyle`), each row moved marked three seconds with the places it gained
    /// or lost, as `croisements-marques` marks them.
    struct LabPelotons: View {
        let style: LabPackStyle
        @Environment(LabModel.self) private var model
        @State private var trackCollapsed = true

        var body: some View {
            List {
                Section {
                    LabRaceHeader()
                }
                LabFinitionTrackSection(estimation: .approach, collapsed: $trackCollapsed)
                if model.course.timesFromFirstStart {
                    LabPackSection(style: style)
                } else {
                    Section {
                        Text(
                            verbatim:
                                "Les pelotons se jouent en ordre de course : lancer en poursuite, en mass start ou en relais."
                        )
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .task {
                if LabPackMeasure.asked { LabPackMeasure.run(model: model) }
            }
        }
    }

    /// A row's move a moment ago: the places gained or lost.
    private struct LabPackMark: Equatable {
        /// Up the list when positive.
        let places: Int
        /// When the row moved, in seconds of the reader's clock.
        let at: TimeInterval
    }

    /// What the « résumé » says of the last update that moved too many rows to follow.
    private struct LabPackSummary: Equatable {
        let text: String
        let at: TimeInterval
    }

    /// A line of the board: a row, its identity renewed when it fades rather than travels; or, in the
    /// « groupes », a pack's header.
    private enum LabPackLine: Identifiable, Equatable {
        case pack(index: Int, pack: LabPackPlanner.Pack)
        case row(bib: String, generation: Int)

        var id: String {
            switch self {
            case .pack(let index, _): "pack-\(index)"
            case .row(let bib, let generation): "\(bib)#\(generation)"
            }
        }
    }

    /// The standings' section: the board, and in the « résumé » the line over it.
    private struct LabPackSection: View {
        let style: LabPackStyle
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        /// The rows on the board, in order.
        @State private var order: [String] = []
        /// Bumped for a row that fades: a new identity, so that it leaves its place and comes in at
        /// the new one rather than travel.
        @State private var generations: [String: Int] = [:]
        @State private var marks: [String: LabPackMark] = [:]
        @State private var summary: LabPackSummary?
        /// The rows on screen, for the « écran ».
        @State private var seen: Set<String> = []
        /// Each row's pack at the last update, its kind and its other rows, for the « groupes »' marks.
        @State private var mates: [String: Set<String>] = [:]

        /// How long a row keeps its mark, and the summary its tint, in seconds of the reader's.
        private static let marked: TimeInterval = 3

        var body: some View {
            let board = LabRelayBoard(model: model)
            let lines = lines(board: board)
            Section {
                if style == .summary {
                    LabPackSummaryLine(summary: summary)
                }
                if !lines.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(lines) { line in
                            switch line {
                            case .pack(_, let pack):
                                LabPackHeader(pack: pack, relay: model.course.isRelay)
                                    .transition(.opacity)
                            case .row(let bib, _):
                                if let team = board.teams[bib] {
                                    cell(team, first: line == lines.first)
                                        .transition(.opacity)
                                }
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: lines.map(\.id))
                    .listRowInsets(EdgeInsets())
                }
            } header: {
                Text(verbatim: model.course.isRelay ? "Équipes en ordre de course" : "Ordre de course")
            } footer: {
                Text(verbatim: footer)
            }
            .onChange(of: board.order, initial: true) { _, new in
                apply(new)
            }
            .task(id: marks.isEmpty) { await clearMarks() }
        }

        private var footer: String {
            switch style {
            case .reference:
                "Toutes les lignes qu’une mise à jour déplace glissent ensemble ; un triangle dit trois secondes les places gagnées ou perdues."
            case .cap:
                "Trois lignes au plus glissent à leur place, l’athlète suivi d’abord ; les autres s’effacent et réapparaissent à leur nouvelle place. Un triangle dit trois secondes les places gagnées ou perdues."
            case .screen:
                "Les lignes à l’écran glissent toutes ; celle qui vient d’en dehors ou y part s’efface et réapparaît. Un triangle dit trois secondes les places gagnées ou perdues."
            case .groups:
                "Les athlètes à moins de 2 s l’un de l’autre au dernier pointage forment un peloton, son écart en tête ; un athlète seul n’a pas d’en-tête. Seul un changement de peloton est marqué d’un triangle."
            case .summary:
                "Jusqu’à trois lignes déplacées, elles glissent ; au-delà, aucune ne voyage : la liste prend son nouvel ordre en fondu et une ligne dit ce qui a changé."
            }
        }

        private static var now: TimeInterval { Date.now.timeIntervalSinceReferenceDate }

        /// The board's lines: its rows, and in the « groupes » a header over each pack.
        private func lines(board: LabRelayBoard) -> [LabPackLine] {
            let rows = order.filter { board.teams[$0] != nil }
            guard style == .groups else {
                return rows.map { .row(bib: $0, generation: generations[$0] ?? 0) }
            }
            let packs = LabPackPlanner.packs(
                of: LabPackPlanner.rows(of: model.race, order: rows, course: model.course))
            return packs.enumerated().flatMap { index, pack in
                // An athlete alone on the course has their gap on their row: no header.
                let alone: Bool
                if case .course = pack.kind { alone = pack.bibs.count == 1 } else { alone = false }
                return (alone ? [] : [LabPackLine.pack(index: index, pack: pack)])
                    + pack.bibs.map { .row(bib: $0, generation: generations[$0] ?? 0) }
            }
        }

        /// A row of the board, its mark in the card's margin, left of the rank.
        private func cell(_ team: LabRelayTeam, first: Bool) -> some View {
            LabTeamRow(team: team, course: model.course, style: .marked, layout: .slot)
                .labBoardCell()
                .background {
                    ZStack {
                        Color(.secondarySystemGroupedBackground)
                        if team.fresh { Color.accentColor.opacity(0.12) }
                    }
                }
                .overlay(alignment: .top) {
                    Divider()
                        .padding(.leading, LabBoardCell.leading)
                        .opacity(first ? 0 : 1)
                }
                .overlay(alignment: dynamicTypeSize.isAccessibilitySize ? .topLeading : .leading) {
                    if let mark = marks[team.bib] {
                        LabPackMarkView(places: mark.places)
                            .frame(width: 16)
                            .padding(.leading, 2)
                            .transition(.opacity)
                    }
                }
                .zIndex(team.fresh ? 1 : 0)
                .onScrollVisibilityChange(threshold: 0.5) { visible in
                    if visible { seen.insert(team.bib) } else { seen.remove(team.bib) }
                }
        }

        /// Brings the board to the race's order `new`, as the style has it.
        private func apply(_ new: [String]) {
            let old = order
            let board = LabRelayBoard(model: model)
            let newMates = LabPackPlanner.mates(
                LabPackPlanner.packs(of: LabPackPlanner.rows(of: model.race, order: new, course: model.course)))
            defer { mates = newMates }
            // At first, or for other rows: in place at once.
            guard !old.isEmpty, Set(old) == Set(new), old != new else {
                order = new
                return
            }
            let shown = old.indices.filter { seen.contains(old[$0]) }
            let visible = (shown.first ?? 0)..<((shown.last ?? -1) + 1)
            let favorites = Set(board.teams.values.filter(\.highlighted).map(\.bib))
            let move = LabPackPlanner.move(from: old, to: new, style: style, favorites: favorites, visible: visible)
            var bumped = generations
            for bib in move.fading { bumped[bib, default: 0] += 1 }
            generations = bumped
            order = new

            let at = Self.now
            let before = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1, $0) })
            let after = Dictionary(uniqueKeysWithValues: new.enumerated().map { ($1, $0) })
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                for bib in move.moved {
                    guard let from = before[bib], let to = after[bib], from != to else { continue }
                    // In the « groupes », a move inside its pack is no news.
                    if style == .groups, !LabPackPlanner.changesPack(from: mates[bib] ?? [], to: newMates[bib] ?? []) {
                        continue
                    }
                    marks[bib] = LabPackMark(places: from - to, at: at)
                }
            }
            if style == .summary, !move.fading.isEmpty {
                let text = Self.summary(of: move, board: board, before: before, after: after, model: model)
                summary = LabPackSummary(text: text, at: at)
                AccessibilityNotification.Announcement(text).post()
            }
        }

        /// « Sortie du tir 1 : 6 athlètes changent de place · ROSSI 2e ▲6 »: where most of the rows
        /// moved were timed, how many, and who gained most, the reader's athlete first.
        private static func summary(
            of move: LabPackMove, board: LabRelayBoard, before: [String: Int], after: [String: Int], model: LabModel
        ) -> String {
            let race = model.race
            let points = move.moved.compactMap { board.teams[$0]?.point }
            let common = Dictionary(grouping: points, by: \.id).max { $0.value.count < $1.value.count }?.value.first
            var place = ""
            if let common {
                if common.kind == .shooting, common.leg == nil {
                    place = "Sortie du \(LabText.point(common, in: race).lowercased())"
                } else {
                    let at = LabText.at(common, in: race)
                    place = at.prefix(1).uppercased() + at.dropFirst()
                }
            }
            let count =
                labCount(
                    move.moved.count, model.course.isRelay ? "équipe change" : "athlète change",
                    model.course.isRelay ? "équipes changent" : "athlètes changent") + " de place"
            let gains = move.moved.compactMap { bib -> (bib: String, places: Int, favorite: Bool)? in
                guard let from = before[bib], let to = after[bib] else { return nil }
                return (bib, from - to, board.teams[bib]?.highlighted == true)
            }
            let star = gains.max { ($0.favorite ? 1 : 0, $0.places) < ($1.favorite ? 1 : 0, $1.places) }
            var text = (place.isEmpty ? "" : place + " : ") + count
            if let star, let team = board.teams[star.bib], star.places != 0 {
                let rank = team.passing.map { $0.rank == 1 ? " 1er" : " \($0.rank)e" } ?? ""
                text += " · \(team.name)\(rank) \(star.places > 0 ? "▲" : "▼")\(abs(star.places))"
            }
            return text
        }

        /// Takes the marks off once old, a moment after each.
        private func clearMarks() async {
            while !marks.isEmpty {
                let oldest = marks.values.map(\.at).min() ?? Self.now
                let wait = oldest + Self.marked - Self.now
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                }
                let now = Self.now
                withAnimation(.easeInOut(duration: 0.3)) {
                    marks = marks.filter { now - $0.value.at < Self.marked }
                }
            }
        }
    }

    /// A pack's header in the « groupes »: « Tête de course · 6 athlètes », « +12.4 · 3 athlètes »,
    /// « Au tir · 8 », « Hors course · 2 ».
    private struct LabPackHeader: View {
        let pack: LabPackPlanner.Pack
        let relay: Bool

        var body: some View {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                Text(verbatim: "·")
                Text(
                    verbatim: relay
                        ? labCount(pack.bibs.count, "équipe", "équipes")
                        : labCount(pack.bibs.count, "athlète", "athlètes"))
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, LabBoardCell.leading)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.tertiarySystemGroupedBackground))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }

        private var title: String {
            switch pack.kind {
            case .course(let gap): gap.map(\.raceGap) ?? "Tête de course"
            case .range: "Au tir"
            case .out: "Hors course"
            }
        }
    }

    /// The « résumé »'s line over the board: what the last update that moved many rows changed, tinted
    /// a moment; its room kept, so that it never pushes the standings.
    private struct LabPackSummaryLine: View {
        let summary: LabPackSummary?

        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let fresh = summary.map { context.date.timeIntervalSinceReferenceDate - $0.at < 4 } ?? false
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(fresh ? Color.accentColor : .secondary)
                    Text(verbatim: summary?.text ?? "Aucun grand changement pour l’instant.")
                        .lineLimit(2, reservesSpace: true)
                        .foregroundStyle(fresh ? .primary : .secondary)
                }
                .font(.subheadline)
                .animation(.easeInOut(duration: 0.3), value: fresh)
            }
            .listRowBackground(Color(.secondarySystemGroupedBackground))
        }
    }

    /// The places a row gained, a green triangle up, or lost, an orange one down, with their count.
    private struct LabPackMarkView: View {
        let places: Int

        var body: some View {
            VStack(spacing: 0) {
                Image(systemName: places > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                    .imageScale(.small)
                Text(verbatim: "\(abs(places))")
                    .monospacedDigit()
            }
            .font(.caption2.bold())
            .foregroundStyle(places > 0 ? Color.green : Color.orange)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(
                    verbatim: places > 0
                        ? labCount(places, "place gagnée", "places gagnées")
                        : labCount(-places, "place perdue", "places perdues")))
        }
    }
#endif
