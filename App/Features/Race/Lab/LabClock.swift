#if DEBUG
    import Foundation
    import Observation

    /// The design lab's clock: the race's date for a real date, at a rate, playing or paused. Live, it
    /// runs from launch at the rate `--sample-speed` asks; in a replay, the reader plays, pauses,
    /// changes the rate or seeks, as with a video.
    @Observable final class LabClock {
        /// From the race's start to its last finish.
        let bounds: ClosedRange<Date>
        /// Seconds of the race for each real second.
        private(set) var rate: Double
        private(set) var isPlaying: Bool
        /// How many times the reader sought, or played the race again from its start: a jump of the
        /// race that is theirs, rather than a feed silent for a while.
        private(set) var seeks = 0
        /// The race's date at `anchorReal`, from which it runs at `rate` while playing.
        private var anchorRace: Date
        private var anchorReal: Date

        init(bounds: ClosedRange<Date>, at raceDate: Date, rate: Double, playing: Bool = true) {
            self.bounds = bounds
            self.rate = rate
            isPlaying = playing
            anchorRace = min(max(raceDate, bounds.lowerBound), bounds.upperBound)
            anchorReal = .now
        }

        /// The race's date at the real date `real`, within the race.
        func raceDate(at real: Date = .now) -> Date {
            let elapsed = isPlaying ? real.timeIntervalSince(anchorReal) * rate : 0
            return min(max(anchorRace + elapsed, bounds.lowerBound), bounds.upperBound)
        }

        /// How far the race has gone, from 0 at its start to 1 at its last finish.
        func progress(at real: Date = .now) -> Double {
            let length = bounds.upperBound.timeIntervalSince(bounds.lowerBound)
            return length > 0 ? raceDate(at: real).timeIntervalSince(bounds.lowerBound) / length : 0
        }

        func play() {
            guard !isPlaying else { return }
            // Played again once over, from the start, as a video player does.
            let date = raceDate()
            if date >= bounds.upperBound { seeks += 1 }
            anchorRace = date >= bounds.upperBound ? bounds.lowerBound : date
            anchorReal = .now
            isPlaying = true
        }

        func pause() {
            guard isPlaying else { return }
            anchorRace = raceDate()
            anchorReal = .now
            isPlaying = false
        }

        func togglePlaying() {
            if isPlaying { pause() } else { play() }
        }

        func setRate(_ rate: Double) {
            anchorRace = raceDate()
            anchorReal = .now
            self.rate = rate
        }

        func seek(to date: Date) {
            seeks += 1
            anchorRace = min(max(date, bounds.lowerBound), bounds.upperBound)
            anchorReal = .now
        }

        /// Seeks `seconds` of the race forward, or back when negative.
        func skip(by seconds: TimeInterval) {
            seek(to: raceDate() + seconds)
        }
    }
#endif
