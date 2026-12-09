#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// A replay's speeds, as a video player offers them: a sprint's 55 minutes in under a minute at ×60.
    enum LabSpeed: Double, CaseIterable, Identifiable {
        case normal = 1
        case five = 5
        case twenty = 20
        case sixty = 60

        var id: Double { rawValue }

        /// What the shootings of the leaders slow down to, with "Ralentir aux tirs".
        static let atRange = LabSpeed.five.rawValue

        /// The speed after `rate`, which may be none of them: the next one faster, back to ×1 past ×60.
        static func after(_ rate: Double) -> LabSpeed {
            allCases.first { $0.rawValue > rate } ?? .normal
        }

        /// "×20"
        static func title(_ rate: Double) -> String {
            "×" + rate.formatted(.number.precision(.fractionLength(0...1)))
        }

        /// What VoiceOver says of a speed: "vingt fois plus vite" rather than "multiplié par vingt".
        static func spoken(_ rate: Double) -> String {
            switch rate {
            case 1: "vitesse normale"
            case 5: "cinq fois plus vite"
            case 20: "vingt fois plus vite"
            case 60: "soixante fois plus vite"
            default: rate.formatted(.number.precision(.fractionLength(0...1))) + " fois plus vite"
            }
        }
    }

    /// A replay's times, as a video player writes and says them.
    enum LabReplayTime {
        /// "12:30", "1:02:05" past an hour: whole seconds, the rest dropped.
        static func clock(_ seconds: TimeInterval) -> String {
            let total = max(0, Int(seconds.rounded(.down)))
            let (hours, minutes, rest) = (total / 3_600, total / 60 % 60, total % 60)
            func twoDigits(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
            return hours > 0 ? "\(hours):\(twoDigits(minutes)):\(twoDigits(rest))" : "\(minutes):\(twoDigits(rest))"
        }

        /// The widest `clock` up to `seconds`, all zeros: what a label keeps room for so that it never moves.
        static func widest(upTo seconds: TimeInterval) -> String {
            String(clock(seconds).map { $0.isNumber ? "0" : $0 })
        }

        /// "12 min 30 s", "1 h 2 min", "45 s".
        static func spoken(_ seconds: TimeInterval) -> String {
            let total = max(0, Int(seconds.rounded()))
            let (hours, minutes, rest) = (total / 3_600, total / 60 % 60, total % 60)
            var parts: [String] = []
            if hours > 0 { parts.append("\(hours) h") }
            if minutes > 0 { parts.append("\(minutes) min") }
            if rest > 0 && hours == 0 || parts.isEmpty { parts.append("\(rest) s") }
            return parts.joined(separator: " ")
        }
    }

    extension LabClock {
        /// From the first start to the last finish, in seconds.
        var length: TimeInterval { bounds.upperBound.timeIntervalSince(bounds.lowerBound) }

        /// How far into the race the replay is, in seconds.
        func elapsed(at real: Date = .now) -> TimeInterval {
            raceDate(at: real).timeIntervalSince(bounds.lowerBound)
        }

        /// Whether the replay has reached the last finish.
        func isOver(at real: Date = .now) -> Bool { raceDate(at: real) >= bounds.upperBound }

        /// What the play button does: play or pause, and once over, play again from the start.
        func playOrPause() {
            if isOver() {
                seek(to: bounds.lowerBound)
                play()
            } else {
                togglePlaying()
            }
        }

        /// Where the replay is, as VoiceOver says it: "12 min 30 s sur 47 min".
        func spokenPosition(at real: Date = .now) -> String {
            LabReplayTime.spoken(elapsed(at: real)) + " sur " + LabReplayTime.spoken((length / 60).rounded() * 60)
        }

        /// Seeks a minute forward or back, as VoiceOver's swipe up or down on a scrubber does.
        func adjust(_ direction: AccessibilityAdjustmentDirection) {
            switch direction {
            case .increment: skip(by: 60)
            case .decrement: skip(by: -60)
            @unknown default: break
            }
        }
    }

    /// A moment of the race to go to: its start, each range's opening, the first finish.
    struct LabMoment: Hashable, Identifiable {
        let name: String
        let date: Date
        var id: Date { date }

        /// Départ, Tir 1, Tir 2, Arrivée: the replay's chapters.
        static func all(of model: LabModel) -> [LabMoment] {
            let final = model.run.race(at: model.run.end)
            let finish = final.points.last { $0.kind == .finish }
            let firstFinish = finish.flatMap { finish in
                final.athletes.compactMap { athlete in
                    athlete.start.flatMap { start in athlete.passing(at: finish).map { start + $0.time / .seconds(1) } }
                }
                .min()
            }
            return [LabMoment(name: "Départ", date: model.run.start)]
                + model.rangeOpenings.enumerated().map { LabMoment(name: "Tir \($0.offset + 1)", date: $0.element) }
                + [LabMoment(name: "Arrivée", date: firstFinish ?? model.run.end)]
        }
    }

    extension [LabMoment] {
        /// The moment the replay is in at `date`: the last one begun.
        func index(at date: Date) -> Int {
            lastIndex { $0.date <= date } ?? 0
        }
    }

    /// What a mockup shows at launch, for its screenshots: `SIMCTL_CHILD_LAB_PLAYER=paused` before
    /// `simctl launch` opens it paused; `scrubbing` shows the compact player's line as a finger drags
    /// it; `slow` turns "Ralentir aux tirs" on.
    enum LabPlayerLaunch {
        static let state = ProcessInfo.processInfo.environment["LAB_PLAYER"]
    }

    extension View {
        /// What every replay mockup does on appearing: reads its chapters, applies its launch state,
        /// and pauses at the last finish as a video player does at its end, so that play starts it again.
        func labReplay(_ model: LabModel, moments: Binding<[LabMoment]>) -> some View {
            task {
                moments.wrappedValue = LabMoment.all(of: model)
                if LabPlayerLaunch.state == "paused" { model.clock.pause() }
                while !Task.isCancelled {
                    if model.clock.isPlaying, model.clock.isOver() { model.clock.pause() }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
    }

    /// The race screen's list as a replay shows it: the race, who is on the range, then the standings
    /// at the last point anyone passed.
    struct LabReplaySections: View {
        @Environment(LabModel.self) private var model

        var body: some View {
            let race = model.race
            Section {
                LabRaceHeader(state: "Replay")
            }
            let shooting = race.onRange
            if !shooting.isEmpty {
                Section {
                    ForEach(shooting) { athlete in
                        LabRangeLine(athlete: athlete, highlighted: model.favorites.contains(athlete))
                    }
                } header: {
                    Text(verbatim: "Pas de tir")
                }
            }
            if let point = race.latestPoint {
                Section {
                    ForEach(race.standings(at: point)) { standing in
                        ResultLine(standing: standing, highlighted: model.favorites.contains(standing.athlete))
                    }
                } header: {
                    Text(verbatim: "Classement " + Self.name(of: point, in: race))
                }
            } else {
                Section {
                    let date = race.updatedAt ?? .now
                    let started = race.athletes.count { ($0.start ?? .distantFuture) <= date }
                    LabeledContent {
                        Text(verbatim: "\(started) sur \(race.athletes.count)")
                            .monospacedDigit()
                    } label: {
                        Text(verbatim: "Partis")
                        Text(verbatim: "Premier temps au premier intermédiaire")
                    }
                } header: {
                    Text(verbatim: "Départ")
                }
            }
        }

        /// "à 2 km", "à la sortie du tir 1", "à l’arrivée"
        static func name(of point: LiveRace.Point, in race: LiveRace) -> String {
            switch point.kind {
            case .split:
                point.km.map { "à " + $0.formatted(.number.precision(.fractionLength(0...1))) + " km" }
                    ?? "à l’intermédiaire \(race.number(of: point))"
            case .shooting: "à la sortie du tir \(race.number(of: point))"
            case .finish: "à l’arrivée"
            }
        }
    }

    /// An athlete on the range: which shooting, on which lane, then the five targets as they fall.
    private struct LabRangeLine: View {
        let athlete: LiveRace.Athlete
        let highlighted: Bool

        var body: some View {
            RowStack(spacing: 12) { _ in
                NationMark(code: athlete.nation)
                VStack(alignment: .leading, spacing: 2) {
                    RowName(name: athlete.shortName ?? athlete.name, highlighted: highlighted)
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let targets = athlete.shootings.last?.hitTargets {
                    Targets(hits: targets)
                }
            }
            .accessibilityElement(children: .combine)
        }

        /// "Tir 2 · couloir 9"
        private var detail: String {
            let lane = athlete.shootings.last?.lane.map { " · couloir \($0)" } ?? ""
            return "Tir \(athlete.shootings.count)" + lane
        }
    }

    /// The play button's symbol and name: pause while playing, play otherwise, which starts the
    /// replay again once over.
    struct LabPlayPauseLabel: View {
        let isPlaying: Bool
        let isOver: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Label {
                Text(verbatim: isPlaying ? "Pause" : isOver ? "Revoir depuis le départ" : "Lecture")
            } icon: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .labelStyle(.iconOnly)
        }
    }

    /// The speeds to pick from in a menu, the one chosen checked.
    struct LabSpeedPicker: View {
        let selection: Binding<Double>

        var body: some View {
            Picker(selection: selection) {
                ForEach(LabSpeed.allCases) { speed in
                    Text(verbatim: LabSpeed.title(speed.rawValue))
                        .accessibilityLabel(Text(verbatim: LabSpeed.spoken(speed.rawValue)))
                        .tag(speed.rawValue)
                }
            } label: {
                Text(verbatim: "Vitesse de lecture")
            }
            .pickerStyle(.inline)
        }
    }
#endif
