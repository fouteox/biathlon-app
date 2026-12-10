#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - Relais et balles de pioche

    /// The teams in race order, a row each, for the spare rounds' mockups and the relay's: the targets
    /// drawn in one of the three ways, the rows one of three layouts. With `plate`, a picker opens the
    /// drawings at rest, `--lab-planche` at launch.
    struct LabRelayList: View {
        enum Rows {
            /// The targets in the trailing slot, as the single list has them.
            case slot
            /// The four legs as a strip under the name.
            case strip
            /// The four legs disclosed under the team's row.
            case legs
        }

        private enum Page: Hashable {
            case live
            case plate
        }

        let rows: Rows
        let style: LabSpareStyle
        var plate = false
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var order: [String] = []
        @State private var page = ProcessInfo.processInfo.arguments.contains("--lab-planche") ? Page.plate : .live
        /// The teams disclosed: the favorite's at first, and `--lab-select <team>`.
        @State private var expanded: Set<String> = []

        var body: some View {
            let board = LabRelayBoard(model: model)
            List {
                Section {
                    LabRaceHeader()
                    if plate {
                        Picker(selection: $page) {
                            Text(verbatim: "En direct").tag(Page.live)
                            Text(verbatim: "Planche").tag(Page.plate)
                        } label: {
                            Text(verbatim: "Affichage")
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if page == .plate {
                    LabShootingPlate(style: style)
                } else {
                    Section {
                        ForEach(order, id: \.self) { bib in
                            if let team = board.teams[bib] {
                                row(team)
                                    .labFresh(team.fresh)
                            }
                        }
                    } header: {
                        Text(verbatim: model.course.isRelay ? "Équipes en ordre de course" : "Ordre de course")
                    } footer: {
                        if let updatedAt = model.race.updatedAt {
                            Text(verbatim: "Mis à jour à \(LabText.clockTime(updatedAt))")
                                .monospacedDigit()
                        }
                    }
                }
            }
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
            .labScrolled(to: order)
            // Once per shooting over, never per round: VoiceOver tells how a favorite's went.
            .onChange(of: board.teams.values.filter(\.highlighted).map(\.shots.count).reduce(0, +)) { old, new in
                guard new > old, let team = board.teams.values.first(where: { $0.highlighted && !$0.shots.isEmpty }),
                    let shot = team.shots.last
                else { return }
                let athlete = team.legs[shot.leg - 1].athlete
                AccessibilityNotification.Announcement(
                    "\(athlete.shortName ?? athlete.name), \(shot.rounds.spokenLabel.lowercased()) : \(shot.rounds.spokenValue)"
                )
                .post()
            }
            .onAppear {
                guard expanded.isEmpty else { return }
                expanded = Set(board.teams.values.filter(\.highlighted).map(\.bib))
                if let selected = labLaunchArgument(after: "--lab-select") {
                    expanded.insert(String(selected.prefix { $0 != "-" }))
                }
            }
        }

        @ViewBuilder private func row(_ team: LabRelayTeam) -> some View {
            switch rows {
            case .slot:
                LabTeamRow(team: team, course: model.course, style: style)
            case .strip:
                LabTeamRow(team: team, course: model.course, style: style, layout: .strip)
            case .legs:
                DisclosureGroup(isExpanded: isExpanded(team.bib)) {
                    ForEach(team.legs.indices, id: \.self) { index in
                        LabLegRow(
                            leg: team.legs[index], number: index + 1, style: style, course: model.course,
                            highlighted: model.favorites.contains(team.legs[index].athlete))
                    }
                } label: {
                    LabTeamRow(team: team, course: model.course, style: style)
                }
            }
        }

        private func isExpanded(_ bib: String) -> Binding<Bool> {
            Binding {
                expanded.contains(bib)
            } set: { open in
                if open { expanded.insert(bib) } else { expanded.remove(bib) }
            }
        }
    }

    // MARK: - Pas de tir chargé

    /// A mass start's first range, or a relay's: up to thirty at once. While eight or more shoot, an
    /// overview of the thirty lanes opens at the head of the list, in its flow rather than pinned,
    /// and the rows give the targets up for a count, "3/5", so that twenty lines of dots don't flicker
    /// at once; it closes once the range has nearly emptied.
    struct LabPasDeTirDense: View {
        /// From how many on the range at once the overview opens, and under how many it closes.
        static let opensAt = 8
        static let closesUnder = 3

        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var order: [String] = []
        @State private var crowded = false

        var body: some View {
            let board = LabRelayBoard(model: model)
            let shooting = board.shooting
            List {
                Section {
                    LabRaceHeader()
                }
                if crowded {
                    Section {
                        LabRangeOverview(teams: shooting, style: .marked)
                            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    } header: {
                        Text(verbatim: "Pas de tir · \(labCount(shooting.count, "au tir", "au tir"))")
                    } footer: {
                        Text(verbatim: "Couloir par couloir : plein, touchée ; anneau, manquée ; point, à tirer.")
                    }
                }
                Section {
                    ForEach(order, id: \.self) { bib in
                        if let team = board.teams[bib] {
                            LabTeamRow(team: team, course: model.course, style: .marked, quiet: crowded)
                                .labFresh(team.fresh)
                        }
                    }
                } header: {
                    Text(verbatim: "Ordre de course")
                }
            }
            .onChange(of: shooting.count, initial: true) { _, count in
                let next = crowded ? count >= Self.closesUnder : count >= Self.opensAt
                guard next != crowded else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { crowded = next }
            }
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
            .labScrolled(to: order)
        }
    }

    /// The range's thirty lanes, ten to a line: each the flag of whoever shoots there and their five
    /// targets, small; a lane free, its number alone, faint.
    struct LabRangeOverview: View {
        let teams: [LabRelayTeam]
        let style: LabSpareStyle
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            let byLane = Dictionary(
                teams.compactMap { team -> (Int, LabRelayTeam)? in
                    guard case .range(_, let lane?, _) = team.live else { return nil }
                    return (lane, team)
                }, uniquingKeysWith: { first, _ in first })
            // Ten lanes to a line; five at the accessibility sizes.
            let perLine = dynamicTypeSize.isAccessibilitySize ? 5 : 10
            Grid(horizontalSpacing: 3, verticalSpacing: 8) {
                ForEach(0..<(30 / perLine), id: \.self) { line in
                    GridRow {
                        ForEach(1...perLine, id: \.self) { column in
                            let lane = line * perLine + column
                            LabLaneCell(lane: lane, team: byLane[lane])
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: "Pas de tir"))
        }
    }

    /// A lane of the overview: its number, the flag of whoever shoots there, their targets as tiny
    /// marks, a disc once down, a ring once missed, a dot to shoot.
    private struct LabLaneCell: View {
        let lane: Int
        let team: LabRelayTeam?
        @ScaledMetric(relativeTo: .caption2) private var dot = 5.0

        var body: some View {
            let rounds = team?.onRange
            VStack(spacing: 2) {
                Text(verbatim: "\(lane)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(team == nil ? .tertiary : .secondary)
                NationMark(code: team?.nation)
                    .font(.footnote)
                    .frame(height: dot * 3)
                    .opacity(team == nil ? 0 : 1)
                Canvas { context, size in
                    let step = size.width / 5
                    for (index, target) in (rounds?.targets ?? Array(repeating: .standing, count: 5)).enumerated() {
                        let center = CGPoint(x: step * (Double(index) + 0.5), y: size.height / 2)
                        let radius = min(step * 0.85, size.height) / 2 - 0.5
                        let disc = Path(
                            ellipseIn: CGRect(
                                x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
                        switch target {
                        case .hit, .cleared:
                            context.fill(disc, with: .style(.tint))
                        case .missed:
                            context.stroke(disc.strokedPath(.init(lineWidth: 1.2)), with: .color(.red))
                        case .standing:
                            let small = Path(ellipseIn: CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2))
                            context.fill(small, with: .style(team == nil ? .quaternary : .tertiary))
                        }
                    }
                }
                // Held to the cell's width, whatever the text size.
                .frame(maxWidth: dot * 5 + 4)
                .frame(height: dot)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.tint, lineWidth: 1.5)
                    .opacity(team?.highlighted == true ? 1 : 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Couloir \(lane)"))
            .accessibilityValue(Text(verbatim: spokenValue(rounds)))
            .accessibilityHidden(team == nil)
        }

        private func spokenValue(_ rounds: LabRounds?) -> String {
            guard let team, let rounds else { return "libre" }
            return "\(team.name), \(rounds.spokenValue)"
        }
    }

    // MARK: - Individuel

    /// The individual: a miss costs a minute added to the time rather than a penalty loop. The single
    /// list's standings at a point, but where the sprint's rows say "Anneau ×2", these say "+2 min",
    /// from the way out of the range to the next point, and the minutes stay beside the shootings.
    struct LabIndividuelMinute: View {
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var pickedPointID: LiveRace.Point.ID?
        @State private var order: [String] = []

        var body: some View {
            let race = model.race
            let point = race.points.first { $0.id == pickedPointID } ?? race.latestPoint ?? race.points.first
            let board = LabPointBoard(model: model, point: point)
            List {
                Section {
                    LabRaceHeader()
                }
                Section {
                    if let point {
                        LabPointPicker(race: race, point: point, picked: $pickedPointID)
                    }
                    ForEach(order, id: \.self) { bib in
                        if let row = board.rows[bib] {
                            LabMinuteRow(
                                row: row, minutes: LabPenaltyMinutes(athlete: row.athlete, model: model),
                                laps: model.course.laps, highlighted: model.favorites.contains(row.athlete)
                            )
                            .labFresh(row.fresh)
                        }
                    }
                } footer: {
                    Text(verbatim: model.course.penaltyMinute ? "Chaque faute ajoute une minute au temps." : " ")
                }
            }
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
            .labScrolled(to: order)
        }
    }

    /// An athlete's penalty minutes: those of the shootings over, and of the last one from the way
    /// out of the range to the next point, when they are news.
    struct LabPenaltyMinutes {
        /// Of every shooting over: "+3 min" once the race time counts them.
        let total: Int
        /// The last shooting's, until the athlete passes the point after the range.
        let fresh: Int?
        /// The shooting they come from, from 1 in the race.
        let after: Int

        init(athlete: LiveRace.Athlete, model: LabModel) {
            let race = model.race
            let over = athlete.shootings.filter(\.done)
            total = model.course.penaltyMinute ? over.reduce(0) { $0 + $1.penalties } : 0
            after = over.count
            guard model.course.penaltyMinute, let last = over.last, last.penalties > 0,
                let exit = race.points.filter({ $0.kind == .shooting }).dropFirst(over.count - 1).first,
                let next = race.points.drop(while: { $0 != exit }).dropFirst().first,
                athlete.passing(at: next) == nil, athlete.irm == nil
            else {
                fresh = nil
                return
            }
            fresh = last.penalties
        }
    }

    /// The single list's row, an individual's: the minutes where the sprint's has the penalty loop.
    private struct LabMinuteRow: View {
        let row: LabPointBoard.Row
        let minutes: LabPenaltyMinutes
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
                    Text(verbatim: caption)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                slot(columns)
                    .frame(
                        width: columns == .sideBySide ? slotWidth : nil,
                        alignment: columns == .sideBySide ? .trailing : .leading)
            }
            .accessibilityElement(children: .combine)
        }

        /// The shooting and lane on the range; once timed, the penalties before the point and the
        /// minutes they cost, "0+1+0 · +1 min"; until then where the athlete is, the last shooting's
        /// misses while their minutes are news.
        private var caption: String {
            let text: String =
                if row.live.isOnRange {
                    row.live.place
                } else if timed {
                    [row.shootings, minutes.total > 0 ? LabShotText.penaltyMinutes(minutes.total) : nil]
                        .compactMap(\.self).joined(separator: " · ")
                } else if let fresh = minutes.fresh {
                    "Tir \(minutes.after) · \(LabText.misses(fresh))"
                } else {
                    switch row.live {
                    case .waiting: "Dossard \(row.athlete.bib)"
                    case .course(_, let lap):
                        [
                            "Tour \(lap) sur \(laps)",
                            minutes.total > 0 ? LabShotText.penaltyMinutes(minutes.total) : nil,
                        ]
                        .compactMap(\.self).joined(separator: " · ")
                    default: row.live.place
                    }
                }
            return text.isEmpty ? " " : text
        }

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
                LabTargets(targets: row.live.shooting?.targets ?? [], shooting: row.live.shooting?.number ?? 0)
                    .labShown(row.live.isOnRange)
                // Where the sprint's row says "Anneau ×2": the minutes, a clock beside them.
                HStack(spacing: 4) {
                    Image(systemName: "stopwatch")
                    Text(verbatim: LabShotText.penaltyMinutes(minutes.fresh ?? 0))
                }
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.red)
                .labShown(!timed && !row.live.isOnRange && minutes.fresh != nil)
                .accessibilityLabel(Text(verbatim: LabShotText.minutes(minutes.fresh ?? 0)))
                Text(verbatim: liveText ?? " ")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .labShown(!timed && liveText != nil && minutes.fresh == nil)
            }
        }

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
#endif
