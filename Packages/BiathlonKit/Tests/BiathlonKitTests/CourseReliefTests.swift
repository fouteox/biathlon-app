import Foundation
import Testing

@testable import BiathlonKit

/// `Fixtures/course.json` is Hochfilzen's course as the server serves it (`server/src/courses.json`),
/// and the rules' cases are those of `server/test/courses.test.ts`.
struct CourseReliefTests {
    static func served() throws -> String {
        let url = try #require(
            Bundle.module.url(forResource: "course", withExtension: "json", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func hochfilzen() throws -> CourseRelief {
        try JSONDecoder().decode(CourseRelief.self, from: Data(served().utf8))
    }

    /// Hochfilzen's 2.5 km loop.
    static func loop() throws -> CourseRelief.Loop {
        try #require(hochfilzen().loop(km: 2.5))
    }

    /// Within `toBeCloseTo(_, 6)` of the server's tests.
    static func close(_ value: Double, _ expected: Double) -> Bool {
        abs(value - expected) < 0.000_000_5
    }

    // MARK: The server's course

    @Test func decodesTheServersCourse() throws {
        let course = try Self.hochfilzen()
        #expect(course.venue == "hochfilzen")
        #expect(course.name == "Hochfilzen")
        #expect(course.organizers == ["Hochfilzen"])
        #expect(course.nation == "AUT")
        #expect(course.season == "2627")
        #expect(
            course.attribution == [
                "Elevation: Land Tirol, data.tirol.gv.at, CC BY 4.0", "Placement: © OpenStreetMap contributors, ODbL",
            ])
        let loop = try #require(course.loops.first)
        #expect(course.loops.count == 1)
        #expect((loop.km, loop.length, loop.step) == (2.5, 2437, 50))
        #expect((loop.heights.count, loop.climbs.count, loop.descents.count) == (50, 49, 49))
        #expect((loop.heights.first, loop.heights.last) == (1010.5, 1010.4))
        #expect((loop.climb, loop.heightDifference, loop.maxClimb, loop.maxGrade) == (85, 32, 26, 16))
        #expect(loop.verified)
    }

    /// The rules index the heights and climbs, and divide by the lengths.
    @Test(arguments: [
        #""km":0,"length":2437,"step":50,"heights":[1000,1000],"climbs":[0],"descents":[0]"#,
        #""km":2.5,"length":0,"step":50,"heights":[1000,1000],"climbs":[0],"descents":[0]"#,
        #""km":2.5,"length":2437,"step":0,"heights":[1000,1000],"climbs":[0],"descents":[0]"#,
        #""km":2.5,"length":2437,"step":50,"heights":[1000],"climbs":[],"descents":[]"#,
        #""km":2.5,"length":2437,"step":50,"heights":[1000,1001],"climbs":[1],"descents":[]"#,
        #""km":2.5,"length":2437,"step":50,"heights":[1000,1001,1002],"climbs":[1],"descents":[0]"#,
    ])
    func refusesALoopItsRulesCantRead(profile: String) {
        let loop = #"{\#(profile),"climb":1,"heightDifference":1,"maxClimb":1,"maxGrade":1,"verified":true}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(CourseRelief.Loop.self, from: Data(loop.utf8)) }
    }

    @Test func loadsAVenuesCourseByItsEventsOrganizer() async throws {
        let server = ServerStub(["GET /v1/courses/Hochfilzen": [.init(200, try Self.served())]])
        #expect(try await server.client.course(venue: "Hochfilzen") == Self.hochfilzen())
    }

    /// The server's 404, where the app keeps a flat course.
    @Test func aVenueWithoutDataHasAFlatCourse() async throws {
        let server = ServerStub([
            "GET /v1/courses/Le%20Grand%20Bornand": [.init(404, #"{"error":"no course for this venue"}"#)],
            "GET /v1/courses/%C3%96stersund": [.init(404, #"{"error":"no course for this venue"}"#)],
            "GET /v1/courses/a%2Fb": [.init(404, #"{"error":"no course for this venue"}"#)],
        ])
        for venue in ["Le Grand Bornand", "Östersund", "a/b"] {
            #expect(try await server.client.course(venue: venue) == nil)
        }
    }

    @Test func aFailedLoadCarriesTheStatus() async {
        let server = ServerStub(["GET /v1/courses/hochfilzen": [.init(503)]])
        let error = await #expect(throws: ServerError.self) { try await server.client.course(venue: "hochfilzen") }
        guard case .http(503, nil) = error else {
            Issue.record("Unexpected error \(String(describing: error))")
            return
        }
    }

    @Test func anUnreadableCourseNamesTheRoute() async {
        let server = ServerStub(["GET /v1/courses/hochfilzen": [.init(200, #"{"venue":"hochfilzen"}"#)]])
        let error = await #expect(throws: ServerError.self) { try await server.client.course(venue: "hochfilzen") }
        guard case .decoding("v1/courses/hochfilzen", _) = error else {
            Issue.record("Unexpected error \(String(describing: error))")
            return
        }
    }

    // MARK: loopOf

    @Test func takesTheVenuesLoopWithin250MetresOfTheRaces() throws {
        let course = try Self.hochfilzen()
        #expect(course.loop(km: 2.5)?.km == 2.5)
        #expect(course.loop(km: 2.4)?.km == 2.5)
        #expect(course.loop(km: 4) == nil)
    }

    /// "6 x 2.5km green", Lenzerheide's C82, 2025-26: six loops for four shootings.
    @Test func aMassStart60FindsItsLoop() throws {
        let lapKm = try #require(RaceFormat.lapKm(raceID: "BT2526SIBUCP03SMM6", km: "15", shootings: 4))
        #expect(try Self.hochfilzen().loop(km: lapKm)?.km == 2.5)
    }

    // MARK: The loop the track reads

    /// A format of `lapKm`, as a sprint's.
    static func format(lapKm: Double?) -> RaceFormat {
        RaceFormat(
            laps: [3], lapKm: lapKm, positions: [.prone, .standing], spareRounds: 0, penalty: .loop(metres: 150),
            start: .interval)
    }

    /// Hochfilzen's 2.5 km loop for the 2.5 km laps of a women's sprint, as `loop(km:)` finds it.
    @Test func theTrackReadsTheVerifiedLoopOfTheRacesLap() throws {
        let course = try Self.hochfilzen()
        #expect(course.verifiedLoop(for: Self.format(lapKm: 2.5)) == course.loop(km: 2.5))
        #expect(course.verifiedLoop(for: Self.format(lapKm: 2.4))?.km == 2.5)
    }

    /// Decision 3 of the port: verified loops only, the track flat otherwise.
    @Test func theTrackReadsNoLoopUnverifiedMissingOrOfALapNotKnown() throws {
        let course = try Self.hochfilzen()
        #expect(course.verifiedLoop(for: Self.format(lapKm: 3.3)) == nil)
        #expect(course.verifiedLoop(for: Self.format(lapKm: nil)) == nil)
        let loop = try Self.loop()
        let unverified = CourseRelief.Loop(
            km: loop.km, length: loop.length, step: loop.step, heights: loop.heights, climbs: loop.climbs,
            descents: loop.descents, climb: loop.climb, heightDifference: loop.heightDifference,
            maxClimb: loop.maxClimb, maxGrade: loop.maxGrade, verified: false)
        let oestersund = CourseRelief(
            venue: "oestersund", name: "Östersund", organizers: ["Oestersund"], nation: "SWE", season: "2526",
            trace: course.trace, elevation: course.elevation, attribution: course.attribution, loops: [unverified])
        #expect(oestersund.loop(km: 2.5) == unverified)
        #expect(oestersund.verifiedLoop(for: Self.format(lapKm: 2.5)) == nil)
    }

    /// The server's source loads the course as the client does, `nil` on a 404.
    @Test func theServersSourceLoadsAVenuesCourse() async throws {
        let server = ServerStub([
            "GET /v1/courses/Hochfilzen": [.init(200, try Self.served())],
            "GET /v1/courses/Ruhpolding": [.init(404, #"{"error":"no course for this venue"}"#)],
        ])
        let courses = server.client.courses
        #expect(try await courses.course(venue: "Hochfilzen") == Self.hochfilzen())
        #expect(try await courses.course(venue: "Ruhpolding") == nil)
    }

    // MARK: lapPosition

    /// The IBU's live feed for a sprint of 3 × 2.5 km: the range's entry at 2370 m and 4870 m, the
    /// point after it at 5000 m.
    @Test func placesAPointOfTheRaceInItsLapCountedAtTheNominalLength() throws {
        let loop = try Self.loop()
        #expect(loop.lapPosition(metresFromStart: 400) == (0, 400))
        #expect(loop.lapPosition(metresFromStart: 2370) == (0, 2370))
        #expect(loop.lapPosition(metresFromStart: 4870) == (1, 2370))
        #expect(loop.lapPosition(metresFromStart: 5000) == (2, 0))
    }

    // MARK: heightAt

    @Test func readsTheHeightsAtTheLapsStartAndEndStretchedToTheTrace() throws {
        let loop = try Self.loop()
        let last = try #require(loop.heights.last)
        #expect(loop.height(at: 0) == loop.heights[0])
        #expect(Self.close(loop.height(at: loop.km * 1_000), last))
        // The second height sits a step along the trace, a little further by the nominal length.
        #expect(Self.close(loop.height(at: loop.step * loop.km * 1_000 / loop.length), loop.heights[1]))
    }

    @Test func interpolatesBetweenTwoHeightsAndHoldsPastTheLapsEnds() throws {
        let loop = try Self.loop()
        let last = try #require(loop.heights.last)
        let midway = loop.step / 2 * loop.km * 1_000 / loop.length
        #expect(Self.close(loop.height(at: midway), (loop.heights[0] + loop.heights[1]) / 2))
        #expect(loop.height(at: -10) == loop.heights[0])
        #expect(Self.close(loop.height(at: 99_999), last))
    }

    // MARK: reliefBetween

    static let splits: [Double] = [0, 400, 700, 1_000, 1_500, 1_900, 2_370, 2_500]

    @Test func givesAWholeLapTheLoopsClimbAndDescent() throws {
        let loop = try Self.loop()
        let lap = loop.relief(from: 0, to: loop.km * 1_000)
        #expect(Self.close(lap.climb, loop.climbs.reduce(0, +)))
        #expect(Self.close(lap.descent, loop.descents.reduce(0, +)))
    }

    @Test func addsUpBetweenConsecutiveTimingPoints() throws {
        let loop = try Self.loop()
        let legs = zip(Self.splits, Self.splits.dropFirst()).map { loop.relief(from: $0, to: $1) }
        #expect(Self.close(legs.map(\.climb).reduce(0, +), loop.climbs.reduce(0, +)))
        #expect(Self.close(legs.map(\.descent).reduce(0, +), loop.descents.reduce(0, +)))
    }

    @Test func climbsAtLeastTheHeightGainedBumpsBetweenHeightsIncluded() throws {
        let loop = try Self.loop()
        for (from, to) in zip(Self.splits, Self.splits.dropFirst()) {
            let relief = loop.relief(from: from, to: to)
            let gain = loop.height(at: to) - loop.height(at: from)
            // A cut step counts for its share of its climb, not for the heights it is cut at.
            #expect(relief.climb >= gain - 0.5)
            #expect(relief.descent >= -gain - 0.5)
        }
    }

    @Test func countsAStepCutByThePointsForTheShareItCovers() {
        let loop = CourseRelief.Loop(
            km: 0.1, length: 100, step: 50, heights: [0, 4, 0], climbs: [6, 1], descents: [2, 5], climb: 7,
            heightDifference: 4, maxClimb: 4, maxGrade: 10, verified: false)
        #expect(loop.relief(from: 25, to: 75) == (3.5, 3.5))
        #expect(loop.relief(from: 0, to: 100) == (7, 7))
        #expect(loop.relief(from: 60, to: 60) == (0, 0))
    }
}

#if DEBUG
    /// The sample's venues, for the screens without the server.
    struct SampleCourseTests {
        /// Event and Competition Rules, 1.4.10: a loop's total climb by its length, and for every loop
        /// a height difference of at most 80 m and no single climb above 50 m.
        static let totalClimb: [Double: ClosedRange<Double>] = [
            2: 55...80, 2.5: 70...100, 3: 80...120, 3.3: 90...135, 4: 110...160,
        ]

        /// Every race of the sample finds its lap's relief at its venue, by the event's `Organizer`.
        @Test(arguments: Circuit.allCases) func everyRaceFindsItsLoop(circuit: Circuit) async throws {
            let now = date("2027-01-20T12:00:00Z")
            let client = IBUClient.sample(now: now)
            for event in try await client.events(season: .containing(now), circuit: circuit) {
                let organizer = try #require(event.organizer)
                let course = try #require(CourseRelief.sample(venue: organizer))
                #expect(course.name == event.organizer)
                #expect(course.nation == event.nation)
                for race in try await client.competitions(eventID: event.id) {
                    let lapKm = try #require(RaceFormat(race)?.lapKm)
                    #expect(course.loop(km: lapKm)?.verified == true, "\(race.id)")
                }
            }
        }

        @Test func findsAVenueByOurKeyAndNoneOutsideTheSample() {
            #expect(CourseRelief.sample(venue: "lac blanc")?.name == "Lac-Blanc")
            #expect(CourseRelief.sample(venue: "Hochfilzen") == nil)
            #expect(CourseRelief.sample(venue: "") == nil)
        }

        /// The source the app reads without the server: the sample's venues, none other.
        @Test func theSampleSourceServesTheSampleVenues() async throws {
            #expect(try await CourseSource.sample.course(venue: "Lac-Blanc") == CourseRelief.sample(venue: "Lac-Blanc"))
            #expect(try await CourseSource.sample.course(venue: "Hochfilzen") == nil)
        }

        /// As the server's tests check its data.
        @Test func theLoopsAreShapedAsTheServersAndWithinTheRules() throws {
            let course = try #require(CourseRelief.sample(venue: "Nordvik"))
            #expect(!course.attribution.isEmpty)
            for loop in course.loops {
                #expect(abs(loop.length - loop.km * 1_000) <= loop.km * 100)
                #expect(Double(loop.heights.count - 2) * loop.step < loop.length)
                #expect(loop.length <= Double(loop.heights.count - 1) * loop.step + 1)
                #expect(loop.climbs.count == loop.heights.count - 1)
                #expect(loop.descents.count == loop.heights.count - 1)
                for index in loop.climbs.indices {
                    let difference = loop.heights[index + 1] - loop.heights[index]
                    #expect(abs(loop.climbs[index] - loop.descents[index] - difference) < 0.05)
                }
                #expect(abs(loop.climb - loop.climbs.reduce(0, +)) <= 1)
                #expect(loop.heightDifference >= loop.heights.max()! - loop.heights.min()! - 1)
                #expect(loop.maxClimb <= loop.heightDifference)
                #expect(loop.maxGrade > 0 && loop.maxGrade < 40)
                #expect(try #require(Self.totalClimb[loop.km]).contains(loop.climb), "\(loop.km) km")
                #expect(loop.heightDifference <= 80)
                #expect(loop.maxClimb <= 50)
                // The lap ends where it starts, as on a real venue's.
                #expect(abs(loop.heights[0] - loop.heights[loop.heights.count - 1]) < 0.15)
            }
        }
    }
#endif
