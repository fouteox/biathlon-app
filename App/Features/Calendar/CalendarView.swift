import BiathlonKit
import SwiftUI

struct CalendarView: View {
    @Environment(\.ibu) private var ibu
    @Environment(\.calendar) private var calendar
    @State private var season = SeasonID.containing(.now)
    @State private var loader = Loader<[BiathlonEvent]>()
    /// The season whose list was scrolled to the event to show, so that coming back from an
    /// event leaves the list where it was.
    @State private var scrolledSeason: SeasonID?

    /// Every season with races, back to the oldest.
    private let seasons = SeasonID.since(.firstWithRaces, now: .now)

    var body: some View {
        LoadableView(state: loader.state, retry: load) { events in
            ScrollViewReader { proxy in
                List {
                    // By month: the season runs from November to March, and a month is how
                    // people place an event in time.
                    ForEach(events.groupedByMonth(calendar: calendar)) { month in
                        Section {
                            ForEach(month.items) { event in
                                NavigationLink(value: Route.event(event)) {
                                    EventRow(event: event, phase: event.phase(at: .now, calendar: calendar))
                                }
                            }
                        } header: {
                            Text(month.start, format: .dateTime.month(.wide).year())
                        }
                    }
                }
                .refreshable { await load() }
                .overlay {
                    if events.isEmpty {
                        ContentUnavailableView("Calendar not published", systemImage: "calendar.badge.exclamationmark")
                    }
                }
                // The season opens on the event underway, or the next one, not on November: once
                // per season, as the list appears again on the way back from an event.
                .onAppear {
                    guard scrolledSeason != season else { return }
                    scrolledSeason = season
                    if let event = events.eventToShow(at: .now, calendar: calendar) {
                        proxy.scrollTo(event.id, anchor: .top)
                    }
                }
            }
        }
        .navigationTitle("Calendar")
        .toolbar {
            SeasonPicker(seasons: seasons, selection: $season)
        }
        // The task also runs again each time the screen reappears (back from an
        // event): it refreshes the list in place, so the scroll position stays.
        // Only a new season shows the loading state.
        .onChange(of: season) { loader.reset() }
        .task(id: season) { await load() }
    }

    private func load() async {
        await loader.load { try await ibu.events(season: season) }
    }
}

struct EventView: View {
    let event: BiathlonEvent
    @Environment(\.ibu) private var ibu
    @Environment(\.news) private var news
    @Environment(\.calendar) private var calendar
    @State private var loader = Loader<[Competition]>()
    /// Loaded on its own: the schedule shows without waiting for it, and without it.
    @State private var headlines = Loader<[Headline]>()
    /// The schedule first, what the screen is for; the press in a tab of its own.
    @State private var pane = ScreenPane.main
    @AppStorage(PressLanguage.storageKey) private var pressLanguage = PressLanguage.automatic

    var body: some View {
        LoadableView(state: loader.state, retry: load) { races in
            Group {
                switch pane {
                case .main: schedule(of: races)
                case .news: PressList(state: headlines.state, retry: loadHeadlines)
                }
            }
            .pressTabs($pane, main: "Schedule")
            .refreshable {
                async let schedule: Void = load()
                async let press: Void = loadHeadlines()
                _ = await (schedule, press)
            }
        }
        .navigationTitle(Nation.titled(event.shortDescription, nation: event.nation))
        // Under the tabs, a large title would show blurred (`pressTabs`).
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if pane == .news {
                ToolbarItem { PressLanguageMenu() }
            }
        }
        .task { await load() }
        // The articles of another language replace the list, not follow it.
        .onChange(of: pressLanguage) { headlines.reset() }
        .task(id: pressLanguage) { await loadHeadlines() }
    }

    /// The races by day: the day once in the header, the time on each row.
    private func schedule(of races: [Competition]) -> some View {
        List {
            ForEach(races.groupedByDay(calendar: calendar)) { day in
                Section {
                    ForEach(day.items) { race in
                        NavigationLink(value: Route.race(race)) { RaceRow(race: race, start: .timeOnly) }
                    }
                } header: {
                    Text(day.start, format: .dateTime.weekday(.wide).day().month(.wide).year())
                }
            }
        }
        .overlay {
            if races.isEmpty {
                ContentUnavailableView("Schedule not published", systemImage: "calendar.badge.exclamationmark")
            }
        }
    }

    private func load() async {
        await loader.load { try await ibu.competitions(eventID: event.id) }
    }

    private func loadHeadlines() async {
        await headlines.load(in: pressLanguage) {
            try await NewsSubject.event(event).headlines(ibu: ibu, news: news, in: $0)
        }
    }
}

/// An event's place, dates and championship, in the calendar and at the top of the home screen.
struct EventRow: View {
    let event: BiathlonEvent
    /// Where the event stands, when the list spans a whole season: past events recede, the one
    /// underway says so.
    var phase: BiathlonEvent.Phase?

    var body: some View {
        RowStack { _ in
            HStack {
                NationMark(code: event.nation).font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.shortDescription).font(.headline)
                    Text(event.dates, format: .interval.day().month())
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if event.isWorldChampionships {
                        Text("World Championships").font(.caption.bold()).foregroundStyle(.tint)
                    }
                    if event.isOlympics {
                        Text("Olympic Games").font(.caption.bold()).foregroundStyle(.tint)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if phase == .underway {
                Text("Underway").font(.caption.bold()).foregroundStyle(Competition.State.live.tint)
            }
        }
        .foregroundStyle(phase == .past ? .secondary : .primary)
        .accessibilityElement(children: .combine)
    }
}

extension BiathlonEvent {
    /// First to last day of the event.
    fileprivate var dates: Range<Date> {
        startDate..<max(startDate, endDate)
    }
}
