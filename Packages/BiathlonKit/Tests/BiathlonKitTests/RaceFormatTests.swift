import Foundation
import Testing

@testable import BiathlonKit

/// Each format from the races of the IBU's calendar, as the server's archive gave them on 2026-12-10.
struct RaceFormatTests {
    /// A row of `Competitions?EventId=` with its format's fields.
    func calendarRace(
        _ id: String, km: String, start: String, shootings: Int, positions: String, spares: Int = 0,
        penalty: Int = 0, legs: Int = 0
    ) throws -> RaceFormat {
        let race: Competition = try decode(
            #"{"RaceId":"\#(id)","ShortDescription":"\#(id)","StartTime":"2026-12-12T12:00:00Z","km":"\#(km)","#
                + #""StartMode":"\#(start)","NrShootings":\#(shootings),"ShootingPositions":"\#(positions)","#
                + #""NrSpareRounds":\#(spares),"PenaltySeconds":\#(penalty),"NrLegs":\#(legs)}"#)
        return try #require(RaceFormat(race))
    }

    static let prone = RaceFormat.Position.prone
    static let standing = RaceFormat.Position.standing
    static let proneStanding = [prone, standing]
    static let proneProneStandingStanding = [prone, prone, standing, standing]

    @Test func sprint() throws {
        let men = try calendarRace("BT2627SWRLCP01SMSP", km: "10", start: "I", shootings: 2, positions: "PS")
        let women = try calendarRace("BT2627SWRLCP01SWSP", km: "7.5", start: "I", shootings: 2, positions: "PS")
        #expect(
            men
                == RaceFormat(
                    laps: [3], lapKm: 3.3, positions: Self.proneStanding, spareRounds: 0, penalty: .loop(metres: 150),
                    start: .interval))
        #expect(women.lapKm == 2.5)
        #expect(men.rangeLaps() == [1, 2])
    }

