import BiathlonKit
import SwiftUI

/// A race's standings in one row of the list, a single card that never parts. The list draws each of
/// its rows as a card of its own while they slide, the grouped background showing between them; here a
/// row slides inside the card, over a background of its own, and the place it leaves shows the card.
///
/// Each update plays one way:
/// - the first, or one of another subject, such as another point picked: at once;
/// - one the eye can follow: every row moved slides to its new place in one spring, over the others,
///   and keeps a ▲▼ mark of the places it gained or lost a moment (`MoveMarks`). A row timed at the
///   point that lands farther than the rows on screen, or one newly timed, fades into its place
///   instead, those between sliding a place each (`StandingsMove.arrivals(timed:)`);
/// - under Reduce Motion, nothing slides: each place whose row changes fades from one to the other;
/// - one that moves more than the eye follows (`StandingsMove.isToldInWords`), the rows it brings
///   counted as moved: the card fades from its order before to the new one, nothing sliding, and tells
///   its caller (`told`), whose words say what the update did.
///
/// A caller with rules of its own, as an interval start's standings at a point held, plans each update
/// (`StandingsBoardPlan`): the board plays it as planned, at once, sliding or told in words.
///
/// Nothing moves under the reader's finger: while it is on the list, the board keeps its rows as they
/// are, and once it lifts, plays everything that changed meanwhile as one update, by its own rules.
///
/// A row that folds into a single line, out of the race, fades from one form to the other in its place,
/// the rows below rising in the slide's spring; under Reduce Motion, at once. A row that leaves goes as
/// any other: the rows below rise into its place, or at the list's foot those above come down.
///
/// The card's height follows its rows' in the same spring, and the list holds still as it shrinks: see
/// `StandingsBoardHold`. Each row fills the card's width with `standingsBoardCell()`, and is one
/// accessibility element, whose label a mark adds to.
struct StandingsBoard<Item: Identifiable & Equatable, Row: View>: View where Item.ID == String {
    let items: [Item]
    /// What the items are the standings of, such as the point picked: when it changes, the board shows
    /// its new rows at once.
    let context: AnyHashable
    /// The rows timed at the point, which a time brings or takes far: they fade into their place rather
    /// than slide, and keep no mark, the places they pass being those of the rows still untimed.
    let timed: Set<String>
    /// The rows folded into a single line, out of the race: `row` draws them so. Passing one gains no
    /// place, so no mark.
    let folded: Set<String>
    /// How long a row newly timed stays tinted, as at a point held, from when the board plays the update
    /// that times it: under the reader's finger, once it lifts, with the row's place and words. `nil`,
    /// never.
    let tint: TimeInterval?
    /// How the caller has the board play the change to `items`, when it has its own rules.
    let plan: StandingsBoardPlan?
    /// Told of each update the board fades into rather than slides through, for the caller to say what
    /// it did: in the navigation bar's subtitle (`LiveSubtitle`).
    let told: ((StandingsBoardTold) -> Void)?
    let row: (Item) -> Row
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var shown: Shown
    /// The order before an update told in words, over the new one while it fades.
    @State private var ghost: Shown?
    @State private var ghostOpacity = 0.0
    @State private var marks = MoveMarks()
    @State private var tints = StandingsBoardTints()
    /// The rows' height, once measured, on its way in the rows' spring when they change.
    @State private var height: CGFloat?
    /// The rows' height as last measured, for a change `StandingsBoardSprings` puts off.
    @State private var measured = StandingsBoardMeasure()
    /// How much of the card lies off screen, for where its rows sit while it waits to shrink.
    @State private var exposure = StandingsBoardExposure()
    /// Where the rows sit on the card while it is taller than they are: see `StandingsBoardHold`.
    @State private var hold = StandingsBoardHold()
    /// Whether the reader's finger is on the list: see `StandingsBoardList`.
    @State private var touch = StandingsBoardTouch()

    init(
        items: [Item], context: AnyHashable, timed: Set<String> = [], folded: Set<String> = [],
        tint: TimeInterval? = nil, plan: StandingsBoardPlan? = nil, told: ((StandingsBoardTold) -> Void)? = nil,
        @ViewBuilder row: @escaping (Item) -> Row
    ) {
        self.items = items
        self.context = context
        self.timed = timed
        self.folded = folded
        self.tint = tint
        self.plan = plan
        self.told = told
        self.row = row
        _shown = State(initialValue: Shown(items: items, context: context, timed: timed, folded: folded))
    }

