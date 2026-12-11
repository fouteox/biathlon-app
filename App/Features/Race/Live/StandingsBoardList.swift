import SwiftUI
import UIKit

/// The list a standings board lies in, as UIKit holds it: where it shows on screen, how many sections
/// and rows it has, which SwiftUI doesn't tell, its scroll, which the board moves back as much as its
/// card shrinks so that nothing on screen moves (`StandingsBoardHold`), and the reader's finger on it.
///
/// This leans on what no API promises: that SwiftUI draws a `List` with a `UICollectionView`, each of
/// its rows in a `UICollectionViewCell` that holds the row's views, as it does from iOS 16 to iOS 27.
/// A view behind the board walks up its superviews to find both. Should an iOS draw lists otherwise,
/// nothing is found and nothing here acts: the board's card then springs to its new height in plain
/// SwiftUI, its rows at its top, the rows below one that leaves may slide up as the list follows, and
/// the board plays each update as it comes, even under the reader's finger.
@MainActor enum StandingsBoardList {
    private static weak var list: UICollectionView?
    /// The rows of each section when last asked.
    private static var shape: [Int] = []

    /// Takes `found` as the list the boards lie in, as the last board to change does: a race open in a
    /// sheet over the same race leaves two.
    static func adopt(_ found: UICollectionView?) {
        guard let found, found !== list else { return }
        list = found
        shape = []
        sizes = nil
    }

    /// Whether the list's sections or their rows changed since last asked.
    static func reshaped() -> Bool {
        guard let list else { return false }
        let now = (0..<list.numberOfSections).map(list.numberOfItems(inSection:))
        defer { shape = now }
        return !shape.isEmpty && now != shape
    }

    /// What a board's card gives up that the list has yet to make up, the board's row, its height as
    /// the list last laid it out, and until when.
    private static var owed: CGFloat = 0
    private static weak var owing: UICollectionViewCell?
    private static var owingHeight: CGFloat = 0
    private static var owedUntil = Date.distantPast
    private static var sizes: NSKeyValueObservation?

    /// A board's card shrinks by `amount`, at once or in a spring `duration` long, the room it gives up
    /// above the screen: as the list takes each new height of the board's `cell`, a frame after the
    /// card's, it scrolls back as much, in the same pass, nothing on screen moving.
    static func makeUp(_ amount: CGFloat, of cell: UICollectionViewCell?, over duration: TimeInterval) {
        guard let list, let cell, let height = laidOut(cell), amount > 0 else { return }
        owed = amount
        owing = cell
        owingHeight = height
        owedUntil = .now + duration + 0.25
        guard sizes == nil else { return }
        // Set as the list lays out its rows, before it draws them.
        sizes = list.observe(\.contentSize, options: [.old, .new]) { _, change in
            guard change.oldValue != change.newValue else { return }
            MainActor.assumeIsolated { StandingsBoardList.sized() }
        }
    }

    /// `cell`'s height as the list lays it out.
    private static func laidOut(_ cell: UICollectionViewCell) -> CGFloat? {
        guard let list, let path = list.indexPath(for: cell) else { return nil }
        return list.layoutAttributesForItem(at: path)?.size.height
    }

    /// The list's content took a new height: what the board's row gave up of what it owes, made up.
    private static func sized() {
        guard owed > 0, let list, let cell = owing, let height = laidOut(cell) else { return }
        guard Date.now < owedUntil else {
            owed = 0
            return
        }
        let step = min(owed, owingHeight - height)
        owingHeight = height
        guard step > 0 else { return }
        owed -= step
        let target = CGPoint(
            x: list.contentOffset.x, y: max(-list.adjustedContentInset.top, list.contentOffset.y - step))
        if list.isTracking || list.isDecelerating {
            list.contentOffset = target
        } else {
            // Which also stops the scroll back the list starts at its foot as its content shrinks at
            // once: on top of what is made up here, it took the rows down 13 points.
            list.setContentOffset(target, animated: false)
        }
    }

    /// Scrolls `list` by `delta` points of its content, within its ends: for a row inside a board,
    /// which a scroll to the board's id reaches only by its top, middle or bottom. The list the row lies
    /// in, not the one the last board to change lies in: a race open in a sheet over another leaves two.
    /// In a spring unless not `animated`, the offset set at once and its change drawn: the list's update
    /// every second would stop a scroll view's own animation on its way, the offset left between.
    /// Whether there was a list to scroll.
    static func scroll(_ list: UICollectionView?, by delta: CGFloat, animated: Bool) -> Bool {
        guard let list else { return false }
        let insets = list.adjustedContentInset
        let lowest = -insets.top
        let highest = max(lowest, list.contentSize.height + insets.bottom - list.bounds.height)
        let y = min(max(list.contentOffset.y + delta, lowest), highest)
        guard abs(y - list.contentOffset.y) > 0.5 else { return true }
        let target = CGPoint(x: list.contentOffset.x, y: y)
        guard animated else {
            list.setContentOffset(target, animated: false)
            return true
        }
        UIView.animate(
            withDuration: 0.45, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            list.contentOffset = target
        }
        return true
    }

    /// An empty view behind a board that finds the list holding it and the board's row of it, and
    /// follows the reader's finger on the list.
    struct Finder: UIViewRepresentable {
        let measure: StandingsBoardMeasure
        let touch: StandingsBoardTouch

        func makeUIView(context: Context) -> FinderView {
            let view = FinderView()
            view.isUserInteractionEnabled = false
            view.measure = measure
            view.touch = touch
            return view
        }

        func updateUIView(_ view: FinderView, context: Context) {
            view.measure = measure
            view.touch = touch
        }

        final class FinderView: UIView {
            weak var measure: StandingsBoardMeasure?
            weak var touch: StandingsBoardTouch?
            /// The list whose pan the view follows.
            private weak var watched: UICollectionView?
            private var release: Task<Void, Never>?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                watched?.panGestureRecognizer.removeTarget(self, action: #selector(panned))
                watched = nil
                guard window != nil else {
                    release?.cancel()
                    if touch?.held == true { touch?.held = false }
                    return
                }
                var view = superview
                var cell: UICollectionViewCell?
                while let current = view, !(current is UICollectionView) {
                    cell = cell ?? current as? UICollectionViewCell
                    view = current.superview
                }
                if let cell { measure?.cell = cell }
                guard let found = view as? UICollectionView else { return }
                measure?.list = found
                StandingsBoardList.adopt(found)
                found.panGestureRecognizer.addTarget(self, action: #selector(panned))
                watched = found
            }

            /// The finger on the list, and once it lifts, the list still gliding from it.
            @objc private func panned(_ pan: UIPanGestureRecognizer) {
                switch pan.state {
                case .began, .changed:
                    release?.cancel()
                    if touch?.held == false { touch?.held = true }
                case .ended, .cancelled, .failed:
                    release?.cancel()
                    release = Task { [weak self] in
                        while !Task.isCancelled, self?.watched?.isDecelerating == true {
                            try? await Task.sleep(for: .milliseconds(100))
                        }
                        guard !Task.isCancelled, self?.watched?.isTracking != true else { return }
                        self?.touch?.held = false
                    }
                default:
                    break
                }
            }
        }
    }
}

/// Whether the reader's finger is on a board's list, or the list still glides from it, as the list's
/// own pan tells: under iOS 27.2, `onScrollPhaseChange` reported a `List` idle throughout its scrolls.
@Observable final class StandingsBoardTouch {
    fileprivate(set) var held = false
}
