import SwiftUI
import UIKit

/// A board's rows' height as last measured, and the list's row and list it lies in, once found.
final class StandingsBoardMeasure {
    var height: CGFloat = 0
    weak var cell: UICollectionViewCell?
    weak var list: UICollectionView?

    /// The list's frame in its window: what of it shows, bars included.
    var screen: CGRect? {
        list.map { $0.convert($0.bounds, to: nil) }
    }
}

/// Where a board's rows sit on its card while it is taller than they are, waiting to shrink
/// (`StandingsBoardSprings`) or on its way, and how they keep still as it shrinks.
///
/// A list resizes its row at once, and with the reader at its foot, scrolls back as much: with the
/// card kept a moment taller than its rows, a blank row at its foot, then shrunk, every row on screen
/// came down as far as the card shrank. So the rows sit at the card's foot instead when its foot shows
/// or lies less than 50 points below the screen and its top lies 600 points or more above it, room
/// enough for any row gone: the rows above the one that left come down into its place, those below
/// stay, the room above the screen. Decided as the card stops fitting its rows, for as long: decided at
/// each pass from where the card lay, a reader scrolling its foot away during the wait sent every row
/// 50 points up at once.
///
/// As the card shrinks, the board scrolls the list back as much, in the pass where the list takes each
/// new height of its row (`StandingsBoardList.makeUp`), the card kept to its row's foot for the frame
/// the list takes to follow: nothing on screen moves. Under Reduce Motion, where the card shrinks at
/// once, the card's places, which a row fades into, are counted from its foot while the rows sit
/// there, those below the row gone keeping theirs: `base`.
final class StandingsBoardHold {
    /// The rows of the card, from its top.
    private var last: [String]?
    /// Whether the rows sit at the card's foot while it is taller than they are.
    private(set) var footed = false
    /// Under Reduce Motion, what the card's first place counts as: the rows gone from above while at
    /// the foot, the places below keeping theirs.
    private(set) var base = 0
    /// Whether the card shrinks with its rows at its foot, the list a frame behind: the card keeps to
    /// the foot of its row meanwhile.
    var sinking = false
    /// Until when the card's height springs.
    var springsUntil = Date.distantPast
    /// How much of the card lies off screen, as the scroll last left it. Kept here rather than in the
    /// board's state: the board would draw all its rows again at each step of a scroll, several times a
    /// second, for a place that counts only once the card stops fitting its rows, in the update that
    /// makes it so, which reads it then.
    var exposure = StandingsBoardExposure()

    /// The rows as an update leaves them, and whether the card fitted them, at its place on screen.
    func note(_ rows: [String], fitted: Bool) {
        if fitted, springsUntil <= .now {
            footed = exposure.below == 0 && exposure.above >= StandingsBoardExposure.most
        }
        guard rows != last else { return }
        if footed, let before = last?.count, rows.count < before {
            base += before - rows.count
        }
        last = rows
    }
}

/// Places a board's rows on its card, at its top or at its foot as `StandingsBoardHold` says.
struct StandingsBoardPlacement: Layout {
    let footed: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for rows in subviews {
            let size = rows.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let atFoot = footed && bounds.height - size.height > 0.5
            rows.place(
                at: CGPoint(x: bounds.minX, y: atFoot ? bounds.maxY - size.height : bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: size.height))
        }
    }
}

/// How much of a board's card lies off screen above and below, in steps of 50 points and up to 600.
struct StandingsBoardExposure: Equatable {
    /// Above the screen, while the card's foot shows or lies near it; 0 otherwise.
    var above: CGFloat = 0
    /// Below the screen; 600 when the foot lies farther or the card is off screen.
    var below: CGFloat = Self.most

    private static let step: CGFloat = 50
    static let most: CGFloat = 600

    init() {}

    /// For a card at `card` on screen, in the list's `screen`, both in the window.
    init(card: CGRect, screen: CGRect) {
        let below = card.maxY - screen.maxY
        guard below < Self.most, card.maxY > screen.minY else { return }
        self.below = max(0, (below / Self.step).rounded(.down) * Self.step)
        above = min(Self.most, (max(0, screen.minY - card.minY) / Self.step).rounded(.down) * Self.step)
    }
}