    var body: some View {
        card
            .overlay(alignment: .top) {
                if let ghost {
                    // Over the whole card, rows the new order brings below the old ones fading in too.
                    rows(ghost, ghost: true)
                        .environment(\.standingsBoardGhost, true)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Color(.secondarySystemGroupedBackground))
                        .opacity(ghostOpacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in StandingsBoardCell.leading }
            .listRowInsets(EdgeInsets())
            .onChange(of: Update(items: items, context: context, folded: folded, held: touch.held)) { update() }
            .task(id: marks.nextExpiry) { await pruneMarks() }
            .task(id: tints.nextExpiry) { await pruneTints() }
    }

    /// The card, as tall as its rows but on the way to their height, the rows placed on it.
    private var card: some View {
        let _ = hold.note(shown.keys, fitted: height == nil || height == measured.height, exposure: exposure)
        return Color.clear
            .modifier(StandingsBoardHeightFrame(height: height))
            .overlay {
                StandingsBoardPlacement(footed: hold.footed) {
                    rows(shown, ghost: false)
                        .environment(\.standingsBoardMeasure, measured)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: { new in
                            resize(to: new)
                        }
                }
            }
            // The list sizes its row a frame after the card asks, and centres it meanwhile: on top, the
            // rows stay where they are while the card's edge moves. At the foot while the card shrinks
            // with its rows there: see `StandingsBoardHold`.
            .frame(maxHeight: .infinity, alignment: hold.sinking ? .bottom : .top)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { card in
                guard let screen = measured.screen else { return }
                let new = StandingsBoardExposure(card: card, screen: screen)
                if new != exposure { exposure = new }
            }
            .modifier(StandingsBoardRowWatch())
            .background { StandingsBoardList.Finder(measure: measured, touch: touch) }
    }

    private func rows(_ shown: Shown, ghost: Bool) -> some View {
        VStack(spacing: 0) {
            if reduceMotion {
                // A place on the card per row, whoever stands in it: the one an update brings fades in
                // once the one that was there has faded out, nothing sliding. Counted from the foot's
                // side when the rows sit there: see `StandingsBoardHold.base`.
                let base = ghost ? 0 : hold.base
                ForEach(shown.items.indices.map { $0 + base }, id: \.self) { place in
                    let item = shown.items[place - base]
                    ZStack {
                        line(item, marked: !ghost)
                            .id(Form(key: shown.key(of: item.id), folded: shown.folded.contains(item.id)))
                            .transition(Self.fadeThrough)
                    }
                    .modifier(StandingsBoardRowBack(first: place == base, tinted: !ghost && tints.contains(item.id)))
                }
            } else {
                let keys = shown.keys
                ForEach(Array(zip(keys, shown.items)), id: \.0) { key, item in
                    // A row that folds: one form fades out, then the other in, both at the row's top
                    // and within it as its height changes. Crossfaded, the name would show twice.
                    ZStack(alignment: .top) {
                        line(item, marked: !ghost)
                            .id(shown.folded.contains(item.id))
                            .transition(Self.fadeThrough)
                    }
                    .clipped()
                    .modifier(StandingsBoardArrival(arriving: !ghost && shown.arriving.contains(key)))
                    .modifier(
                        StandingsBoardRowBack(first: key == keys.first, tinted: !ghost && tints.contains(item.id))
                    )
                    // What the update brings into the row, such as the time of a row newly timed,
                    // travels with it, rather than waiting at its new place.
                    .geometryGroup()
                    // The row on its way to its new place passes over the others.
                    .zIndex(shown.moving.contains(item.id) ? 1 : 0)
                }
            }
        }
        .animation(shown.change.animation, value: shown.keys)
    }

    /// A row with its mark, in the card's margin left of its rank: on its first line once the columns
    /// stack. VoiceOver says it after the row.
    private func line(_ item: Item, marked: Bool) -> some View {
        let mark = marked ? marks.marks[item.id] : nil
        let stacked = dynamicTypeSize.isAccessibilitySize
        return row(item)
            // A rank or a gap that changes as its row slides rolls its digits on the way: crossfaded,
            // the new one waited at the row's new place while the old one travelled.
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .overlay(alignment: stacked ? .topLeading : .leading) {
                ZStack {
                    if let mark {
                        StandingsMoveMark(places: mark.places)
                            .transition(.opacity)
                    }
                }
                .frame(width: StandingsBoardCell.leading - 4)
                .padding(.leading, 1)
                .padding(.top, stacked ? StandingsBoardCell.vertical : 0)
                .animation(.easeInOut(duration: 0.2), value: mark?.places)
                .accessibilityHidden(true)
            }
            .accessibilityLabel { label in
                label
                if let mark { mark.spoken }
            }
    }

    /// Takes the rows as they are now and shows them in one transaction: at once when they are another
    /// subject's or only their content changed, in motion if the eye can follow, else fading into the
    /// new order. From the rows shown, which the reader's finger may have kept through several updates.
    private func update() {
        let old = shown.items.map(\.id)
        let new = items.map(\.id)
        var next = Shown(items: items, context: context, timed: timed, folded: folded)
        guard context == shown.context, !old.isEmpty else {
            marks = MoveMarks()
            tints = StandingsBoardTints()
            ghost = nil
            shown = next
            return
        }
        // Under the reader's finger, the rows as they are, until it lifts.
        guard !touch.held else { return }
        let planned = StandingsBoardPlan.followed(plan, from: old, to: new)
        if planned?.change == .still, new != old {
            // A jump, as another subject's rows: in place at once.
            marks = MoveMarks()
            tints = StandingsBoardTints()
            ghost = nil
            shown = next
            return
        }
        if let tint { tints.record(timed: timed, before: shown.timed, at: .now, for: tint) }
        next.arrivals = shown.arrivals
        // A row newly timed passes the rows still untimed, which gains no place; nor does passing a row
        // out of the race.
        let unmarked = timed.subtracting(shown.timed).union(folded).union(shown.folded)
        marks.record(
            StandingsMove(from: old.filter { !unmarked.contains($0) }, to: new.filter { !unmarked.contains($0) }),
            at: .now)
        guard new != old else {
            // Rows still sliding stay over the others, and rows arriving keep fading in.
            next.moving = shown.moving
            next.arriving = shown.arriving
            if next.folded != shown.folded, !reduceMotion {
                // A row that folds, in the slide's spring: the rows below rise as it does.
                withAnimation(Change.slide.animation) { shown = next }
            } else {
                shown = next
            }
            return
        }
        let move = StandingsMove(from: old, to: new)
        let arrivals = planned?.arrivals ?? move.arrivals(timed: timed)
        let fading = Set(arrivals)
        let slide = StandingsMove(from: old.filter { !fading.contains($0) }, to: new.filter { !fading.contains($0) })
        if StandingsBoardPlan.tells(planned, slide: slide, arrivals: arrivals.count) {
            told?(
                StandingsBoardTold(from: old, to: new, timed: timed.subtracting(shown.timed), planned: planned != nil))
            tell(next)
        } else if reduceMotion {
            next.change = .dissolve
            withAnimation(next.change.animation) { shown = next }
        } else {
            // A row that arrives from afar is another row to the board: it fades out of its place
            // and into its new one.
            for id in arrivals where !move.added.contains(id) { next.arrivals[id, default: 0] += 1 }
            next.arriving = Set(arrivals.map(next.key(of:)))
            next.moving = Set(slide.moved)
            next.change = .slide
            withAnimation(next.change.animation) { shown = next }
        }
    }

    /// The new order at once, under the order before, which fades: no row travels.
    private func tell(_ next: Shown) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            ghost = shown
            ghostOpacity = 1
            shown = next
        }
        Task {
            try? await Task.sleep(for: .milliseconds(40))
            withAnimation(.easeInOut(duration: 0.35)) {
                ghostOpacity = 0
            } completion: {
                if ghostOpacity == 0 { ghost = nil }
            }
        }
    }

    /// Takes the marks off once old.
    private func pruneMarks() async {
        guard let expiry = marks.nextExpiry else { return }
        try? await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        marks.prune(at: .now)
    }

    /// Takes the tints off once over.
    private func pruneTints() async {
        guard let expiry = tints.nextExpiry else { return }
        try? await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        tints.prune(at: .now)
    }

    /// The rows' height took a new value: in the update that moves the rows, so in the same frame as
    /// their slide, and in the same spring, the card's edge follows the last row's. One board's height
    /// at a time, though: see `StandingsBoardSprings`.
    private func resize(to new: CGFloat) {
        measured.height = new
        hold.sinking = false
        StandingsBoardList.adopt(measured.list)
        let motion = reduceMotion ? nil : Change.slide.animation
        let apply = { (springs: Bool) -> Bool in
            guard let old = height, old != measured.height else { return false }
            if springs { hold.springsUntil = .now + StandingsBoardSprings.settle }
            if hold.footed, measured.height < old {
                // The rows at the card's foot: the list scrolls back as much as it shrinks.
                hold.sinking = true
                StandingsBoardList.makeUp(
                    old - measured.height, of: measured.cell, over: springs ? StandingsBoardSprings.settle : 0)
            }
            withAnimation(springs ? motion : nil) { height = measured.height }
            return true
        }
        guard let old = height else {
            height = new
            return
        }
        if new < old {
            StandingsBoardSprings.shrinks(springs: motion != nil, apply)
        } else {
            StandingsBoardSprings.grows(springs: motion != nil, apply)
        }
    }

    /// A row's content giving way to another in its place: the one there fades out, then the other
    /// fades in, text never over text. Crossfaded, two names would show one through the other.
    private static var fadeThrough: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.12)),
            removal: .opacity.animation(.easeIn(duration: 0.12)))
    }

    private struct Update: Equatable {
        let items: [Item]
        let context: AnyHashable
        let folded: Set<String>
        let held: Bool
    }

    /// What a place on the card shows under Reduce Motion: a row, folded or not.
    private struct Form: Hashable {
        let key: String
        let folded: Bool
    }

    /// How an update plays.
    private enum Change {
        /// At once.
        case still
        /// Every row moved slides to its new place in one spring.
        case slide
        /// Under Reduce Motion, each place whose row changes fades from one to the other.
        case dissolve
        /// At once, under the order before, which fades.
        case told

        /// The rows' animation to their places.
        var animation: Animation? {
            switch self {
            case .still, .told: nil
            case .slide: .snappy(duration: StandingsBoardSlide.duration)
            case .dissolve: .easeInOut(duration: 0.3)
            }
        }
    }

    /// The rows as the board shows them after an update.
    private struct Shown {
        var items: [Item]
        var context: AnyHashable
        var timed: Set<String>
        var folded: Set<String>
        /// How many times each row arrived from afar: a row the board takes for another, so that it
        /// fades out of its place and into its new one rather than slide past every row between.
        var arrivals: [String: Int] = [:]
        /// The rows the last reorder moved, which pass over the others until the next.
        var moving: Set<String> = []
        /// The rows the update brought in at their place, by key, whose words fade in once the rows
        /// around them have made room.
        var arriving: Set<String> = []
        var change = Change.still

        /// The board's id of a row: its own, then the times it arrived from afar.
        func key(of id: String) -> String {
            arrivals[id].map { "\(id)#\($0)" } ?? id
        }

        var keys: [String] { items.map { key(of: $0.id) } }
    }
}

