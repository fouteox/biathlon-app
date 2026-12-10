#if DEBUG
    import SwiftUI
    import UIKit

    // The « Écran final »: `combinaison-e` and `-f` with the « Favori »'s pin, and the résumé of an
    // update told in words in four places that take none of the list's room. A glass line under the
    // navigation bar while fresh; the track card's line, in the room it keeps; the pin's second line;
    // the navigation bar's subtitle. And what they share: the résumé's line, and the list's scroll
    // view reached from inside the board, for a tap on the pin to bring the favourite's row whole.

    extension LabFinalDesign {
        /// An « Écran final » mockup's: the pin, and the résumé at `placement`.
        static func ecran(_ placement: Placement) -> LabFinalDesign {
            LabFinalDesign(keeper: .pin, placement: placement)
        }
    }

    // MARK: - The résumé's line

    /// The résumé on a line or two, tinted a few seconds, its arrows said in words to VoiceOver.
    struct LabSummaryLine: View {
        let summary: LabFavoriSummary
        var lines = 2
        var font = Font.footnote
        /// Its short form, for a line a third as wide or shared.
        var short = false

        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let fresh = context.date.timeIntervalSinceReferenceDate - summary.at < 4
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(fresh ? Color.accentColor : .secondary)
                    Text(verbatim: short ? summary.short : summary.text)
                        .lineLimit(lines)
                        .foregroundStyle(fresh ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(font)
                .animation(.easeInOut(duration: 0.3), value: fresh)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: summary.spoken))
        }
    }

    /// The « bandeau »: the résumé alone in glass under the navigation bar while fresh. It takes no
    /// room in the list and covers what lies under it a moment; a tap takes it away sooner.
    struct LabSummaryToast: View {
        let summary: LabFavoriSummary
        let dismiss: () -> Void

        var body: some View {
            Button(action: dismiss) {
                LabSummaryLine(summary: summary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityHint(Text(verbatim: "Touchez deux fois pour le masquer."))
        }
    }

    /// The résumé in the track card's line, in the room the card keeps for the race in a phrase.
    struct LabTrackNoticeLine: View {
        let notice: LabFavoriSummary

        var body: some View {
            LabSummaryLine(summary: notice, font: .caption)
        }
    }

    /// The navigation bar's subtitle, when there is one.
    struct LabSubtitle: ViewModifier {
        let text: String?

        func body(content: Content) -> some View {
            if let text {
                content.navigationSubtitle(Text(verbatim: text))
            } else {
                content
            }
        }
    }

    // MARK: - Scrolling to a point of the board

    /// The list's insets and height, as its scroll view reports them.
    nonisolated struct LabScrollRoom: Equatable, Sendable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var height: CGFloat = 874
    }

    /// The scroll view the board lies in. A list scrolls to a row's top, middle or bottom, whatever
    /// the anchor, and takes no `ScrollPosition`, as measured under iOS 27; the standings are one row,
    /// so a line inside it is reached through its scroll view, to the point.
    @MainActor final class LabScroller {
        weak var scrollView: UIScrollView?

        /// Scrolls by `delta` points of content, within the list's ends; false without a scroll view.
        func scroll(by delta: CGFloat, animated: Bool) -> Bool {
            guard let view = scrollView else { return false }
            let insets = view.adjustedContentInset
            let lowest = -insets.top
            let highest = max(lowest, view.contentSize.height + insets.bottom - view.bounds.height)
            let y = min(max(view.contentOffset.y + delta, lowest), highest)
            if LabShiftProbe.enabled {
                print(
                    "LABSCROLL from=\(Int(view.contentOffset.y)) by=\(Int(delta)) to=\(Int(y))"
                        + " range=\(Int(lowest))...\(Int(highest)) size=\(Int(view.contentSize.height))")
            }
            guard abs(y - view.contentOffset.y) > 0.5 else { return true }
            let target = CGPoint(x: view.contentOffset.x, y: y)
            guard animated else {
                view.setContentOffset(target, animated: false)
                return true
            }
            // The offset set at once and its change drawn: the list's update every second would stop
            // a scroll view's own animation on its way, the offset left between.
            UIView.animate(
                withDuration: 0.45, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                view.contentOffset = target
            }
            return true
        }
    }

    /// An empty view in the board's background that finds the scroll view holding it.
    struct LabScrollFinder: UIViewRepresentable {
        let scroller: LabScroller

        func makeUIView(context: Context) -> Finder {
            let view = Finder()
            view.isUserInteractionEnabled = false
            view.scroller = scroller
            return view
        }

        func updateUIView(_ view: Finder, context: Context) {
            view.scroller = scroller
            view.find()
        }

        final class Finder: UIView {
            weak var scroller: LabScroller?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                find()
            }

            func find() {
                var view = superview
                while let current = view, !(current is UIScrollView) { view = current.superview }
                if let scrollView = view as? UIScrollView { scroller?.scrollView = scrollView }
            }
        }
    }
#endif
