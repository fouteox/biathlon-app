#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The second round of combinations: the same screen for every format. The track places its dots
    // as `fluide-approche` live and `fluide-replay` in a replay; the standings follow the format,
    // in race order head to head, at a point held with an interval start.

    /// Live, any format: the race, the track, then the standings the format calls for. In a pursuit,
    /// a mass start or a relay, everyone in race order, the IBU's for a race stopped on the way, a
    /// relay's teams disclosing their legs, the range's thirty lanes above while it is crowded. With
    /// an interval start, the standings at a point held, a later one offered in a pill.
    struct LabCombinaisonC: View {
        @Environment(LabModel.self) private var model
        @State private var heldPointID: LiveRace.Point.ID?
        @State private var scrolling = false

        var body: some View {
            let race = model.race
            List {
                Section {
                    LabRaceHeader()
                }
                LabFluidSection(estimation: .approach, drawing: LabFluidTrack(course: model.course))
                LabFormatStandings(heldPointID: $heldPointID, scrolling: scrolling)
            }
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .safeAreaBar(edge: .bottom) {
                LabHeldPointOffer(race: race, heldPointID: $heldPointID, shown: !model.course.timesFromFirstStart)
            }
        }
    }

    /// The same screen replayed: the player at the bottom tells the race by its moments, the track
    /// knows where each athlete went between two points, and the offer of a later point sits above
    /// the moments.
    struct LabCombinaisonD: View {
        @Environment(LabModel.self) private var model
        @State private var heldPointID: LiveRace.Point.ID?

        var body: some View {
            let race = model.race
            LabChaptersPlayer(scrubs: true) {
                Section {
                    LabRaceHeader(state: "Replay")
                }
                LabFluidSection(estimation: .replay, drawing: LabFluidTrack(course: model.course), pausable: false)
                LabFormatStandings(heldPointID: $heldPointID, scrolling: false)
            } accessory: {
                LabHeldPointOffer(race: race, heldPointID: $heldPointID, shown: !model.course.timesFromFirstStart)
            }
        }
    }

    /// The standings the format calls for, as sections of the list around them.
    private struct LabFormatStandings: View {
        @Binding var heldPointID: LiveRace.Point.ID?
        /// The reader's finger on the list: the rows hold still meanwhile.
        let scrolling: Bool
        @Environment(LabModel.self) private var model

        var body: some View {
            if model.course.timesFromFirstStart {
                LabRaceOrderSections()
            } else {
                LabHeldPointSections(heldPointID: $heldPointID, scrolling: scrolling)
            }
        }
    }

    // MARK: - Head to head

    /// Everyone in race order, a row per athlete or relay team, which moves when it passes a point; a
    /// relay's team discloses its four legs. While eight or more shoot at once, the thirty lanes open
    /// above, the rows giving their targets up for a count.
    private struct LabRaceOrderSections: View {
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var order: [String] = []
        @State private var crowded = false
        /// The teams disclosed: the favorite's at first.
        @State private var expanded: Set<String>?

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
                            row(team)
                                .labFresh(team.fresh)
                        }
                    }
                } header: {
                    Text(verbatim: model.course.isRelay ? "Équipes en ordre de course" : "Ordre de course")
                }
            }
            .onChange(of: shooting.count, initial: true) { _, count in
                let next =
                    crowded ? count >= LabPasDeTirDense.closesUnder : count >= LabPasDeTirDense.opensAt
                guard next != crowded else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { crowded = next }
            }
            .onChange(of: board.order, initial: true) { _, new in
                LabReorder.show(new, in: $order, reduceMotion: reduceMotion)
            }
            .onAppear {
                if expanded == nil { expanded = Set(board.teams.values.filter(\.highlighted).map(\.bib)) }
            }
        }

        @ViewBuilder private func row(_ team: LabRelayTeam) -> some View {
            if model.course.isRelay {
                DisclosureGroup(isExpanded: isExpanded(team.bib)) {
                    ForEach(team.legs.indices, id: \.self) { index in
                        LabLegRow(
                            leg: team.legs[index], number: index + 1, style: .marked, course: model.course,
                            highlighted: model.favorites.contains(team.legs[index].athlete))
                    }
                } label: {
                    LabTeamRow(team: team, course: model.course, style: .marked, quiet: crowded)
                }
            } else {
                LabTeamRow(team: team, course: model.course, style: .marked, quiet: crowded)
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

    // MARK: - Interval start

    /// The standings at the point held: those timed there by rank, the others keeping their row until
    /// they pass it, those out of the race below once their row has stayed a moment in place.
    private struct LabHeldPointSections: View {
        @Binding var heldPointID: LiveRace.Point.ID?
        let scrolling: Bool
        @Environment(LabModel.self) private var model
        @State private var watch = LabOutWatch()
        @State private var shown = LabShownRows()

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            let content = LabStableContent(model: model, point: held, untimedByPrevious: false, watch: watch)
            Group {
                Section {
                    if let held {
                        LabPointPicker(race: race, point: held, picked: $heldPointID)
                    }
                    LabStableRows(ids: shown.main, lines: content.lines)
                }
                LabAsideSection(ids: shown.aside, lines: content.lines)
            }
            .onChange(of: race.latestPoint?.id, initial: true) { _, latest in
                if heldPointID == nil { heldPointID = latest ?? race.points.first?.id }
            }
            .labStepped(content.target, in: $shown, reference: held?.id, cascades: false, held: scrolling)
        }
    }

    /// Once a later point than the one held has times, the pill that offers it, announced once to
    /// VoiceOver; nothing otherwise, nor head to head.
    private struct LabHeldPointOffer: View {
        let race: LiveRace
        @Binding var heldPointID: LiveRace.Point.ID?
        let shown: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let held = race.points.first { $0.id == heldPointID }
            let offer = shown ? LabPointOffer(race: race, held: held) : nil
            VStack {
                if let offer {
                    LabOfferPill(offer: offer, race: race) { heldPointID = offer.point.id }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.25), value: offer?.point.id)
            .onChange(of: offer?.point.id) { _, id in
                guard let point = race.points.first(where: { $0.id == id }) else { return }
                AccessibilityNotification.Announcement("Nouveaux temps \(LabText.at(point, in: race))").post()
            }
        }
    }
#endif
