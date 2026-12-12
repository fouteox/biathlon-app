import BiathlonKit
import SwiftUI

/// The player under a replayed race's list, in one glass: its first lines, the favourite's and the
/// point held, when there are any (`opens`); then the race's chapters, « Start », « Shooting 1 »,
/// « Finish », a button each over a line that fills as the replay goes through it, which a finger
/// drags along to seek; then the race's time, the previous chapter, play or pause, the next chapter,
/// and the speed.
///
/// VoiceOver reads the race's time as a position in the race, which a swipe moves a minute at a time,
/// each chapter as a button, the one playing selected, and the play button by what it does: play,
/// pause, or once over, play again from the start.
struct ReplayPlayer<Opening: View>: View {
    let replay: RaceReplay
    let clock: ReplayClock
    /// Whether the player has first lines over its chapters.
    let opens: Bool
    @ViewBuilder let opening: Opening
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The width of the chapters' lines, which a finger drags along.
    @State private var linesWidth: CGFloat = 1
    /// Whether the replay plays on once the finger lifts, `nil` while no finger drags.
    @State private var resumes: Bool?

    var body: some View {
        GlassEffectContainer {
            VStack(spacing: 0) {
                if opens {
                    opening
                        .padding(.bottom, 6)
                    Divider()
                        .padding(.bottom, 6)
                }
                playback
            }
            .padding(.horizontal, 20)
            .padding(.top, opens ? 4 : 12)
            .padding(.bottom, 6)
            .glassEffect(.regular, in: .rect(corners: .concentric(minimum: .fixed(28)), isUniform: true))
        }
        .padding(.horizontal, 12)
        // A bar of several lines: at the largest sizes, its words would leave no room for the rows.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// The chapters, then the time, the transport and the speed. What tells where the replay is draws
    /// as it plays; the speed's menu, which doesn't, stays as it is, open or not.
    private var playback: some View {
        VStack(spacing: 6) {
            if !replay.chapters.isEmpty {
                playing { _, date, current in chapters(at: date, current: current) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    playing { now, _, current in position(at: now, current: current) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    playing { _, date, current in transport(at: date, current: current) }
                    speed
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                // Too narrow for the three side by side, as at the largest sizes: the transport over
                // the time and the speed.
                VStack(spacing: 0) {
                    playing { _, date, current in transport(at: date, current: current) }
                    HStack {
                        playing { now, _, current in position(at: now, current: current) }
                        Spacer(minLength: 8)
                        speed
                    }
                }
            }
        }
    }

    /// `content` drawn as the replay plays, from the real date, the race's and the chapter playing.
    private func playing<Content: View>(
        @ViewBuilder _ content: @escaping (_ now: Date, _ date: Date, _ current: Int) -> Content
    ) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.isPlaying)) { context in
            let date = clock.raceDate(at: context.date)
            content(context.date, date, replay.chapterIndex(at: date))
        }
    }

    // MARK: Chapters

