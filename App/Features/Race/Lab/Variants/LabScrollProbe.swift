#if DEBUG
    import ObjectiveC
    import SwiftUI
    import UIKit

    /// `--lab-scroll-probe`: the list a board lies in, as UIKit sees it, frame by frame, in race
    /// seconds and frames of the display:
    /// - `XS t=<s> f=<frame> y=<offset> h=<content height> top=<inset> board=<card's top on screen>`
    ///   each frame the offset, the content's height or the standings' card as drawn moved;
    /// - `XSET t= f= offset|bounds from=<y> to=<y>`, the list's shape and who asked, whenever something
    ///   sets the offset more than 250 points away while the reader's finger is off;
    /// - `XCALL t= f= <method> <argument>` when the list inserts, deletes or reloads sections or rows;
    /// - `XFIT t= f= <section>.<row> given=<height> answer=<height>` when the list asks a row its height
    ///   and gets another than it gave;
    /// - `XBOARD t= f= <old> → <new> springs=` when a board's card takes a new height.
    ///
    /// `--lab-scroll-to <points>` scrolls the list there at launch, for a run measured away from its
    /// ends.
    @MainActor final class LabScrollProbe {
        static let enabled = ProcessInfo.processInfo.arguments.contains("--lab-scroll-probe")
        static let shared = LabScrollProbe()

        private weak var scrollView: UIScrollView?
        private var link: CADisplayLink?
        private var frame = 0
        private var last: (y: CGFloat, height: CGFloat, board: CGFloat)?
        private var fitting = false

        /// The frames counted since the probe began.
        static var frame: Int { shared.frame }

        func watch(_ scrollView: UIScrollView) {
            guard self.scrollView !== scrollView else { return }
            self.scrollView = scrollView
            Self.swizzle()
            let link = CADisplayLink(target: Tick(probe: self), selector: #selector(Tick.tick))
            link.add(to: .main, forMode: .common)
            self.link = link
            if let target = labLaunchArgument(after: "--lab-scroll-to").flatMap(Double.init) {
                Task { @MainActor in
                    for wait in [900, 1300] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        scrollView.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                    }
                }
            }
        }

        /// A board's card takes a new height.
        static func board(from old: CGFloat?, to new: CGFloat, springs: Bool) {
            guard enabled else { return }
            print(
                "XBOARD t=\(shared.seconds) f=\(shared.frame) \(old.map { String(format: "%.1f", $0) } ?? "nil")"
                    + " → \(String(format: "%.1f", new)) springs=\(springs)")
        }

        private var seconds: Int { Int(LabShiftProbe.shared.raceSeconds()) }

        fileprivate func tick() {
            frame += 1
            guard let view = scrollView else { return }
            if frame > 30 { watchFitting() }
            let y = view.contentOffset.y
            let height = view.contentSize.height
            // The standings' card on screen: the tallest cell's top as drawn, under the list's top edge.
            let board = (view as? UICollectionView)?.visibleCells.max { $0.bounds.height < $1.bounds.height }
            let drawn = board.map { ($0.layer.presentation() ?? $0.layer).frame.minY - y } ?? .nan
            if let last, abs(last.y - y) < 0.05, abs(last.height - height) < 0.05, abs(last.board - drawn) < 0.05 {
                return
            }
            last = (y, height, drawn)
            print(
                "XS t=\(seconds) f=\(frame) y=\(String(format: "%.1f", y)) h=\(String(format: "%.1f", height))"
                    + " top=\(String(format: "%.1f", view.adjustedContentInset.top)) board=\(String(format: "%.1f", drawn))"
            )
        }

        fileprivate func willSet(_ view: UIScrollView, from old: CGFloat, to new: CGFloat, by setter: String) {
            guard view === scrollView, abs(new - old) > 250, !view.isTracking, !view.isDecelerating else { return }
            var shape = ""
            if let list = view as? UICollectionView {
                let items = (0..<list.numberOfSections).map { "\(list.numberOfItems(inSection: $0))" }
                let visible = list.indexPathsForVisibleItems.sorted().map { "\($0.section).\($0.item)" }
                shape =
                    " size=\(String(format: "%.1f", view.contentSize.height))"
                    + " layout=\(String(format: "%.1f", list.collectionViewLayout.collectionViewContentSize.height))"
                    + " items=\(items.joined(separator: ",")) visible=\(visible.joined(separator: ","))"
            }
            print(
                "XSET t=\(seconds) f=\(frame) \(setter) from=\(String(format: "%.1f", old))"
                    + " to=\(String(format: "%.1f", new))" + shape)
            for line in Thread.callStackSymbols.dropFirst(4).prefix(14) { print("XSTACK " + line) }
        }

        /// Logs the list's rows' answers when asked their height, once its cells' class is known.
        private func watchFitting() {
            guard !fitting, let list = scrollView as? UICollectionView, let cell = list.visibleCells.first,
                let type = object_getClass(cell)
            else { return }
            fitting = true
            let selector = #selector(UICollectionViewCell.preferredLayoutAttributesFitting(_:))
            guard let method = class_getInstanceMethod(type, selector) else { return }
            typealias Call = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject
            let call = unsafeBitCast(method_getImplementation(method), to: Call.self)
            let block: @convention(block) (AnyObject, AnyObject) -> AnyObject = { cell, attributes in
                let result = call(cell, selector, attributes)
                nonisolated(unsafe) let pair = (attributes, result)
                MainActor.assumeIsolated {
                    guard let given = pair.0 as? UICollectionViewLayoutAttributes,
                        let answer = pair.1 as? UICollectionViewLayoutAttributes,
                        abs(given.size.height - answer.size.height) > 0.5
                    else { return }
                    print(
                        "XFIT t=\(LabScrollProbe.shared.seconds) f=\(LabScrollProbe.shared.frame) \(given.indexPath.section).\(given.indexPath.item)"
                            + " given=\(String(format: "%.1f", given.size.height))"
                            + " answer=\(String(format: "%.1f", answer.size.height))")
                }
                return result
            }
            class_replaceMethod(type, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
        }

        private static var swizzled = false

        private static func swizzle() {
            guard !swizzled else { return }
            swizzled = true
            exchange(
                #selector(setter: UIScrollView.contentOffset), #selector(UIScrollView.labProbeSetContentOffset(_:)))
            exchange(#selector(setter: UIScrollView.bounds), #selector(UIScrollView.labProbeSetBounds(_:)))
            for name in [
                "insertSections:", "deleteSections:", "reloadSections:", "insertItemsAtIndexPaths:",
                "deleteItemsAtIndexPaths:", "reloadItemsAtIndexPaths:", "reconfigureItemsAtIndexPaths:", "reloadData",
            ] {
                logCalls(NSSelectorFromString(name))
            }
        }

        /// Swaps two of `UIScrollView`'s methods, adding the original to it first if it inherits it.
        private static func exchange(_ original: Selector, _ replacement: Selector) {
            let type: AnyClass = UIScrollView.self
            guard let old = class_getInstanceMethod(type, original),
                let new = class_getInstanceMethod(type, replacement)
            else { return }
            if class_addMethod(type, original, method_getImplementation(new), method_getTypeEncoding(new)) {
                class_replaceMethod(type, replacement, method_getImplementation(old), method_getTypeEncoding(old))
            } else {
                method_exchangeImplementations(old, new)
            }
        }

        /// Logs each call of `selector`, of no argument or one, on the list probed, then calls through.
        private static func logCalls(_ selector: Selector) {
            guard let method = class_getInstanceMethod(UICollectionView.self, selector) else { return }
            let original = method_getImplementation(method)
            let name = NSStringFromSelector(selector)
            if name.hasSuffix(":") {
                typealias Call = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
                let call = unsafeBitCast(original, to: Call.self)
                let block: @convention(block) (AnyObject, AnyObject?) -> Void = { list, argument in
                    nonisolated(unsafe) let pair = (list, argument)
                    MainActor.assumeIsolated { note(pair.0, name, pair.1.map { String(describing: $0) } ?? "nil") }
                    call(list, selector, argument)
                }
                method_setImplementation(method, imp_implementationWithBlock(block))
            } else {
                typealias Call = @convention(c) (AnyObject, Selector) -> Void
                let call = unsafeBitCast(original, to: Call.self)
                let block: @convention(block) (AnyObject) -> Void = { list in
                    nonisolated(unsafe) let object = list
                    MainActor.assumeIsolated { note(object, name, "") }
                    call(list, selector)
                }
                method_setImplementation(method, imp_implementationWithBlock(block))
            }
        }

        private static func note(_ list: AnyObject, _ name: String, _ argument: String) {
            guard list === shared.scrollView else { return }
            print(
                "XCALL t=\(shared.seconds) f=\(shared.frame) \(name) \(argument.replacingOccurrences(of: "\n", with: " "))"
            )
        }

        fileprivate static func report(_ view: UIScrollView, to y: CGFloat, by setter: String) {
            shared.willSet(view, from: view.contentOffset.y, to: y, by: setter)
        }

        private final class Tick: NSObject {
            weak var probe: LabScrollProbe?

            init(probe: LabScrollProbe) {
                self.probe = probe
            }

            @objc func tick() {
                MainActor.assumeIsolated { probe?.tick() }
            }
        }
    }

    extension UIScrollView {
        @objc fileprivate func labProbeSetContentOffset(_ offset: CGPoint) {
            LabScrollProbe.report(self, to: offset.y, by: "offset")
            labProbeSetContentOffset(offset)
        }

        @objc fileprivate func labProbeSetBounds(_ bounds: CGRect) {
            LabScrollProbe.report(self, to: bounds.origin.y, by: "bounds")
            labProbeSetBounds(bounds)
        }
    }

    /// With `--lab-scroll-probe`, the probe's finder behind the view; nothing otherwise.
    struct LabScrollProbeHook: ViewModifier {
        func body(content: Content) -> some View {
            if LabScrollProbe.enabled {
                content.background { LabScrollProbeFinder() }
            } else {
                content
            }
        }
    }

    /// An empty view in a board's background that hands the scroll view holding it to the probe.
    private struct LabScrollProbeFinder: UIViewRepresentable {
        func makeUIView(context: Context) -> Finder {
            let view = Finder()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: Finder, context: Context) {}

        final class Finder: UIView {
            override func didMoveToWindow() {
                super.didMoveToWindow()
                var view = superview
                while let current = view, !(current is UIScrollView) { view = current.superview }
                if let scrollView = view as? UIScrollView { LabScrollProbe.shared.watch(scrollView) }
            }
        }
    }
#endif