/// How a caller has a board play one update, by rules of its own, as `HeldPointStandings.Update` tells
/// it: from the rows `from`, by their ids, to `to`, the board's items after it. The board follows it
/// only from the rows it shows.
struct StandingsBoardPlan: Equatable {
    enum Change: Equatable {
        /// In place at once, as another subject's rows: a jump, as the race back in time.
        case still
        /// The rows moved slide to their places, each of `arrivals` fading into its own; under Reduce
        /// Motion, each place whose row changes fades from one to the other.
        case slide
        /// The card fades from its order before to the new one, nothing sliding.
        case told
    }

    let from: [String]
    let to: [String]
    let change: Change
    /// The rows that fade into their place rather than slide, new to the board by their ids.
    var arrivals: [String] = []

    /// `plan`, if the board follows it this time: if it starts from the rows `old` the board shows and
    /// ends at `new`. Else, as once the reader's finger lifts after updates it held back, the board plays
    /// the change by its own rules.
    static func followed(_ plan: StandingsBoardPlan?, from old: [String], to new: [String]) -> StandingsBoardPlan? {
        plan.flatMap { $0.from == old && $0.to == new ? $0 : nil }
    }

    /// Whether the card fades from one order to the other rather than sliding: as `planned` has it, the
    /// plan the board follows this time. Else, by the board's own rules: when `slide`, the rows that do
    /// not arrive, moves more than the eye follows, the rows that arrive from afar, `arrivals`, counted
    /// as moved.
    static func tells(_ planned: StandingsBoardPlan?, slide: StandingsMove, arrivals: Int) -> Bool {
        if let planned { return planned.change == .told }
        return slide.isToldInWords || slide.moved.count + arrivals > StandingsMove.mostMoved
    }
}