    /// A button for each chapter, its name over its line; when the names don't fit side by side, only
    /// the current one's, over the lines.
    private func chapters(at date: Date, current: Int) -> some View {
        let chapters = replay.chapters
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Self.gap) {
                ForEach(chapters.indices, id: \.self) { index in
                    chapter(index, current: current, at: date, named: true)
                }
            }
            .modifier(Scrubbing(width: $linesWidth, gesture: scrub))
            VStack(spacing: 0) {
                Text(chapters[current].kind.name)
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: Self.gap) {
                    ForEach(chapters.indices, id: \.self) { index in
                        chapter(index, current: current, at: date, named: false)
                    }
                }
                .modifier(Scrubbing(width: $linesWidth, gesture: scrub))
            }
        }
    }

    /// The room between two chapters' lines.
    private static var gap: CGFloat { 6 }

    /// When the chapter at `index` ends: where the next begins, or the end of the race.
    private func end(of index: Int) -> Date {
        let chapters = replay.chapters
        return index + 1 < chapters.count ? chapters[index + 1].date : clock.bounds.upperBound
    }

    private func chapter(_ index: Int, current: Int, at date: Date, named: Bool) -> some View {
        let chapter = replay.chapters[index]
        let length = end(of: index).timeIntervalSince(chapter.date)
        let played = length > 0 ? min(max(date.timeIntervalSince(chapter.date) / length, 0), 1) : 1
        let state: Text =
            if index < current {
                Text("Played", comment: "VoiceOver, a chapter of a race's replay already played.")
            } else if index > current {
                Text("Upcoming", comment: "VoiceOver, a chapter of a race's replay still to play.")
            } else {
                Text(
                    "Playing, \(played.formatted(.percent.precision(.fractionLength(0))))",
                    comment:
                        "VoiceOver, the chapter of a race's replay playing. The argument is how much of it is played: 40%."
                )
            }
        return Button {
            clock.seek(to: chapter.date)
        } label: {
            VStack(spacing: 6) {
                if named {
                    Text(chapter.kind.name)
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
        .accessibilityLabel(Text(chapter.kind.name))
        .accessibilityValue(state)
        .accessibilityAddTraits(index == current ? .isSelected : [])
        .accessibilityIdentifier("replay-chapter")
    }

    /// Along the chapters' lines, each as wide as the others: the finger seeks within the chapter under
    /// it, as far into it as it is along its line, and the replay pauses while it drags. A finger that
    /// only taps goes to the chapter.
    private var scrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if resumes == nil {
                    resumes = clock.isPlaying
                    clock.pause()
                }
                let count = replay.chapters.count
                let slot = (linesWidth + Self.gap) / CGFloat(count)
                let x = min(max(value.location.x, 0), linesWidth)
                let index = min(count - 1, Int(x / slot))
                let along = min(max((x - CGFloat(index) * slot) / (slot - Self.gap), 0), 1)
                let start = replay.chapters[index].date
                clock.seek(to: start + end(of: index).timeIntervalSince(start) * along)
            }
            .onEnded { _ in
                if resumes == true, !clock.isOver() { clock.play() }
                resumes = nil
            }
    }

    // MARK: Time, transport and speed

    /// The race's time, "12:30", which VoiceOver reads as a position in the race, "12 minutes, 30
    /// seconds of 47 minutes, Shooting 1", and a swipe moves a minute at a time.
    private func position(at now: Date, current: Int) -> some View {
        let elapsed = clock.elapsed(at: now)
        let chapter = replay.chapters.indices.contains(current) ? replay.chapters[current].kind : nil
        return Text(verbatim: ReplayTime.clock(elapsed))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
            .accessibilityLabel(Text("Position in the race", comment: "VoiceOver, the time of a race's replay."))
            .accessibilityValue(Text(ReplayTime.position(elapsed, of: clock.length, in: chapter)))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: clock.skip(by: 60)
                case .decrement: clock.skip(by: -60)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("replay-position")
    }

    /// The previous chapter, play or pause, the next chapter. Previous goes back to the start of the
    /// chapter playing, or to the one before once it has just begun, as a music player's does.
    private func transport(at date: Date, current: Int) -> some View {
        let chapters = replay.chapters
        let justBegun = date.timeIntervalSince(chapters.isEmpty ? date : chapters[current].date) < 2 * clock.rate
        let previous = justBegun ? current - 1 : current
        let next = current + 1
        return HStack(spacing: 16) {
            Button {
                if chapters.indices.contains(previous) { clock.seek(to: chapters[previous].date) }
            } label: {
                Label {
                    if chapters.indices.contains(previous) {
                        Text(
                            "Back to \(Text(chapters[previous].kind.name))",
                            comment: "VoiceOver, the player's button that goes back to a chapter of a race's replay.")
                    } else {
                        Text("Previous chapter", comment: "VoiceOver, the player's button, off, at a race's start.")
                    }
                } icon: {
                    Image(systemName: "backward.end.fill")
                }
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
            .disabled(!chapters.indices.contains(previous))
            .accessibilityIdentifier("replay-previous")
            Button {
                clock.playOrPause()
            } label: {
                ReplayPlayLabel(isPlaying: clock.isPlaying, isOver: clock.isOver(at: .now))
                    .font(.largeTitle)
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("replay-play")
            Button {
                if chapters.indices.contains(next) { clock.seek(to: chapters[next].date) }
            } label: {
                Label {
                    if chapters.indices.contains(next) {
                        Text(
                            "Go to \(Text(chapters[next].kind.name))",
                            comment: "VoiceOver, the player's button that goes on to a chapter of a race's replay.")
                    } else {
                        Text("Next chapter", comment: "VoiceOver, the player's button, off, in a race's last chapter.")
                    }
                } icon: {
                    Image(systemName: "forward.end.fill")
                }
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
            .disabled(!chapters.indices.contains(next))
            .accessibilityIdentifier("replay-next")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .frame(minHeight: 52)
        .accessibilityShowsLargeContentViewer()
    }

    private var speed: some View { ReplaySpeedMenu(clock: clock) }
}

/// The speed playing, a menu of them all.
///
/// A view of its own, which reads the clock's rate alone: the player around it draws again at each
/// second of the race the replay shows, several times a second at the faster speeds, and a menu built
/// anew that often, open or not, could drop the speed a finger picked. Given the same clock, it stays
/// as it is until the rate changes.
private struct ReplaySpeedMenu: View {
    let clock: ReplayClock

    var body: some View {
        Menu {
            Picker(
                selection: Binding {
                    clock.rate
                } set: {
                    clock.setRate($0)
                }
            ) {
                ForEach(ReplaySpeed.allCases) { speed in
                    Text(verbatim: ReplaySpeed.title(speed.rawValue))
                        .accessibilityLabel(Text(ReplaySpeed.spoken(speed.rawValue)))
                        .tag(speed.rawValue)
                }
            } label: {
                Text("Playback speed", comment: "The menu of a race replay's speeds, and its name for VoiceOver.")
            }
            .pickerStyle(.inline)
        } label: {
            ReplaySpeedChip(rate: clock.rate)
        }
        .accessibilityLabel(
            Text("Playback speed", comment: "The menu of a race replay's speeds, and its name for VoiceOver.")
        )
        .accessibilityValue(Text(ReplaySpeed.spoken(clock.rate)))
        .accessibilityIdentifier("replay-speed")
    }
}

/// What the chapters' lines take: their width, for the finger dragging along them to seek, and that
/// gesture, ahead of the buttons'.
private struct Scrubbing<G: Gesture>: ViewModifier {
    @Binding var width: CGFloat
    let gesture: G

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = max(1, $0)
            }
            .highPriorityGesture(gesture)
    }
}

extension RaceReplay.Chapter.Kind {
    /// The chapter's name: « Start », « Shooting 2 », « Finish ».
    var name: LocalizedStringResource {
        switch self {
        case .start: LocalizedStringResource("Start", comment: "The chapter of a race's replay from its first start.")
        case .shooting(let number): LocalizedStringResource("Shooting \(number)")
        case .finish: LocalizedStringResource("Finish")
        }
    }
}

/// The play button's symbol and name: pause while playing, play otherwise, which plays the replay again
/// from the start once over.
private struct ReplayPlayLabel: View {
    let isPlaying: Bool
    let isOver: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pauses = isPlaying && !isOver
        Label {
            if pauses {
                Text("Pause", comment: "The player's button that pauses a race's replay.")
            } else if isOver {
                Text("Play again from the start", comment: "The player's button, once a race's replay is over.")
            } else {
                Text("Play", comment: "The player's button that plays a race's replay.")
            }
        } icon: {
            Image(systemName: pauses ? "pause.fill" : "play.fill")
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .labelStyle(.iconOnly)
    }
}

/// The speed playing, as wide whatever it is, so that nothing moves, on a small capsule.
private struct ReplaySpeedChip: View {
    let rate: Double

    var body: some View {
        ZStack {
            Text(verbatim: ReplaySpeed.title(ReplaySpeed.sixty.rawValue)).hidden()
            Text(verbatim: ReplaySpeed.title(rate))
        }
        .font(.subheadline.weight(.semibold).monospacedDigit())
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(.fill.tertiary, in: .capsule)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// A replay's times, as a video player writes and says them.
enum ReplayTime {
    /// "12:30", "1:02:05" past an hour: whole seconds, the rest dropped.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Duration.seconds(max(0, seconds.rounded(.down)))
        return total.formatted(.time(pattern: seconds >= 3_600 ? .hourMinuteSecond : .minuteSecond))
    }

    /// "12 minutes, 30 seconds of 47 minutes, Shooting 1": how far into the race, its length to the
    /// minute, and the chapter playing, in `locale`'s words.
    static func position(
        _ elapsed: TimeInterval, of length: TimeInterval, in chapter: RaceReplay.Chapter.Kind?,
        locale: Locale = .current
    ) -> LocalizedStringResource {
        let units = Duration.UnitsFormatStyle.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale)
        let played = Duration.seconds(max(0, elapsed.rounded())).formatted(units)
        let whole = Duration.seconds(max(60, (length / 60).rounded() * 60)).formatted(units)
        var resource: LocalizedStringResource
        if let chapter {
            var name = chapter.name
            name.locale = locale
            let named = String(localized: name)
            resource = LocalizedStringResource(
                "replay.positionInChapter", defaultValue: "\(played) of \(whole), \(named)",
                comment:
                    "VoiceOver, where a race's replay is. The arguments are how far into the race, its length and the chapter playing: 12 minutes, 30 seconds of 47 minutes, Shooting 1."
            )
        } else {
            resource = LocalizedStringResource(
                "replay.position", defaultValue: "\(played) of \(whole)",
                comment:
                    "VoiceOver, where a race's replay is. The arguments are how far into the race and its length: 12 minutes, 30 seconds of 47 minutes."
            )
        }
        resource.locale = locale
        return resource
    }
}
