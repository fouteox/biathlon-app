import BiathlonKit
import SwiftUI
import UIKit

/// Where the favourite's row stands on the list of a race being run, as the row and the list tell it,
/// for the bar that stands in for it while it is off screen (`FavoriteInView`), and the tap that brings
/// it back. The race order or the standings at the point held say who the favourite is: the athlete the
/// screen is locked on (`LiveLock`), else the best placed of the athletes the reader follows.
@MainActor @Observable final class FavoriteSight {
    /// The window's coordinates, the only ones the list's rows and the list share: a row is drawn in a
    /// cell of the list's own, where the list's coordinate spaces, its scroll view's among them, don't
    /// reach.
    nonisolated static var space: some CoordinateSpaceProtocol { .global }

    /// The favourite the bar shows, as last set: `nil` without one in the race. Another athlete's row
    /// is another row, whose frame is still to tell.
    private(set) var pin: FavoritePin?
    /// Where their row stands. Below until it tells: a board too low on the list to be laid out yet
    /// never does.
    private(set) var side = FavoriteInView.Side.below
    /// Whether the list told what it shows: until then, nothing stands in for the row.
    private(set) var placed = false
    /// Bumped at each tap on the bar, for the list to bring the row.
    private(set) var bringing = 0
    /// Bumped once the row is brought, for VoiceOver's focus to go to it.
    private(set) var focusing = 0

    @ObservationIgnored private var reports = FavoriteInView.Reports<UUID, CGRect>()
    /// What the list shows uncovered, in `space`: its frame, laid out in the safe area the bars over
    /// and under it leave.
    @ObservationIgnored private var visible: ClosedRange<Double>?
    /// The side the row last left by, where it stays while no view draws it.
    @ObservationIgnored private var lastOff = FavoriteInView.Side.below
    /// The board the row last told its frame from, which knows the list it lies in.
    @ObservationIgnored private weak var board: StandingsBoardMeasure?

    /// The list the row lies in, to scroll for it: this race's, where a race open in a sheet over
    /// another leaves two.
    var list: UICollectionView? { board?.list }

    /// The row's frame, in `space`, while a view draws it.
    var frame: CGRect? { reports.frame }

    /// Whether the bar stands at `side`'s edge: a favourite, their row off screen that way.
    func shows(at side: FavoriteInView.Side) -> Bool {
        pin != nil && placed && self.side == side
    }

    /// How far to scroll the list for the row to stand in the middle of what it shows uncovered, while
    /// a view draws it.
    var centering: CGFloat? {
        guard let frame, let visible else { return nil }
        return FavoriteInView.scroll(centering: Self.span(frame), in: visible)
    }

    /// Takes `pin` as the favourite, if it changed. Set aside, their row lies below the board it left,
    /// on whichever side that row was: there until a view of it tells where it stands.
    func keep(_ pin: FavoritePin?) {
        guard pin != self.pin else { return }
        let another = pin?.bib != self.pin?.bib
        let setAside = pin?.board == .aside && self.pin?.board == .main
        self.pin = pin
        if another {
            reports = FavoriteInView.Reports()
            board = nil
        } else if !setAside {
            return
        }
        lastOff = .below
        reassess()
    }

    /// The list told its frame in `space`, what it shows uncovered: the row's side again, the row
    /// still, as a bar came or went.
    func shows(_ list: CGRect) {
        guard list.height > 0 else { return }
        let visible = Self.span(list)
        guard visible != self.visible else { return }
        self.visible = visible
        if !placed { placed = true }
        reassess()
    }

    /// A view of the row came: it speaks for the row from now on (`FavoriteInView.Reports`).
    func appeared(_ view: UUID) {
        if reports.appeared(view) { reassess() }
    }

    /// `view` tells the row's frame, in `space`, from the `board` it lies on.
    func report(_ frame: CGRect, by view: UUID, on board: StandingsBoardMeasure? = nil) {
        if let board { self.board = board }
        if reports.report(frame, by: view) { reassess() }
    }

    /// `view` left the list's rows: the row with it, on the side it was last seen, if it spoke for it.
    func lost(_ view: UUID) {
        if reports.lost(view) { reassess() }
    }

    /// A tap on the bar: the list brings the row.
    func bring() {
        bringing += 1
    }

    /// The row brought: VoiceOver's focus goes to it.
    func brought() {
        focusing += 1
    }

