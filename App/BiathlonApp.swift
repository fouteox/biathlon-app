import BiathlonKit
import SwiftData
import SwiftUI

@main
struct BiathlonApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.settings)
                .environment(appDelegate.settingsPresentation)
                .environment(appDelegate.liveActivities)
                .environment(appDelegate.liveActivityStarts)
                .environment(appDelegate.homeFeed)
                .environment(\.ibu, appDelegate.client)
                .environment(\.server, appDelegate.server)
                .environment(\.liveRaces, appDelegate.liveRaces)
                .environment(\.courses, appDelegate.courses)
                .environment(\.storedRaces, appDelegate.storedRaces)
                .environment(\.athletes, appDelegate.athletes)
                .environment(\.wikidata, appDelegate.wikidata)
                .environment(\.news, appDelegate.news)
                // Cancelled and run again at each change of phase.
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    // Start times can move: rebuild the local reminders whenever the app comes back.
                    appDelegate.refreshReminders()
                    await appDelegate.liveActivities.reconcileWhileActive()
                }
        }
        // Before the screens and the sync of the Live Activity starts read the favorites.
        .modelContainer(for: Favorite.self, inMemory: appDelegate.runsOnSampleData) { result in
            if case .success(let container) = result { container.mainContext.moveNationsToCurrentCodes() }
        }
    }
}

extension EnvironmentValues {
    /// The app injects the delegate's client, so screens and reminders share one.
    @Entry var ibu = IBUClient(baseURL: nil)
    /// The notification server, `nil` for a build without one.
    @Entry var server: ServerClient? = nil
    /// Where a race being run is followed shot by shot, `nil` for a build without a server.
    @Entry var liveRaces: LiveRaceSource? = nil
    /// Where the track finds a venue's relief, `nil` for a build without a server.
    @Entry var courses: CourseSource? = nil
    /// Where a finished race's screen finds the race the server kept, to replay it, `nil` for a build
    /// without a server.
    @Entry var storedRaces: StoredRaceSource? = nil
    /// The athletes the search finds, `nil` for a build without a server.
    @Entry var athletes: AthleteDirectory? = nil
    /// Finds the athletes' Wikipedia articles.
    @Entry var wikidata = WikidataClient(userAgent: Bundle.main.wikimediaUserAgent)
    /// Searches the press.
    @Entry var news = NewsClient()
}

struct RootView: View {
    @Environment(LiveActivityStarts.self) private var liveActivityStarts
    @Environment(SettingsPresentation.self) private var settingsPresentation
    @Environment(HomeFeedStore.self) private var homeFeed
    @Environment(\.scenePhase) private var scenePhase
    @Query private var favorites: [Favorite]
    @State private var selectedTab = Screen.home
    /// The live race opened from the accessory, over whichever tab is selected.
    @State private var presentedRace: Competition?
    /// The Home tab's stack, which a link from the widget or the Live Activity opens a race on.
    @State private var homePath: [Route] = []

    private enum Screen: Hashable {
        case home, calendar, standings, favorites, search
    }

    var body: some View {
        @Bindable var settingsPresentation = settingsPresentation
        TabView(selection: $selectedTab) {
            Tab("Home", systemImage: "house", value: Screen.home) {
                RouteStack(path: $homePath) { HomeView() }
            }
            Tab("Calendar", systemImage: "calendar", value: Screen.calendar) {
                RouteStack { CalendarView() }
            }
            Tab("Standings", systemImage: "list.number", value: Screen.standings) {
                RouteStack { StandingsView() }
            }
            Tab("Favorites", systemImage: "star", value: Screen.favorites) {
                RouteStack { FavoritesView() }
            }
            Tab(value: Screen.search, role: .search) {
                RouteStack { SearchView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // The race being run, reachable from every tab.
        .tabViewBottomAccessory(isEnabled: homeFeed.live != nil) {
            if let live = homeFeed.live {
                LiveRaceAccessory(race: live.race, results: live.results) { presentedRace = live.race }
            }
        }
        .sheet(item: $presentedRace) { race in
            RouteStack {
                RaceView(race: race)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .close) { presentedRace = nil }
                        }
                    }
            }
        }
        // The feeds are the app's, whichever tab is open: the accessory and Home read the same ones.
        // They load at launch and whenever the app comes back, a circuit's keeps refreshing while
        // one of its races is live, and they fetch themselves again at the next start, so the race
        // shows live by itself.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await homeFeed.load()
        }
        .refreshingWhileLive(homeFeed.live != nil, action: homeFeed.refreshLive)
        .task(id: homeFeed.awaitedStart) {
            while let date = homeFeed.nextStartRefreshDate(now: .now) {
                do {
                    try await Task.sleep(for: .seconds(date.timeIntervalSinceNow))
                } catch {
                    return
                }
                await homeFeed.load()
            }
        }
        // From the widget or the Live Activity: the race, on the Home tab the app starts on.
        .onOpenURL { url in
            guard let link = DeepLink(url: url) else { return }
            // Over a sheet left open, the settings or a live race, the race would not show.
            settingsPresentation.isPresented = false
            presentedRace = nil
            selectedTab = .home
            homePath = [link.route]
        }
        // Here rather than in Home, so the system can open it whichever tab is selected.
        .sheet(isPresented: $settingsPresentation.isPresented) {
            NavigationStack { SettingsView() }
        }
        // At launch, whenever the races, the favorites, the setting or the token change, wherever
        // in the app, and when the app comes back, for a sync that failed. A change cancels the
        // sync still waiting, which coalesces quick successive ones.
        .task(id: scenePhase == .active ? registration : nil) {
            guard scenePhase == .active else { return }
            let registration = registration
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            await liveActivityStarts.sync(registration)
        }
    }

    private var registration: LiveActivityStarts.Registration {
        liveActivityStarts.registration(favorites: FavoriteSet(favorites))
    }
}
