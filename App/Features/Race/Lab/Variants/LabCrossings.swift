#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The crossings: head to head, a pack passing a timing point moves several rows in the same
    // update. Each mockup is combination C's race order, without the track, its rows brought to the
    // race's order in a style of its own (`LabCrossingStyle`). Under Reduce Motion, none travels: the
    // rows moved fade in at their place.

    /// Everyone in race order, in a pursuit, a mass start or a relay, as combination C shows them; the
    /// rows that change place in an update move as `style` plays them.
    struct LabCrossings: View {
        let style: LabCrossingStyle
        @Environment(LabModel.self) private var model
        @State private var order: [String] = []

        var body: some View {
            List {
                Section {
                    LabRaceHeader()
                }
                if model.course.timesFromFirstStart {
                    LabCrossingSections(style: style, order: $order)
                } else {
                    Section {
                        Text(
                            verbatim:
                                "Les croisements se jouent en ordre de course : lancer en poursuite, en mass start ou en relais."
                        )
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .labScrolled(to: order)
            .task {
                if LabCrossingMeasure.asked { LabCrossingMeasure.run(model: model) }
            }
        }
    }

    /// A row's move a moment ago, as `marked` and `window` mark it: the places gained or lost.
    private struct LabCrossingMark: Equatable {
        /// Up the list when positive.
        let places: Int
        /// When the row moved, in seconds of the reader's clock.
        let at: TimeInterval
    }

    /// The race order's sections: the range's lanes above while it is crowded, then a row per athlete
    /// or relay team, a relay's disclosing its legs.
    private struct LabCrossingSections: View {
        let style: LabCrossingStyle
        /// The rows on screen, in order.
        @Binding var order: [String]
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var planner: LabCrossingPlanner
        /// Bumped at each plan, to play it.
        @State private var plan = 0
        /// Under Reduce Motion, the rows moved a moment ago, fading in.
        @State private var fading: Set<String> = []
        @State private var marks: [String: LabCrossingMark] = [:]
        @State private var crowded = false
        /// The teams disclosed: the favorite's at first.
        @State private var expanded: Set<String>?

        /// How long a row keeps its mark, in seconds of the reader's.
        private static let marked: TimeInterval = 3

        init(style: LabCrossingStyle, order: Binding<[String]>) {
            self.style = style
            _order = order
            _planner = State(initialValue: LabCrossingPlanner(style: style))
        }

        var body: some View {
            let board = LabRelayBoard(model: model)
            let shooting = board.shooting
            Group {
                if crowded {
                    Section {
                        LabRangeOverview(teams: shooting, style: .marked)
                            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    } header: {
                        Text(verbatim: "Pas de tir · \(labCount(shooting.count, "au tir", "au tir"))")
                    }
                }
                Section {
                    ForEach(order, id: \.self) { bib in
                        if let team = board.teams[bib] {
                            row(team, mark: marks[bib])
                                .opacity(fading.contains(bib) ? 0 : 1)
                                .labFresh(team.fresh)
                        }
                    }
                } header: {
                    Text(verbatim: model.course.isRelay ? "Équipes en ordre de course" : "Ordre de course")
                } footer: {
                    Text(verbatim: footer)
                }
            }
            .onChange(of: shooting.count, initial: true) { _, count in
                let next =
                    crowded ? count >= LabPasDeTirDense.closesUnder : count >= LabPasDeTirDense.opensAt
                guard next != crowded else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { crowded = next }
            }
            .onChange(of: board.order, initial: true) { _, new in
                planner.receive(new, at: Self.now, reduceMotion: reduceMotion)
                plan += 1
            }
            .task(id: plan) { await play() }
            .task(id: marks.isEmpty) { await clearMarks() }
            .onAppear {
                if expanded == nil { expanded = Set(board.teams.values.filter(\.highlighted).map(\.bib)) }
            }
        }

        private static var now: TimeInterval { Date.now.timeIntervalSinceReferenceDate }

        private var footer: String {
            switch style {
            case .together:
                "Toutes les lignes qu’un passage déplace glissent ensemble, en un tiers de seconde."
            case .cascade:
                "Les lignes glissent l’une après l’autre, de haut en bas, toutes parties en 0,6 s. Une nouvelle mise à jour achève d’un coup les glissements en attente."
            case .marked:
                "Toutes les lignes glissent ensemble ; un triangle dit trois secondes les places gagnées ou perdues par chaque athlète qui vient de passer."
            case .window:
                "Le classement attend la fin des passages, 2,5 s au plus, puis tout glisse d’un coup ; un triangle dit trois secondes les places gagnées ou perdues."
            case .single, .stepped:
                ""
            }
        }

        /// Begins each phase of the plan at its date.
        private func play() async {
            while let next = planner.pending.first {
                let wait = next.start - Self.now
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled { return }
                }
                guard let phase = planner.begin() else { return }
                await apply(phase)
            }
        }

        private func apply(_ phase: LabCrossingPhase) async {
            let before = order
            var still = Transaction()
            still.disablesAnimations = true
            switch phase.motion {
            case .slide(let duration):
                withAnimation(.snappy(duration: duration)) { order = phase.order }
            case .fade:
                let moved = Set(phase.moved)
                withTransaction(still) {
                    order = phase.order
                    fading.formUnion(moved)
                }
                // A frame for the rows to take their place unseen, then they fade in.
                try? await Task.sleep(for: .milliseconds(40))
                withAnimation(.easeInOut(duration: 0.3)) { fading.subtract(moved) }
            case .first, .jump:
                withTransaction(still) { order = phase.order }
            }
            guard style.marks, phase.motion != .first else { return }
            let at = Self.now
            let old = Dictionary(uniqueKeysWithValues: before.enumerated().map { ($1, $0) })
            let new = Dictionary(uniqueKeysWithValues: phase.order.enumerated().map { ($1, $0) })
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                for bib in phase.moved {
                    guard let from = old[bib], let to = new[bib], from != to else { continue }
                    marks[bib] = LabCrossingMark(places: from - to, at: at)
                }
            }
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

        @ViewBuilder private func row(_ team: LabRelayTeam, mark: LabCrossingMark?) -> some View {
            let line = LabTeamRow(team: team, course: model.course, style: .marked, quiet: crowded)
                // In the list's margin, left of the rank: on its line once the columns stack.
                .overlay(alignment: dynamicTypeSize.isAccessibilitySize ? .topLeading : .leading) {
                    if let mark {
                        LabCrossingMarkView(places: mark.places)
                            .frame(width: 16)
                            .offset(x: -19)
                            .transition(.opacity)
                    }
                }
            if model.course.isRelay {
                DisclosureGroup(isExpanded: isExpanded(team.bib)) {
                    ForEach(team.legs.indices, id: \.self) { index in
                        LabLegRow(
                            leg: team.legs[index], number: index + 1, style: .marked, course: model.course,
                            highlighted: model.favorites.contains(team.legs[index].athlete))
                    }
                } label: {
                    line
                }
            } else {
                line
            }
        }

        private func isExpanded(_ bib: String) -> Binding<Bool> {
            Binding {
                expanded?.contains(bib) == true
            } set: { open in
                if open { expanded?.insert(bib) } else { expanded?.remove(bib) }
            }
        }
    }

    /// The places a row gained, a green triangle up, or lost, an orange one down, with their count:
    /// in the list's margin, beside the rank.
    private struct LabCrossingMarkView: View {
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