    private func reassess() {
        guard let visible else { return }
        let side = frame.map { FavoriteInView.side(of: Self.span($0), in: visible) } ?? lastOff
        if side != .onScreen { lastOff = side }
        if side != self.side { self.side = side }
    }

    private static func span(_ frame: CGRect) -> ClosedRange<Double> {
        Double(frame.minY)...Double(frame.maxY)
    }
}

/// The favourite as the bar shows them: their row's rank, who they are, and where they are now. Or the
/// athlete the screen is locked on, who comes before the favourites (`locked`).
struct FavoritePin: Equatable {
    /// The list's row their row is on: the standings or the race order, or those set aside below.
    enum Board: String, Hashable {
        case main = "live-board"
        case aside = "live-board-aside"

        /// Its id in the list, which a scroll reaches while the row isn't drawn.
        var id: String { rawValue }
    }

    let bib: String
    let board: Board
    let rank: Int?
    let nation: String?
    let name: String
    /// The athlete's IBU ID and full name, for their profile: none for a relay team.
    let athleteID: String?
    let fullName: String
    let whereabouts: LiveRace.Whereabouts
    /// The shooting under way while they shoot, if the source tells its shots or its targets.
    let shooting: LiveRace.Shooting?
    /// Whether the race is a relay, whose targets keep room for the spare rounds.
    let relay: Bool
    /// The point passed's number among the race's points of its kind: "Shooting 2".
    let number: Int?
    /// Head to head, the gap at the point passed, as their row in the race order tells it.
    let gap: Duration?
    /// Whether the athlete is a woman, whom a status agrees with in French.
    let women: Bool
    /// Whether the reader follows the athlete, whose name the line stars.
    let favorite: Bool
    /// Whether the screen is locked on the athlete, whom the line says it follows, and lets go of.
    let locked: Bool

    init(
        _ athlete: LiveRace.Athlete, rank: Int?, gap: Duration? = nil, of race: LiveRace, on board: Board,
        women: Bool, favorite: Bool = true, locked: Bool = false
    ) {
        bib = athlete.bib
        self.board = board
        self.rank = rank
        nation = athlete.nation
        name = athlete.shortName ?? athlete.name
        athleteID = athlete.athleteID
        fullName = athlete.name
        let whereabouts = race.whereabouts(of: athlete)
        self.whereabouts = whereabouts
        relay = LiveRaceOrder.isRelay(race)
        if case .shooting = whereabouts, let last = athlete.shootings.last, last.hitTargets != nil {
            shooting = last
        } else {
            shooting = nil
        }
        if case .passed(let point) = whereabouts {
            number = race.number(of: point)
            self.gap = gap
        } else {
            number = nil
            self.gap = nil
        }
        self.women = women
        self.favorite = favorite
        self.locked = locked
    }

    /// Head to head, the athlete `locked` on, by bib, on `board`, the race order and those set aside;
    /// else the best placed of `favorites` there.
    static func best(
        in board: LiveRaceOrder.Board, of race: LiveRace, favorites: FavoriteSet, locked: String? = nil, women: Bool
    ) -> Self? {
        let lockedRow = locked.flatMap { bib in (board.main + board.aside).first { $0.id == bib } }
        guard let row = lockedRow ?? board.favorite(in: race, favorites: favorites),
            let athlete = race.athletes.first(where: { $0.bib == row.id })
        else { return nil }
        let gap = row.passing.flatMap { $0.behind > .zero ? $0.behind : nil }
        let on: Board = board.aside.contains { $0.id == row.id } ? .aside : .main
        return FavoritePin(
            athlete, rank: row.rank, gap: gap, of: race, on: on, women: women, favorite: favorites.contains(athlete),
            locked: lockedRow != nil)
    }

    /// With an interval start, the athlete `locked` on, by bib, in `standings` at the point held, else
    /// the best placed of `favorites` there: their rank there.
    static func best(
        in standings: HeldPointStandings, of race: LiveRace, favorites: FavoriteSet, locked: String? = nil,
        women: Bool
    ) -> Self? {
        let lockedRow = locked.flatMap { bib in standings.rows.first { $0.bib == bib } }
        guard let row = lockedRow ?? standings.favorite(in: favorites) else { return nil }
        return FavoritePin(
            row.standing.athlete, rank: row.rank, of: race, on: row.state == .aside ? .aside : .main, women: women,
            favorite: favorites.contains(row.standing.athlete), locked: lockedRow != nil)
    }

