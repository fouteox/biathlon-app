#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - Classement virtuel

    /// Everyone in one order that moves a row only when its athlete is timed: each at their own last
    /// timing point, their rank and gap there. Head to head it is the order on the course; with an
    /// interval start, each athlete timed takes the place their time there gives them. Picking a point
    /// shows the standings there instead, held.
    struct LabClassementVirtuel: View {
        @Environment(LabModel.self) private var model
        @State private var virtual = LabVirtualOrder()
        @State private var watch = LabOutWatch()
        @State private var shown = LabShownRows()
        @State private var pickedPointID: LiveRace.Point.ID?
        @State private var scrolling = false

        var body: some View {
            let race = model.race
            let picked = race.points.first { $0.id == pickedPointID }
            let content =
                if let picked {
                    LabStableContent(
                        model: model, point: picked, untimedByPrevious: model.course.timesFromFirstStart,
                        watch: watch)
                } else {
                    LabStableContent(model: model, virtual: virtual, watch: watch)
                }
            List {
                Section {
                    LabRaceHeader()
                }
                Section {
                    Picker(selection: $pickedPointID) {
                        Text(verbatim: "Virtuel").tag(LiveRace.Point.ID?.none)
                        ForEach(race.points) { point in
                            Text(verbatim: LabText.point(point, in: race)).tag(Optional(point.id))
                        }
                    } label: {
                        Text(verbatim: "Classement")
                    }
                    LabStableRows(ids: shown.main, lines: content.lines)
                } footer: {
                    Text(
                        verbatim: picked == nil
                            ? "Chacun à son dernier point de passage, son rang et son écart là. Une ligne ne bouge que quand son athlète est chronométré."
                            : "Ceux qui n’y sont pas encore passés gardent leur ligne jusqu’à leur passage."
                    )
                }
                LabAsideSection(ids: shown.aside, lines: content.lines)
            }
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .labStepped(
                content.target, in: $shown, reference: pickedPointID ?? "virtuel", cascades: false, held: scrolling
            )
            .labScrolled(to: shown.main)
        }
    }

    // MARK: - Point tenu

    /// The standings hold their point: a row moves only when its athlete passes it. Once a later point
    /// has times, a pill under the list offers it with their count, « Tir 2 · 3 temps · Afficher »: the
    /// reader decides when the list changes, never the race.
    struct LabPointTenu: View {
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var watch = LabOutWatch()
        @State private var shown = LabShownRows()
        @State private var heldPointID: LiveRace.Point.ID?
        @State private var scrolling = false

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID } ?? race.latestPoint ?? race.points.first
            let content = LabStableContent(
                model: model, point: held, untimedByPrevious: model.course.timesFromFirstStart, watch: watch)
            let offer = LabPointOffer(race: race, held: held)
            List {
                Section {
                    LabRaceHeader()
                }
                Section {
                    if let held {
                        LabPointPicker(race: race, point: held, picked: $heldPointID)
                    }
                    LabStableRows(ids: shown.main, lines: content.lines)
                } footer: {
                    if let updatedAt = race.updatedAt {
                        Text(verbatim: "Mis à jour à \(LabText.clockTime(updatedAt))")
                            .monospacedDigit()
                    }
                }
                LabAsideSection(ids: shown.aside, lines: content.lines)
            }
            // Under the list, where it pushes no row as it comes and goes; faded in under Reduce Motion.
            .safeAreaBar(edge: .bottom) {
                VStack {
                    if let offer {
                        LabOfferPill(offer: offer, race: race) { heldPointID = offer.point.id }
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.25), value: offer?.point.id)
            }
            .onChange(of: race.latestPoint?.id, initial: true) { _, latest in
                if heldPointID == nil { heldPointID = latest ?? race.points.first?.id }
            }
            .onChange(of: offer?.point.id) { _, id in
                guard let point = race.points.first(where: { $0.id == id }) else { return }
                AccessibilityNotification.Announcement("Nouveaux temps \(LabText.at(point, in: race))").post()
            }
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .labStepped(content.target, in: $shown, reference: held?.id, cascades: false, held: scrolling)
            .labScrolled(to: shown.main)
        }
    }

    /// The latest point anyone has passed, past the one the standings hold, and how many are timed there.
    private struct LabPointOffer {
        let point: LiveRace.Point
        let count: Int

        init?(race: LiveRace, held: LiveRace.Point?) {
            guard let latest = race.latestPoint, let held,
                let latestIndex = race.points.firstIndex(of: latest), let heldIndex = race.points.firstIndex(of: held),
                latestIndex > heldIndex
            else { return nil }
            point = latest
            count = race.athletes.count { $0.passing(at: latest) != nil }
        }
    }

    /// The offer of a later point, in glass: its name, its count of times, and what a tap does.
    private struct LabOfferPill: View {
        let offer: LabPointOffer
        let race: LiveRace
        let action: () -> Void

        var body: some View {
            let name = LabText.point(offer.point, in: race)
            Button(action: action) {
                Label {
                    Text(verbatim: "\(name) · \(offer.count) temps · Afficher")
                } icon: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(.bottom, 4)
            .accessibilityLabel(
                Text(verbatim: "Afficher le classement \(LabText.at(offer.point, in: race)), \(offer.count) temps"))
        }
    }

    // MARK: - Bascule douce

    /// The standings follow the race a step behind: they move to a later point only once half of those
    /// racing have passed it, then the rows take their new places one after the other, from the top, in
    /// two seconds at most; at once under Reduce Motion. Those not yet there keep the order of the point
    /// before, so that few rows move. Picking a point holds it.
    struct LabBasculeDouce: View {
        @Environment(LabModel.self) private var model
        @State private var switcher = LabSwitchPoint()
        @State private var watch = LabOutWatch()
        @State private var shown = LabShownRows()
        @State private var pickedPointID: LiveRace.Point.ID?
        @State private var scrolling = false

        var body: some View {
            let race = model.race
            let auto = switcher.reference(model: model)
            let point = race.points.first { $0.id == pickedPointID } ?? auto.point
            let content = LabStableContent(model: model, point: point, untimedByPrevious: true, watch: watch)
            List {
                Section {
                    LabRaceHeader()
                }
                Section {
                    Picker(selection: $pickedPointID) {
                        Text(verbatim: "Auto · " + (auto.point.map { LabText.point($0, in: race) } ?? ""))
                            .tag(LiveRace.Point.ID?.none)
                        ForEach(race.points) { point in
                            Text(verbatim: LabText.point(point, in: race)).tag(Optional(point.id))
                        }
                    } label: {
                        Text(verbatim: "Point de passage")
                    }
                    LabStableRows(ids: shown.main, lines: content.lines)
                } header: {
                    Text(verbatim: header(auto: auto, race: race))
                        .monospacedDigit()
                }
                LabAsideSection(ids: shown.aside, lines: content.lines)
            }
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .labStepped(
                content.target, in: $shown, reference: point?.id, cascades: pickedPointID == nil, held: scrolling
            )
            .labScrolled(to: shown.main)
        }

        /// When the standings move on: "Tir 2 : 12 temps sur 19 pour basculer".
        private func header(auto: LabSwitchPoint.Reference, race: LiveRace) -> String {
            guard pickedPointID == nil else { return "Point choisi : Auto pour suivre la course" }
            guard let next = auto.next else { return "Dernier point de passage" }
            return "\(LabText.point(next, in: race)) : \(auto.count) temps sur \(auto.needed) pour basculer"
        }
    }

    /// The point the gentle standings show: the furthest that half of those racing have passed, which
    /// only moves forward.
    final class LabSwitchPoint {
        struct Reference {
            let point: LiveRace.Point?
            /// The point after it, its times so far, and how many it needs to take over.
            let next: LiveRace.Point?
            let count: Int
            let needed: Int
        }

        private var index: Int?
        private var date: Date?

        func reference(model: LabModel) -> Reference {
            let race = model.race
            let now = model.raceNow
            // Played back: from the start again.
            if let date, now < date { index = nil }
            date = now
            let racing = race.athletes.filter { $0.irm == nil && ($0.start.map { $0 <= now } ?? true) }
            let needed = max(1, (racing.count + 1) / 2)
            let counts = race.points.map { point in racing.count { $0.passing(at: point) != nil } }
            let reached = counts.lastIndex { $0 >= needed } ?? 0
            let current = max(index ?? reached, reached)
            guard race.points.indices.contains(current) else {
                return Reference(point: nil, next: nil, count: 0, needed: needed)
            }
            index = current
            let next = current + 1 < race.points.count ? current + 1 : nil
            return Reference(
                point: race.points[current], next: next.map { race.points[$0] }, count: next.map { counts[$0] } ?? 0,
                needed: needed)
        }
    }
#endif
