#if DEBUG
    import SwiftUI
    import UIKit

    // The navigation bar's subtitle, drawn by the app in the bar's subtitle placement rather than set
    // with `navigationSubtitle`. Under iOS 27.2 the bar's own subtitle, once set to a text of the same
    // length as the one it shows, in UTF-16 units, takes the caption's full size: 18 points at the extra
    // extra extra large size, 22 to 43 at the accessibility sizes, where the bar keeps it to 16, so the
    // bar cuts it and lifts the title out of sight; 11 points rather than 12 below the large size. A
    // `Text` or a `String`, a font of its own, an identity forced, the title's display mode: nothing
    // changes it, and UIKit's `navigationItem.subtitle` does the same. A change of length never
    // triggers it, but a live résumé changes a digit or two most of the time.
    //
    // `--lab-subtitle-system` sets the system's subtitle instead, to see it on the same build;
    // `--lab-subtitle-probe` prints the bar's labels and the subtitle's room at each change.

    /// The navigation bar's subtitle, when there is one: of its forms, the longest the bar has room for,
    /// in the font, colour and sizes of the system's own, measured rather than supposed: no width of a
    /// margin, a button or a toggle is written here. A shorter form says less, never something cut: the
    /// bar would cut an age to « il y… », an arrow to « ▼… ». The title stays centred while it fits so,
    /// whatever the subtitle says. VoiceOver reads `spoken`, else the longest form; at the
    /// accessibility sizes a long press shows the longest form large.
    struct LabBarSubtitle: ViewModifier {
        /// Longest first, each saying less than the one before; the last, cut should it still not fit.
        let forms: [String]?
        var spoken: String?
        /// What lays the bar out around the subtitle, its title and its buttons: the room is measured
        /// again when it changes, and kept for it.
        var layout: AnyHashable = 0

        static let system = ProcessInfo.processInfo.arguments.contains("--lab-subtitle-system")

        func body(content: Content) -> some View {
            if Self.system {
                content
                    .navigationSubtitle(Text(verbatim: forms?.first ?? ""))
                    .task { await LabSubtitleProbe.run() }
            } else {
                content
                    .toolbar {
                        if let forms, let longest = forms.first {
                            ToolbarItem(placement: .subtitle) {
                                LabBarSubtitleLine(forms: forms, spoken: spoken ?? longest, layout: layout)
                            }
                        }
                    }
                    .task { await LabSubtitleProbe.run() }
            }
        }
    }

    /// The subtitle's font, for `--lab-measure`'s widths: no room is supposed any more, the subtitle
    /// measures the one it has.
    enum LabSubtitleRoom {
        /// `text`'s width in the subtitle's font at `size`, the caption's, 12 points at the large size.
        static func width(of text: String, size: DynamicTypeSize) -> CGFloat {
            let category = UIContentSizeCategory(min(max(size, .large), .xxLarge))
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
            return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        }
    }

    /// The subtitle in the room the bar gives it. Given all it has, the bar lays a subtitle out from its
    /// leading buttons to its trailing ones; one wider than the room centred on the bar's middle, it sets
    /// against the back button with the title, as it does its own. So the subtitle measures that room,
    /// unseen, then asks for no more than the centred room: the bar centres it with the title. When the
    /// title itself doesn't fit centred, the bar sets both against the back button all the same, and the
    /// subtitle then takes the whole room, as the system's would. The room, and where the bar set the
    /// title, are kept for the session by the bar's width, the text size and `layout`, and measured
    /// again when one changes.
    ///
    /// The bar lays the subtitle out several times before it rests, more so in a push or when the text
    /// size changes, and the bar's buttons and the subtitle's environment don't change in the same pass.
    /// So a place counts once the subtitle has stayed put for 150 milliseconds, but for the first room,
    /// taken at once when it lies around the bar's middle: the title is set against the back button for
    /// a frame rather than for that moment. Where the bar set the title is read once, after each
    /// measure.
    struct LabBarSubtitleLine: View {
        let forms: [String]
        let spoken: String
        let layout: AnyHashable
        /// The navigation bar's extent across the window.
        @State private var bar: ClosedRange<CGFloat>?
        /// Where the bar sets the subtitle across the window, as it lays it out, and whether it was
        /// measuring then.
        @State private var span: Span?
        /// The room between the bar's buttons, once measured.
        @State private var band: ClosedRange<CGFloat>?
        /// Whether the bar set the subtitle, and the title, against the back button.
        @State private var leading = false
        /// Whether `leading` has been read since the room was measured.
        @State private var read = false
        /// Whether a room has been measured here before, to take the next one only once still.
        @State private var measuredBefore = false
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        struct Span: Equatable {
            let range: ClosedRange<CGFloat>
            let measuring: Bool
        }

        /// The subtitle's width until the bar is found: enough for the bar to keep the subtitle's line
        /// under the title rather than move the title up once measured.
        private static let placeholder: CGFloat = 1

        var body: some View {
            let width = room
            let measuring = width == nil && bar != nil
            ViewThatFits(in: .horizontal) {
                ForEach(forms.indices, id: \.self) { index in
                    Text(verbatim: forms[index])
                        .modifier(LabSubtitleFormProbe(form: forms[index]))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            // The system's sizes: the caption's from the large size to the extra extra large.
            .dynamicTypeSize(.large ... .xxLarge)
            .accessibilityLabel(Text(verbatim: spoken))
            .accessibilityShowsLargeContentViewer {
                Text(verbatim: forms[0])
            }
            // While measured, all the room the bar gives: the bar gives an item no more than it asks for,
            // and one that asks for more, all it has.
            .frame(width: width ?? (measuring ? nil : Self.placeholder), alignment: leading ? .leading : .center)
            .frame(idealWidth: measuring ? 10_000 : nil, maxWidth: measuring ? .infinity : nil)
            .opacity(width == nil ? 0 : 1)
            .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                let frame = proxy.frame(in: .global)
                return frame.minX...frame.maxX
            } action: { range in
                span = Span(range: range, measuring: measuring)
                if band == nil, !measuredBefore { settle(still: false) }
            }
            .background {
                LabBarFinder { bar = $0 }
            }
            .task(id: span) {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                settle(still: true)
            }
            .onChange(of: key, initial: true) {
                let kept = bar.flatMap { LabBarRoom.kept(in: $0, for: key) }
                band = kept?.band
                leading = kept?.leading ?? false
                read = kept != nil
            }
            .onChange(of: width) {
                guard LabSubtitleProbe.enabled, let width else { return }
                print("SUBTITLE room=\(LabSubtitleProbe.format(width)) leading=\(leading)")
            }
        }

        private var key: LabBarRoom.Key {
            let width = bar.map { $0.upperBound - $0.lowerBound } ?? 0
            return LabBarRoom.Key(width: width.rounded(), size: dynamicTypeSize, layout: layout)
        }

        /// The subtitle's width once the room is known: as much on each side of the bar's middle, a point
        /// less for the bar's rounding, at least a point for the bar to place it; the whole room when the
        /// bar sets the title against the back button.
        private var room: CGFloat? {
            guard let band, let bar else { return nil }
            if leading { return (band.upperBound - band.lowerBound).rounded(.down) }
            let middle = (bar.lowerBound + bar.upperBound) / 2
            let half = min(middle - band.lowerBound, band.upperBound - middle)
            return max(1, (2 * half).rounded(.down) - 1)
        }

        /// Where the bar has set the subtitle: the room while measured, else, once, whether it set it,
        /// and the title, against the back button.
        private func settle(still: Bool) {
            guard let span, let bar else { return }
            let range = span.range
            let middle = (bar.lowerBound + bar.upperBound) / 2
            if band == nil {
                let inside = range.lowerBound >= bar.lowerBound - 1 && range.upperBound <= bar.upperBound + 1
                let around = range.lowerBound < middle - 1 && range.upperBound > middle + 1
                // Not the placeholder, which a push shows a little wider for a while before the bar
                // lays the subtitle out again.
                let laidOut = range.upperBound - range.lowerBound > 2 * Self.placeholder
                guard span.measuring, inside, laidOut, still || around else { return }
                band = range
                measuredBefore = true
                read = false
            } else if still, !read, let band {
                leading = abs((range.lowerBound + range.upperBound) / 2 - middle) > 1
                read = true
                LabBarRoom.keep(band, leading: leading, in: bar, for: key)
            } else {
                return
            }
            if LabSubtitleProbe.enabled {
                print("SUBTITLE settled span=\(range) band=\(band.map { "\($0)" } ?? "-") leading=\(leading)")
            }
        }
    }

    /// An empty view in the subtitle's background that finds the navigation bar holding it, and tells
    /// its extent across the window: the bar stays put while a push slides the screen under it.
    struct LabBarFinder: UIViewRepresentable {
        let found: (ClosedRange<CGFloat>) -> Void

        func makeUIView(context: Context) -> Finder {
            let view = Finder()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: Finder, context: Context) {
            view.found = found
            view.setNeedsLayout()
        }

        final class Finder: UIView {
            var found: ((ClosedRange<CGFloat>) -> Void)?
            private var last: ClosedRange<CGFloat>?

            override func layoutSubviews() {
                super.layoutSubviews()
                Task { @MainActor in self.find() }
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                setNeedsLayout()
            }

            private func find() {
                var view = superview
                while let current = view, !(current is UINavigationBar) { view = current.superview }
                guard let bar = view, bar.window != nil, bar.bounds.width > 0 else { return }
                let frame = bar.convert(bar.bounds, to: nil)
                let extent = frame.minX...frame.maxX
                guard extent != last else { return }
                last = extent
                found?(extent)
            }
        }
    }

    /// The rooms measured this session, kept as how far in from the bar's ends they lie, with whether
    /// the bar set the title against the back button.
    @MainActor enum LabBarRoom {
        struct Key: Hashable {
            let width: CGFloat
            let size: DynamicTypeSize
            let layout: AnyHashable
        }

        private struct Room {
            let start: CGFloat
            let end: CGFloat
            let leading: Bool
        }

        private static var rooms: [Key: Room] = [:]

        static func kept(in bar: ClosedRange<CGFloat>, for key: Key) -> (band: ClosedRange<CGFloat>, leading: Bool)? {
            guard let room = rooms[key], bar.upperBound - room.end > bar.lowerBound + room.start else { return nil }
            return ((bar.lowerBound + room.start)...(bar.upperBound - room.end), room.leading)
        }

        static func keep(_ band: ClosedRange<CGFloat>, leading: Bool, in bar: ClosedRange<CGFloat>, for key: Key) {
            rooms[key] = Room(
                start: band.lowerBound - bar.lowerBound, end: bar.upperBound - band.upperBound, leading: leading)
        }
    }

    /// `--lab-subtitle-probe`: prints the form shown and where, each time it changes. Nothing otherwise.
    struct LabSubtitleFormProbe: ViewModifier {
        let form: String

        func body(content: Content) -> some View {
            if LabSubtitleProbe.enabled {
                content.onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { frame in
                    print(
                        "SUBTITLE '\(form)' x=\(LabSubtitleProbe.format(frame.minX))"
                            + " w=\(LabSubtitleProbe.format(frame.width)) h=\(LabSubtitleProbe.format(frame.height))")
                }
            } else {
                content
            }
        }
    }

    /// `--lab-subtitle-probe`: prints the navigation bar's labels, their text, font and frame, each time
    /// they change. Nothing otherwise.
    @MainActor enum LabSubtitleProbe {
        static let enabled = ProcessInfo.processInfo.arguments.contains("--lab-subtitle-probe")
        private static var last = ""

        static func run() async {
            guard enabled else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                let line = describe()
                guard line != last else { continue }
                last = line
                print("PROBE \(UIApplication.shared.preferredContentSizeCategory.rawValue) | \(line)")
            }
        }

        static func format(_ value: CGFloat) -> String { String(format: "%.1f", value) }

        private static func describe() -> String {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            guard let bar = windows.lazy.compactMap({ find(in: $0) }).first else { return "no bar" }
            var parts = ["bar w=\(format(bar.bounds.width))"]
            visit(bar) { view in
                guard !view.isHidden, view.alpha > 0.01 else { return }
                if let label = view as? UILabel, let text = label.text, !text.isEmpty {
                    let frame = label.convert(label.bounds, to: bar)
                    parts.append(
                        "LABEL '\(text)' font=\(format(label.font.pointSize)) x=\(format(frame.minX))"
                            + " w=\(format(frame.width)) ideal=\(format(label.intrinsicContentSize.width))")
                }
            }
            return parts.joined(separator: " | ")
        }

        private static func find(in view: UIView) -> UINavigationBar? {
            if let bar = view as? UINavigationBar, !bar.isHidden, bar.bounds.height > 0 { return bar }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }

        private static func visit(_ view: UIView, _ body: (UIView) -> Void) {
            body(view)
            for subview in view.subviews { visit(subview, body) }
        }
    }
#endif
