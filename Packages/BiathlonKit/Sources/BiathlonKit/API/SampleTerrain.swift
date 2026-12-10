#if DEBUG
    import Foundation

    /// The terrain of the sample's loops, and how an athlete skis it: as a World Cup venue's, each
    /// loop length its own, some 40 % of it climbing, as much descending and the rest rolling, with
    /// the height difference, the largest climb and the total climb the IBU's rules allow and
    /// Lenzerheide's, Hochfilzen's or Östersund's loops have; the athlete's speed from the power they
    /// put out against gravity, the snow and the air, so that it changes all along a climb or a
    /// descent, as a GNSS trace of a race shows it.
    struct SampleTerrain: Sendable {
        /// A part of a loop as its designer draws it: how long, and how steep, in percent.
        struct Part {
            let metres: Double
            let grade: Double
        }

        /// What a loop climbs, as a homologation certificate gives it.
        struct Figures: Equatable, CustomStringConvertible {
            /// From the lowest point to the highest.
            let heightDifference: Double
            /// The largest climb, which only a flat part or a descent of 200 m or more ends.
            let maximumClimb: Double
            /// Every climb of the loop, added up.
            let totalClimb: Double
            /// The shares of the loop climbing, descending, and between, at more than 2 % either way.
            let climbing: Double
            let descending: Double

            var description: String {
                String(
                    format: "HD %.0f m, MC %.0f m, TC %.0f m, %.0f %% up, %.0f %% down", heightDifference,
                    maximumClimb, totalClimb, 100 * climbing, 100 * descending)
            }
        }

        /// The metres between two heights of the terrain.
        static let resolution = 2.5

        let lapMetres: Double
        /// Above the start, every `resolution` metres from the loop's start to its end, where the
        /// next lap starts again at the same height.
        let heights: [Double]

        /// The loop of `lapKm`, the same on every run.
        init(lapKm: Double) {
            lapMetres = lapKm * 1_000
            heights = Self.heights(of: Self.parts(lapKm: lapKm), metres: lapMetres)
        }

        /// The loops the sample's formats ski, made once.
        static let loops: [Int: SampleTerrain] = Dictionary(
            uniqueKeysWithValues: [2.0, 2.5, 3.0, 3.3, 4.0].map {
                (Int(($0 * 1_000).rounded()), SampleTerrain(lapKm: $0))
            })

        /// The loop of `lapKm`, made once for the lengths the formats ski.
        static func loop(lapKm: Double) -> SampleTerrain {
            loops[Int((lapKm * 1_000).rounded())] ?? SampleTerrain(lapKm: lapKm)
        }

        /// Above the start at `metre` of the lap, between two heights on the line joining them.
        func height(at metre: Double) -> Double {
            let position = min(max(metre, 0), lapMetres) / Self.resolution
            let low = min(Int(position), heights.count - 2)
            let share = position - Double(low)
            return heights[low] + (heights[low + 1] - heights[low]) * share
        }

        /// The loop's figures, as its homologation measures them from a survey every 10 m: a climb,
        /// as the IBU rules have it (1.4.10.2), runs on until a flat part or a descent of at least
        /// 200 m.
        var figures: Figures {
            let span = Int(10 / Self.resolution)
            let survey = stride(from: 0, through: heights.count - 1, by: span).map { heights[$0] }
            var total = 0.0
            var largest = 0.0
            var bottom = survey[0]
            var level = 0.0
            for (from, to) in zip(survey, survey.dropFirst()) {
                if to > from { total += to - from }
                // The metres since the terrain last climbed.
                level = to - from > 0.1 ? 0 : level + 10
                if level >= 200 { bottom = to }
                bottom = min(bottom, to)
                largest = max(largest, to - bottom)
            }
            let grades = zip(survey, survey.dropFirst()).map { ($1 - $0) / 10 }
            let count = Double(max(grades.count, 1))
            return Figures(
                heightDifference: (survey.max() ?? 0) - (survey.min() ?? 0), maximumClimb: largest,
                totalClimb: total, climbing: Double(grades.count { $0 > 0.02 }) / count,
                descending: Double(grades.count { $0 < -0.02 }) / count)
        }

        // MARK: Stretches

        /// A stretch of the loop a pack skis as one: a climb, where it strings out, or what lies
        /// between two climbs, where it gathers again.
        struct Stretch: Equatable {
            /// Its parts of the lap, from 0, of the metres `stretches(part:)` was given each.
            let parts: Range<Int>
            /// Whether the terrain climbs there, by more than 2 % on average.
            let climb: Bool
        }

        /// The loop's climbs and the stretches between them, from its start to its end, in parts of
        /// `part` metres: each climb as its designer laid it out (`parts(lapKm:)`), its parts steeper
        /// than 2 % in a row.
        func stretches(part: Double) -> [Stretch] {
            let layout = Self.parts(lapKm: lapMetres / 1_000)
            let scale = lapMetres / layout.reduce(0) { $0 + $1.metres }
            let count = Int((lapMetres / part).rounded(.up))
            var bounds = [0]
            var metres = 0.0
            var climbing: Bool?
            for item in layout {
                let climb = item.grade > 2
                if let climbing, climbing != climb { bounds.append(min(Int((metres / part).rounded()), count)) }
                climbing = climb
                metres += item.metres * scale
            }
            bounds.append(count)
            return zip(bounds, bounds.dropFirst()).filter { $0 < $1 }.map { from, to in
                let start = Double(from) * part
                let end = min(Double(to) * part, lapMetres)
                return Stretch(parts: from..<to, climb: (height(at: end) - height(at: start)) / (end - start) > 0.02)
            }
        }

        // MARK: Survey

        /// The heights a server could serve for the loop every `step` metres, from its start to its
        /// end: the course traced by GPS, or drawn on a map, and laid on a lidar terrain model. The
        /// trace's metres drift from the course's by up to some 15 m between the stadium's two ends,
        /// the model smooths what is shorter than some 20 m, and each height is off by `noise` metres
        /// on average, by `error(index)`, a draw of a standard normal law; rounded to the metre.
        func surveyed(step: Double, noise: Double, error: (Int) -> Double) -> [Double] {
            let count = max(1, Int((lapMetres / step).rounded()))
            return (0...count).map { index in
                let metre = min(Double(index) * step, lapMetres)
                // The trace's drift, nil at the stadium, where its ends are surveyed.
                let phase = 2 * Double.pi * metre / lapMetres
                let traced = min(max(metre + 12 * sin(phase) + 5 * sin(2 * phase + 1) - 5 * sin(1), 0), lapMetres)
                let smoothed = stride(from: -10.0, through: 10, by: Self.resolution).reduce(0.0) {
                    $0 + height(at: traced + $1)
                }
                let points = Double(Int(20 / Self.resolution) + 1)
                // Each point's error, the same at both ends of the loop.
                return (smoothed / points + noise * error(index % count)).rounded()
            }
        }

        // MARK: Layout

        /// Each loop as a course designer would lay it out at a World Cup venue: out of the stadium,
        /// a long climb early, then climbs and descents in turn, most of them 10 to 25 m high at 6 to
        /// 13 %, the long descent home and a last short climb, then the flat into the range. Each
        /// length its own, scaled to its total climb.
        static func parts(lapKm: Double) -> [Part] {
            let parts: [(Double, Double)]
            switch Int((lapKm * 10).rounded()) {
            case ...20:
                parts = [
                    (150, 0), (100, -2), (180, 7), (60, 11), (120, 1), (140, -6), (100, 2), (150, 8), (150, -7),
                    (120, -1), (140, 6), (60, 9), (180, -6), (90, -2), (120, 5), (140, -4), (100, 0),
                ]
            case ...25:
                parts = [
                    (150, 0), (80, -2), (240, 8), (80, 3), (160, -6), (100, 1), (180, 7), (70, 12), (170, -4),
                    (160, -8), (120, 0), (170, 7), (70, 2), (220, -7), (100, -2), (130, 6), (60, 9), (120, -5),
                    (100, -1), (100, 0),
                ]
            case ...30:
                parts = [
                    (150, 0), (100, -2), (260, 7), (90, 11), (120, 2), (180, -6), (100, 0), (200, 6), (110, 9),
                    (170, -4), (200, -8), (120, 1), (190, 7), (90, 2), (220, -7), (110, -3), (150, 6), (60, 9),
                    (140, -5), (90, -1), (130, 0),
                ]
            case ...33:
                parts = [
                    (150, 0), (120, -2), (280, 7), (80, 12), (140, 2), (200, -6), (120, 1), (200, 6), (80, 12),
                    (170, -3), (230, -8), (130, 0), (190, 7), (80, 3), (240, -8), (120, -2), (160, 6), (60, 10),
                    (150, -4), (110, -5), (130, 0),
                ]
            default:
                parts = [
                    (150, 0), (120, -2), (280, 7), (90, 12), (160, 2), (220, -6), (140, 1), (220, 6), (80, 12),
                    (200, -3), (250, -8), (140, 0), (200, 7), (100, 3), (260, -8), (130, -2), (180, 6), (70, 10),
                    (160, -4), (140, 1), (170, 6), (150, -7), (100, -2), (150, 0),
                ]
            }
            return parts.map { Part(metres: $0.0, grade: $0.1) }
        }

        /// A World Cup loop's total climb for its length, the rolls aside: within the IBU's bounds
        /// (Event and Competition Rules, table 1), about what Lenzerheide's, Hochfilzen's and
        /// Östersund's loops climb.
        static func totalClimb(lapKm: Double) -> Double {
            switch Int((lapKm * 10).rounded()) {
            case ...20: 60
            case ...25: 82
            case ...30: 100
            case ...33: 112
            default: 132
            }
        }

        /// The heights of `parts` stretched to `metres`, their climbs scaled to the loop's total
        /// climb and their descents so that the loop ends where it began; the breaks in grade rounded
        /// over some 30 m, as a groomed course's are; and the small rolls a piste bully leaves, a few
        /// tens of centimetres high, which no survey every 100 m sees.
        private static func heights(of parts: [Part], metres: Double) -> [Double] {
            let length = parts.reduce(0) { $0 + $1.metres }
            let scale = metres / length
            let rise = parts.reduce(0) { $0 + max($1.grade, 0) * $1.metres * scale / 100 }
            let drop = parts.reduce(0) { $0 - min($1.grade, 0) * $1.metres * scale / 100 }
            let climbScale = rise > 0 ? totalClimb(lapKm: metres / 1_000) / rise : 1
            let dropScale = drop > 0 ? rise * climbScale / drop : 1
            let count = Int((metres / resolution).rounded())
            // Each point's grade, part by part.
            var grades: [Double] = []
            var end = 0.0
            for part in parts {
                end += part.metres * scale
                let grade = part.grade / 100 * (part.grade > 0 ? climbScale : dropScale)
                while grades.count < count, (Double(grades.count) + 0.5) * resolution < end { grades.append(grade) }
            }
            while grades.count < count { grades.append(0) }
            // Rounded over 30 m, around the loop: its end is its start again.
            let half = Int(15 / resolution)
            let rounded = grades.indices.map { index in
                (-half...half).reduce(0.0) { $0 + grades[(index + $1 + count) % count] } / Double(2 * half + 1)
            }
            var heights = [0.0]
            for grade in rounded { heights.append(heights[heights.count - 1] + grade * resolution) }
            // The rolls, nil at the stadium's two ends.
            return heights.indices.map { index in
                let metre = Double(index) * resolution
                let fade = min(1, metre / 150, (metres - metre) / 150)
                let rolls =
                    0.25 * sin(2 * .pi * metre / 37 + 0.4) + 0.2 * sin(2 * .pi * metre / 61 + 2.1)
                    + 0.1 * sin(2 * .pi * metre / 23 + 4.4)
                return heights[index] - heights[count] * metre / metres + fade * rolls
            }
        }
    }

    // MARK: - Skiing

    /// How an athlete skis a loop: what they weigh with the rifle, how much harder than on the flat
    /// they push on a climb, how small they tuck on a descent, and how fast they dare take its curves.
    struct SampleSkier: Sendable {
        /// Kilograms, the rifle's 3.5 included.
        var mass: Double
        /// How much more power than on the flat the athlete puts out on a climb of 6 % or more: 0.4
        /// is 40 % more.
        var climbing: Double
        /// The air's drag area tucked on a descent, in square metres: some 0.5 standing up skating.
        var tuck: Double
        /// The fastest the athlete takes a descent's curves, in metres a second.
        var cornering: Double
    }

    extension SampleTerrain {
        /// A lap's effort beyond the athlete's: how hard they push along it, and how they set off and
        /// arrive.
        struct Lap {
            /// From a standstill, at the start or the tag, or a few metres a second off the range.
            var startSpeed: Double
            /// A share of the athlete's power at each metre of the lap: tiring on the climbs, a
            /// finishing sprint.
            var effort: (Double) -> Double
            /// Whether a shooting ends the lap: the athlete eases off before the range and skis
            /// into it slowly.
            var range: Bool
        }

        /// Gravity, in m/s².
        private static let gravity = 9.81
        /// Snow's friction under the skis.
        private static let friction = 0.035
        /// The air's density at a venue's altitude, in kg/m³.
        private static let air = 1.1
        /// The air's drag area of an athlete standing up skating, in m².
        private static let upright = 0.5

        /// How long `skier` takes over each `segment` metres of the lap, a multiple of `resolution`,
        /// at `flatSpeed` on the flat:
        /// the power that holds that speed there, more of it on a climb, less going down and none past
        /// some 4 % down or 10 m/s, against gravity, the snow and the air, momentum carried from a
        /// part to the next.
        func times(of skier: SampleSkier, flatSpeed: Double, lap: Lap, segment: Double) -> [TimeInterval] {
            let mass = skier.mass
            let drag = { (area: Double) in 0.5 * Self.air * area / mass }
            // Watts a kilogram that hold `flatSpeed` on the flat.
            let power = flatSpeed * (Self.friction * Self.gravity + drag(Self.upright) * flatSpeed * flatSpeed)
            let step = Self.resolution
            var speed = max(lap.startSpeed, 0.5)
            var times: [TimeInterval] = []
            var elapsed = 0.0
            var boundary = segment
            var metre = 0.0
            while metre < lapMetres - 1e-6 {
                let next = min(metre + step, lapMetres)
                let dx = next - metre
                let grade = (height(at: next) - height(at: metre)) / dx
                let angle = atan(grade)
                var push = power * lap.effort(metre)
                if grade >= 0 {
                    push *= 1 + skier.climbing * min(grade / 0.06, 1)
                } else {
                    push *= max(0, 1 + grade / 0.04)
                }
                // Beyond 9 m/s, skating no longer helps; the athlete tucks once they stop pushing.
                push *= min(max((10.5 - speed) / 1.5, 0), 1)
                let area = push < 0.3 * power ? skier.tuck : Self.upright
                let left = lapMetres - next
                if lap.range, left < 150 { push *= 0.75 }
                // The speed at the step's end, from the work done over it at the mean speed.
                var after = speed
                for _ in 0..<3 {
                    let mean = max((speed + after) / 2, 0.5)
                    let resist =
                        Self.gravity * (sin(angle) + Self.friction * cos(angle)) + drag(area) * mean * mean
                    after = sqrt(max(speed * speed + 2 * dx * (push / mean - resist), 1))
                }
                after = min(after, skier.cornering)
                if lap.range, left < 60 { after = min(after, 4 + 3 * left / 60) }
                elapsed += dx / ((speed + after) / 2)
                speed = after
                metre = next
                if metre >= boundary - 1e-6 || metre >= lapMetres - 1e-6 {
                    times.append(elapsed)
                    elapsed = 0
                    boundary += segment
                }
            }
            return times
        }
    }
#endif
