#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « Favori » screens: `combinaison-e`'s live, or `combinaison-f`'s replayed, every format, with a
    // rule that keeps the favourite in view and one that tells in words an update the eye can't follow
    // (`LabFavoriStyle`). The favourite's line tells the screen where it is: on screen, above or below.
    // They are `LabFinalScreen` with a design each: its sections, its pin and its scroll, shared.

    /// A « Favori » mockup, live or replayed.
    struct LabFavori: View {
        let style: LabFavoriStyle
        var replay = false

        var body: some View {
            LabFinalScreen(replay: replay, design: LabFinalDesign(favori: style))
        }
    }

    extension LabFinalDesign {
        /// A « Favori » mockup's: the résumé in a line of its own over the board, or in the capsule's
        /// bar; the dots of « Piste juste ».
        init(favori style: LabFavoriStyle) {
            switch style {
            case .pin: self.init(keeper: .pin, placement: .section)
            case .track: self.init(keeper: .track, placement: .section)
            case .capsule: self.init(keeper: .capsule, placement: .capsule)
            case .block: self.init(keeper: .none, placement: .section, blocks: true)
            }
            trigger = style.trigger
            realistic = false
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

        /// What the list shows, in the screen's coordinates: from under the bars over it to over the
        /// bars under it, and the screen's foot, under which the list still draws.
        nonisolated struct Viewport: Equatable, Sendable {
            var top: CGFloat
            var bottom: CGFloat
            /// The screen's foot, the home indicator's room in.
            var foot: CGFloat
            /// The bars under the list, the home indicator's room aside.
            var bars: CGFloat
        }

        /// The least of a row that shows it: under this, a sliver no one reads.
        static let sliver: CGFloat = 8

        var favorite: LabFavoriPin?
        /// Below until the line reports: a board too low on screen to be laid out yet never does.
        var side = Side.below
        var summary: LabFavoriSummary?
        /// Bumped for a tap that asks for the favourite's line.
        var bringing = 0
        /// Bumped once the line is in view, for VoiceOver's focus to go to it.
        var focusing = 0
        /// The list's insets and height, as its scroll view reports them: it spans the screen.
        var room = LabScrollRoom() {
            didSet { reassess() }
        }
        /// The home indicator's room, under the bars.
        var safeBottom: CGFloat = 0 {
            didSet { reassess() }
        }
        /// The scroll view the board lies in, for a scroll to a point inside its one row.
        @ObservationIgnored let scroller = LabScroller()
        /// The favourite's line now: the side its frame reports is its own.
        @ObservationIgnored var lineID: String?
        /// The favourite's line's frame in the screen's coordinates, while it is laid out.
        @ObservationIgnored private(set) var lineFrame: CGRect?
        /// The view of the line that came last, which speaks for it.
        @ObservationIgnored private var speaker: UUID?
        /// The frames views of the line told while another spoke for it, the last of each.
        @ObservationIgnored private var unheard: [UUID: CGRect] = [:]
        /// The frame of the board the line lies in.
        @ObservationIgnored var boardFrame: CGRect?
        @ObservationIgnored private var lastOff = Side.below
        /// For `--lab-measure`: whole, in part, or off and which way, as last printed.
        @ObservationIgnored private var shownState = ""

        /// Whether the list told its room: until then no side is known, and nothing stands in for the
        /// line.
        var placed: Bool { room.height > 0 }

        var viewport: Viewport {
            Viewport(
                top: room.top, bottom: room.height - room.bottom, foot: room.height,
                bars: max(0, room.bottom - safeBottom))
        }

        /// How high the pin at the foot stands over the screen's edge: over the bars under the list, or
        /// without, in the home indicator's room as the system's floating bars, so that it covers as
        /// little of the rows as it can.
        var pinFoot: CGFloat {
            let bars = viewport.bars
            return bars > 0 ? safeBottom + bars + 6 : floatingFoot
        }

        /// How high the system's floating bars stand over the screen's edge: in the home indicator's
        /// room, or a little over the edge without one.
        var floatingFoot: CGFloat { max(8, safeBottom - 13) }

        /// The part of the screen the list shows uncovered, top to bottom.
        var visible: ClosedRange<CGFloat> {
            viewport.top...max(viewport.top, viewport.bottom)
        }

        /// How far to scroll for the favourite's line to stand in the middle of what the list shows,
        /// its neighbours above and below; the list's ends stop it nearer an edge.
        var bringDelta: CGFloat? {
            guard let line = lineFrame else { return nil }
            let visible = visible
            return line.midY - (visible.lowerBound + visible.upperBound) / 2
        }

        /// How to scroll the board when the scroll view can't be reached: a list aligns a row's top,
        /// middle or bottom with its own, nothing between; of the three, the one that lands the line
        /// nearest the middle.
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

        /// Where a line of `frame` is: on screen while more than a sliver of it shows between the bars,
        /// without bars under the list the home indicator's room included, where the list still draws,
        /// so that the pin never shows while its own row does; off it on the side it left otherwise.
        /// Under bars, a row is off: they stand as low as the system's floating bars, over the home
        /// indicator's room, and the favourite's line in them while the row is under them.
        func side(of frame: CGRect) -> Side {
            let top = viewport.top
            let bottom = viewport.bars > 0 ? viewport.bottom : viewport.foot
            let shown = max(0, min(frame.maxY, bottom) - max(frame.minY, top))
            if frame.height > 0, shown >= Self.sliver { return .onScreen }
            return frame.midY < (top + bottom) / 2 ? .above : .below
        }

        /// Whether `frame` shows whole where nothing covers it.
        func fullyShown(_ frame: CGRect) -> Bool {
            frame.minY >= viewport.top - 0.5 && frame.maxY <= viewport.bottom + 0.5
        }

        /// The line's side again once the list's room changed, the line still: a bar came, or the
        /// list told its insets after the line its frame.
        private func reassess() {
            guard let lineFrame, let lineID else { return }
            report(lineFrame, from: lineID)
        }

        /// A view of the favourite's line came: it speaks for the line from now on, with the frame it
        /// told before it was heard, if it did.
        func appeared(_ id: String, as view: UUID) {
            speaker = view
            if let frame = unheard.removeValue(forKey: view) { report(frame, from: id, by: view) }
        }

        func report(_ frame: CGRect, from id: String, by view: UUID? = nil) {
            // A line not laid out yet has no height, and tells nothing of where it will stand.
            guard id == lineID, frame.height > 0 else { return }
            if let view, let speaker, view != speaker {
                unheard[view] = frame
                return
            }
            lineFrame = frame
            // Before the list tells its room, the line passes where the first layout puts it.
            guard placed else { return }
            let side = side(of: frame)
            set(side)
            if LabShiftProbe.enabled {
                // `--lab-measure`: whether the favourite's row shows whole, in part, or not.
                let state = side != .onScreen ? "\(side)" : fullyShown(frame) ? "full" : "partial"
                if state != shownState {
                    shownState = state
                    print("LABFAV t=\(Int(LabShiftProbe.shared.raceSeconds())) state=\(state)")
                }
            }
        }

        /// The favourite's line left the list's views: off screen, on the side it was last seen. Not
        /// so while a view of the line that came since is there.
        func lost(_ id: String, by view: UUID? = nil) {
            if let view { unheard[view] = nil }
            guard view == nil || speaker == nil || view == speaker else { return }
            speaker = nil
            guard id == lineID else { return }
            lineFrame = nil
            set(lastOff)
            if LabShiftProbe.enabled, shownState != "\(lastOff)" {
                shownState = "\(lastOff)"
                print("LABFAV t=\(Int(LabShiftProbe.shared.raceSeconds())) state=\(lastOff)")
            }
        }

        private func set(_ side: Side) {
            if side != .onScreen { lastOff = side }
            guard self.side != side else { return }
            self.side = side
        }
    }

    /// The favourite as the pin, the track's line and the bar tell them.
    struct LabFavoriPin: Equatable {
        let name: String
        /// In a relay, the athlete of the leg under way, after the team's name.
        var athlete: String?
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
            [name + ", favori", athlete, place, detail.replacingOccurrences(of: " · ", with: ", ")]
                .compactMap(\.self).joined(separator: ", ")
        }
    }

    extension LabFavoriPin {
        /// Head to head: the favourite's team, its rank in the race order.
        init(team: LabRelayTeam, rank: Int?) {
            name = team.name
            nation = team.nation
            self.rank = rank
            // A relay team's leg under way first, its athlete by the team's name: they may not be the
            // favourite.
            athlete = team.isRelay ? team.athlete.shortName ?? team.athlete.name : nil
            var parts = (team.isRelay ? [team.legTitle] : []) + [team.live.place]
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

    /// An update told in words, as long and short, and when, in seconds of the reader's clock.
    struct LabFavoriSummary: Equatable {
        /// « Sortie du tir 1 : 11 athlètes changent de place · MARTEL H. 7e ▼5 ».
        let text: String
        /// For a line a third as wide, or one that stays while the race goes on, without the ranks the
        /// next update may change: « Tir 1 : 11 changent · MARTEL H. ▼5 ».
        let short: String
        /// The short form without who moved, for a line narrower still: « Tir 1 : 11 changent ». Their
        /// row's mark and the pin say it besides.
        let bare: String
        let at: TimeInterval

        /// What VoiceOver says.
        var spoken: String { LabFavoriSummaryWords.spoken(text) }
    }

    /// The track card's line given to the favourite while their row is off screen: a tap brings it.
    struct LabTrackStandIn {
        let pin: LabFavoriPin
        let side: LabFavoriSight.Side
        let bring: () -> Void
    }

    // MARK: - The favourite's line

    /// The favourite on two lines, as their row: rank and flag, then the name, never cut, over where
    /// they are; the targets while they shoot, beside, or before where they are once the text is too
    /// large for them beside: the line never wider than the screen, where a bar under the list
    /// would widen the list with it.
    struct LabFavoriLine: View {
        let favorite: LabFavoriPin
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            ViewThatFits(in: .horizontal) {
                line(targetsBeside: true)
                line(targetsBeside: false)
            }
        }

        private func line(targetsBeside: Bool) -> some View {
            HStack(spacing: 10) {
                LabRank(rank: favorite.rank)
                    .frame(width: rankWidth, alignment: .leading)
                NationMark(code: favorite.nation)
                VStack(alignment: .leading, spacing: 1) {
                    // On one line, the athlete giving way, then the name: as wide as they would be,
                    // they pushed the pin past the screen's edges at the accessibility sizes.
                    HStack(spacing: 6) {
                        RowName(name: favorite.name, highlighted: true)
                            .layoutPriority(1)
                        if let athlete = favorite.athlete {
                            Text(verbatim: "· \(athlete)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    HStack(spacing: 6) {
                        if !targetsBeside, let targets = favorite.targets {
                            LabTargets(targets: targets, shooting: favorite.shooting, font: .caption)
                                .fixedSize()
                        }
                        // Where they are, then the gap last: what gives way.
                        Text(verbatim: favorite.detail)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if targetsBeside, let targets = favorite.targets {
                    LabTargets(targets: targets, shooting: favorite.shooting, font: .caption)
                        .fixedSize()
                }
            }
        }
    }

    /// The « épingle »: the favourite's line in glass at the edge of the list their row left, an arrow
    /// toward it; a tap brings the row. With the résumé's placement in the pin, the last update told
    /// in words under it, or alone while the row is on screen.
    struct LabFavoriPinBar: View {
        let favorite: LabFavoriPin?
        let side: LabFavoriSight.Side
        var summary: LabFavoriSummary?
        let bring: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                if let favorite {
                    LabFavoriPinButton(favorite: favorite, side: side, bring: bring)
                }
                if let summary {
                    if favorite != nil { Divider() }
                    // One line, short: the favourite's own line above it says the rest.
                    LabSummaryLine(summary: summary, lines: 1, short: true)
                        .padding(.vertical, favorite == nil ? 6 : 0)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 16)
            // Alone, the tap's 44 points high and no more: at the foot, it stays clear of the fourth
            // row head to head.
            .padding(.vertical, summary == nil ? 0 : 8)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    /// The favourite's line and an arrow toward their row, 44 points high at least: a tap brings the
    /// row. The pin's, in its own glass or as a line of the bar under the list.
    struct LabFavoriPinButton: View {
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
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: favorite.spoken))
            .accessibilityHint(Text(verbatim: "Touchez deux fois pour afficher sa ligne."))
            .accessibilityAddTraits(.isButton)
        }
    }

    /// The « capsule »'s bar under the list, which never leaves: the favourite's line, then head to
    /// head the last update told in words.
    struct LabFavoriCapsule: View {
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

    /// What the last update that moved too much changed, tinted a moment, in its room: the « Favori »'s
    /// line over the board, which keeps it, and says so while there is none yet.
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
    /// or how long the feed was silent; how many; then the favourite if their place changed, else who
    /// gained most.
    enum LabFavoriSummaryWords {
        /// From this silence of the feed on, in seconds of the race, the résumé says how long it was
        /// rather than where.
        static let silent: TimeInterval = 5

        static func summary(
            move: LabFavoriMove, teams: [String: LabRelayTeam], ranks: [String: Int], race: LiveRace, relay: Bool,
            silence: TimeInterval, at: TimeInterval
        ) -> LabFavoriSummary {
            let rows = move.moved.filter { teams[$0] != nil }
            var place = ""
            var short = ""
            if silence >= silent {
                place = "En \(LabReplayTime.spoken(silence))"
                short = place
            } else {
                let points = rows.compactMap { teams[$0]?.point }
                let common = Dictionary(grouping: points, by: \.id).max { $0.value.count < $1.value.count }?.value.first
                if let common {
                    short = LabText.point(common, in: race)
                    if common.kind == .shooting, common.leg == nil {
                        place = "Sortie du \(short.lowercased())"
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
            let shortCount = labCount(rows.count, "change", "changent")
            var text = (place.isEmpty ? "" : place + " : ") + count
            let bare = (short.isEmpty ? "" : short + " : ") + shortCount
            var brief = bare
            // The favourite whenever their place changed, passed or passing; else who gained most.
            let favorite = teams.values.first(where: \.highlighted).flatMap { team in
                move.shifts[team.bib].map { (bib: team.bib, places: $0) }
            }
            let star =
                favorite
                ?? rows.compactMap { bib in move.places[bib].map { (bib: bib, places: $0) } }.max {
                    $0.places < $1.places
                }
            if let star, let team = teams[star.bib], star.places != 0 {
                let rank = ranks[star.bib].map { $0 == 1 ? " 1er" : " \($0)e" } ?? ""
                let arrow = " \(star.places > 0 ? "▲" : "▼")\(abs(star.places))"
                text += " · \(team.name)\(rank)\(arrow)"
                // The short form stays while the race goes on: what the update did, never a rank,
                // which the next update may change while the pin and the rows show it as it is.
                brief += " · \(team.name)\(arrow)"
            }
            return LabFavoriSummary(text: text, short: brief, bare: bare, at: at)
        }

        /// With an interval start, a silence of the feed: « En 30 s : 6 nouveaux temps au tir 1 · MARTEL
        /// H. 7e ».
        static func summary(
            timed: [LabStableLine], favorite: LabStableLine?, at point: LiveRace.Point, race: LiveRace,
            silence: TimeInterval, at: TimeInterval
        ) -> LabFavoriSummary {
            let silent = "En \(LabReplayTime.spoken(silence))"
            let count = labCount(timed.count, "nouveau temps", "nouveaux temps")
            let star = favorite ?? timed.min { ($0.rank ?? .max) < ($1.rank ?? .max) }
            let who = star.map { line in
                " · \(line.athlete.shortName ?? line.athlete.name)"
                    + (line.rank.map { $0 == 1 ? " 1er" : " \($0)e" } ?? "")
            }
            // The short form, without a rank a later time at the point may change: the favourite if
            // among the new times. Who leads, the standings' first row says.
            let brief = favorite.map { ", dont \($0.athlete.shortName ?? $0.athlete.name)" } ?? ""
            return LabFavoriSummary(
                text: "\(silent) : \(count) \(LabText.at(point, in: race))" + (who ?? ""),
                short: "\(silent) : \(count)" + brief, bare: "\(silent) : \(count)", at: at)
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
                            Text(
                                verbatim: standIn.map { [$0.pin.athlete, $0.pin.detail].compactMap(\.self) }?
                                    .joined(separator: " · ") ?? " "
                            )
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
        /// The board the favourite's line lies in, for a tap that brings it, and the scroll view that
        /// holds it.
        func labFavoriBoard(sight: LabFavoriSight) -> some View {
            onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { frame in
                sight.boardFrame = frame
            }
            .background {
                LabScrollFinder(scroller: sight.scroller)
            }
        }

        /// The favourite's line: it tells `sight` where it stands on screen. Nothing for another line.
        @ViewBuilder func labFavoriTracked(_ id: String, favorite: Bool, sight: LabFavoriSight) -> some View {
            if favorite {
                modifier(LabFavoriTracker(id: id, sight: sight))
            } else {
                self
            }
        }
    }

    /// The favourite's line telling `sight` where it stands, as one view of its own. Two views of the
    /// line may be at once, as a place on the board dissolves under Reduce Motion: the one in its old
    /// place fading out, which still moves and leaves last, and the one in its new place. The one that
    /// came last speaks for the line.
    private struct LabFavoriTracker: ViewModifier {
        let id: String
        let sight: LabFavoriSight
        @State private var token = UUID()

        func body(content: Content) -> some View {
            content
                .onAppear { sight.appeared(id, as: token) }
                .onGeometryChange(for: CGRect.self) { geometry in
                    geometry.frame(in: .global)
                } action: { frame in
                    sight.report(frame, from: id, by: token)
                }
                .onDisappear { sight.lost(id, by: token) }
        }
    }
#endif
