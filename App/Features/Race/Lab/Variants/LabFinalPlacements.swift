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

    /// The navigation bar's subtitle, when there is one: of its forms, the longest the bar has room for.
    /// The bar cuts a subtitle too long at its end, an age to « il y… », an arrow to « ▼… »: a shorter
    /// form says less, never something cut. Set in the bar's subtitle placement, in the font and colour
    /// of the system's subtitle, the same to the pixel at the large size, and no larger than it at the
    /// extra extra large size: under iOS 27.2 the system's own, from its second change on, grows past
    /// that size with the caption, 18 points and up to 43, and the bar cuts it.
    struct LabSubtitle: ViewModifier {
        /// Longest first, each saying less than the one before; the last, cut by the bar should it
        /// still not fit.
        let forms: [String]?
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @State private var width: CGFloat = 0

        func body(content: Content) -> some View {
            content
                .toolbar {
                    if let forms {
                        ToolbarItem(placement: .subtitle) {
                            Text(verbatim: fitting(forms))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .dynamicTypeSize(...LabSubtitleRoom.largest)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: { width in
                    self.width = width
                }
        }

        private func fitting(_ forms: [String]) -> String {
            let room = LabSubtitleRoom.room(width: width, size: dynamicTypeSize, buttons: LiveLabLaunch.pushed)
            return forms.first { LabSubtitleRoom.width(of: $0, size: dynamicTypeSize) <= room } ?? forms.last ?? ""
        }
    }

    /// The room the navigation bar leaves its subtitle, as measured under iOS 27.2 at 375, 402 and 440
    /// points wide, from the medium text size to the largest: the bar's margins, 16 points, 20 on the
    /// widest screens; then pushed, as the app pushes the race screen, the back button, 44 points and 12
    /// before the subtitle, and at the other end the Live Activity toggle, 4 points inside the margin,
    /// 36 points wide up to the large size, 39 at the extra large, 43 past it, and 16 before the
    /// subtitle. Centred, the subtitle has as much room on each side; once it doesn't fit, the bar sets
    /// it and the title against the back button, with the same room. So 231 points on the narrowest
    /// iPhones, 375 wide, and 224 past the extra large size; 258 and 251 at 402; 288 and 281 at 440.
    enum LabSubtitleRoom {
        /// The size past which the system's subtitle grows no more: 16 points, the caption's there.
        static let largest = DynamicTypeSize.xxLarge

        static func room(width: CGFloat, size: DynamicTypeSize, buttons: Bool) -> CGFloat {
            let margin: CGFloat = width > 402 ? 20 : 16
            guard buttons else { return width - 2 * margin }
            let toggle: CGFloat = size <= .large ? 36 : size == .xLarge ? 39 : 43
            return width - 2 * margin - (44 + 12) - (4 + toggle + 16)
        }

        /// `text`'s width in the subtitle's font, the caption's, 12 points at the large size.
        static func width(of text: String, size: DynamicTypeSize) -> CGFloat {
            let category = UIContentSizeCategory(min(size, largest))
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
            return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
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