/// An update a board faded into rather than slid through, as it moved more than the eye follows: from
/// the rows it showed to the new ones, by their ids.
struct StandingsBoardTold: Equatable {
    let from: [String]
    let to: [String]
    /// The rows timed at the point in `to` that the board showed untimed, or not at all.
    let timed: Set<String>
    /// Whether the board played its caller's plan, rather than its own rules.
    let planned: Bool
}

/// The rows a board tints a moment, as those newly timed at a point held. Each from when the board plays
/// the update that times it, so that under the reader's finger the tint waits with the row's words.
nonisolated struct StandingsBoardTints: Equatable {
    /// When each row's tint ends, by its id.
    private(set) var until: [String: Date] = [:]

    var nextExpiry: Date? { until.values.min() }

    func contains(_ id: String) -> Bool { until[id] != nil }

    /// Tints the rows `timed` the rows shown before had not timed, `before`, for `duration` from `date`.
    mutating func record(timed: Set<String>, before: Set<String>, at date: Date, for duration: TimeInterval) {
        prune(at: date)
        for id in timed.subtracting(before) { until[id] = date + duration }
    }

    /// Takes off the tints over at `date`.
    mutating func prune(at date: Date) {
        until = until.filter { $0.value > date }
    }
}

/// A list row's room around a row of the board: its insets and least height, as measured on the list's
/// own rows under iOS 27, so that a board row is as tall as the row it replaces.
nonisolated enum StandingsBoardCell {
    static let leading: CGFloat = 20
    static let vertical: CGFloat = 14.83
    static let height: CGFloat = 44
}

