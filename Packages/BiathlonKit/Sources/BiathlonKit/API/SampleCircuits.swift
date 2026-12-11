#if DEBUG
    import Foundation

    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    extension IBUClient {
        /// A client answering from `SampleCircuits` instead of the network, so that the UI tests depend
        /// on neither the network nor the IBU's calendar. The data is fictional: the IBU's terms forbid
        /// redistributing theirs. `start` as `SampleCircuits` has it.
        public static func sample(now: Date, liveRace: Bool = false, start: RaceFormat.Start = .interval) -> IBUClient {
            let circuits = SampleCircuits(now: now, liveRace: liveRace, start: start)
            return IBUClient(baseURL: URL(string: "https://sample.invalid/ibu/")!) { request in
                try circuits.respond(to: request)
            }
        }
    }

    extension AthleteDirectory {
        /// The athletes of `SampleCircuits`, without the network or a file.
        public static func sample(now: Date) -> AthleteDirectory {
            let athletes = SampleCircuits(now: now).indexedAthletes
            return AthleteDirectory(saved: { nil }, download: { athletes })
        }
    }

    /// A fictional World Cup and IBU Cup, the same every season: three events of four races each,
    /// the European Championships among the IBU Cup's, and ten athletes per category, who race both,
    /// ranked in the same order everywhere on the World Cup and in the reverse order on the IBU Cup.
    /// The races before `now` are over, with results. With `liveRace`, the World Cup season's first
    /// race still to come (its last, once they are all over) is live instead, started 20 minutes ago,
    /// with provisional results: what the screens show during a race, on any day. A `start` head to
    /// head, `.pursuit` or `.mass`, makes the live race the first pursuit to come instead, run as a
    /// pursuit or as a mass start of its category (`SampleLiveRace`).
    struct SampleCircuits: Sendable {
        let now: Date
        /// The race that is live, if one is.
        private let liveRaceID: String?
        private let liveStart: RaceFormat.Start

        init(now: Date, liveRace: Bool = false, start: RaceFormat.Start = .interval) {
            self.now = now
            liveStart = start
            liveRaceID = liveRace ? Self.firstRaceToCome(after: now, start: start) : nil
        }

        /// The season's first race after `now` that can be live as `start` has it, or its last once
        /// they are all over: a race of an event the home features either way.
        private static func firstRaceToCome(after now: Date, start: RaceFormat.Start) -> String? {
            let races = events(of: SeasonID.containing(now), circuit: .worldCup).flatMap { event in
                program(of: event.circuit).compactMap { race in
                    liveKind(of: race.kind, start: start).map {
                        (id: event.id + $0.rawValue, start: Self.start(of: race, in: event))
                    }
                }
            }
            return (races.first { $0.start > now } ?? races.last)?.id
        }

        /// The kind a race of the program is run as once live: its own one at a time, whatever it is;
        /// head to head, a pursuit's, or a mass start's of its category. `nil` for a race that can't be.
        private static func liveKind(of kind: RaceKind, start: RaceFormat.Start) -> RaceKind? {
            switch (start, kind) {
            case (.interval, _), (.pursuit, .menPursuit), (.pursuit, .womenPursuit): kind
            case (.mass, .menPursuit): .menMassStart
            case (.mass, .womenPursuit): .womenMassStart
            default: nil
            }
        }

        func respond(to request: URLRequest) throws -> (Data, URLResponse) {
            guard let url = request.url else { throw URLError(.badURL) }
            let query = Dictionary(
                (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map {
                    ($0.name, $0.value ?? "")
                },
                uniquingKeysWith: { $1 })
            let body = response(path: url.lastPathComponent, query: query)
            let status = body == nil ? 404 : 200
            let data = try body.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
            return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }

        /// The JSON object of an IBU API response, `nil` for what the API wouldn't find.
        private func response(path: String, query: [String: String]) -> Any? {
            switch path {
            case "Events":
                query["SeasonId"].flatMap { season in
                    Circuit.allCases.first { $0.level == query["Level"] }.map {
                        Self.events(of: SeasonID(rawValue: season), circuit: $0).map(\.json)
                    }
                }
            case "Competitions": query["EventId"].flatMap(event(id:)).map { races(of: $0).map(\.json) }
            case "Results": query["RaceId"].flatMap(race(id:)).map(results)
            case "AnalyticResults":
                query["RaceId"].flatMap(race(id:)).flatMap { race in
                    query["TypeId"].map { analysis(of: race, typeID: $0) }
                }
            case "Cups": query["SeasonId"].map { Self.cups(of: SeasonID(rawValue: $0)) }
            case "CupResults": query["CupId"].flatMap(standings(cupID:))
            case "CISBios": query["IBUId"].flatMap(athlete(id:)).map(\.bio)
            case "AllResults": query["IBUId"].flatMap(athlete(id:)).map { ["Results": history(of: $0)] }
            default: nil
            }
        }

        // MARK: Calendar

        struct Event {
            let season: SeasonID
            let circuit: Circuit
            /// What its ID goes on with after the season, `SWRLCP01`, `SCEUCH__`.
            let code: String
            let place: String
            let nation: String
            let start: Date

            var id: String { "BT\(season.rawValue)\(code)" }

            /// The `Level` of its races in an athlete's results.
            var resultLevel: String {
                switch circuit {
                case .worldCup: "WC"
                case .ibuCup: code == "SCEUCH__" ? "ECH" : "IBU C."
                }
            }

            var json: [String: Any] {
                [
                    "EventId": id, "ShortDescription": place, "Organizer": place, "Nat": nation,
                    "Level": Int(circuit.level)!, "StartDate": start.formatted(.iso8601),
                    "EndDate": start.addingTimeInterval(6 * 86_400).formatted(.iso8601),
                ]
            }
        }

        struct Race {
            let event: Event
            let kind: RaceKind
            let start: Date
            let isOver: Bool
            var isLive = false
            /// Run head to head as its kind is, rather than one at a time as the sample's live race
            /// otherwise is.
            var headToHead = false

            var id: String { event.id + kind.rawValue }
            /// Results, final or provisional.
            var hasResults: Bool { isOver || isLive }
            /// Two in a sprint, four in a pursuit or a mass start.
            var shootings: Int { format.positions.count }
            /// Its distance, start mode and shooting positions, as the IBU's calendar gives them for the
            /// program's sprints, pursuits and mass starts 60.
            private var format: (km: String, start: String, positions: String) {
                switch kind {
                case .menSprint: ("10", "I", "PS")
                case .womenSprint: ("7.5", "I", "PS")
                case .menPursuit: ("12.5", "P", "PPSS")
                case .womenPursuit: ("10", "P", "PPSS")
                case .menMassStart, .menMassStart60: ("15", "M", "PPSS")
                case .womenMassStart: ("12.5", "M", "PPSS")
                // The women's mass start 60.
                default: ("12", "M", "PPSS")
                }
            }
            /// Its format, as the app reads it from the calendar entry.
            var raceFormat: RaceFormat? {
                (try? JSONSerialization.data(withJSONObject: json))
                    .flatMap { try? JSONDecoder.ibu.decode(Competition.self, from: $0) }.flatMap { RaceFormat($0) }
            }
            /// A kind starts with its category's `catId`.
            var category: RaceCategory { RaceCategory(rawValue: String(kind.rawValue.prefix(2)))! }

            var json: [String: Any] {
                [
                    "RaceId": id, "catId": category.rawValue, "ShortDescription": "\(kind)",
                    "StartTime": start.formatted(.iso8601), "IsLive": isLive,
                    "StatusId": isOver ? 11 : 1, "ScheduleStatus": isOver ? "FINISHED" : "SCHEDULED",
                    "NrShootings": shootings, "HasAnalysis": isOver, "km": format.km, "StartMode": format.start,
                    "ShootingPositions": format.positions, "NrSpareRounds": 0, "PenaltySeconds": 0, "NrLegs": 0,
                ]
            }
        }

        /// Each event's code, place, nation and start date (month, day, in the season's first or
        /// second year).
        private static func calendar(
            of circuit: Circuit
        ) -> [(code: String, place: String, nation: String, month: Int, day: Int, year: Int)] {
            switch circuit {
            case .worldCup:
                [
                    ("SWRLCP01", "Nordvik", "NOR", 12, 1, 0), ("SWRLCP02", "Lac-Blanc", "FRA", 1, 12, 1),
                    ("SWRLCP03", "Hohenwald", "GER", 3, 9, 1),
                ]
            case .ibuCup:
                [
                    ("SIBUCP01", "Skogheim", "NOR", 11, 24, 0), ("SCEUCH__", "Pradello", "ITA", 1, 26, 1),
                    ("SIBUCP02", "Altenhorn", "AUT", 3, 2, 1),
                ]
            }
        }

        /// Each race's kind, and its start in days and hours after its event's: the IBU Cup has its
        /// mass start 60.
        private static func program(of circuit: Circuit) -> [(kind: RaceKind, days: Int, hours: Int)] {
            switch circuit {
            case .worldCup: [(.menSprint, 2, 3), (.womenSprint, 3, 3), (.menPursuit, 4, 0), (.womenPursuit, 4, 2)]
            case .ibuCup:
                [(.menSprint, 2, 3), (.womenSprint, 3, 3), (.menMassStart60, 4, 0), (.womenMassStart60, 4, 2)]
            }
        }

        static func events(of season: SeasonID, circuit: Circuit) -> [Event] {
            calendar(of: circuit).map { stage in
                Event(
                    season: season, circuit: circuit, code: stage.code, place: stage.place, nation: stage.nation,
                    start: Self.noon(year: season.start + stage.year, month: stage.month, day: stage.day))
            }
        }

        private static func start(of race: (kind: RaceKind, days: Int, hours: Int), in event: Event) -> Date {
            event.start.addingTimeInterval(TimeInterval(race.days * 86_400 + race.hours * 3_600))
        }

        private func races(of event: Event) -> [Race] {
            Self.program(of: event.circuit).map { race in
                let start = Self.start(of: race, in: event)
                guard let kind = Self.liveKind(of: race.kind, start: liveStart), event.id + kind.rawValue == liveRaceID
                else { return Race(event: event, kind: race.kind, start: start, isOver: start < now) }
                return Race(
                    event: event, kind: kind, start: now - 20 * 60, isOver: false, isLive: true,
                    headToHead: liveStart != .interval)
            }
        }

        private func event(id: String) -> Event? {
            guard id.count == 14 else { return nil }
            let season = SeasonID(rawValue: String(id.dropFirst(2).prefix(4)))
            return Circuit.allCases.lazy.flatMap { Self.events(of: season, circuit: $0) }.first { $0.id == id }
        }

        private func race(id: String) -> Race? {
            event(id: Competition.eventID(ofRace: id)).flatMap { races(of: $0).first { $0.id == id } }
        }

        /// The race being run, if one is.
        var liveRace: Race? { liveRaceID.flatMap(race(id:)) }

        private func results(of race: Race) -> [String: Any] {
            let athletes = Self.athletes(of: race.category, on: race.event.circuit)
            return response(of: race, rows: race.hasResults ? Self.ranked(athletes, in: race, minutes: 24) : [])
        }

        /// A ranking of the race's analysis, the athletes in another order for each measure; none
        /// before the race is over or for a lap or shooting the race doesn't have.
        private func analysis(of race: Race, typeID: String) -> [String: Any] {
            guard race.isOver,
                let analysis = RaceAnalysis.all(shootings: race.shootings).first(where: { $0.typeID == typeID })
            else { return response(of: race, rows: []) }
            let athletes = Self.athletes(of: race.category, on: race.event.circuit)
            let shift = 3 * RaceAnalysis.Measure.allCases.firstIndex(of: analysis.measure)!
            let minutes =
                switch (analysis.measure, analysis.segment) {
                case (.course, nil): 22
                case (.course, _?): 7
                case (.range, nil): 1
                default: 0
                }
            return response(
                of: race, rows: Self.ranked(Array(athletes[shift...] + athletes[..<shift]), in: race, minutes: minutes))
        }

        private func response(of race: Race, rows: [[String: Any]]) -> [String: Any] {
            [
                "IsResult": race.hasResults, "IsStartList": false, "Competition": race.json,
                "SportEvt": race.event.json,
                "Results": rows,
            ]
        }

        /// The athletes in their order, a second apart from `minutes` and ten seconds, each missing
        /// once at the second shooting.
        private static func ranked(_ athletes: [Athlete], in race: Race, minutes: Int) -> [[String: Any]] {
            let shootings = (1...race.shootings).map { $0 == 2 ? "1" : "0" }.joined(separator: "+")
            return athletes.enumerated().map { rank, athlete in
                let seconds = 10 + rank
                return athlete.row.merging([
                    "Rank": "\(rank + 1)", "Shootings": shootings,
                    "TotalTime": minutes == 0 ? "\(seconds).0" : "\(minutes):\(String(format: "%02d", seconds)).0",
                    "Behind": rank == 0 ? "0.0" : "+\(rank).0",
                ]) { $1 }
            }
        }

        // MARK: Athletes

        struct Athlete {
            let id: String
            let givenName: String
            let familyName: String
            let nation: String
            let category: RaceCategory

            /// As the IBU writes names: "VANGEN Aksel", "VANGEN A.".
            var name: String { "\(familyName) \(givenName)" }
            var shortName: String { "\(familyName) \(givenName.prefix(1))." }

            var row: [String: Any] {
                [
                    "IBUId": id, "Name": name, "FamilyName": familyName, "GivenName": givenName,
                    "ShortName": shortName, "Nat": nation,
                ]
            }

            var bio: [String: Any] {
                [
                    "IBUId": id, "FullName": "\(givenName) \(familyName)", "FamilyName": familyName,
                    "GivenName": givenName, "NAT": nation, "Functions": "Athlete",
                    "Birthdate": "2000-01-15T00:00:00", "GenderId": category == .men ? "M" : "W",
                ]
            }
        }

        /// The nations of the athletes, in the order of the nations standings, with their English names.
        private static let nations = [
            ("NOR", "Norway"), ("FRA", "France"), ("GER", "Germany"), ("SWE", "Sweden"), ("ITA", "Italy"),
        ]

        /// Every event's place of `circuit`, in the calendar's order.
        static func places(of circuit: Circuit) -> [String] { calendar(of: circuit).map(\.place) }

        /// Every athlete's given and family names, men first.
        static var athleteNames: [(given: String, family: String)] {
            [RaceCategory.men, .women].flatMap { names[$0] ?? [] }.map { (given: $0.0, family: $0.1) }
        }

        private static let names: [RaceCategory: [(String, String)]] = [
            .men: [
                ("Aksel", "VANGEN"), ("Hugo", "MARTEL"), ("Lukas", "BRANDT"), ("Erik", "LUNDQVIST"),
                ("Marco", "FERRATI"), ("Sindre", "HOLTE"), ("Louis", "DUVERNAY"), ("Felix", "KESSLER"),
                ("Oskar", "STRAND"), ("Luca", "BENZONI"),
            ],
            .women: [
                ("Ingrid", "SOLBERG"), ("Chloé", "BERTIN"), ("Lena", "HARTMANN"), ("Elsa", "NYGREN"),
                ("Giulia", "ROSSETTI"), ("Maren", "LIEN"), ("Manon", "AUBRY"), ("Anna", "WEBER"),
                ("Klara", "EKMAN"), ("Sara", "COLOMBO"),
            ],
        ]

        /// The category's athletes, in the order of every standings table and result of `circuit`:
        /// the IBU Cup's the other way round.
        static func athletes(of category: RaceCategory, on circuit: Circuit) -> [Athlete] {
            switch circuit {
            case .worldCup: athletes(of: category)
            case .ibuCup: athletes(of: category).reversed()
            }
        }

        /// The category's athletes, in the order of the World Cup.
        static func athletes(of category: RaceCategory) -> [Athlete] {
            (names[category] ?? []).enumerated().map { index, name in
                let nation = nations[index % nations.count].0
                return Athlete(
                    id: "BT\(nation)\(category.rawValue)\(String(format: "%02d", index + 1))", givenName: name.0,
                    familyName: name.1, nation: nation, category: category)
            }
        }

        /// Every athlete, as the server's index lists them, with the number of their World Cup results.
        var indexedAthletes: [IndexedAthlete] {
            [RaceCategory.men, .women].flatMap(Self.athletes(of:)).map { athlete in
                IndexedAthlete(
                    id: athlete.id, familyName: athlete.familyName, givenName: athlete.givenName,
                    nation: athlete.nation, results: history(of: athlete).count { $0["Level"] as? String == "WC" })
            }
        }

        private func athlete(id: String) -> Athlete? {
            [RaceCategory.men, .women].lazy.flatMap(Self.athletes(of:)).first { $0.id == id }
        }

        /// The athlete's results of the current season and the previous one on both circuits, newest
        /// first, as `AllResults` lists them.
        private func history(of athlete: Athlete) -> [[String: Any]] {
            let current = SeasonID.containing(now)
            return [current, current.previous].flatMap { season in
                Circuit.allCases.flatMap { Self.events(of: season, circuit: $0) }.flatMap(races(of:)).filter {
                    $0.isOver && $0.category == athlete.category
                }
            }
            .sorted { $0.start > $1.start }
            .map { race in
                let athletes = Self.athletes(of: athlete.category, on: race.event.circuit)
                let rank = athletes.firstIndex { $0.id == athlete.id }.map { $0 + 1 } ?? 0
                return [
                    "RaceId": race.id,
                    "Season": "\(race.event.season.rawValue.prefix(2))/\(race.event.season.rawValue.suffix(2))",
                    "Comp": "\(race.kind)", "Place": race.event.place, "Rank": "\(rank)",
                    "Level": race.event.resultLevel,
                ]
            }
        }

        // MARK: Standings

        /// Each circuit's standings the season lists, as `Cups` does.
        private static func cups(of season: SeasonID) -> [[String: Any]] {
            Circuit.allCases.flatMap { circuit in
                RaceCategory.withStandings.flatMap { category in
                    StandingsDiscipline.allCases.map { discipline in
                        [
                            "CupId":
                                "BT\(season.rawValue)\(cupCode(of: circuit))__\(category.rawValue)\(discipline.rawValue)",
                            "Level": Int(circuit.level)!, "CatId": category.rawValue,
                            "DisciplineId": discipline.rawValue,
                        ]
                    }
                }
            }
        }

        /// What a circuit's standings IDs go on with after the season.
        private static func cupCode(of circuit: Circuit) -> String {
            switch circuit {
            case .worldCup: "SWRLCP"
            case .ibuCup: "SIBUCP"
            }
        }

        /// Any table of either circuit, of any season: the athletes', or the nations' for `NC`.
        private func standings(cupID: String) -> [String: Any]? {
            guard cupID.count == 18,
                let circuit = Circuit.allCases.first(where: { cupID.dropFirst(6).hasPrefix(Self.cupCode(of: $0)) }),
                let category = RaceCategory(rawValue: String(cupID.dropFirst(14).prefix(2))),
                let discipline = StandingsDiscipline(rawValue: String(cupID.suffix(2))), category != .mixed
            else { return nil }
            let nations = circuit == .worldCup ? Self.nations : Self.nations.reversed()
            let rows: [[String: Any]] =
                discipline == .nations
                ? nations.map { ["IBUId": $0.0, "Name": $0.1, "Nat": $0.0] }
                : Self.athletes(of: category, on: circuit).map(\.row)
            let ranked = rows.enumerated().map { index, row in
                row.merging(["Rank": "\(index + 1)", "Score": "\(1_000 - 60 * index)"]) { $1 }
                    .merging(index == 0 ? ["Bibs": [["Color": "yellow"]]] : [:]) { $1 }
            }
            return ["CupId": cupID, "Rows": ranked]
        }

        private static func noon(year: Int, month: Int, day: Int) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
    }
#endif
