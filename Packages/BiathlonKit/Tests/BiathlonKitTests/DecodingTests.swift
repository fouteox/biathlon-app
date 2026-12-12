import Foundation
import Testing

@testable import BiathlonKit

/// Fixtures mirror the shape of real responses captured on 2026-10-19.
struct DecodingTests {
    func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder.ibu.decode(T.self, from: Data(contentsOf: url))
    }

    @Test func events() throws {
        let events: [BiathlonEvent] = try fixture("events")
        let first = try #require(events.first)
        #expect(first.id == "BT2627SWRLCP01")
        #expect(first.nation == "FIN")
        #expect(first.circuit == .worldCup)
        #expect(first.organizer == "Kontiolahti")
        #expect(!first.isWorldChampionships)
    }

    /// An event's `Level`, a number, is its circuit's: 2 for the IBU Cup's (`BT2627SIBUCP03`, read on
    /// 2026-12-09).
    @Test func anEventTellsItsCircuit() throws {
        let ibuCup: BiathlonEvent = try decode(
            #"{"EventId":"BT2627SIBUCP03","ShortDescription":"Obertilliach","StartDate":"2026-12-14T12:00:00Z","#
                + #""EndDate":"2026-12-20T12:00:00Z","Level":2}"#)
        let unknown: BiathlonEvent = try decode(
            event("BT2627SJUNWC01", start: "2026-12-14T12:00:00Z", end: "2026-12-20T12:00:00Z"))
        #expect(ibuCup.circuit == .ibuCup)
        #expect(unknown.circuit == nil)
    }

    @Test func competitionStates() throws {
        let races: [Competition] = try fixture("competitions")
        #expect(races[0].state == .scheduled)
        #expect(!races[0].isRelay)
        #expect(races[1].state == .finished)
        #expect(races[1].isRelay)
    }

    /// The fields that tell a race's format, absent from the relay's row.
    @Test func competitionFormats() throws {
        let races: [Competition] = try fixture("competitions")
        #expect(races[0].km == "20")
        #expect(races[0].startMode == "I")
        #expect(races[0].shootingPositions == "PSPS")
        #expect(races[0].spareRounds == 0)
        #expect(races[0].penaltySeconds == 60)
        #expect(races[1].km == "4x7.5")
        #expect(races[1].startMode == nil)
        #expect(races[1].penaltySeconds == nil)
    }

    @Test func relayResults() throws {
        let results: RaceResults = try fixture("relay-results")
        #expect(results.standings.count == 1)
        let norway = try #require(results.standings.first)
        #expect(results.legs(of: norway).map(\.name) == ["ULDAL Martin"])
    }

    /// A start list ranks nobody, and the first athlete to start isn't the leader: a leader
    /// needs a rank, and someone out of the race (DNS, DNF…) has none that counts.
    @Test func theLeaderIsTheFirstRankedRowStillInTheRace() throws {
        let startList = """
            {"IsStartList":true,"IsResult":false,"Results":[{"Name":"BOE J.T.","Rank":null,"IRM":null}]}
            """
        let running = """
            {"IsStartList":false,"IsResult":false,"Results":[
            {"Name":"BOE J.T.","Rank":null,"IRM":"DNS"},{"Name":"PERROT E.","Rank":"1","IRM":null}]}
            """
        let decoder = JSONDecoder.ibu

        #expect(try decoder.decode(RaceResults.self, from: Data(startList.utf8)).leader == nil)
        #expect(try decoder.decode(RaceResults.self, from: Data(running.utf8)).leader?.name == "PERROT E.")
    }

    /// `SportEvt` of `Results?RaceId=BT2526SWRLCP01SMRL`: the event the race belongs to.
    /// A relay's podium is of teams, not of their legs.
    /// `Results?RaceId=BT8687SWRLCP01SMSP`, trimmed: an athlete with an ID, one the IBU filed under its
    /// placeholder, and a row of the placeholder without a name or a nation.
    @Test func thePlaceholderIsNoAthlete() throws {
        let results: RaceResults = try fixture("results-placeholder")
        #expect(results.rows.map(\.name) == ["PASSLER Johann", "IDANOVITCH Anatalij"])
        #expect(results.rows.map(\.athleteID) == ["BTITA11808196101", nil])
        #expect(results.rows.map(\.nation) == ["ITA", "URS"])
        #expect(Set(results.rows.map(\.id)).count == 2)
    }

    @Test func relayPodiumIsOfTeams() throws {
        let results: RaceResults = try fixture("relay-results")
        #expect(results.podium.map(\.name) == ["NORWAY"])
    }

    @Test func raceResultsNameTheirEvent() throws {
        let results: RaceResults = try fixture("relay-results")
        let event = try #require(results.event)
        #expect(event.shortDescription == "Oestersund")
        #expect(event.nation == "SWE")
    }

    @Test func cupStandingsAcceptNumericScores() throws {
        let cup: CupStandings = try fixture("cup-results")
        #expect(cup.rows.count == 2)
        #expect(cup.rows[0].bibColors == ["yellow"])
        #expect(cup.rows[0].athleteName == AthleteName(given: "Eric", family: "PERROT"))
        #expect(cup.rows[1].athleteName == nil)
        #expect(cup.rows[1].score == "968")
        #expect(cup.rows[1].rankChange == -1)
    }

    @Test func athleteDateWithoutTimeZone() throws {
        let bio: AthleteBio = try fixture("athlete")
        #expect(bio.birthdate != nil)
        #expect(bio.photoURL?.lastPathComponent == "BTFRA12906200101.png")
        #expect(!bio.isDeceased)
        #expect(bio.name == AthleteName(given: "Eric", family: "PERROT"))
    }

    /// As `CISBios?IBUId=BTNOR11807199801` returns Sivert Guttorm Bakken, who died in December 2025.
    @Test func deceasedAthlete() throws {
        let bio: AthleteBio = try decode(
            #"{"IBUId":"BTNOR11807199801","FullName":"Sivert Guttorm BAKKEN","NAT":"NOR","Age":null,"Functions":"Deceased"}"#
        )
        #expect(bio.isDeceased)
        #expect(bio.age(on: date("2026-10-27T12:00:00Z")) == nil)
    }

    /// Eric Perrot, born on 29 June 2001: the age turns on the birthday, in UTC like the birthdate.
    @Test(arguments: [("2026-06-28T23:59:00Z", 24), ("2026-06-29T00:00:00Z", 25), ("2026-10-27T12:00:00Z", 25)])
    func athleteAge(on day: String, age: Int) throws {
        let bio: AthleteBio = try fixture("athlete")
        #expect(bio.age(on: date(day)) == age)
    }

    @Test func noAgeWithoutABirthdate() throws {
        let bio: AthleteBio = try decode(#"{"IBUId":"BTFRA20910199601"}"#)
        #expect(bio.age(on: date("2026-10-27T12:00:00Z")) == nil)
    }

    /// `GenderId` of `CISBios`: "M" for Sivert Guttorm Bakken, "W" for Julia Simon.
    @Test(arguments: [("M", Gender.man), ("W", Gender.woman), ("X", nil)])
    func athleteGender(id: String, gender: Gender?) throws {
        let bio: AthleteBio = try decode(#"{"IBUId":"BTFRA20910199601","GenderId":"\#(id)"}"#)
        #expect(bio.gender == gender)
    }

    /// As `CupResults?CupId=BT2526SWRLCP__SWNC` returns them: a nation's `IBUId` is its code.
    @Test func nationsStandingsRowsAreNations() throws {
        let cup: CupStandings = try decode(
            #"{"Rows":[{"Rank":"1","IBUId":"SWE","Name":"Sweden","ShortName":"Sweden","Nat":"SWE","Score":"6815"}]}"#
        )
        let row = try #require(cup.rows.first)
        #expect(row.isNation)
        #expect(row.athleteID == nil)
        #expect(row.nation == "SWE")
    }

    /// `CupResults?CupId=BT1011SWRLCP__SWNC`, trimmed: the nations' rows leave `Nat` empty and
    /// carry their code in `IBUId` alone.
    @Test func nationsStandingsRowsWithoutNatAreNations() throws {
        let cup: CupStandings = try fixture("nations-cup-without-nat")
        #expect(cup.rows.map(\.isNation) == [true, true, true])
        #expect(cup.rows.map(\.athleteID) == [nil, nil, nil])
        #expect(cup.rows.map(\.nation) == ["GER", "RUS", "NED"])
        #expect(cup.rows.map(\.id) == ["GER-Germany", "RUS-Russia", "NED-Netherlands"])
        #expect(cup.athletes(of: "GER").isEmpty)
    }

    /// North Macedonia's row in `CupResults?CupId=BT0708SWRLCP__SMNC`, trimmed.
    @Test func northMacedoniasNationsCupRowIsANation() throws {
        let cup: CupStandings = try decode(
            #"{"Rows":[{"Rank":"36","IBUId":"MKD_FYROM","Name":"Former Yug Rep Macedonia","FamilyName":"Former Yug Rep Macedonia","GivenName":"","Nat":"MKD","Score":"144"}]}"#
        )
        let row = try #require(cup.rows.first)
        #expect(row.isNation)
        #expect(row.nation == "MKD")
    }

    /// An athlete's row is never a nation's, with or without a `Nat`.
    @Test(arguments: ["FRA", "", nil] as [String?])
    func athleteRowsStayAthletes(nat: String?) throws {
        let field = nat.map { #","Nat":"\#($0)""# } ?? ""
        let cup: CupStandings = try decode(
            #"{"Rows":[{"Rank":"1","IBUId":"BTFRA12906200101","Name":"PERROT Eric"\#(field)}]}"#
        )
        let row = try #require(cup.rows.first)
        #expect(!row.isNation)
        #expect(row.athleteID == "BTFRA12906200101")
    }

    @Test func seasonIDs() {
        #expect(SeasonID.containing(date("2026-10-19T12:00:00Z")).rawValue == "2627")
        #expect(SeasonID.containing(date("2027-03-01T12:00:00Z")).rawValue == "2627")
        #expect(SeasonID.containing(date("2026-06-30T23:59:00Z")).rawValue == "2526")
        #expect(
            SeasonID.since(SeasonID(rawValue: "2425"), now: date("2026-10-19T12:00:00Z")).map(\.rawValue) == [
                "2627", "2526", "2425",
            ])
        // The oldest seasons biathlonresults.com lists: `Seasons` goes back to 1957-58.
        #expect(SeasonID.since(.firstWithRaces, now: date("2026-10-19T12:00:00Z")).last?.displayName == "1957-58")
        #expect(SeasonID.since(.firstWorldCup, now: date("2026-10-19T12:00:00Z")).count == 50)
        #expect(SeasonID(rawValue: "2627").previous.rawValue == "2526")
        #expect(SeasonID(rawValue: "2627").displayName == "2026-27")
        #expect(SeasonID(rawValue: "9899") < SeasonID(rawValue: "0001"))
        #expect(SeasonID(rawValue: "0001").previous.rawValue == "9900")
        #expect(SeasonID(rawValue: "9899").displayName == "1998-99")
    }

    /// Real IDs: `BT2425SWRLCP01` (Kontiolahti), `BT2425SWRLCH__` (Lenzerheide).
    @Test func worldChampionships() throws {
        let championships: BiathlonEvent = try decode(
            event("BT2425SWRLCH__", start: "2025-02-11T12:00:00Z", end: "2025-02-23T12:00:00Z"))
        #expect(championships.isWorldChampionships)
        #expect(!championships.isOlympics)
    }

    /// The Olympics are in the World Cup calendar (`Level=1`): `BT2526SWRLOG__` (Antholz-Anterselva).
    @Test func olympics() throws {
        let olympics: BiathlonEvent = try decode(
            event("BT2526SWRLOG__", start: "2026-02-06T12:00:00Z", end: "2026-02-22T12:00:00Z"))
        #expect(olympics.isOlympics)
        #expect(!olympics.isWorldChampionships)
    }

    /// The Open European Championships are in the IBU Cup calendar (`Level=2`): `BT2021SCEUCH__`,
    /// whose races read `BT2021SCEUCH__SMSP`.
    @Test func europeanChampionships() throws {
        let championships: BiathlonEvent = try decode(
            event("BT2021SCEUCH__", start: "2021-01-27T12:00:00Z", end: "2021-01-31T12:00:00Z"))
        #expect(championships.isEuropeanChampionships)
        #expect(!championships.isWorldChampionships)
        let ibuCup: BiathlonEvent = try decode(
            event("BT2627SIBUCP01", start: "2026-11-26T12:00:00Z", end: "2026-11-29T12:00:00Z"))
        #expect(!ibuCup.isEuropeanChampionships)
    }

    /// `Cups` gives each standings' level as a number.
    @Test func listedStandings() throws {
        let cups: [ListedCup] = try decode(
            #"[{"CupId":"BT2627SIBUCP__SWTS","Description":"Total Women","Level":2,"CatId":"SW","DisciplineId":"TS"}]"#)
        #expect(Cup.listed(in: cups, circuit: .ibuCup, category: .women, discipline: .total) == "BT2627SIBUCP__SWTS")
        #expect(Cup.listed(in: cups, circuit: .worldCup, category: .women, discipline: .total) == nil)
        #expect(Cup.listed(in: cups, circuit: .ibuCup, category: .men, discipline: .total) == nil)
    }
}