    /// Where they are: "Shooting 2 · Lane 4", "Shooting 2 · +12.4", "Finish", "Did not finish", "Starts
    /// at 10:32:20".
    var detail: Text {
        switch whereabouts {
        case .out(let irm):
            guard let status = LocalizedStringResource.outOfRace(irm, women: women) else { return Text(verbatim: irm) }
            return Text(status)
        case .shooting(let shooting, let lane, _):
            let range = Text("Shooting \(shooting)")
            guard let lane else { return range }
            return Text("\(range) · \(Text("Lane \(lane)"))")
        case .passed(let point):
            let place = Text(timingPoint: point.kind, number: number ?? 1, km: point.km)
            guard let gap else { return place }
            return Text("\(place) · \(gap.raceGap)")
        case .notTimed(let starts):
            guard let starts else {
                return Text("No time yet", comment: "In a race being run, an athlete not yet timed at any point.")
            }
            return Text(
                "Starts at \(starts, format: .dateTime.hour().minute().second())",
                comment: "In an interval start being run, when an athlete not yet started starts.")
        }
    }
}

/// The favourite on two lines, as their row shows them: the rank and the flag, the name over where they
/// are, the targets beside while they shoot, or under the name once the text is too large for them
/// there; then an arrow toward the row. A tap on the line opens their sheet over the race
/// (`openAthleteRace`), one on the arrow brings the row: VoiceOver reads the line as one element, whose
/// actions bring the row too or open the athlete's profile. Where no sheet opens, the whole line brings
/// the row, a hint saying so.
///
/// The athlete the screen is locked on has a mark beside their name, and a button that lets them go
/// before the arrow, also offered as an action of the line, which VoiceOver begins with « suivi ».
struct FavoriteLine: View {
    let pin: FavoritePin
    let side: FavoriteInView.Side
    let bring: () -> Void
    @Environment(\.openAthleteRace) private var open
    @Environment(\.liveLock) private var lock
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    var body: some View {
        if let open {
            HStack(spacing: 0) {
                Button {
                    open(pin.bib)
                } label: {
                    lines
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .athleteRaceActions(name: pin.fullName, athleteID: pin.athleteID) { open(pin.bib) }
                .accessibilityAction(named: Self.bringWords, bring)
                .modifier(LockedLine(pin: pin, lock: lock))
                .accessibilityIdentifier("favorite-bar")
                if pin.locked, let lock {
                    Button {
                        lock.release(name: pin.name)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text.stopFollowing)
                    .accessibilityIdentifier("lock-release")
                }
                Button(action: bring) {
                    arrow
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.bringWords)
                .accessibilityIdentifier("favorite-bring")
            }
        } else {
            Button(action: bring) {
                HStack(spacing: 8) {
                    lines
                    arrow
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(
                Text(
                    "Shows their row in the list.",
                    comment:
                        "VoiceOver, the bar that stands in for the favorite's row of a race being run while the row is off screen: what a tap does."
                )
            )
            .modifier(LockedLine(pin: pin, lock: lock))
            .accessibilityIdentifier("favorite-bar")
        }
    }

    /// What the arrow does, for VoiceOver.
    private static var bringWords: Text {
        Text(
            "Show their row in the list",
            comment:
                "VoiceOver, the arrow of the bar that stands in for the favorite's row of a race being run while the row is off screen, or an action of the bar: brings the row into view."
        )
    }

    private var lines: some View {
        ViewThatFits(in: .horizontal) {
            line(targetsBeside: true)
            line(targetsBeside: false)
        }
    }

    private var arrow: some View {
        Image(systemName: side == .above ? "chevron.up" : "chevron.down")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }

    private func line(targetsBeside: Bool) -> some View {
        HStack(spacing: 10) {
            // Empty rather than absent without a rank, so that the flag and the name stay in their
            // column, as on the rows.
            Text(verbatim: pin.rank.map(String.init) ?? "")
                .font(.headline.monospacedDigit())
                .frame(width: rankWidth, alignment: .leading)
            NationMark(code: pin.nation)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if pin.locked {
                        Image(systemName: "scope")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                    RowName(name: pin.name, highlighted: pin.favorite)
                }
                .lineLimit(1)
                HStack(spacing: 6) {
                    if !targetsBeside, let shooting = pin.shooting {
                        Targets(shooting: shooting, relay: pin.relay)
                            .fixedSize()
                    }
                    pin.detail
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if targetsBeside, let shooting = pin.shooting {
                Targets(shooting: shooting, relay: pin.relay)
                    .fixedSize()
            }
        }
    }
}

/// The line of the athlete the screen is locked on, for VoiceOver: « suivi » first, and an action that
/// lets them go. Nothing for a favourite's.
private struct LockedLine: ViewModifier {
    let pin: FavoritePin
    let lock: LiveLock?

    func body(content: Content) -> some View {
        if pin.locked, let lock {
            content
                .accessibilityLabel { label in
                    Text(LocalizedStringResource.followed(women: pin.women))
                    label
                }
                .accessibilityAction(named: Text.stopFollowing) { lock.release(name: pin.name) }
        } else {
            content
        }
    }
}

/// The favourite's line in a glass of its own, at the edge of the list their row left by: over the
/// list, or under it head to head, where nothing else stands.
struct FavoriteBar: View {
    let pin: FavoritePin
    let side: FavoriteInView.Side
    let bring: () -> Void

    /// A bar of its own comes and goes in a fade, which moves nothing, under Reduce Motion too.
    static let fade = Animation.easeInOut(duration: 0.2)

    var body: some View {
        FavoriteLine(pin: pin, side: side, bring: bring)
            .padding(.horizontal, 20)
            .padding(.vertical, 2)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
            .padding(.horizontal, 12)
            .padding(side == .above ? .top : .bottom, side == .above ? 6 : 4)
            // A bar of two lines: at the largest sizes, its words would leave no room for the rows.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

extension View {
    /// The bars of a race being run's list while `shown`, one glass at each edge, never one over
    /// another. Under the list: with an interval start, the point `held` (`HeldPointBar`), the
    /// favourite's line over it in the same glass while their row is below; head to head, the
    /// favourite's own bar while their row is below. Over the list, the favourite's bar while their row
    /// is above. A tap on the favourite's line brings their row to the middle of the list.
    ///
    /// The `highlights` of the reader's favourites and of the athlete locked on take the line under the
    /// list while one shows, over the favourite's (`HighlightBar`, `LiveLine`).
    func liveRaceBars(
        held: HeldPoint, sight: FavoriteSight, race: LiveRace, format: RaceFormat?, shown: Bool,
        highlights: LiveHighlights? = nil
    ) -> some View {
        liveRaceBars(held: held, sight: sight, race: race, format: format, shown: shown, highlights: highlights) {
            line, holds in
            ZStack {
                if holds {
                    HeldPointBar(race: race, held: held, line: line, bring: sight.bring)
                } else if line != .none {
                    LiveLineBar(line: line, bring: sight.bring)
                        .transition(.opacity)
                }
            }
            .animation(FavoriteBar.fade, value: line == .none)
        }
    }

    /// The same bars, but under the list, `foot`: one glass that takes the line of the bar, a
    /// highlight, or the favourite's while their row is below, and with an interval start (`holds`) the
    /// point held, as a replay's player does.
    func liveRaceBars<Foot: View>(
        held: HeldPoint, sight: FavoriteSight, race: LiveRace, format: RaceFormat?, shown: Bool,
        highlights: LiveHighlights? = nil,
        @ViewBuilder foot: @escaping (_ line: LiveBarLine, _ holds: Bool) -> Foot
    ) -> some View {
        modifier(
            LiveRaceBars(
                held: held, sight: sight, race: race, format: format, shown: shown, highlights: highlights,
                foot: foot))
    }

    /// A row of a board of the race being run, which tells `sight` where it stands while `tracked`, as
    /// the favourite's, and takes VoiceOver's focus once a tap on the bar brought it. Nothing for
    /// another row, nor for the copy of an order fading out (`standingsBoardGhost`).
    func favoriteRow(tracked: Bool, sight: FavoriteSight) -> some View {
        modifier(FavoriteRowTracker(tracked: tracked, sight: sight))
    }
}

/// See `liveRaceBars(held:sight:race:format:shown:foot:)`.
private struct LiveRaceBars<Foot: View>: ViewModifier {
    let held: HeldPoint
    let sight: FavoriteSight
    let race: LiveRace
    let format: RaceFormat?
    let shown: Bool
    let highlights: LiveHighlights?
    let foot: (_ line: LiveBarLine, _ holds: Bool) -> Foot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let holds = shown && LiveRaceSections.holdsPoint(race, format: format)
        let above = shown && sight.shows(at: .above) ? sight.pin : nil
        let below = shown && sight.shows(at: .below) ? sight.pin : nil
        ScrollViewReader { proxy in
            content
                .onGeometryChange(for: CGRect.self) { geometry in
                    geometry.frame(in: FavoriteSight.space)
                } action: { list in
                    sight.shows(list)
                }
                .safeAreaBar(edge: .bottom) {
                    LiveBarFoot(below: below, holds: holds, shown: shown, foot: foot)
                }
                // While the bars show, the rows stop at the glass under the list rather than show through
                // it: there the glass's edge warps the words of a row it cuts across, which then read as
                // words no element says, as the accessibility audit finds. Elsewhere, the system's edge,
                // as over the tab bar.
                .scrollEdgeEffectStyle(shown ? .hard : .automatic, for: .bottom)
                .background {
                    if shown, let highlights {
                        HighlightFeed(highlights: highlights, race: race)
                    }
                }
                .overlay(alignment: .top) {
                    ZStack {
                        if let above {
                            FavoriteBar(pin: above, side: .above, bring: sight.bring)
                                .transition(.opacity)
                        }
                    }
                    .animation(FavoriteBar.fade, value: above == nil)
                }
                .task(id: sight.bringing) {
                    guard sight.bringing > 0 else { return }
                    await bring(with: proxy)
                }
        }
        .environment(\.highlightBar, highlights?.bar)
    }

    /// The favourite's row into view, at the reader's tap: its middle at the middle of what the list
    /// shows, or as near as the list's ends let it; then VoiceOver's focus on it. The board is one row
    /// of the list, which a scroll to its id reaches only by its top, middle or bottom: the list's
    /// scroll view, reached from the boards, scrolls to the point.
    private func bring(with proxy: ScrollViewProxy) async {
        guard let pin = sight.pin else { return }
        if sight.frame == nil {
            // Not drawn, its board out of the list's rows: the board's edge nearest the row first. The
            // board is one cell of the list, which lays out all its rows once any of it shows: the row
            // then tells its frame, wherever it is on the board, for the scroll to the point below.
            proxy.scrollTo(pin.board.id, anchor: sight.side == .above ? .bottom : .top)
            let deadline = ContinuousClock.now + .seconds(1)
            while sight.frame == nil, ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        let scrolled =
            sight.centering.map { StandingsBoardList.scroll(sight.list, by: $0, animated: !reduceMotion) } ?? false
        if !scrolled {
            withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(pin.board.id, anchor: .center) }
        }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 600))
        sight.brought()
    }
}

/// See `favoriteRow(tracked:sight:)`. Two views of the row may be at once, as a place on the board
/// fades from one row to another: the one in the old place fading out, which leaves last, and the one
/// in the new place. The one that came last speaks for the row (`FavoriteInView.Reports`). A view that
/// stops tracking the row, as the favourite goes to another board or another athlete becomes it,
/// leaves it as one that disappears does: its frame, which no longer stands for the row, goes with it.
private struct FavoriteRowTracker: ViewModifier {
    let tracked: Bool
    let sight: FavoriteSight
    @Environment(\.standingsBoardGhost) private var ghost
    @Environment(\.standingsBoardMeasure) private var board
    @State private var token = UUID()
    @AccessibilityFocusState private var focused: Bool

    func body(content: Content) -> some View {
        let active = tracked && !ghost
        content
            .accessibilityFocused($focused)
            .onGeometryChange(for: CGRect?.self) { geometry in
                active ? geometry.frame(in: FavoriteSight.space) : nil
            } action: { frame in
                if let frame { sight.report(frame, by: token, on: board) }
            }
            .onAppear {
                if active { sight.appeared(token) }
            }
            .onChange(of: active) {
                if active { sight.appeared(token) } else { sight.lost(token) }
            }
            .onDisappear {
                if active { sight.lost(token) }
            }
            .onChange(of: sight.focusing) {
                if active { focused = true }
            }
    }
}
