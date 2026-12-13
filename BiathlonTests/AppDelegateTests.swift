import BiathlonKit
import Foundation
import Observation
import Testing
import UserNotifications

@testable import Biathlon

struct AppDelegateTests {
    /// The button iOS shows in Settings > Notifications > Biathlon Live opens the app's settings.
    @Test(.timeLimit(.minutes(1))) func showsTheSettingsWhenTheSystemAsks() async {
        let delegate = AppDelegate()
        delegate.userNotificationCenter(.current(), openSettingsFor: nil)

        for await isPresented in Observations({ delegate.settingsPresentation.isPresented }) where isPresented {
            break
        }
        #expect(delegate.settingsPresentation.isPresented)
    }

    /// IBU data comes from the server's archive.
    @Test func readsThroughTheServer() {
        let (ibu, server) = AppDelegate.clients(sampleData: false)
        #expect(server?.baseURL == Bundle.main.serverURL)
        #expect(ibu.baseURL == Bundle.main.serverURL?.appending(path: "ibu/"))
    }

    /// As the UI tests launch the app: fictional data, and no server to reach.
    @Test func sampleDataNeedsNoNetwork() async throws {
        #expect(AppDelegate.asksForSampleData(arguments: ["Biathlon", "--sample-data"]))
        #expect(!AppDelegate.asksForSampleData(arguments: ["Biathlon"]))
        let (ibu, server) = AppDelegate.clients(sampleData: true)
        #expect(server == nil)
        let standings = try await ibu.standings(of: .worldCup, category: .men, discipline: .total, now: .now)
        #expect(!standings.standings.rows.isEmpty)
        let athlete = try #require(standings.standings.rows.first?.athleteID)
        let articles = try await AppDelegate.wikidata(sampleData: true).wikipediaArticles(ofAthlete: athlete)
        #expect(!articles.urls.isEmpty)
        let headlines = try await AppDelegate.news(sampleData: true).headlines(
            about: .biathlon, in: NewsEdition(preferring: ["en"]))
        #expect(!headlines.isEmpty)
        let athletes = try #require(AppDelegate.athletes(sampleData: true, server: nil))
        let leader = try #require(standings.standings.rows.first)
        #expect(try await athletes.latestIndex().search(leader.name).first?.id == athlete)
    }

    /// With `--sample-live`, the fictional data has a race being run, for the live screens to be seen any day.
    @Test func sampleDataCanHaveALiveRace() async throws {
        #expect(AppDelegate.asksForLiveRace(arguments: ["Biathlon", "--sample-data", "--sample-live"]))
        #expect(!AppDelegate.asksForLiveRace(arguments: ["Biathlon", "--sample-data"]))
        let (live, _) = AppDelegate.clients(sampleData: true, liveRace: true)
        #expect(try await live.homeFeed(of: .worldCup, now: .now).live != nil)
        let (calm, _) = AppDelegate.clients(sampleData: true)
        #expect(try await calm.homeFeed(of: .worldCup, now: .now).live == nil)
    }

    /// `--sample-speed` runs the sample's live race faster, in real time without it or with a speed it can't
    /// read or keep to.
    @Test func sampleLiveRaceCanRunFaster() {
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-live", "--sample-speed", "10"]) == 10)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-live"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "fast"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "0"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "inf"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "1e309"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "nan"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "1e-30"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "5000"]) == 1)
        #expect(AppDelegate.liveRaceSpeed(arguments: ["Biathlon", "--sample-speed", "0.5"]) == 0.5)
    }

    /// `--sample-dwell` keeps each highlight of the race being run in its bar for that many seconds, up to a
    /// minute, the standard time without it or with any other.
    @Test func sampleHighlightsCanShowLonger() {
        #expect(AppDelegate.highlightDwell(arguments: ["Biathlon", "--sample-live", "--sample-dwell", "30"]) == 30)
        for arguments in [
            [], ["--sample-dwell"], ["--sample-dwell", "long"], ["--sample-dwell", "0"], ["--sample-dwell", "nan"],
            ["--sample-dwell", "inf"], ["--sample-dwell", "61"],
        ] {
            #expect(AppDelegate.highlightDwell(arguments: ["Biathlon"] + arguments) == HighlightReel.standardDwell)
        }
    }

    /// `--sample-format` runs the sample's live race head to head, as a mass start or a pursuit, and one
    /// at a time without it or with a format it doesn't know.
    @Test func sampleLiveRaceCanBeHeadToHead() async throws {
        #expect(AppDelegate.liveRaceStart(arguments: ["Biathlon", "--sample-format", "mass-start"]) == .mass)
        #expect(AppDelegate.liveRaceStart(arguments: ["Biathlon", "--sample-format", "pursuit"]) == .pursuit)
        #expect(AppDelegate.liveRaceStart(arguments: ["Biathlon", "--sample-live"]) == .interval)
        #expect(AppDelegate.liveRaceStart(arguments: ["Biathlon", "--sample-format"]) == .interval)
        #expect(AppDelegate.liveRaceStart(arguments: ["Biathlon", "--sample-format", "relay"]) == .interval)
        let (ibu, _) = AppDelegate.clients(sampleData: true, liveRace: true, start: .mass)
        let race = try #require(try await ibu.homeFeed(of: .worldCup, now: .now).live)
        #expect(race.startMode == "M")
        let sample = try #require(AppDelegate.liveRaces(sampleData: true, liveRace: true, start: .mass, server: nil))
        for await live in sample.follow(raceID: race.id, onFailure: { _ in }) {
            #expect(live.athletes.count == 10)
            #expect(live.athletes.allSatisfy { $0.start == nil })
            break
        }
    }

    /// The track finds the sample's venues' relief without the server, and any other on the server.
    @Test func findsTheReliefOnTheServerOrInTheSample() async throws {
        let sample = try #require(AppDelegate.courses(sampleData: true, server: nil))
        #expect(try await sample.course(venue: "Lac-Blanc")?.name == "Lac-Blanc")
        let server = ServerClient(baseURL: URL(string: "https://example.invalid")!)
        #expect(AppDelegate.courses(sampleData: false, server: server) != nil)
        #expect(AppDelegate.courses(sampleData: false, server: nil) == nil)
    }

    /// The race screen follows the sample's live race shot by shot, and any other on the server.
    @Test func followsLiveRacesOnTheServerOrInTheSample() async throws {
        let (ibu, _) = AppDelegate.clients(sampleData: true, liveRace: true)
        let race = try #require(try await ibu.homeFeed(of: .worldCup, now: .now).live)
        let sample = try #require(AppDelegate.liveRaces(sampleData: true, liveRace: true, server: nil))
        for await live in sample.follow(raceID: race.id, onFailure: { _ in }) {
            #expect(!live.athletes.isEmpty)
            break
        }
        #expect(AppDelegate.liveRaces(sampleData: true, liveRace: false, server: nil) == nil)
        let server = ServerClient(baseURL: URL(string: "https://example.invalid")!)
        #expect(AppDelegate.liveRaces(sampleData: false, liveRace: false, server: server) != nil)
        #expect(AppDelegate.liveRaces(sampleData: false, liveRace: false, server: nil) == nil)
    }
}
