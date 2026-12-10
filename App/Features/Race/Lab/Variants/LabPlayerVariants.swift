#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// The system video player's controls, at the bottom of the race screen: a scrubber marked where
    /// each range opens and the first athlete finishes, the times, play and skip, the speed in a menu.
    struct LabLecteurBarre: View {
        @Environment(LabModel.self) private var model
        @State private var moments: [LabMoment] = []

        var body: some View {
            List {
                LabReplaySections()
            }
            .safeAreaBar(edge: .bottom) {
                LabTransportBar(moments: moments)
            }
            .labReplay(model, moments: $moments)
        }
    }

    private struct LabTransportBar: View {
        let moments: [LabMoment]
        @Environment(LabModel.self) private var model
        /// Whether the replay plays on once the reader lets go of the scrubber.
        @State private var resumes = false

        var body: some View {
            let clock = model.clock
            GlassEffectContainer {
                VStack(spacing: 4) {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.isPlaying)) { context in
                        VStack(spacing: 2) {
                            scrubber(at: context.date)
                            times(at: context.date)
                        }
                    }
                    controls
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 6)
                .glassEffect(.regular, in: .rect(corners: .concentric(minimum: .fixed(28)), isUniform: true))
            }
            .padding(.horizontal, 12)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }

        private func scrubber(at real: Date) -> some View {
            let clock = model.clock
            let start = clock.bounds.lowerBound
            // Each moment but the start, by its time into the race: its name is the tick's.
            let marks = Dictionary(
                moments.dropFirst().map { ($0.date.timeIntervalSince(start), $0.name) }, uniquingKeysWith: { $1 })
            let moment = moments.isEmpty ? "" : ", " + moments[moments.index(at: clock.raceDate(at: real))].name
            return Slider(
                value: Binding(get: { clock.elapsed(at: real) }, set: { clock.seek(to: start + $0) }),
                in: 0...clock.length
            ) {
                Text(verbatim: "Position dans la course")
            } ticks: {
                SliderTickContentForEach(marks.keys.sorted(), id: \.self) { mark in
                    SliderTick(mark) {
                        Text(verbatim: marks[mark] ?? "")
                    }
                }
            } onEditingChanged: { editing in
                // Paused while dragged, as a video, then playing on if it was.
                if editing {
                    resumes = clock.isPlaying
                    clock.pause()
                } else if resumes, !clock.isOver() {
                    clock.play()
                }
            }
            .accessibilityValue(Text(verbatim: clock.spokenPosition(at: real) + moment))
            .accessibilityAdjustableAction(clock.adjust)
        }

        /// The time played and the time left at the ends, the moment the replay is in between.
        private func times(at real: Date) -> some View {
            let clock = model.clock
            let elapsed = clock.elapsed(at: real)
            return HStack {
                Text(verbatim: LabReplayTime.clock(elapsed))
                Spacer()
                Text(verbatim: "−" + LabReplayTime.clock(clock.length - elapsed.rounded(.down)))
            }
            .overlay {
                if !moments.isEmpty {
                    Text(verbatim: moments[moments.index(at: clock.raceDate(at: real))].name)
                        .fontWeight(.medium)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            // The scrubber's value says as much.
            .accessibilityHidden(true)
        }

        private var controls: some View {
            let clock = model.clock
            // Paused, the date holds still: at either end, the skip that would go nowhere is off.
            let date = clock.raceDate()
            let isOver = clock.isOver()
            return HStack(spacing: 0) {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                HStack(spacing: 28) {
                    Button {
                        clock.skip(by: -30)
                    } label: {
                        Label {
                            Text(verbatim: "Reculer de 30 secondes")
                        } icon: {
                            Image(systemName: "gobackward.30")
                        }
                        .font(.title2)
                    }
                    .disabled(!clock.isPlaying && date <= clock.bounds.lowerBound)
                    Button(action: clock.playOrPause) {
                        LabPlayPauseLabel(isPlaying: clock.isPlaying, isOver: isOver)
                            .font(.largeTitle)
                            .frame(width: 48)
                    }
                    Button {
                        clock.skip(by: 30)
                    } label: {
                        Label {
                            Text(verbatim: "Avancer de 30 secondes")
                        } icon: {
                            Image(systemName: "goforward.30")
                        }
                        .font(.title2)
                    }
                    .disabled(isOver)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .frame(minHeight: 52)
                .accessibilityShowsLargeContentViewer()
                speedMenu
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundStyle(.primary)
        }

        private var speedMenu: some View {
            let clock = model.clock
            return Menu {
                LabSpeedPicker(selection: Binding(get: { clock.rate }, set: { clock.setRate($0) }))
            } label: {
                LabSpeedChip(rate: clock.rate)
            }
            .accessibilityLabel(Text(verbatim: "Vitesse de lecture"))
            .accessibilityValue(Text(verbatim: LabSpeed.spoken(clock.rate)))
        }
    }

    /// The speed playing, as wide for each speed so that nothing moves, on a small capsule of its
    /// own in a bar, bare in the compact player's capsule.
    private struct LabSpeedChip: View {
        let rate: Double
        var symbol: String?
        var highlighted = false
        var filled = true

        var body: some View {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                }
                ZStack {
                    Text(verbatim: LabSpeed.title(60)).hidden()
                    Text(verbatim: LabSpeed.title(rate))
                }
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(highlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(filled ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
    }

    /// The least of controls: a glass capsule to play, pause and change the speed, and over it a thin
    /// line that shows how far the replay is and seeks where a finger drags it, within the thumb's reach.
    struct LabLecteurCompact: View {
        @Environment(LabModel.self) private var model
        @State private var moments: [LabMoment] = []

        var body: some View {
            List {
                LabReplaySections()
            }
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: 0) {
                    LabProgressLine(moments: moments)
                    LabCompactCapsule()
                }
            }
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .labReplay(model, moments: $moments)
        }
    }

    /// The replay's progress in a thin line, cut where each range opens and the first athlete
    /// finishes; thicker under a finger, which seeks as it drags, the time it is at above it.
    private struct LabProgressLine: View {
        let moments: [LabMoment]
        @Environment(LabModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var width: CGFloat = 1
        /// Where the finger is on the line while it seeks, `nil` otherwise.
        @State private var fingerX: CGFloat?
        /// Whether the replay plays on once the finger lifts.
        @State private var resumes = false
        /// The size of the time shown above the finger.
        @State private var bubbleSize = CGSize.zero

        var body: some View {
            let clock = model.clock
            let scrubbing = fingerX != nil || LabPlayerLaunch.state == "scrubbing"
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.isPlaying)) { context in
                let progress = clock.progress(at: context.date)
                track(progress: progress, thick: scrubbing)
                    // As tall as a finger's tap, the line thin across its middle.
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(alignment: .topLeading) {
                        if scrubbing {
                            bubble(at: context.date, x: fingerX ?? progress * width)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "Position dans la course"))
                    .accessibilityValue(Text(verbatim: clock.spokenPosition(at: context.date)))
                    .accessibilityAdjustableAction(clock.adjust)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { width = max(1, $0) })
            .contentShape(.rect)
            .gesture(drag)
            .padding(.horizontal, 20)
        }

        private func track(progress: Double, thick: Bool) -> some View {
            let clock = model.clock
            let cuts = moments.dropFirst().map { $0.date.timeIntervalSince(clock.bounds.lowerBound) / clock.length }
            return ZStack {
                Rectangle().fill(.fill.secondary)
                Rectangle().fill(.tint).scaleEffect(x: progress, y: 1, anchor: .leading)
            }
            .frame(height: thick ? 10 : 4)
            .clipShape(LabSegments(cuts: cuts, gap: thick ? 4 : 3))
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: thick)
        }

        /// The time and moment under the finger, above it, where the hand doesn't hide it.
        private func bubble(at real: Date, x: CGFloat) -> some View {
            let clock = model.clock
            let moment = moments.isEmpty ? "" : " · " + moments[moments.index(at: clock.raceDate(at: real))].name
            let half = bubbleSize.width / 2
            return Text(verbatim: LabReplayTime.clock(clock.elapsed(at: real)) + moment)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .fixedSize()
                .glassEffect(.regular, in: .capsule)
                .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { bubbleSize = $0 })
                // Centred on the finger, as far as the line goes, just above it.
                .offset(x: min(max(x, half), max(half, width - half)) - half, y: 8 - bubbleSize.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }

        private var drag: some Gesture {
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let clock = model.clock
                    if fingerX == nil {
                        resumes = clock.isPlaying
                        clock.pause()
                    }
                    let x = min(max(value.location.x, 0), width)
                    fingerX = x
                    clock.seek(to: clock.bounds.lowerBound + clock.length * x / width)
                }
                .onEnded { _ in
                    fingerX = nil
                    if resumes, !model.clock.isOver() { model.clock.play() }
                }
        }
    }

    /// A line cut in segments at fractions of its width, each rounded at its ends.
    private nonisolated struct LabSegments: Shape {
        let cuts: [Double]
        let gap: CGFloat

        func path(in rect: CGRect) -> Path {
            let edges = [0] + cuts + [1]
            var path = Path()
            for (start, end) in zip(edges, edges.dropFirst()) {
                let minX = rect.minX + start * rect.width + (start > 0 ? gap / 2 : 0)
                let maxX = rect.minX + end * rect.width - (end < 1 ? gap / 2 : 0)
                guard maxX > minX else { continue }
                path.addRoundedRect(
                    in: CGRect(x: minX, y: rect.minY, width: maxX - minX, height: rect.height),
                    cornerSize: CGSize(width: rect.height / 2, height: rect.height / 2))
            }
            return path
        }
    }

    /// Play or pause, the race time, and the speed: a tap for the next, a long press for them all.
    private struct LabCompactCapsule: View {
        @Environment(LabModel.self) private var model

        var body: some View {
            let clock = model.clock
            GlassEffectContainer {
                HStack(spacing: 0) {
                    Button(action: clock.playOrPause) {
                        LabPlayPauseLabel(isPlaying: clock.isPlaying, isOver: clock.isOver())
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityShowsLargeContentViewer()
                    ZStack(alignment: .leading) {
                        Text(verbatim: LabReplayTime.widest(upTo: clock.length)).hidden()
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.isPlaying)) { context in
                            Text(verbatim: LabReplayTime.clock(clock.elapsed(at: context.date)))
                                .accessibilityLabel(Text(verbatim: "Temps de course"))
                                .accessibilityValue(Text(verbatim: clock.spokenPosition(at: context.date)))
                        }
                    }
                    .font(.body.monospacedDigit())
                    .padding(.leading, 4)
                    Menu {
                        LabSpeedPicker(selection: Binding(get: { clock.rate }, set: { clock.setRate($0) }))
                    } label: {
                        LabSpeedChip(rate: clock.rate, filled: false)
                    } primaryAction: {
                        clock.setRate(LabSpeed.after(clock.rate).rawValue)
                    }
                    .accessibilityLabel(Text(verbatim: "Vitesse de lecture"))
                    .accessibilityValue(Text(verbatim: LabSpeed.spoken(clock.rate)))
                    .accessibilityHint(Text(verbatim: "Passe à la vitesse suivante. Maintenir pour les voir toutes."))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .padding(.leading, 6)
                .padding(.trailing, 4)
                .glassEffect(.regular, in: .capsule)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.bottom, 4)
        }
    }

    /// The race told by its moments: the start, each range, the finish, to go to in a tap, the one
    /// playing filling as it goes; the previous and next moment; the speed, and slowing down to ×5
    /// while one of the ten first shoots.
    struct LabLecteurChapitres: View {
        var body: some View {
            LabChaptersPlayer {
                LabReplaySections()
            }
        }
    }

    /// The moments' player around any list, for the combinations; with `scrubs`, a finger also drags
    /// along the moments' lines to seek within each.
    struct LabChaptersPlayer<Content: View, Accessory: View>: View {
        var scrubs = false
        /// Whether the accessory is the first line of the moments' glass rather than a glass of its own
        /// above it: one bar under the list, not two.
        var accessoryInside = false
        @ViewBuilder let content: () -> Content
        /// Above the moments, in the same bar: an offer the list makes, say.
        @ViewBuilder var accessory: () -> Accessory
        @Environment(LabModel.self) private var model
        @State private var moments: [LabMoment] = []
        /// The speed the reader chose: slowing at the range plays slower for a while, and never changes it.
        @State private var chosenRate: Double?
        @State private var slowsAtRange = LabPlayerLaunch.state == "slow"

        /// Whether the clock plays slower than chosen: one of the ten first at their last point is
        /// shooting, and the reader asked for it.
        private var slowing: Bool {
            slowsAtRange && (chosenRate ?? model.clock.rate) > LabSpeed.atRange
                && model.race.onRange.contains { ($0.passings.last?.rank ?? .max) <= 10 }
        }

        var body: some View {
            let chosen = chosenRate ?? model.clock.rate
            let rate = slowing ? LabSpeed.atRange : chosen
            List {
                content()
            }
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: 8) {
                    if !accessoryInside {
                        accessory()
                    }
                    LabMomentsBar(
                        moments: moments, chosenRate: Binding(get: { chosen }, set: { chosenRate = $0 }),
                        slowsAtRange: $slowsAtRange, slowing: slowing, scrubs: scrubs,
                        header: accessoryInside ? AnyView(accessory()) : nil)
                }
            }
            .labReplay(model, moments: $moments)
            .onAppear { chosenRate = chosenRate ?? model.clock.rate }
            .onChange(of: rate, initial: true) { _, rate in
                if model.clock.rate != rate { model.clock.setRate(rate) }
            }
        }
    }

    extension LabChaptersPlayer where Accessory == EmptyView {
        init(scrubs: Bool = false, @ViewBuilder content: @escaping () -> Content) {
            self.init(scrubs: scrubs, content: content, accessory: { EmptyView() })
        }
    }

    private struct LabMomentsBar: View {
        let moments: [LabMoment]
        let chosenRate: Binding<Double>
        let slowsAtRange: Binding<Bool>
        let slowing: Bool
        var scrubs = false
        /// The bar's first line, over a hairline: the point held, say.
        var header: AnyView?
        @Environment(LabModel.self) private var model
        /// The width of the moments' lines, which a finger drags along.
        @State private var linesWidth: CGFloat = 1
        /// Whether the replay plays on once the finger lifts, `nil` while no finger drags.
        @State private var resumes: Bool?

        var body: some View {
            let clock = model.clock
            GlassEffectContainer {
                VStack(spacing: 0) {
                    if let header {
                        header
                            .padding(.bottom, 6)
                        Divider()
                            .padding(.bottom, 6)
                    }
                    playback(clock: clock)
                }
                .padding(.horizontal, 20)
                .padding(.top, header == nil ? 12 : 4)
                .padding(.bottom, 6)
                .glassEffect(.regular, in: .rect(corners: .concentric(minimum: .fixed(28)), isUniform: true))
            }
            .padding(.horizontal, 12)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }

        /// The moments, then the time, the transport and the speed, drawn as the replay plays.
        private func playback(clock: LabClock) -> some View {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.isPlaying)) { context in
                let date = clock.raceDate(at: context.date)
                VStack(spacing: 6) {
                    if !moments.isEmpty {
                        chapters(at: date)
                    }
                    HStack(spacing: 0) {
                        Text(verbatim: LabReplayTime.clock(clock.elapsed(at: context.date)))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text(verbatim: "Temps de course"))
                            .accessibilityValue(Text(verbatim: clock.spokenPosition(at: context.date)))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !moments.isEmpty {
                            transport(at: date)
                        }
                        speedMenu
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .foregroundStyle(.primary)
                }
            }
        }

        /// A button for each moment, its name over a line that fills as the replay goes through
        /// it; when the names don't fit side by side, only the current one's, over the lines.
        private func chapters(at date: Date) -> some View {
            let current = moments.index(at: date)
            return ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(moments.indices, id: \.self) { index in
                        chapter(index, current: current, at: date, named: true)
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { linesWidth = max(1, $0) })
                // Ahead of the buttons: a finger that moves seeks, one that only taps goes to the moment.
                .highPriorityGesture(scrub, isEnabled: scrubs)
                VStack(spacing: 0) {
                    Text(verbatim: moments[current].name)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    HStack(spacing: 6) {
                        ForEach(moments.indices, id: \.self) { index in
                            chapter(index, current: current, at: date, named: false)
                        }
                    }
                }
            }
        }

        private func chapter(_ index: Int, current: Int, at date: Date, named: Bool) -> some View {
            let moment = moments[index]
            let end = index + 1 < moments.count ? moments[index + 1].date : model.clock.bounds.upperBound
            let played = min(max(date.timeIntervalSince(moment.date) / end.timeIntervalSince(moment.date), 0), 1)
            let state = index < current ? "vu" : index > current ? "à venir" : "en cours, \(Int(played * 100)) %"
            return Button {
                model.clock.seek(to: moment.date)
            } label: {
                VStack(spacing: 6) {
                    if named {
                        Text(verbatim: moment.name)
                            .font(.subheadline.weight(index == current ? .semibold : .regular))
                            .foregroundStyle(index == current ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    ZStack {
                        Rectangle().fill(.fill.secondary)
                        Rectangle().fill(.tint).scaleEffect(x: played, y: 1, anchor: .leading)
                    }
                    .frame(height: 4)
                    .clipShape(.capsule)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: moment.name))
            .accessibilityValue(Text(verbatim: state))
            .accessibilityAddTraits(index == current ? .isSelected : [])
        }

        /// Along the moments' lines, each as wide as the others: the finger seeks within the moment
        /// under it, as far into it as it is along its line, and the replay pauses while it drags.
        private var scrub: some Gesture {
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    let clock = model.clock
                    if resumes == nil {
                        resumes = clock.isPlaying
                        clock.pause()
                    }
                    let gap: CGFloat = 6
                    let slot = (linesWidth + gap) / CGFloat(moments.count)
                    let x = min(max(value.location.x, 0), linesWidth)
                    let index = min(moments.count - 1, Int(x / slot))
                    let along = min(max((x - CGFloat(index) * slot) / (slot - gap), 0), 1)
                    let start = moments[index].date
                    let end = index + 1 < moments.count ? moments[index + 1].date : clock.bounds.upperBound
                    clock.seek(to: start + end.timeIntervalSince(start) * along)
                }
                .onEnded { _ in
                    if resumes == true, !model.clock.isOver() { model.clock.play() }
                    resumes = nil
                }
        }

        /// The previous moment, play or pause, the next moment. Previous goes back to the start of
        /// the moment playing, or to the one before when it has just begun, as a music player's does.
        private func transport(at date: Date) -> some View {
            let clock = model.clock
            let current = moments.index(at: date)
            let justBegun = date.timeIntervalSince(moments[current].date) < 2 * clock.rate
            let previous = justBegun ? current - 1 : current
            let next = current + 1
            return HStack(spacing: 28) {
                Button {
                    clock.seek(to: moments[max(previous, 0)].date)
                } label: {
                    Label {
                        Text(verbatim: previous >= 0 ? "Revenir à : " + moments[previous].name : "Moment précédent")
                    } icon: {
                        Image(systemName: "backward.end.fill")
                    }
                    .font(.title2)
                }
                .disabled(previous < 0)
                Button(action: clock.playOrPause) {
                    LabPlayPauseLabel(isPlaying: clock.isPlaying, isOver: clock.isOver(at: .now))
                        .font(.largeTitle)
                        .frame(width: 48)
                }
                Button {
                    clock.seek(to: moments[min(next, moments.count - 1)].date)
                } label: {
                    Label {
                        Text(verbatim: next < moments.count ? "Aller à : " + moments[next].name : "Moment suivant")
                    } icon: {
                        Image(systemName: "forward.end.fill")
                    }
                    .font(.title2)
                }
                .disabled(next >= moments.count)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(minHeight: 52)
            .accessibilityShowsLargeContentViewer()
        }

        private var speedMenu: some View {
            let clock = model.clock
            let spoken = LabSpeed.spoken(clock.rate)
            return Menu {
                LabSpeedPicker(selection: chosenRate)
                Section {
                    Toggle(isOn: slowsAtRange) {
                        Label {
                            Text(verbatim: "Ralentir aux tirs")
                            Text(verbatim: "×5 quand l’un des dix premiers tire")
                        } icon: {
                            Image(systemName: "scope")
                        }
                    }
                }
            } label: {
                LabSpeedChip(
                    rate: clock.rate, symbol: slowsAtRange.wrappedValue ? "scope" : nil, highlighted: slowing)
            }
            .accessibilityLabel(Text(verbatim: "Vitesse de lecture"))
            .accessibilityValue(
                Text(verbatim: slowing ? spoken + ", ralenti pendant le tir des dix premiers" : spoken))
        }
    }
#endif