/// How long a board's rows take to slide to their new places, in seconds: for a change that waits for
/// them, such as a row out of the race folding.
nonisolated enum StandingsBoardSlide {
    static let duration: TimeInterval = 0.35
}

extension EnvironmentValues {
    /// Whether a standings board draws the rows of its order before an update told in words, fading
    /// over the new one: copies of the rows, which stand for nothing.
    @Entry var standingsBoardGhost = false
    /// The board a row lies on, which knows the list it lies in (`StandingsBoardList`).
    @Entry var standingsBoardMeasure: StandingsBoardMeasure?
}

extension View {
    /// The room a list row gives its content, for a row of a standings board.
    func standingsBoardCell() -> some View {
        padding(.horizontal, StandingsBoardCell.leading)
            .padding(.vertical, StandingsBoardCell.vertical)
            .frame(maxWidth: .infinity, minHeight: StandingsBoardCell.height, alignment: .leading)
            .contentShape(.rect)
    }
}

/// A row of a standings board that opens something: grey while pressed, as a list row.
struct StandingsBoardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color(.systemGray4) : .clear)
    }
}

extension MoveMarks.Mark {
    /// "gains 2 places", "loses 1 place".
    var spoken: Text {
        places > 0 ? Text("gains \(places) places") : Text("loses \(-places) places")
    }
}

/// A row's ▲▼ mark: the places it gained or lost a moment ago.
private struct StandingsMoveMark: View {
    let places: Int

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: places > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .imageScale(.small)
            Text(abs(places), format: .number)
                .monospacedDigit()
        }
        .font(.caption2.bold())
        .foregroundStyle(places > 0 ? Color.green : Color.orange)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// A board row's background, tinted a moment once asked, and the line over it but the first's.
private struct StandingsBoardRowBack: ViewModifier {
    let first: Bool
    let tinted: Bool

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Color(.secondarySystemGroupedBackground)
                    Color.accentColor.opacity(tinted ? 0.12 : 0)
                }
                .animation(.easeInOut(duration: 0.3), value: tinted)
            }
            .overlay(alignment: .top) {
                Divider()
                    .padding(.leading, StandingsBoardCell.leading)
                    .opacity(first ? 0 : 1)
            }
    }
}

/// A row brought in at its place: its words fade in once the rows have made room for it, its place
/// open first, so that they never show over those of a row sliding past.
private struct StandingsBoardArrival: ViewModifier {
    let arriving: Bool
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(!arriving || visible ? 1 : 0)
            .onAppear {
                guard arriving else { return }
                withAnimation(.easeOut(duration: 0.2).delay(0.25)) { visible = true }
            }
    }
}
