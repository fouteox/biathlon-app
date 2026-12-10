#if DEBUG
    import Foundation
    import Testing

    @testable import BiathlonKit

    /// The fictional World Cup and IBU Cup the UI tests run on: each screen finds what it shows,
    /// whatever the date.
    struct SampleDataTests {
        /// Off season, during an event, between two events, and after the last one.
        static let dates = [
            "2026-08-15T12:00:00Z", "2026-12-03T12:00:00Z", "2027-01-20T12:00:00Z", "2027-04-20T12:00:00Z",
        ].map(date)

        @Test(arguments: dates, Circuit.allCases)
        func homeFeaturesTheNextRaceOrTheLatestResults(now: Date, circuit: Circuit) async throws {
            let feed = try await IBUClient.sample(now: now).homeFeed(of: circuit, now: now)
            #expect(feed.events.allSatisfy { $0.circuit == circuit })
            #expect(feed.next != nil || feed.latestFinished != nil)
            if let next = feed.next { #expect(next.startTime > now) }
            if let latest = feed.latestFinished {
                #expect(latest.startTime < now)
                #expect(feed.latestResults?.isResult == true)
                #expect(feed.latestResults?.rows.isEmpty == false)
            }
        }

        @Test(arguments: dates, Circuit.allCases)
        func everyStandingsTableHasRows(now: Date, circuit: Circuit) async throws {
            let client = IBUClient.sample(now: now)
            for category in [RaceCategory.men, .women] {
                for discipline in StandingsDiscipline.allCases {
                    let standings = try await client.standings(
                        of: circuit, category: category, discipline: discipline, now: now)
                    let rows = standings.standings.rows
                    #expect(!rows.isEmpty)
                    #expect(rows.allSatisfy { $0.isNation == (discipline == .nations) })
                    #expect(rows.first?.bibColors.isEmpty == false, "The leader wears a bib")
                }
            }
        }

        /// The IBU Cup has its own leaders, its own events, and the European Championships among them.
        @Test func theIBUCupIsACircuitOfItsOwn() async throws {
            let now = date("2027-01-20T12:00:00Z")
            let client = IBUClient.sample(now: now)
            let worldCup = try await client.standings(of: .worldCup, category: .men, discipline: .total, now: now)
            let ibuCup = try await client.standings(of: .ibuCup, category: .men, discipline: .total, now: now)
            #expect(worldCup.standings.rows.first?.athleteID != ibuCup.standings.rows.first?.athleteID)
            let events = try await client.events(season: .containing(now), circuit: .ibuCup)
            #expect(events.count == 3)
            #expect(events.filter(\.isEuropeanChampionships).count == 1)
            #expect(
                Set(events.map(\.id)).isDisjoint(
                    with: try await client.events(season: .containing(now), circuit: .worldCup).map(\.id)))
        }

        /// A past season, as the standings' season picker and the calendar show it.
        @Test(arguments: dates, Circuit.allCases) func pastSeasonsHaveFinishedEvents(now: Date, circuit: Circuit)
            async throws
        {
            let client = IBUClient.sample(now: now)
            let season = SeasonID.containing(now).previous.previous
            let standings = try await client.standings(
                of: circuit, category: .women, discipline: .sprint, season: season)
            #expect(!standings.standings.rows.isEmpty)
            let events = try await client.events(season: season, circuit: circuit)
            #expect(!events.isEmpty)
            for event in events {
                let races = try await client.competitions(eventID: event.id)
                #expect(!races.isEmpty)
                #expect(races.allSatisfy { $0.state == .finished && $0.kind != nil && $0.eventID == event.id })
            }
        }

        /// Every race of the sample tells its whole format, a lap's length included, and every event
        /// its venue.
        @Test(arguments: Circuit.allCases) func racesTellTheirFormat(circuit: Circuit) async throws {
            let now = date("2027-01-20T12:00:00Z")
            let client = IBUClient.sample(now: now)
            for event in try await client.events(season: .containing(now), circuit: circuit) {
                #expect(event.organizer == event.shortDescription)
                for race in try await client.competitions(eventID: event.id) {
                    let format = try #require(RaceFormat(race))
                    #expect(format.lapKm != nil)
                    #expect(format.positions.count == race.shootingCount)
                }
            }
        }

        /// An athlete of the standings opens on a profile, with results in races that are over, on both
        /// circuits.
        @Test(arguments: dates) func athletesHaveAProfileAndResults(now: Date) async throws {
            let client = IBUClient.sample(now: now)
            let row = try #require(
                try await client.standings(of: .worldCup, category: .women, discipline: .total, now: now)
                    .standings.rows.first)
            let id = try #require(row.athleteID)

            let bio = try await client.athlete(id: id)
            #expect(bio.fullName.isEmpty == false)
            #expect(bio.nation == row.nation)
            #expect(bio.gender == .woman)
            #expect(bio.photoURL == nil, "No photo to download")

            let history = AthleteHistory(results: try await client.athleteResults(id: id), now: now)
            #expect(Set(history.results.compactMap(\.circuit)) == Set(Circuit.allCases))
            let circuits = history.circuits(in: history.initialSeason)
            #expect(!circuits.isEmpty)
            for circuit in circuits {
                let results = history.results(in: history.initialSeason, on: circuit)
                #expect(!results.isEmpty)
                for result in results {
                    let race = try await client.race(id: try #require(result.raceID))
                    #expect(race.state == .finished)
                    #expect(race.category == .women)
                }
                let standing = try await client.standing(
                    of: id, on: circuit, category: .women, season: history.initialSeason)
                #expect(standing != nil)
            }
        }

        /// A nation's screen lists its athletes from the overall standings.
        @Test func nationsHaveAthletes() async throws {
            let now = date("2027-01-20T12:00:00Z")
            let client = IBUClient.sample(now: now)
            let nations = try await client.standings(of: .worldCup, category: .men, discipline: .nations, now: now)
            let overall = try await client.standings(of: .worldCup, category: .men, discipline: .total, now: now)
            for nation in nations.standings.rows {
                #expect(!overall.standings.athletes(of: try #require(nation.nation)).isEmpty)
            }
        }

        /// The search finds a fictional athlete whose profile opens.
        @Test func searchFindsAnAthleteByEitherName() async throws {
            let index = try await AthleteDirectory.sample(now: .now).latestIndex()
            let byFamilyName = index.search("mart")
            #expect(byFamilyName.map(\.name) == ["Hugo MARTEL"])
            #expect(index.search("Hugo Martel").map(\.id) == byFamilyName.map(\.id))
            let athlete = try #require(byFamilyName.first)
            let client = IBUClient.sample(now: .now)
            #expect(try await client.athlete(id: athlete.id).fullName == "Hugo MARTEL")
            let results = try await client.athleteResults(id: athlete.id)
            #expect(results.count { $0.circuit == .worldCup } == athlete.results)
            #expect(index.search("zz").isEmpty)
        }

        /// Asked for, a race is live on any day, with provisional results, and the home shows it.
        @Test(arguments: dates) func aRaceIsLiveWhenAskedFor(now: Date) async throws {
            let feed = try await IBUClient.sample(now: now, liveRace: true).homeFeed(of: .worldCup, now: now)
            let live = try #require(feed.live)
            #expect(live.startTime < now)
            #expect(feed.liveResults?.isResult == true)
            #expect(feed.liveResults?.rows.count == 10)
            #expect(try await IBUClient.sample(now: now).homeFeed(of: .worldCup, now: now).live == nil)
        }

        @Test func oldSeasonsAreInTheirYears() async throws {
            let events = try await IBUClient.sample(now: .now).events(
                season: SeasonID(rawValue: "9899"), circuit: .worldCup)
            #expect(events.first?.startDate == date("1998-12-01T12:00:00Z"))
        }

        @Test func racesStillToComeHaveNoResultsYet() async throws {
            let now = date("2026-08-15T12:00:00Z")
            let client = IBUClient.sample(now: now)
            let next = try #require(try await client.homeFeed(of: .worldCup, now: now).next)
            let results = try await client.results(raceID: next.id)
            #expect(results.competition?.id == next.id)
            #expect(!results.isResult)
            #expect(results.rows.isEmpty)
        }

        /// Every ranking of a finished race lists its athletes; races still to come have none.
        @Test func finishedRacesHaveTheirAnalysis() async throws {
            let now = date("2027-01-20T12:00:00Z")
            let client = IBUClient.sample(now: now)
            let feed = try await client.homeFeed(of: .worldCup, now: now)
            let finished = try #require(feed.latestResults?.competition)
            #expect(finished.hasAnalysisRankings)
            for analysis in RaceAnalysis.all(shootings: try #require(finished.shootingCount)) {
                let ranking = try await client.analysis(analysis, raceID: finished.id)
                #expect(ranking.rows.count == 10, "\(analysis.typeID)")
            }
            let next = try #require(feed.next)
            #expect(!next.hasAnalysisRankings)
        }

        @Test func unknownRoutesAreNotFound() async throws {
            await #expect {
                try await IBUClient.sample(now: .now).athlete(id: "BTXXX0")
            } throws: { error in
                guard case IBUError.http(404) = error else { return false }
                return true
            }
        }

        /// Every fictional athlete links to an article, in the app's languages, without the network.
        @Test(arguments: ["en-GB", "fr-FR", "de-DE"])
        func athletesHaveAWikipediaArticle(language: String) async throws {
            let articles = try await WikidataClient.sample.wikipediaArticles(ofAthlete: "BTNORSM01")
            let article = try #require(articles.article(preferring: [language]))
            #expect(article.host() == "\(language.prefix(2)).wikipedia.org")
        }

        /// Every fictional athlete, team and event is in the news, in the app's languages, without
        /// the network; the press of biathlon names them all.
        @Test(arguments: ["en-GB", "fr-FR", "de-DE"])
        func athletesTeamsAndEventsAreInTheNews(language: String) async throws {
            let now = date("2026-12-03T12:00:00Z")
            let news = NewsClient.sample(now: now)
            let edition = NewsEdition(preferring: [language])
            let rows = try await IBUClient.sample(now: now).standings(
                of: .worldCup, category: .women, discipline: .total, now: now
            ).standings.rows
            let all = try await news.headlines(about: .biathlon, in: edition)
            for row in rows {
                let name = try #require(row.athleteName)
                let headlines = try await news.headlines(about: .athlete(name), in: edition)
                #expect(headlines.count == 1)
                // Without an icon, which would come from the network.
                #expect(headlines.allSatisfy { $0.date != nil && $0.source == "Sample News" && $0.icon == nil })
                #expect(all.contains(headlines[0]))
            }
            let team = try await news.headlines(
                about: .team(nation: "FRA", athletes: rows.filter { $0.nation == "FRA" }.compactMap(\.athleteName)),
                in: edition)
            #expect(team.count == 2)
            for circuit in Circuit.allCases {
                let events = try await IBUClient.sample(now: now).events(season: .containing(now), circuit: circuit)
                let event = try #require(events.first)
                let eventHeadlines = try await news.headlines(
                    about: .event(place: event.shortDescription, start: event.startDate, end: event.endDate),
                    in: edition)
                #expect(eventHeadlines.count == 1)
                #expect(eventHeadlines.first?.title.hasSuffix("comes to \(event.shortDescription)") == true)
            }
        }
    }
#endif