/// The boards' heights, one at a time, and never while the list animates a section or a row coming in
/// or going. Two rows of a list resizing in the same update send it to its top for that frame,
/// wherever the reader had scrolled it. So a board springs only while no other does: one that shrinks
/// waits for the other's spring to be over, its card a moment taller than its rows; one that grows
/// takes its height at once instead, the frame after the update, its rows sliding into the room. Under
/// Reduce Motion, where nothing springs, one that grows still waits for the frame after.
///
/// The list's own updates count every row on screen at an estimate before measuring it again: a board,
/// far taller than the screen, then leaves the content shorter than the screen, and the list sets
/// itself at its top until the rows are measured, most often in the same pass, before anything is
/// drawn. The resizes asked while the list animates a section coming in, though, come together in one
/// update once that animation is over, and the list set itself at its top for a frame in 5 runs of 24.
/// So a board's height waits for that animation to be over, its card a moment taller or shorter than
/// its rows. Under Reduce Motion, a board that grows in an update where another shrinks waits three
/// frames more: when both took their heights in the same pass, the list showed its top for a frame.
enum StandingsBoardSprings {
    /// About how long the board's spring moves a height.
    static let settle: TimeInterval = 0.6
    /// About how long the list animates a section or a row coming in or going: 27 or 28 frames.
    private static let sectionSettle: TimeInterval = 0.5
    /// How long a board that grows waits for one that shrinks in the same update: three frames.
    private static let afterShrink: TimeInterval = 0.05
    /// Until when a board's height springs.
    private static var busy = Date.distantPast
    /// Until when the list animates a section or a row coming in or going.
    private static var sectioning = Date.distantPast
    private static var shrank = false
    /// Whether a board of the update shrinks at once, which one that grows waits for.
    private static var shrankAtOnce = false
    private static var growing: [(springs: Bool, apply: (Bool) -> Bool)] = []
    private static var waiting = false

    /// A board shrinks: `apply(springs)` sets its height, and says whether it changed. Once the update
    /// is over, which may bring a section in.
    static func shrinks(springs: Bool, _ apply: @escaping (Bool) -> Bool) {
        shrank = true
        if !springs { shrankAtOnce = true }
        endOfUpdate()
        DispatchQueue.main.async {
            notesSections()
            if springs { springWhenFree(apply) } else { once(after: sectioning) { _ = apply(false) } }
        }
    }

    /// A board grows: once the update is over, it springs if nothing else changed or springs, and
    /// takes its height at once otherwise.
    static func grows(springs: Bool, _ apply: @escaping (Bool) -> Bool) {
        growing.append((springs, apply))
        endOfUpdate()
    }

    /// Once an update is over: whether it brought a section or a row of the list in or took one out,
    /// which the list then animates.
    private static func notesSections() {
        guard StandingsBoardList.reshaped() else { return }
        sectioning = .now + sectionSettle
    }

    private static func springWhenFree(_ apply: @escaping (Bool) -> Bool) {
        once(after: max(busy, sectioning)) {
            // Another board may have sprung meanwhile.
            guard busy <= .now else { return springWhenFree(apply) }
            if apply(true) { busy = .now + settle }
        }
    }

    private static func endOfUpdate() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.async {
            notesSections()
            once(after: sectioning) {
                let alone = !shrank && growing.count == 1 && busy <= .now
                let grown = growing
                let waits = shrankAtOnce && !grown.isEmpty
                shrank = false
                shrankAtOnce = false
                growing = []
                waiting = false
                let grow = {
                    for board in grown {
                        let springs = alone && board.springs
                        if board.apply(springs), springs { busy = .now + settle }
                    }
                }
                if waits { once(after: .now + afterShrink, grow) } else { grow() }
            }
        }
    }

    /// `action` now if `date` is past, else then, or later should the list bring another section in
    /// meanwhile.
    private static func once(after date: Date, _ action: @escaping () -> Void) {
        let wait = date.timeIntervalSinceNow
        guard wait > 0 else { return action() }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            once(after: max(date, sectioning), action)
        }
    }
}

/// The board's height as a frame SwiftUI lays out again at each step of its animation, the value
/// interpolated: an animated `frame` is laid out once, at its end, and the list would resize its row at
/// once. Retargeted in flight, it keeps its velocity as the rows' slide does.
struct StandingsBoardHeightFrame: ViewModifier, Animatable {
    var height: CGFloat?

    var animatableData: CGFloat {
        get { height ?? 0 }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(height: height)
    }
}

/// The board's row of the list, its size watched. Its height changes at each frame of the spring, and
/// now and then, from one of those frames to the next, the list set itself at its top, for a frame or
/// for good, wherever the reader had scrolled it: in 15 runs of 28 without the watch, in none of 48
/// with it. What is watched goes nowhere; the watch is what counts, likely as it has the row sized in
/// the pass that lays it out.
struct StandingsBoardRowWatch: ViewModifier {
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: { _ in
        }
    }
}
