#if DEBUG
    import Foundation
    import Testing

    @testable import BiathlonKit

    /// The design lab's loops, and how its athletes ski them.
    struct SampleTerrainTests {
        /// Each loop within the IBU's bounds (Event and Competition Rules 1.4.10 and table 1): a height
        /// difference of 80 m at most, no climb above 50 m, the total climb of its length.
        @Test(arguments: [(2.0, 55.0, 80.0), (2.5, 70, 100), (3.0, 80, 120), (3.3, 90, 135), (4.0, 110, 160)])
        func eachLoopClimbsAsTheRulesAllow(lapKm: Double, low: Double, high: Double) {
            let terrain = SampleTerrain.loop(lapKm: lapKm)
            let figures = terrain.figures
            #expect(figures.heightDifference <= 80)
            #expect(figures.maximumClimb <= 50)
            #expect((low...high).contains(figures.totalClimb))
            #expect(figures.climbing > 0.3 && figures.descending > 0.3)
            #expect(abs(terrain.heights[0] - terrain.heights[terrain.heights.count - 1]) < 0.01)
        }

        /// A World Cup athlete climbs at some 5 m/s and descends at some 10, as GNSS measured them in
        /// a sprint (Luchsinger et al. 2019).
        @Test func climbsAndDescentsGoAsMeasured() {
            let terrain = SampleTerrain.loop(lapKm: 3.0)
            let skier = SampleSkier(mass: 78.5, climbing: 0.3, tuck: 0.27, cornering: 12.75)
            let lap = SampleTerrain.Lap(startSpeed: 3.5, effort: { _ in 1 }, range: true)
            let times = terrain.times(of: skier, flatSpeed: 8.2, lap: lap, segment: 25)
            var up = (metres: 0.0, seconds: 0.0)
            var down = (metres: 0.0, seconds: 0.0)
            for (index, time) in times.enumerated() {
                let from = Double(index) * 25
                let grade = (terrain.height(at: from + 25) - terrain.height(at: from)) / 25
                if grade > 0.05 { up = (up.metres + 25, up.seconds + time) }
                if grade < -0.05 { down = (down.metres + 25, down.seconds + time) }
            }
            #expect((4.5...5.5).contains(up.metres / up.seconds))
            #expect((9...11).contains(down.metres / down.seconds))
            #expect((6.5...7.3).contains(terrain.lapMetres / times.reduce(0, +)))
        }

        /// What packs ski as one: the whole lap, its climbs and what lies between them in turn.
        @Test(arguments: [2.0, 2.5, 3.0, 3.3, 4.0]) func theStretchesAlternateClimbs(lapKm: Double) {
            let terrain = SampleTerrain.loop(lapKm: lapKm)
            let stretches = terrain.stretches(part: 25)
            #expect(stretches.first?.parts.lowerBound == 0)
            #expect(stretches.last?.parts.upperBound == Int((terrain.lapMetres / 25).rounded(.up)))
            #expect(
                zip(stretches, stretches.dropFirst()).allSatisfy {
                    $0.parts.upperBound == $1.parts.lowerBound && $0.climb != $1.climb
                })
            #expect(stretches.count { $0.climb } >= 4)
        }

        /// The heights served: one every `step` metres, the same at both ends of the loop, never far
        /// from the terrain, but not the terrain.
        @Test(arguments: [50.0, 100, 200]) func theHeightsServedAreASurvey(step: Double) {
            let run = SampleRaceRun(start: Date(timeIntervalSince1970: 1_800_000_000), format: .sprint)
            let terrain = SampleTerrain.loop(lapKm: run.course.lapKm)
            let heights = run.lapHeights(step: step)
            #expect(heights.count == Int((terrain.lapMetres / step).rounded()) + 1)
            #expect(heights.first == heights.last)
            let errors = heights.indices.map { abs(heights[$0] - terrain.height(at: Double($0) * step)) }
            #expect(errors.allSatisfy { $0 < 8 })
            #expect(errors.contains { $0 >= 1 })
        }
    }
#endif
