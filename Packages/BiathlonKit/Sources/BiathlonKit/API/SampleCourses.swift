#if DEBUG
    import Foundation

    extension CourseRelief {
        /// The relief of a venue of `IBUClient.sample(now:)`'s calendar, by its events' `Organizer` or
        /// our key for it, as `ServerClient.course(venue:)` gives a venue's: what the sample's races
        /// are run on, without the server. `nil` for any other venue, as on the server.
        ///
        /// The profile is fictional and the same at every venue: a loop of each length the rules give
        /// a lap, from 2 to 4 km, each a swell with two hills a kilometre on it, climbing 34 m a
        /// kilometre. Its figures stay within the rules, so the loops count as verified.
        public static func sample(venue: String) -> CourseRelief? {
            // The calendar's places are the same every season.
            let season = SeasonID(start: 2026)
            let events = Circuit.allCases.flatMap { SampleCircuits.events(of: season, circuit: $0) }
            guard let event = events.first(where: { key(of: $0.place) == key(of: venue) }) else { return nil }
            return CourseRelief(
                venue: key(of: event.place), name: event.place, organizers: [event.place], nation: event.nation,
                season: season.rawValue, trace: "Fictional", elevation: "Fictional",
                attribution: ["Fictional relief, for the sample data"], loops: [2, 2.5, 3, 3.3, 4].map(sampleLoop(km:)))
        }

        /// As the server keys a venue: "lac blanc" for "Lac-Blanc".
        private static func key(of place: String) -> String {
            place.lowercased().replacing(/[^a-z0-9]+/, with: " ").trimmingCharacters(in: .whitespaces)
        }

        /// A loop of `km`, 2 % shorter along its trace, with a height every 50 m and figures summed
        /// from them, to a tenth of a metre as the server's.
        private static func sampleLoop(km: Double) -> Loop {
            let length = (km * 980).rounded()
            let step = 50.0
            let along = Array(stride(from: 0, to: length, by: step)) + [length]
            let hills = (2 * km).rounded()
            let shape = along.map { metres in
                let turn = 2 * Double.pi * metres / length
                return sin(turn) + 0.4 * sin(hills * turn + 1)
            }
            let rise = zip(shape, shape.dropFirst()).map { max($1 - $0, 0) }.reduce(0, +)
            let heights = shape.map { tenths(900 + 34 * km / rise * $0) }
            let differences = zip(heights, heights.dropFirst()).map { tenths($1 - $0) }
            let climbs = differences.map { max($0, 0) }
            // Each single climb, a run of steps up until a step down.
            var runs = [0.0]
            for difference in differences {
                if difference > 0 { runs[runs.count - 1] += difference } else if difference < 0 { runs.append(0) }
            }
            let grades = differences.indices.map { abs(differences[$0]) / (along[$0 + 1] - along[$0]) * 100 }
            return Loop(
                km: km, length: length, step: step, heights: heights, climbs: climbs,
                descents: differences.map { max(-$0, 0) }, climb: climbs.reduce(0, +).rounded(),
                heightDifference: (heights.max()! - heights.min()!).rounded(), maxClimb: runs.max()!.rounded(),
                maxGrade: grades.max()!.rounded(), verified: true)
        }

        private static func tenths(_ metres: Double) -> Double { (metres * 10).rounded() / 10 }
    }

    extension CourseSource {
        /// The sample's venues (`CourseRelief.sample(venue:)`), without the server.
        public static let sample = CourseSource { venue in CourseRelief.sample(venue: venue) }
    }
#endif
