#if DEBUG
    import BiathlonKit
    import Foundation
    import Observation

    /// How the lab was launched: `--live-lab [variant]`, with `--sample-speed <rate>`, `--lab-at
    /// <seconds into the race>`, `--lab-format <sprint|poursuite|mass-start|individuel|relais>` and
    /// `--lab-field <athletes, or relay teams>`, and `--lab-more-outs` for a few more out of the race.
    /// `--lab-feed-every <seconds>` has the race told only that often, as after a feed silent that
    /// long, a reconnection, or the app back in front.
    /// Without a variant, the gallery. With `--lab-measure` and no variant, no mockup: the table of how
    /// far each estimator places the dots from the athletes (`LabMeasure`).
    /// `--lab-pushed` pushes the mockup over the gallery, as the app pushes the race screen, and
    /// `--lab-width <points>` narrows the screen. To set a change against what it replaced, on the same
    /// build: `--lab-pin-top`, `--lab-bar-raised`, `--lab-arrivals-slide`, `--lab-board-gap`,
    /// `--lab-board-unsettled`, `--lab-board-together`, `--lab-board-unwatched`,
    /// `--lab-board-undecided` and `--lab-board-same-pass`, each told where it acts. To place the list
    /// and watch it: `--lab-scroll-to <points>`, `--lab-scroll-end`, `--lab-scroll-out`,
    /// `--lab-bring <seconds>`, `--lab-board-drag <points>`, which scrolls the list during a board's
    /// wait, and `--lab-scroll-probe`, which prints what the list does at each frame.
    struct LiveLabLaunch {
        let variant: LabVariant?
        let speed: Double
        /// How far into the race the lab opens.
        let raceSeconds: TimeInterval
        let format: SampleRaceRun.Format
        /// The format's World Cup field unless asked.
        let fieldSize: Int?
        /// A relay team and a leader out of the race besides any day's.
        var moreOuts = false
        /// How often the race is told, in seconds of the race: every second, as the server sends it.
        var feedEvery = 1
        /// The screen this wide, in points, rather than the simulator's: 375 for the narrowest iPhones.
        var width: CGFloat?

        /// Whether the mockup is pushed over the gallery, as the app pushes the race screen, its bar
        /// holding the back button and the Live Activity toggle.
        static let pushed = ProcessInfo.processInfo.arguments.contains("--lab-pushed")

        init?(arguments: [String]) {
            guard let flag = arguments.firstIndex(of: "--live-lab") else { return nil }
            variant = arguments.dropFirst(flag + 1).first.flatMap(LabVariant.init(rawValue:))
            speed = AppDelegate.liveRaceSpeed(arguments: arguments)
            func value(after name: String) -> String? {
                arguments.firstIndex(of: name).flatMap { arguments.dropFirst($0 + 1).first }
            }
            raceSeconds = value(after: "--lab-at").flatMap(TimeInterval.init) ?? 19 * 60
            format = value(after: "--lab-format").flatMap(SampleRaceRun.Format.init(rawValue:)) ?? .sprint
            fieldSize = value(after: "--lab-field").flatMap(Int.init).map { min(max($0, 2), 120) }
            moreOuts = arguments.contains("--lab-more-outs")
            feedEvery = value(after: "--lab-feed-every").flatMap(Int.init).map { max(1, $0) } ?? 1
            width = value(after: "--lab-width").flatMap(Double.init).map { CGFloat($0) }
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
        /// How often the race is told, in seconds of the race.
        let feedEvery: Int

        init(launch: LiveLabLaunch) {
            let now = Date.now
            let start = now - launch.raceSeconds
            run = SampleRaceRun(
                start: start, format: launch.format, fieldSize: launch.fieldSize, moreOuts: launch.moreOuts)
            clock = LabClock(bounds: start...run.end, at: now, rate: launch.speed)
            race = run.race(at: now)
            course = LabCourse(run: run)
            feedEvery = launch.feedEvery
        }

        /// When the first athlete reaches each range: the replay's chapters.
        var rangeOpenings: [Date] { run.rangeOpenings }

        /// The race's name in the title: "Sprint hommes".
        var title: String {
            switch run.format {
            case .sprint: "Sprint hommes"
            case .pursuit: "Poursuite hommes"
            case .massStart: "Mass start hommes"
            case .individual: "Individuel hommes"
            case .relay: "Relais hommes"
            }
        }

        /// The format under the place: "Sprint 10 km · 3 tours, 2 tirs".
        var formatSummary: String {
            // As the IBU names the race: the laps' 9,9 km make a sprint of 10.
            func km(_ km: Double) -> String {
                ((km * 2).rounded() / 2).formatted(.number.precision(.fractionLength(0...1)).locale(LabText.locale))
                    + " km"
            }
            let laps = "\(course.laps) tours, \(course.shootingsPerLeg) tirs"
            switch run.format {
            case .sprint: return "Sprint \(km(course.totalKm)) · \(laps)"
            case .pursuit: return "Poursuite \(km(course.totalKm)) · \(laps)"
            case .massStart: return "Mass start \(km(course.totalKm)) · \(laps)"
            case .individual: return "Individuel \(km(course.totalKm)) · \(laps), 1 min par faute"
            case .relay: return "Relais 4 × \(km(course.totalKm)) · \(laps) par relayeur"
            }
        }

        /// Keeps `race` at the clock's date, a second of the race at a time, until cancelled, and
        /// pauses the clock at the last finish, as a video player stops at the end.
        func follow() async {
            while !Task.isCancelled {
                let raceDate = clock.raceDate()
                if clock.isPlaying, raceDate >= clock.bounds.upperBound { clock.pause() }
                var date = Date(timeIntervalSince1970: raceDate.timeIntervalSince1970.rounded(.down))
                if feedEvery > 1 {
                    let told = (raceDate.timeIntervalSince(run.start) / Double(feedEvery)).rounded(.down)
                    date = run.start + told * Double(feedEvery)
                }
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
