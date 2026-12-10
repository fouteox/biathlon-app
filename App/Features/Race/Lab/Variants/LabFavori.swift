#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Favori » screens: `combinaison-e`'s live, or `combinaison-f`'s replayed, every format, with a
    // rule that keeps the favourite in view and one that tells in words an update the eye can't follow
    // (`LabFavoriStyle`). The favourite's line tells the screen where it is: on screen, above or below.

    /// A « Favori » mockup, live or replayed.
    struct LabFavori: View {
        let style: LabFavoriStyle
        var replay = false
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var sight = LabFavoriSight()
        @State private var heldPointID: LiveRace.Point.ID?
        @State private var scrolling = false
        @State private var trackCollapsed = true
        @State private var rangeOpen = false

        /// The standings' card's id in the list.
        static let standingsEnd = "standings"
        private var headToHead: Bool { model.course.timesFromFirstStart }

        /// `juste-profil` live, or `juste-arrivee` without the course's heights; `juste-replay` replayed.
        private var placing: LabTrueEstimator.Options {
            LabTrueEstimator.Options(profile: !model.run.lapHeights().isEmpty, replay: replay)
        }

        var body: some View {
            let race = model.race
            let held = race.points.first { $0.id == heldPointID }
            let offer = headToHead ? nil : LabPointOffer(race: race, held: held)
            ScrollViewReader { proxy in
                screen(offer: offer)
                    .onGeometryChange(for: LabFavoriSight.Frame.self) { geometry in
                        LabFavoriSight.Frame(frame: geometry.frame(in: .global), insets: geometry.safeAreaInsets)
                    } action: { frame in
                        sight.screen = frame
                    }
                    // An edge each, so that the pin fades from one to the other rather than cross
                    // the screen.
                    .overlay(alignment: .top) {
                        if style == .pin { pin(at: .above) }
                    }
                    .overlay(alignment: .bottom) {
                        if style == .pin { pin(at: .below) }
                    }
                    .onChange(of: sight.bringing) {
                        // The favourite's line into view, by the reader's tap: it lies inside the
                        // board's one row, which a scroll to an id can't reach, so the board's.
                        guard let anchor = sight.bringingAnchor else { return }
                        withAnimation(reduceMotion ? nil : .smooth) {
                            proxy.scrollTo(LabFavori.standingsEnd, anchor: anchor)
                        }
                    }
                    .task {
                        // `--lab-scroll-end`: the standings' last rows on screen at launch, for a recording.
                        guard ProcessInfo.processInfo.arguments.contains("--lab-scroll-end") else { return }
                        for wait in [800, 1200] {
                            try? await Task.sleep(for: .milliseconds(wait))
                            proxy.scrollTo(LabFavori.standingsEnd, anchor: .bottom)
                        }
                    }
                    .task {
                        // `--lab-bring <seconds>`: a tap on the favourite's line that long after launch,
                        // for a recording.
                        guard let delay = labLaunchArgument(after: "--lab-bring").flatMap(Double.init) else { return }
                        try? await Task.sleep(for: .seconds(delay))
                        sight.bringing += 1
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
                if LabFavoriMeasure.asked { LabFavoriMeasure.run() }
            }
        }

        @ViewBuilder private func screen(offer: LabPointOffer?) -> some View {
            if replay {
                LabChaptersPlayer(scrubs: true) {
                    sections
                } accessory: {
                    bottom(offer: offer)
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
                placing: placing, standIn: standIn)
            if headToHead {
                LabFavoriOrderSections(style: style, sight: sight, rangeOpen: $rangeOpen)
            } else {
                LabFavoriHeldSections(sight: sight, heldPointID: $heldPointID, scrolling: replay ? false : scrolling)
            }
        }

        /// In the « piste », the favourite in the track card's line while their row is off screen.
        private var standIn: LabTrackStandIn? {
            guard style == .track, sight.side != .onScreen, let favorite = sight.favorite else { return nil }
            return LabTrackStandIn(pin: favorite, side: sight.side) { sight.bringing += 1 }
        }

        /// Under the list: the capsule's bar, then with an interval start the point held; its top tells
        /// where the list stops showing.
        private func bottom(offer: LabPointOffer?) -> some View {
            VStack(spacing: 8) {
                if style == .capsule {
                    LabFavoriCapsule(
                        favorite: sight.favorite, summary: headToHead ? sight.summary : nil,
                        reachable: sight.side != .onScreen
                    ) { sight.bringing += 1 }
                }
                if !headToHead {
                    LabPointBar(offer: offer, heldPointID: $heldPointID)
                }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).minY
            } action: { top in
                sight.barTop = top
            }
        }

        /// In the « épingle », the favourite's line at `side`'s edge of the list, while their row is
        /// off screen that way.
        private func pin(at side: LabFavoriSight.Side) -> some View {
            let shown = sight.side == side && sight.favorite != nil
            return ZStack {
                if shown, let favorite = sight.favorite {
                    LabFavoriPinBar(favorite: favorite, side: side) { sight.bringing += 1 }
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, side == .above ? 6 : 0)
            .padding(.bottom, side == .above ? 0 : sight.barRoom + 6)
            .animation(.easeInOut(duration: 0.2), value: shown)
        }
    }

    // MARK: - Where the favourite is

    /// What the screen knows of the favourite: their line as the pin, the track and the bar tell it,
    /// and whether it is on screen; and the last update told in words.
    @MainActor @Observable final class LabFavoriSight {
        nonisolated enum Side: Equatable, Sendable {
            case onScreen
            case above
            case below
        }

        /// The screen's frame and safe area, the bars under the list aside.
        nonisolated struct Frame: Equatable, Sendable {
            var frame = CGRect.zero
            var insets = EdgeInsets()
        }

        var favorite: LabFavoriPin?
        /// Below until the line reports: a board too low on screen to be laid out yet never does.
        var side = Side.below
        var summary: LabFavoriSummary?
        /// Bumped for a tap that asks for the favourite's line.
        var bringing = 0
        /// The top of the bars under the list, in the screen's coordinates.
        var barTop: CGFloat?
        @ObservationIgnored var screen = Frame()
        /// The favourite's line now: the side its frame reports is its own.
        @ObservationIgnored var lineID: String?
        /// The favourite's line's frame in the screen's coordinates, while it is laid out.
        @ObservationIgnored private(set) var lineFrame: CGRect?
        /// The frame of the board the line lies in.
        @ObservationIgnored var boardFrame: CGRect?
        @ObservationIgnored private var lastOff = Side.below

        /// The part of the screen the list shows, top to bottom, in the screen's coordinates.
        var visible: ClosedRange<CGFloat> {
            // The list's frame stops at the safe area, which it reports all the same.
            let top = max(screen.frame.minY, screen.insets.top)
            let bottom = barTop ?? screen.frame.maxY
            return top...max(top, bottom)
        }

        /// How to scroll the board for the favourite's line to show: a list aligns a row's top, middle
        /// or bottom with its own, and nothing between, whatever the anchor; of the three, the one that
        /// lands the line nearest the middle of what the list shows.
        var bringingAnchor: UnitPoint? {
            guard let line = lineFrame, let board = boardFrame else { return nil }
            let visible = visible
            let middle = (visible.lowerBound + visible.upperBound) / 2
            let depth = line.midY - board.minY
            let landings: [(anchor: UnitPoint, y: CGFloat)] = [
                (.top, visible.lowerBound + depth),
                (.center, middle - board.height / 2 + depth),
                (.bottom, visible.upperBound - board.height + depth),
            ]
            return landings.min { abs($0.y - middle) < abs($1.y - middle) }?.anchor
        }

        /// The room the bars under the list take above the screen's safe area, where its frame stops.
        var barRoom: CGFloat {
            guard let barTop else { return 0 }
            return max(0, screen.frame.maxY - barTop)
        }

        /// Where a line of `frame` is: on screen once half of it shows, or a row's worth.
        func side(of frame: CGRect) -> Side {
            let visible = visible
            let shown = max(0, min(frame.maxY, visible.upperBound) - max(frame.minY, visible.lowerBound))
            if frame.height > 0, shown >= min(frame.height / 2, 44) { return .onScreen }
            return frame.midY < (visible.lowerBound + visible.upperBound) / 2 ? .above : .below
        }

        func report(_ frame: CGRect, from id: String) {
            guard id == lineID else { return }
            lineFrame = frame
            let side = side(of: frame)
            if side != .onScreen { lastOff = side }
            if self.side != side { self.side = side }
        }

        /// The favourite's line left the list's views: off screen, on the side it was last seen.
        func lost(_ id: String) {
            guard id == lineID else { return }
            lineFrame = nil
            side = lastOff
        }
    }

    /// The favourite as the pin, the track's line and the bar tell them.
    struct LabFavoriPin: Equatable {
        let name: String
        let nation: String?
        let rank: Int?
        /// Where they are and how they stand: « Tir 1 · couloir 2 », « km 3,1 · tour 2 · +12.4 ».
        let detail: String
        /// While on the range, its targets and the shooting's number.
        let targets: [LabTarget]?
        let shooting: Int

        /// « 21e », « en tête ».
        var place: String? { rank.map { $0 == 1 ? "en tête" : "\($0)e" } }

        var spoken: String {
            [name + ", favori", place, detail.replacingOccurrences(of: " · ", with: ", ")]
                .compactMap(\.self).joined(separator: ", ")
        }
    }

    extension LabFavoriPin {
        /// Head to head: the favourite's team, its rank in the race order.
        init(team: LabRelayTeam, rank: Int?) {
            name = team.name
            nation = team.nation
            self.rank = rank
            // A relay team's leg under way first: its athlete may not be the favourite.
            var parts =
                (team.isRelay ? ["\(team.legTitle) · \(team.athlete.shortName ?? team.athlete.name)"] : [])
                + [team.live.place]
            if team.out == nil, team.onRange == nil, let passing = team.passing, passing.behind > .zero {
                parts.append(passing.behind.raceGap)
            }
            if let out = team.out { parts = [LabOutText.reason(out, team: team.isRelay)] }
            detail = parts.joined(separator: " · ")
            targets = team.live.shooting?.targets
            shooting = team.live.shooting?.number ?? 0
        }

        /// With an interval start: the favourite's line at the point held.
        init(line: LabStableLine) {
            name = line.athlete.shortName ?? line.athlete.name
            nation = line.athlete.nation
            rank = line.rank
            detail = [line.live.place, line.standing?.top].compactMap(\.self).joined(separator: " · ")
            targets = line.live.shooting?.targets
            shooting = line.live.shooting?.number ?? 0
        }
    }

    /// The last update told in words, and when, in seconds of the reader's clock.
    struct LabFavoriSummary: Equatable {
        let text: String
        let at: TimeInterval
    }

    /// The track card's line given to the favourite while their row is off screen: a tap brings it.
    struct LabTrackStandIn {
        let pin: LabFavoriPin
        let side: LabFavoriSight.Side
        let bring: () -> Void
    }

    // MARK: - The favourite's line

    /// The favourite on one line: rank, flag, name, where they are, the targets while they shoot.
    private struct LabFavoriLine: View {
        let favorite: LabFavoriPin
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            HStack(spacing: 10) {
                LabRank(rank: favorite.rank)
                    .frame(width: rankWidth, alignment: .leading)
                NationMark(code: favorite.nation)
                RowName(name: favorite.name, highlighted: true)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(verbatim: favorite.detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let targets = favorite.targets {
                    LabTargets(targets: targets, shooting: favorite.shooting, font: .caption)
                        .fixedSize()
                }
            }
        }
    }

    /// The « épingle »: the favourite's line in glass at the edge of the list their row left, an arrow
    /// toward it; a tap brings the row.
    private struct LabFavoriPinBar: View {
        let favorite: LabFavoriPin
        let side: LabFavoriSight.Side
        let bring: () -> Void

        var body: some View {
            Button(action: bring) {
                HStack(spacing: 8) {
                    LabFavoriLine(favorite: favorite)
                    Image(systemName: side == .above ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                }
                .padding(.leading, 8)
                .padding(.trailing, 16)
                .frame(minHeight: 48)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: favorite.spoken))
            .accessibilityHint(Text(verbatim: "Touchez deux fois pour afficher sa ligne."))
            .accessibilityAddTraits(.isButton)
        }
    }

    /// The « capsule »'s bar under the list, which never leaves: the favourite's line, then head to
    /// head the last update told in words.
    private struct LabFavoriCapsule: View {
        let favorite: LabFavoriPin?
        let summary: LabFavoriSummary?
        /// Whether the favourite's row is off screen, for a tap to bring.
        let reachable: Bool
        let bring: () -> Void

        var body: some View {
            GlassEffectContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: bring) {
                        Group {
                            if let favorite {
                                LabFavoriLine(favorite: favorite)
                            } else {
                                Text(verbatim: "Aucun favori dans cette course")
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(favorite != nil && reachable)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: favorite?.spoken ?? "Aucun favori dans cette course"))
                    .accessibilityHint(Text(verbatim: reachable ? "Touchez deux fois pour afficher sa ligne." : ""))
                    if let summary {
                        Divider()
                        LabFavoriSummaryText(summary: summary, lines: 1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    // MARK: - The résumé

    /// What the last update that moved too much changed, tinted a moment, in its room.
    struct LabFavoriSummaryText: View {
        let summary: LabFavoriSummary?
        var lines = 2

        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let fresh = summary.map { context.date.timeIntervalSinceReferenceDate - $0.at < 4 } ?? false
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(fresh ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: summary?.text ?? "Aucun grand changement pour l’instant.")
                        .lineLimit(lines, reservesSpace: true)
                        .foregroundStyle(fresh ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
                .animation(.easeInOut(duration: 0.3), value: fresh)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// How the résumé says an update: « Sortie du tir 1 : 11 athlètes changent de place · MARTEL H. 7e
    /// ▼5 », « En 30 s : 12 athlètes changent de place · … ». Where most of the rows moved were timed,
    /// or how long the feed was silent; how many; then the favourite if they moved, else who gained most.
    enum LabFavoriSummaryWords {
        static func text(
            move: LabFavoriMove, teams: [String: LabRelayTeam], ranks: [String: Int], race: LiveRace, relay: Bool,
            silence: TimeInterval
        ) -> String {
            let rows = move.moved.filter { teams[$0] != nil }
            var place = ""
            if silence >= 5 {
                place = "En \(LabReplayTime.spoken(silence))"
            } else {
                let points = rows.compactMap { teams[$0]?.point }
                let common = Dictionary(grouping: points, by: \.id).max { $0.value.count < $1.value.count }?.value.first
                if let common {
                    if common.kind == .shooting, common.leg == nil {
                        place = "Sortie du \(LabText.point(common, in: race).lowercased())"
                    } else {
                        let at = LabText.at(common, in: race)
                        place = at.prefix(1).uppercased() + at.dropFirst()
                    }
                }
            }
            let count =
                labCount(
                    rows.count, relay ? "équipe change" : "athlète change",
                    relay ? "équipes changent" : "athlètes changent")
                + " de place"
            var text = (place.isEmpty ? "" : place + " : ") + count
            let star = rows.compactMap { bib in move.places[bib].map { (bib: bib, places: $0) } }
                .max { a, b in
                    let favoriteA = teams[a.bib]?.highlighted == true ? 1 : 0
                    let favoriteB = teams[b.bib]?.highlighted == true ? 1 : 0
                    return (favoriteA, a.places) < (favoriteB, b.places)
                }
            if let star, let team = teams[star.bib], star.places != 0 {
                let rank = ranks[star.bib].map { $0 == 1 ? " 1er" : " \($0)e" } ?? ""
                text += " · \(team.name)\(rank) \(star.places > 0 ? "▲" : "▼")\(abs(star.places))"
            }
            return text
        }

        /// What VoiceOver says: the arrows in words, « 7e, 5 places perdues ».
        static func spoken(_ text: String) -> String {
            text.replacing(/\s([▲▼])(\d+)/) { match in
                let places = Int(match.output.2) ?? 0
                return ", " + LabRankSource.spokenMove(match.output.1 == "▲" ? places : -places)
            }
            .replacingOccurrences(of: " · ", with: ". ")
        }
    }

    /// The track card's line given to the favourite: their name, where they are, an arrow toward their
    /// row. In the room the card keeps for its line, whatever it shows.
    struct LabTrackStandInLine: View {
        let standIn: LabTrackStandIn?

        var body: some View {
            Button {
                standIn?.bring()
            } label: {
                HStack(spacing: 10) {
                    NationMark(code: standIn?.pin.nation)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            RowName(name: standIn?.pin.name ?? " ", highlighted: true)
                            if let place = standIn?.pin.place {
                                Text(verbatim: "· \(place)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.subheadline)
                        HStack(spacing: 6) {
                            Text(verbatim: standIn?.pin.detail ?? " ")
                                .foregroundStyle(.secondary)
                            if let targets = standIn?.pin.targets {
                                LabTargets(targets: targets, shooting: standIn?.pin.shooting ?? 0, compact: true)
                            }
                        }
                        .font(.caption.monospacedDigit())
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: standIn?.side == .above ? "arrow.up" : "arrow.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(standIn == nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: standIn?.pin.spoken ?? ""))
            .accessibilityHint(Text(verbatim: "Touchez deux fois pour afficher sa ligne."))
            .accessibilityAddTraits(.isButton)
        }
    }

    // MARK: - Tracking the favourite's line

    extension View {
        /// The favourite's line: it tells `sight` where it stands on screen, and takes the id a tap
        /// scrolls to. Nothing for another line.
        /// The board the favourite's line lies in, for a tap that brings it.
        func labFavoriBoard(sight: LabFavoriSight) -> some View {
            onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { frame in
                sight.boardFrame = frame
            }
        }

        @ViewBuilder func labFavoriTracked(_ id: String, favorite: Bool, sight: LabFavoriSight) -> some View {
            if favorite {
                onGeometryChange(for: CGRect.self) { geometry in
                    geometry.frame(in: .global)
                } action: { frame in
                    sight.report(frame, from: id)
                }
                .onDisappear { sight.lost(id) }
            } else {
                self
            }
        }
    }
#endif
