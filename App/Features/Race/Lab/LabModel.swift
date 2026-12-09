#if DEBUG
    import BiathlonKit
    import Foundation
    import Observation

    /// How the lab was launched: `--live-lab [variant]`, with `--sample-speed <rate>`, `--lab-at
    /// <seconds into the race>` and `--lab-field <athletes>`. Without a variant, the gallery.
    struct LiveLabLaunch {
        let variant: LabVariant?
        let speed: Double
        /// How far into the race the lab opens.
        let raceSeconds: TimeInterval
        let fieldSize: Int

        init?(arguments: [String]) {
            guard let flag = arguments.firstIndex(of: "--live-lab") else { return nil }
            variant = arguments.dropFirst(flag + 1).first.flatMap(LabVariant.init(rawValue:))
            speed = AppDelegate.liveRaceSpeed(arguments: arguments)
            func value(after name: String) -> String? {
                arguments.firstIndex(of: name).flatMap { arguments.dropFirst($0 + 1).first }
            }
            raceSeconds = value(after: "--lab-at").flatMap(TimeInterval.init) ?? 19 * 60
            fieldSize = value(after: "--lab-field").flatMap(Int.init).map { min(max($0, 2), 120) } ?? 40
        }
    }

    /// What every variant of the lab reads: the sample's race as it is at the clock's date, the
    /// clock, the course, and the reader's favorites.
    @Observable final class LabModel {
        let run: SampleRaceRun
        let clock: LabClock
        let course: LabCourse
        /// One favorite athlete, MARTEL H., so the variants show how they stand out.
        let favorites = FavoriteSet(athleteIDs: ["BTFRASM02"], nations: [])
        /// The race at the clock's date, to the second of the race.
        private(set) var race: LiveRace

        init(launch: LiveLabLaunch) {
            let now = Date.now
            let start = now - launch.raceSeconds
            run = SampleRaceRun(start: start, fieldSize: launch.fieldSize)
            clock = LabClock(bounds: start...run.end, at: now, rate: launch.speed)
            let race = run.race(at: now)
            self.race = race
            course = LabCourse(race: race)
        }

        /// When the first athlete reaches each range: the replay's chapters.
        var rangeOpenings: [Date] { run.rangeOpenings }

        /// Keeps `race` at the clock's date, a second of the race at a time, until cancelled, and
        /// pauses the clock at the last finish, as a video player stops at the end.
        func follow() async {
            while !Task.isCancelled {
                let raceDate = clock.raceDate()
                if clock.isPlaying, raceDate >= clock.bounds.upperBound { clock.pause() }
                let date = Date(timeIntervalSince1970: raceDate.timeIntervalSince1970.rounded(.down))
                if race.updatedAt != date { race = run.race(at: date) }
                // Often enough that a seek shows at once, whatever the rate.
                try? await Task.sleep(for: .seconds(min(0.1, max(0.05, 1 / clock.rate))))
            }
        }

        /// Where each athlete is at `date`, in the race's order.
        func positions(at date: Date) -> [(athlete: LiveRace.Athlete, position: LabPosition)] {
            race.athletes.map { ($0, course.position(of: $0, in: race, at: date)) }
        }
    }
#endif
