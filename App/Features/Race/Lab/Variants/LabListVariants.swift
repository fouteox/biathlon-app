#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - Liste unique

    /// Today's standings at a timing point, with everyone in them: those timed there by rank, then the
    /// others, dimmed, unranked, each telling where they are in the same trailing slot: the targets on
    /// the range, the penalty loop, the km on the course, the start time. A row moves only when its
    /// athlete passes the point.
    struct LabListeUnique: View {
        @State private var order: [String] = []

        var body: some View {
            List {
                Section {
                    LabRaceHeader()
                }
                LabUniqueSection(order: $order)
            }
            .labScrolled(to: order)
        }
    }

    /// The standings of `LabListeUnique` in a section of their own, for the combinations; `order`
    /// is the rows' order, by bib, which the list around them scrolls by.
    struct LabUniqueSection: View {
        @Binding var order: [String]
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var pickedPointID: LiveRace.Point.ID?

        var body: some View {
            let race = model.race
            let point = race.points.first { $0.id == pickedPointID } ?? race.latestPoint ?? race.points.first
            let board = LabPointBoard(model: model, point: point)
            Section {
                if let point {
                    LabPointPicker(race: race, point: point, picked: $pickedPointID)
                }
                ForEach(order, id: \.self) { bib in
                    if let row = board.rows[bib] {
                        LabUniqueRow(
                            row: row, laps: model.course.laps, highlighted: model.favorites.contains(row.athlete)
                        )
                        .labFresh(row.fresh)
                    }
                }
            } footer: {
                if let updatedAt = race.updatedAt {
                    Text(verbatim: "Mis à jour à \(LabText.clockTime(updatedAt))")
                        .monospacedDigit()
                }
            }
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
        }
    }

    /// An athlete's line at the point: rank, flag, name and penalties, then their time and gap once
    /// timed there, or until then, dimmed, what they are doing.
    private struct LabUniqueRow: View {
        let row: LabPointBoard.Row
        let laps: Int
        let highlighted: Bool
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0
        @ScaledMetric(relativeTo: .subheadline) private var slotWidth = 96.0

        private var timed: Bool { row.passing != nil }

        var body: some View {
            RowStack(spacing: 12) { columns in
                HStack(spacing: 12) {
                    LabRank(rank: row.passing?.rank)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: row.athlete.nation)
                        .opacity(timed ? 1 : 0.45)
                }
                VStack(alignment: .leading, spacing: 2) {
                    RowName(name: row.athlete.shortName ?? row.athlete.name, highlighted: highlighted)
                        .opacity(timed ? 1 : 0.45)
                    caption
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                slot(columns)
                    .frame(
                        width: columns == .sideBySide ? slotWidth : nil,
                        alignment: columns == .sideBySide ? .trailing : .leading)
            }
            .accessibilityElement(children: .combine)
        }

        /// The shooting and lane on the range; else the penalties before the point once timed there,
        /// what the athlete is doing until then.
        private var caption: some View {
            let text: String =
                if row.live.isOnRange {
                    row.live.place
                } else if timed {
                    row.shootings ?? ""
                } else {
                    switch row.live {
                    case .waiting: "Dossard \(row.athlete.bib)"
                    case .course(_, let lap): "Tour \(lap) sur \(laps)"
                    case .penaltyLoop(let loops, let after): "Tir \(after) · \(LabText.misses(loops))"
                    default: row.live.place
                    }
                }
            // An empty line keeps its height, so that the row keeps its own.
            return Text(verbatim: text.isEmpty ? " " : text)
                .lineLimit(1)
                .contentTransition(.numericText())
        }

        /// The same room whatever it shows: the layers all stay, one of them shown. The targets while
        /// the athlete shoots, timed at the point or not: the news then.
        private func slot(_ columns: RowColumns) -> some View {
            ZStack(alignment: columns == .sideBySide ? .trailing : .leading) {
                VStack(alignment: columns.trailingAlignment, spacing: 2) {
                    Text(verbatim: row.passing?.time.raceTime ?? " ")
                        .font(.subheadline.monospacedDigit())
                    Text(verbatim: row.gap?.raceGap ?? " ")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .labShown(timed && !row.live.isOnRange)
                LabTargets(
                    targets: row.live.shooting?.targets ?? [], shooting: row.live.shooting?.number ?? 0
                )
                .labShown(row.live.isOnRange)
                Text(verbatim: liveText ?? " ")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .labShown(!timed && liveText != nil)
            }
        }

        /// What an athlete not yet timed at the point is doing, in the slot, but the range's targets.
        private var liveText: String? {
            switch row.live {
            case .waiting(let start): start.map(LabText.clockTime)
            case .course(let km, _): LabText.km(km)
            case .penaltyLoop(let loops, _): LabText.penaltyLoop(loops)
            case .finished: "Arrivé"
            case .out(let irm): irm
            case .range: nil
            }
        }
    }

    // MARK: - Ordre de course

    /// Everyone in race order, the virtual standings a TV graphic shows: the furthest along first, by
    /// the last point passed, then by rank there. Each line tells where the athlete is, the targets
    /// inline while they shoot, and how they stand at their last point.
    struct LabOrdreDeCourse: View {
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var order: [String] = []

        var body: some View {
            let board = LabRaceOrder(model: model)
            List {
                Section {
                    LabRaceHeader()
                }
                Section {
                    ForEach(order, id: \.self) { bib in
                        if let row = board.rows[bib] {
                            LabRaceOrderRow(
                                row: row, race: model.race, course: model.course,
                                highlighted: model.favorites.contains(row.athlete)
                            )
                            .labFresh(row.fresh)
                        }
                    }
                } header: {
                    Text(verbatim: "Ordre de course")
                } footer: {
                    Text(verbatim: "Chacun au dernier point passé : son rang et son écart là.")
                }
            }
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
            .labScrolled(to: order)
        }
    }

    /// Everyone by how far along they are: those who finished by rank, then those at each point back
    /// from the finish by rank there, then those on the course before the first point, those still to
    /// start, and last those out of the race. A row moves when its athlete passes a point.
    private struct LabRaceOrder {
        struct Row {
            let athlete: LiveRace.Athlete
            /// The last point the athlete passed, and their passing there.
            let point: LiveRace.Point?
            let passing: LiveRace.Passing?
            let live: LabLiveState
            let fresh: Bool
        }

        let rows: [String: Row]
        let order: [String]

        init(model: LabModel) {
            let race = model.race
            let live = model.liveStates()
            let now = model.raceNow
            var rows: [String: Row] = [:]
            var keys: [String: (group: Int, point: Int, rank: Int, start: Int)] = [:]
            for (index, athlete) in race.athletes.enumerated() {
                let pointIndex = race.points.lastIndex { athlete.passing(at: $0) != nil }
                let point = pointIndex.map { race.points[$0] }
                let passing = point.flatMap { athlete.passing(at: $0) }
                let state = live[athlete.bib] ?? .waiting(start: athlete.start)
                let date = point.flatMap { model.date(of: athlete, at: $0) }
                rows[athlete.bib] = Row(
                    athlete: athlete, point: point, passing: passing, live: state,
                    fresh: date.map { now.timeIntervalSince($0) < model.freshness } ?? false)
                let group: Int =
                    switch state {
                    case .waiting: 1
                    case .out: 2
                    default: 0
                    }
                keys[athlete.bib] = (group, -(pointIndex ?? -1), passing?.rank ?? .max, index)
            }
            self.rows = rows
            order = race.athletes.map(\.bib).sorted { a, b in
                guard let a = keys[a], let b = keys[b] else { return false }
                return (a.group, a.point, a.rank, a.start) < (b.group, b.point, b.rank, b.start)
            }
        }
    }

    /// An athlete in race order: their rank at their last point, where they are under their name, the
    /// targets inline while they shoot, and their gap at that point, named under it.
    private struct LabRaceOrderRow: View {
        let row: LabRaceOrder.Row
        let race: LiveRace
        let course: LabCourse
        let highlighted: Bool
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0
        @ScaledMetric(relativeTo: .subheadline) private var slotWidth = 76.0

        private var waiting: Bool {
            if case .waiting = row.live { return true }
            return false
        }

        var body: some View {
            RowStack(spacing: 12) { columns in
                HStack(spacing: 12) {
                    LabRank(rank: row.passing?.rank)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: row.athlete.nation)
                        .opacity(waiting ? 0.45 : 1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    RowName(name: row.athlete.shortName ?? row.athlete.name, highlighted: highlighted)
                        .opacity(waiting ? 0.45 : 1)
                    place
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: columns.trailingAlignment, spacing: 2) {
                    Text(verbatim: standing)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(waiting ? .secondary : .primary)
                    Text(verbatim: row.point.map { LabText.at($0, in: race) } ?? "départ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(
                    width: columns == .sideBySide ? slotWidth : nil,
                    alignment: columns == .sideBySide ? .trailing : .leading)
            }
            .accessibilityElement(children: .combine)
        }

        /// Where the athlete is: the targets and the lane on the range, the km on the course…
        private var place: some View {
            HStack(spacing: 6) {
                // The bar and the targets take turns in the same room, so the text never moves.
                ZStack(alignment: .leading) {
                    LabCourseBar(fraction: fraction, marks: marks)
                        .labShown(!row.live.isOnRange)
                    LabTargets(
                        targets: row.live.shooting?.targets ?? [], shooting: row.live.shooting?.number ?? 0,
                        compact: true
                    )
                    .labShown(row.live.isOnRange)
                }
                Text(verbatim: placeText)
                    .lineLimit(1)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }

        /// How far along the course the athlete is, from 0 at the start to 1 at the finish.
        private var fraction: Double {
            let km: Double =
                switch row.live {
                case .waiting: 0
                case .course(let km, _): km
                case .range(let number, _, _): course.rangeKm(number)
                case .penaltyLoop(_, let after): course.rangeKm(after)
                case .finished: course.totalKm
                case .out: row.point.map { course.km(of: $0, in: race) } ?? 0
                }
            return course.totalKm > 0 ? min(max(km / course.totalKm, 0), 1) : 0
        }

        /// Where the ranges are on the bar.
        private var marks: [Double] {
            (1..<max(course.laps, 1)).map { Double($0) / Double(course.laps) }
        }

        /// Where the athlete is but on the range; once finished, their penalties as well: "Arrivé · 0+1".
        private var placeText: String {
            let done = row.athlete.shootings.filter(\.done)
            if case .finished = row.live, !done.isEmpty {
                return "Arrivé · " + done.map { String($0.penalties) }.joined(separator: "+")
            }
            return row.live.place
        }

        /// The time of the first at the point, the gap of the others, or the start time.
        private var standing: String {
            if let passing = row.passing {
                return passing.behind > .zero ? passing.behind.raceGap : passing.time.raceTime
            }
            return row.athlete.start.map(LabText.clockTime) ?? "–"
        }
    }

    // MARK: - Pas de tir fixe

    /// The compromise: a strip of the range of fixed height, always there, its lanes fixed slots that
    /// fill and empty without moving the others, then the standings at a point with everyone, a small
    /// target glyph on the line of those shooting.
    struct LabPasDeTirFixe: View {
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var pickedPointID: LiveRace.Point.ID?
        @State private var order: [String] = []
        /// The bib in each slot of the strip, in the order the athletes reached the range.
        @State private var slots: [String?] = Array(repeating: nil, count: LabRangeStrip.slotCount)

        var body: some View {
            let race = model.race
            let point = race.points.first { $0.id == pickedPointID } ?? race.latestPoint ?? race.points.first
            let board = LabPointBoard(model: model, point: point)
            let shooting = race.onRange.map(\.bib)
            let strip = LabRangeStrip(
                slots: slots.map { bib in bib.flatMap { board.rows[$0] } },
                overflow: shooting.count { !slots.contains($0) },
                highlighted: { model.favorites.contains($0) })
            // Pinned under the title; at the accessibility sizes, where its slots stack and would take
            // half the screen, the list's first section after the race's, scrolling away with it.
            let pinned = !dynamicTypeSize.isAccessibilitySize
            List {
                Section {
                    LabRaceHeader()
                }
                if !pinned {
                    Section {
                        strip
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    if let point {
                        LabPointPicker(race: race, point: point, picked: $pickedPointID)
                    }
                    ForEach(order, id: \.self) { bib in
                        if let row = board.rows[bib] {
                            LabCompromiseRow(row: row, highlighted: model.favorites.contains(row.athlete))
                                .labFresh(row.fresh)
                        }
                    }
                }
            }
            .safeAreaBar(edge: .top) {
                if pinned {
                    strip
                        // The bar measures its content at its ideal width: held to the screen's, less
                        // the list's margins, so that its names truncate rather than widen the screen.
                        .containerRelativeFrame(.horizontal) { length, _ in length - 32 }
                        .padding(.bottom, 8)
                }
            }
            .toolbarMinimizationBehavior(.never, for: .navigationBar)
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
            .labScrolled(to: order)
            .onChange(of: shooting, initial: true) { _, shooting in
                var next = slots.map { bib in bib.flatMap { shooting.contains($0) ? $0 : nil } }
                for bib in shooting where !next.contains(bib) {
                    guard let free = next.firstIndex(of: nil) else { break }
                    next[free] = bib
                }
                slots = next
            }
        }
    }

    /// The range, a slot a lane taken: each one keeps its athlete from the arrival to the way out,
    /// then empties, the others staying put. Those who find no slot free count in a badge at its end.
    private struct LabRangeStrip: View {
        static let slotCount = 3

        let slots: [LabPointBoard.Row?]
        let overflow: Int
        let highlighted: (LiveRace.Athlete) -> Bool
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            // Side by side, or at the accessibility sizes one under the other, the text keeping the width.
            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
            GlassEffectContainer {
                layout {
                    ForEach(slots.indices, id: \.self) { index in
                        LabRangeSlot(
                            row: slots[index], highlighted: slots[index].map { highlighted($0.athlete) } ?? false,
                            wide: dynamicTypeSize.isAccessibilitySize)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                Text(verbatim: "+\(overflow)")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.tint, in: .capsule)
                    .foregroundStyle(.white)
                    .offset(x: 6, y: -6)
                    .labShown(overflow > 0)
                    .accessibilityLabel(Text(verbatim: "Et \(overflow) de plus au tir"))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: "Pas de tir"))
        }
    }

    /// A lane of the strip: the athlete's flag and name, the targets, the shooting and the lane; empty,
    /// the targets' rings faint, in the same room.
    private struct LabRangeSlot: View {
        let row: LabPointBoard.Row?
        let highlighted: Bool
        /// The whole width, at the accessibility sizes: the targets beside the name.
        let wide: Bool

        var body: some View {
            let shooting = row?.live.shooting
            let layout =
                wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    HStack(spacing: 4) {
                        NationMark(code: row?.athlete.nation)
                        Text(verbatim: row.map { $0.athlete.shortName ?? $0.athlete.name } ?? " ")
                            .fontWeight(highlighted ? .bold : .medium)
                            .lineLimit(1)
                    }
                    .font(.footnote)
                    .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
                    LabTargets(targets: shooting?.targets ?? [], shooting: shooting?.number ?? 0, font: .footnote)
                        .opacity(row == nil ? 0.35 : 1)
                        .accessibilityHidden(row == nil)
                }
                Text(verbatim: row.map { $0.live.place } ?? "Libre")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(.tint, lineWidth: 1.5)
                    .opacity(highlighted ? 1 : 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// A line of the compromise's standings: as the single list's, but those not yet timed say where
    /// they are under their name, the targets small at the head of that line while they shoot, the
    /// strip above telling them in full.
    private struct LabCompromiseRow: View {
        let row: LabPointBoard.Row
        let highlighted: Bool
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0
        @ScaledMetric(relativeTo: .subheadline) private var slotWidth = 76.0

        private var timed: Bool { row.passing != nil }

        var body: some View {
            RowStack(spacing: 12) { columns in
                HStack(spacing: 12) {
                    LabRank(rank: row.passing?.rank)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: row.athlete.nation)
                        .opacity(timed ? 1 : 0.45)
                }
                VStack(alignment: .leading, spacing: 2) {
                    RowName(name: row.athlete.shortName ?? row.athlete.name, highlighted: highlighted)
                        .opacity(timed ? 1 : 0.45)
                    // Two layers in the same room: the line never moves when the athlete starts to shoot.
                    ZStack(alignment: .leading) {
                        HStack(spacing: 6) {
                            LabTargets(
                                targets: row.live.shooting?.targets ?? [], shooting: row.live.shooting?.number ?? 0,
                                compact: true)
                            Text(verbatim: row.live.isOnRange ? row.live.place : " ")
                        }
                        .labShown(row.live.isOnRange)
                        Text(verbatim: caption)
                            .contentTransition(.numericText())
                            .labShown(!row.live.isOnRange)
                    }
                    .lineLimit(1)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Stacked, an empty slot would leave two blank lines: it shows once timed, as the row
                // moves anyway.
                if columns == .sideBySide || timed {
                    VStack(alignment: columns.trailingAlignment, spacing: 2) {
                        Text(verbatim: row.passing?.time.raceTime ?? " ")
                            .font(.subheadline.monospacedDigit())
                        Text(verbatim: row.gap?.raceGap ?? " ")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .labShown(timed)
                    .frame(
                        width: columns == .sideBySide ? slotWidth : nil,
                        alignment: columns == .sideBySide ? .trailing : .leading)
                }
            }
            .accessibilityElement(children: .combine)
        }

        /// The penalties before the point once timed there, where the athlete is until then.
        private var caption: String {
            let text = timed ? row.shootings ?? "" : row.live.place
            return text.isEmpty ? " " : text
        }
    }
#endif
