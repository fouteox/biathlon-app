import AppIntents
import BiathlonKit
import UIKit
import UserNotifications
import os

/// Receives the APNs device token, notifications delivered while the app is open, and the
/// system's requests to show the notification settings.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let settings = NotificationSettings()
    let settingsPresentation = SettingsPresentation()
    /// The notification server, `nil` for a build without one.
    let server: ServerClient?
    /// Where a race being run is followed shot by shot, `nil` for a build without a server.
    let liveRaces: LiveRaceSource?
    /// Where the track finds a venue's relief, `nil` for a build without a server.
    let courses: CourseSource?
    /// Where a finished race's screen finds the race the server kept, to replay it, `nil` for a build
    /// without a server.
    let storedRaces: StoredRaceSource?
    let push: PushRegistration
    let liveActivities: LiveActivities
    let liveActivityStarts: LiveActivityStarts
    private let notificationCenter = UNUserNotificationCenter.current()
    let client: IBUClient
    /// The athletes the search finds, `nil` for a build without a server.
    let athletes: AthleteDirectory?
    let wikidata: WikidataClient
    let news: NewsClient
    /// The home feed, shared by the Home screen and the live race accessory.
    let homeFeed: HomeFeedStore
    /// A Debug build launched with `--sample-data`, as the UI tests launch it, runs on the fictional data of
    /// `IBUClient.sample`, without a server, and keeps its favorites in memory: nothing it shows depends
    /// on the network or on an earlier launch. With `--sample-live` as well, one of its races is being run,
    /// to see the live screens on any day, and `--sample-speed 10` runs it ten times faster;
    /// `--sample-format mass-start` or `pursuit` runs it head to head; `--sample-dwell 30` keeps each
    /// highlight in its bar for 30 seconds.
    let runsOnSampleData: Bool

    private var preferenceChanges: Task<Void, Never>?
    private var pendingChange: Task<Void, Never>?
    private var reminderRefresh: Task<Void, Never>?

    override init() {
        let runsOnSampleData = Self.asksForSampleData(arguments: ProcessInfo.processInfo.arguments)
        self.runsOnSampleData = runsOnSampleData
        // Nothing the sample shows depends on an earlier launch, the press's language neither.
        if runsOnSampleData { UserDefaults.standard.removeObject(forKey: PressLanguage.storageKey) }
        let liveRace = Self.asksForLiveRace(arguments: ProcessInfo.processInfo.arguments)
        let liveStart = Self.liveRaceStart(arguments: ProcessInfo.processInfo.arguments)
        let (client, server) = Self.clients(sampleData: runsOnSampleData, liveRace: liveRace, start: liveStart)
        self.client = client
        self.server = server
        liveRaces = Self.liveRaces(
            sampleData: runsOnSampleData, liveRace: liveRace,
            speed: Self.liveRaceSpeed(arguments: ProcessInfo.processInfo.arguments), start: liveStart, server: server)
        courses = Self.courses(sampleData: runsOnSampleData, server: server)
        storedRaces = Self.storedRaces(sampleData: runsOnSampleData, server: server)
        athletes = Self.athletes(sampleData: runsOnSampleData, server: server)
        homeFeed = HomeFeedStore(client: client)
        // Siri's intents read the same data as the screens.
        AppDependencyManager.shared.add(dependency: client)
        wikidata = Self.wikidata(sampleData: runsOnSampleData)
        news = Self.news(sampleData: runsOnSampleData)
        // One for every request to the server: it attests a single key for the install.
        let appAttest = server.map { AppAttest(server: $0) }
        push = PushRegistration(appAttest: appAttest)
        liveActivityStarts = LiveActivityStarts(appAttest: appAttest)
        liveActivities = LiveActivities(server: server, starts: liveActivityStarts)
        super.init()
    }

    static func asksForSampleData(arguments: [String]) -> Bool {
        #if DEBUG
            arguments.contains("--sample-data")
        #else
            false
        #endif
    }

    static func asksForLiveRace(arguments: [String]) -> Bool {
        #if DEBUG
            arguments.contains("--sample-live")
        #else
            false
        #endif
    }

    /// How many times faster than real time the sample's race is run: the number after
    /// `--sample-speed`, from a hundredth to a thousand, once without it or with any other.
    static func liveRaceSpeed(arguments: [String]) -> Double {
        #if DEBUG
            if let flag = arguments.firstIndex(of: "--sample-speed"), flag + 1 < arguments.count,
                let speed = Double(arguments[flag + 1]), (0.01...1_000).contains(speed)
            {
                return speed
            }
        #endif
        return 1
    }

    /// How long each highlight of the race being run shows in its bar: the number of seconds after
    /// `--sample-dwell`, up to a minute, for a UI test to read one then tap it on a slow machine; the
    /// standard time without it or with any other.
    static func highlightDwell(arguments: [String]) -> TimeInterval {
        #if DEBUG
            if let flag = arguments.firstIndex(of: "--sample-dwell"), flag + 1 < arguments.count,
                let dwell = TimeInterval(arguments[flag + 1]), (1...60).contains(dwell)
            {
                return dwell
            }
        #endif
        return HighlightReel.standardDwell
    }

    /// How the sample's race starts: head to head after `--sample-format mass-start` or `pursuit`, one
    /// at a time without it or with any other.
    static func liveRaceStart(arguments: [String]) -> RaceFormat.Start {
        #if DEBUG
            if let flag = arguments.firstIndex(of: "--sample-format"), flag + 1 < arguments.count {
                switch arguments[flag + 1] {
                case "mass-start": return .mass
                case "pursuit": return .pursuit
                default: break
                }
            }
        #endif
        return .interval
    }

    /// The sample client, with a race being run when `liveRace` asks for one, starting as `start` has it.
    static func clients(sampleData: Bool, liveRace: Bool = false, start: RaceFormat.Start = .interval)
        -> (ibu: IBUClient, server: ServerClient?)
    {
        #if DEBUG
            if sampleData { return (.sample(now: .now, liveRace: liveRace, start: start), nil) }
        #endif
        let server = Bundle.main.serverURL.map { ServerClient(baseURL: $0) }
        return (IBUClient(archiveOf: server), server)
    }

    /// The server, or the sample's race being run when `liveRace` asks for one, `speed` times faster
    /// than real time and starting as `start` has it: the sample has no other race to follow.
    static func liveRaces(
        sampleData: Bool, liveRace: Bool, speed: Double = 1, start: RaceFormat.Start = .interval,
        server: ServerClient?
    ) -> LiveRaceSource? {
        #if DEBUG
            if sampleData { return liveRace ? .sample(now: .now, speed: speed, start: start) : nil }
        #endif
        return server?.liveRaces
    }

    /// The server's reliefs, or the sample's venues: the sample's races are run on their loops.
    static func courses(sampleData: Bool, server: ServerClient?) -> CourseSource? {
        #if DEBUG
            if sampleData { return .sample }
        #endif
        return server?.courses
    }

    /// The races the server kept, or the sample's, as the server would keep them: the sample's finished
    /// races replay without it.
    static func storedRaces(sampleData: Bool, server: ServerClient?) -> StoredRaceSource? {
        #if DEBUG
            if sampleData { return .sample(now: .now) }
        #endif
        return server?.storedRaces
    }

    /// The server's index of the athletes, kept in the caches for the next launch: the system may
    /// purge it, which the next search downloads again.
    static func athletes(sampleData: Bool, server: ServerClient?) -> AthleteDirectory? {
        #if DEBUG
            if sampleData { return .sample(now: .now) }
        #endif
        return server.map { AthleteDirectory(server: $0, file: .cachesDirectory.appending(path: "athletes.json")) }
    }

    static func wikidata(sampleData: Bool) -> WikidataClient {
        #if DEBUG
            if sampleData { return .sample }
        #endif
        return WikidataClient(userAgent: Bundle.main.wikimediaUserAgent)
    }

    static func news(sampleData: Bool) -> NewsClient {
        #if DEBUG
            if sampleData { return .sample(now: .now) }
        #endif
        return NewsClient()
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        notificationCenter.delegate = self
        push.register()
        observePreferences()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await push.didReceive(token: deviceToken, preferences: settings.preferences) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        // Registration is retried at the next launch.
        Logger.notifications.error("APNs registration failed: \(String(describing: error), privacy: .public)")
    }

    /// UIKit expects the completion handler on the main thread. The async variants of the
    /// delegate methods complete on a background executor, which crashed the app: Apple
    /// forums thread 796407 (https://developer.apple.com/forums/thread/796407, FB19519575),
    /// with no confirmed fix. Re-test the async variants on a device under Xcode 27 before
    /// removing this workaround.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        // Only the server's alerts carry `startTime` (server/src/payload.ts), not the local reminders.
        let isAlert = notification.request.content.userInfo["startTime"] != nil
        Task { @MainActor in
            completionHandler([.banner, .sound, .list])
            if isAlert { self.refreshReminders() }
        }
    }

    // Tapping an alert needs no handling: the app becomes active, which refreshes the reminders.

    /// Called from the button iOS shows in Settings > Notifications, which the app asks for with
    /// `providesAppNotificationSettings`.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?
    ) {
        Task { @MainActor in self.settingsPresentation.isPresented = true }
    }

    /// Applies every change of the preferences, wherever it is made, after a short pause
    /// that coalesces quick successive changes. Syncs run one after another with the
    /// latest preferences, so an older one can't overwrite a newer one.
    private func observePreferences() {
        preferenceChanges = Task {
            for await _ in settings.changes {
                let previous = pendingChange
                previous?.cancel()
                pendingChange = Task {
                    do {
                        try await Task.sleep(for: .milliseconds(500))
                    } catch {
                        return
                    }
                    await previous?.value
                    await push.update(settings.preferences)
                    refreshReminders()
                }
            }
        }
    }

    /// Rebuilds the local reminders. Refreshes run one after another, each with the
    /// preferences current when it starts, so an older one can't overwrite a newer one.
    func refreshReminders() {
        let previous = reminderRefresh
        reminderRefresh = Task {
            await previous?.value
            await ReminderScheduler.refresh(settings.preferences, client: client, center: notificationCenter)
        }
    }
}