    @Test func pursuit() throws {
        let men = try calendarRace("BT2627SWRLCP02SMPU", km: "12.5", start: "P", shootings: 4, positions: "PPSS")
        let women = try calendarRace("BT2627SWRLCP02SWPU", km: "10", start: "P", shootings: 4, positions: "PPSS")
        #expect(
            men
                == RaceFormat(
                    laps: [5], lapKm: 2.5, positions: Self.proneProneStandingStanding, spareRounds: 0,
                    penalty: .loop(metres: 150), start: .pursuit))
        #expect(women.lapKm == 2)
        #expect(men.rangeLaps() == [1, 2, 3, 4])
    }

    /// A miss costs a minute, 45 seconds in a short individual: `competitions.json` has the men's individual.
    @Test func individual() throws {
        let races: [Competition] = try DecodingTests().fixture("competitions")
        let individual = try #require(RaceFormat(races[0]))
        let short = try calendarRace(
            "BT2627SIBUCP02SMSI", km: "15", start: "I", shootings: 4, positions: "PSPS", penalty: 45)
        #expect(
            individual
                == RaceFormat(
                    laps: [5], lapKm: 4, positions: [Self.prone, Self.standing, Self.prone, Self.standing],
                    spareRounds: 0, penalty: .time(seconds: 60), start: .interval))
        #expect(short.lapKm == 3)
        #expect(short.penalty == .time(seconds: 45))
    }

    @Test func massStart() throws {
        let men = try calendarRace("BT2627SWRLCP03SMMS", km: "15", start: "M", shootings: 4, positions: "PPSS")
        let women = try calendarRace("BT2627SWRLCP03SWMS", km: "12.5", start: "M", shootings: 4, positions: "PPSS")
        #expect(
            men
                == RaceFormat(
                    laps: [5], lapKm: 3, positions: Self.proneProneStandingStanding, spareRounds: 0,
                    penalty: .loop(metres: 150), start: .mass))
        #expect(women.lapKm == 2.5)
    }

    /// Six laps for four shootings, half the field skiing the extra one before its first shooting.
    @Test func massStart60() throws {
        let men = try calendarRace("BT2627SIBUCP02SMM6", km: "15", start: "M", shootings: 4, positions: "PPSS")
        let women = try calendarRace("BT2627SIBUCP02SWM6", km: "12", start: "M", shootings: 4, positions: "PPSS")
        #expect(
            men
                == RaceFormat(
                    laps: [6], lapKm: 2.5, positions: Self.proneProneStandingStanding, spareRounds: 0,
                    penalty: .loop(metres: 150), start: .mass))
        #expect(women.laps == [6])
        #expect(women.lapKm == 2)
        #expect(men.rangeLaps() == [1, 3, 4, 5])
        #expect(men.rangeLaps(skippingFirstRange: true) == [2, 3, 4, 5])
    }

    /// Spare rounds, and a leg's distance in `km`.
    @Test func relay() throws {
        let men = try calendarRace(
            "BT2627SWRLCP02SMRL", km: "4x7.5", start: "M", shootings: 2, positions: "PS", spares: 3, legs: 4)
        let mixed = try calendarRace(
            "BT2627SWRLCP01MXRL", km: "4x6", start: "M", shootings: 2, positions: "PS", spares: 3, legs: 4)
        #expect(
            men
                == RaceFormat(
                    laps: [3, 3, 3, 3], lapKm: 2.5, positions: Self.proneStanding, spareRounds: 3,
                    penalty: .loop(metres: 150), start: .mass))
        #expect(men.legs == 4)
        #expect(mixed.lapKm == 2)
        #expect(men.rangeLaps() == [1, 2])
    }

    /// A 75 m penalty loop, legs handed over at the range but the last, and no distance to tell a lap.
    @Test func singleMixedRelay() throws {
        let race = try calendarRace(
            "BT2627SWRLCP01MXSR", km: "", start: "M", shootings: 2, positions: "PS", spares: 3, legs: 4)
        #expect(
            race
                == RaceFormat(
                    laps: [2, 2, 2, 3], lapKm: nil, positions: Self.proneStanding, spareRounds: 3,
                    penalty: .loop(metres: 75), start: .mass))
    }

    /// The fields a race lacks come from its kind: `competitions.json`'s relay has only its legs,
    /// its shootings and its distance.
    @Test func missingFieldsComeFromTheKind() throws {
        let races: [Competition] = try DecodingTests().fixture("competitions")
        #expect(
            RaceFormat(races[1])
                == RaceFormat(
                    laps: [3, 3, 3, 3], lapKm: 2.5, positions: Self.proneStanding, spareRounds: 3,
                    penalty: .loop(metres: 150), start: .mass))
        let bare: Competition = try decode(race("BT2627SWRLCP01SWIN", start: "2026-11-27T13:30:00Z"))
        let format = try #require(RaceFormat(bare))
        #expect(format.laps == [5])
        #expect(format.lapKm == nil)
        #expect(format.penalty == .time(seconds: 60))
        let unreadable = try calendarRace("BT2627SWRLCP01SMSP", km: "10", start: "X", shootings: 2, positions: "PX")
        #expect(unreadable.positions == Self.proneStanding)
        #expect(unreadable.start == .interval)
    }

    /// A kind the app doesn't know yet is read from its fields, and without them has no format.
    @Test func anUnknownKindNeedsItsFields() throws {
        let known = try calendarRace("BT2627SJUNWC01JMSP", km: "10", start: "I", shootings: 2, positions: "PS")
        let bare: Competition = try decode(race("BT2627SJUNWC01JMSP", start: "2026-12-12T12:00:00Z"))
        #expect(known.lapKm == 3.3)
        #expect(RaceFormat(bare) == nil)
    }

    /// The cases of `loopKm` in `server/test/courses.test.ts`, which the lap's length follows.
    @Test(
        arguments: [
            ("BT2627SWRLCP01SMIN", "20", 4, nil, 4), ("BT2627SWRLCP01SWPU", "10", 4, nil, 2), (nil, "10", 2, nil, 3.3),
            (nil, "7.5", 2, nil, 2.5), (nil, "4x7.5", 2, nil, 2.5), (nil, "4X6", 2, nil, 2),
            ("BT1314SWRLCP08SMSPS", "10", 2, nil, 3.3),
            // A mass start's five laps, and a mass start 60's six.
            ("BT2526SWRLCP03SMMS", "15", 4, nil, 3), ("BT2526SWRLCP03SWMS", "12.5", 4, nil, 2.5),
            ("BT2526SIBUCP03SMM6", "15", 4, nil, 2.5), ("BT2526SIBUCP03SWM6", "12", 4, nil, 2),
            ("BT2526SIBUCP03SMM6", "15", nil, nil, 2.5),
            // The loops the race states.
            (nil, "15", 4, "6 x 2.5km green", 2.5), ("BT2526SWRLCP03SMMS", "15", 4, "5 x 3.0km yellow", 3),
            (nil, nil, nil, "3 x 2.5km green", 2.5),
            // Fields that can't tell it.
            (nil, "15", 4, nil, nil), ("BT2526SWRL", "15", 4, nil, nil),
            (nil, "13.5", 4, "2 x 3.0km yellow, 3 x 2.5km green", nil), ("BT2627SWRLCP01SWSP", "7.5", nil, nil, nil),
            (nil, nil, 2, nil, nil), (nil, "", 2, nil, nil), (nil, nil, nil, nil, nil),
        ] as [(String?, String?, Int?, String?, Double?)])
    func lapKmFollowsTheServer(raceID: String?, km: String?, shootings: Int?, course: String?, lapKm: Double?) {
        #expect(RaceFormat.lapKm(raceID: raceID, km: km, shootings: shootings, course: course) == lapKm)
    }
}
