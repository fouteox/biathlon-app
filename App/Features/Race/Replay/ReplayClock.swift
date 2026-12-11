import Foundation
import Observation

/// A race replayed as a video plays: the race's date for a real date, at a rate, playing or paused.
/// The reader plays, pauses, changes the rate or seeks; at the end the replay stops, and play starts
/// it again from the first start.
@Observable final class ReplayClock {
    /// From the race's first start to the last thing it tells (`RaceReplay.bounds`).
    let bounds: ClosedRange<Date>
    /// Seconds of the race for each real second.
    private(set) var rate: Double
    private(set) var isPlaying: Bool
    /// How many times the reader jumped through the race: a seek, a chapter, the race played again
    /// from its start. The race going on, however far between two updates, is no jump.
    private(set) var seeks = 0
    /// The race's date at `anchorReal`, from which it runs at `rate` while playing.
    private var anchorRace: Date
    private var anchorReal: Date

    init(bounds: ClosedRange<Date>, at raceDate: Date, rate: Double = 1, playing: Bool = true, now: Date = .now) {
        self.bounds = bounds
        self.rate = rate
        isPlaying = playing
        anchorRace = min(max(raceDate, bounds.lowerBound), bounds.upperBound)
        anchorReal = now
    }

    /// From the first start to the end, in seconds.
    var length: TimeInterval { bounds.upperBound.timeIntervalSince(bounds.lowerBound) }

    /// The race's date at the real date `now`, within the race.
    func raceDate(at now: Date = .now) -> Date {
        let elapsed = isPlaying ? now.timeIntervalSince(anchorReal) * rate : 0
        return min(max(anchorRace + elapsed, bounds.lowerBound), bounds.upperBound)
    }

    /// How far into the race the replay is at `now`, in seconds.
    func elapsed(at now: Date = .now) -> TimeInterval {
        raceDate(at: now).timeIntervalSince(bounds.lowerBound)
    }

    /// Whether the replay has reached the end at `now`.
    func isOver(at now: Date = .now) -> Bool { raceDate(at: now) >= bounds.upperBound }

    /// Plays on from where the replay is; once over, from the first start again, as a video does.
    func play(at now: Date = .now) {
        guard !isPlaying else { return }
        let date = raceDate(at: now)
        let over = date >= bounds.upperBound
        if over { seeks += 1 }
        anchorRace = over ? bounds.lowerBound : date
        anchorReal = now
        isPlaying = true
    }

    func pause(at now: Date = .now) {
        guard isPlaying else { return }
        anchorRace = raceDate(at: now)
        anchorReal = now
        isPlaying = false
    }

    /// What the play button does: pause while playing; play otherwise, from the start once over.
    func playOrPause(at now: Date = .now) {
        if isPlaying, !isOver(at: now) {
            pause(at: now)
        } else {
            if isPlaying { pause(at: now) }
            play(at: now)
        }
    }

    /// Stops at the end, as a video does at its last frame, for play to start it again.
    func stopIfOver(at now: Date = .now) {
        if isPlaying, isOver(at: now) { pause(at: now) }
    }

    func setRate(_ rate: Double, at now: Date = .now) {
        guard rate > 0, rate != self.rate else { return }
        anchorRace = raceDate(at: now)
        anchorReal = now
        self.rate = rate
    }

    /// Goes to `date`, within the race, playing on from there if it was.
    func seek(to date: Date, at now: Date = .now) {
        seeks += 1
        anchorRace = min(max(date, bounds.lowerBound), bounds.upperBound)
        anchorReal = now
    }

    /// Goes `seconds` of the race forward, or back when negative.
    func skip(by seconds: TimeInterval, at now: Date = .now) {
        seek(to: raceDate(at: now) + seconds, at: now)
    }
}

/// A replay's speeds, as a video player offers them: a sprint's fifty minutes in under a minute at ×60.
enum ReplaySpeed: Double, CaseIterable, Identifiable {
    case normal = 1
    case five = 5
    case twenty = 20
    case sixty = 60

    var id: Double { rawValue }

    /// "×20".
    static func title(_ rate: Double) -> String {
        "×" + rate.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// What VoiceOver says of a speed: "20 times faster", rather than "multiplied by 20".
    static func spoken(_ rate: Double) -> LocalizedStringResource {
        guard rate != 1 else {
            return LocalizedStringResource(
                "Normal speed", comment: "VoiceOver, a race's replay played at the speed it was run.")
        }
        return LocalizedStringResource(
            "\(Int(rate.rounded())) times faster",
            comment: "VoiceOver, how fast a race's replay plays. The argument is how many times faster than it was run."
        )
    }
}
