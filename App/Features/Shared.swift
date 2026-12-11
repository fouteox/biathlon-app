import BiathlonKit
import SwiftUI

/// Navigation destinations shared by every tab.
enum Route: Hashable {
    case event(BiathlonEvent)
    case race(Competition)
    /// A race known by its ID alone, such as an athlete's result, with its title.
    case raceID(String, title: String)
    /// The finished race's rankings of course, range and shooting times.
    case analysis(Competition)
    /// The finished race replayed, as the server kept it.
    case replay(KeptRace)
    /// An athlete, with the circuit whose standings opened their profile, if any: their nation opens on it.
    case athlete(id: String, name: String, circuit: Circuit? = nil)
    /// A nation's athletes in the standings of `circuit` and `category`.
    case nation(code: String, category: RaceCategory, circuit: Circuit)
    /// Every article the press search finds about the subject.
    case news(NewsSubject)
}

extension DeepLink {
    /// Where the link lands: the race, named as the app names it.
    var route: Route {
        switch self {
        case .race(let id, let name): .raceID(id, title: RaceKind.title(ofRace: id, ibuName: name))
        }
    }
}

extension View {
    func navigationDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .event(let event): EventView(event: event)
            case .race(let race): RaceView(race: race)
            case .raceID(let id, let title): RaceByIDView(raceID: id, title: title)
            case .analysis(let race): RaceAnalysisView(race: race)
            case .replay(let kept): ReplayView(kept: kept)
            case .athlete(let id, let name, let circuit): AthleteView(athleteID: id, name: name, openedFrom: circuit)
            case .nation(let code, let category, let circuit):
                NationView(nation: code, category: category, circuit: circuit)
            case .news(let subject): NewsView(subject: subject)
            }
        }
    }
}

/// A tab's or a sheet's stack of screens, each pushed by its route: by a link, or by a row that can't
/// be one, which pushes its route onto the path (`pushRoute`), as a link would.
struct RouteStack<Root: View>: View {
    /// The path the stack keeps, unless it is given one.
    @State private var ownPath: [Route] = []
    private let path: Binding<[Route]>?
    private let root: Root

    init(path: Binding<[Route]>? = nil, @ViewBuilder root: () -> Root) {
        self.path = path
        self.root = root()
    }

    var body: some View {
        let path = path ?? $ownPath
        NavigationStack(path: path) { root.navigationDestinations() }
            .environment(\.pushRoute, PushRoute(path: path))
    }
}

/// Pushes a route onto the stack of the screen, as a link to it would. For a row the list would follow
/// with every other link of its row, as a row of a standings board (`BoardAthleteLink`).
struct PushRoute {
    fileprivate let path: Binding<[Route]>

    func callAsFunction(_ route: Route) {
        path.wrappedValue.append(route)
    }
}

extension EnvironmentValues {
    /// The stack's, in a `RouteStack`.
    @Entry var pushRoute: PushRoute? = nil
}

extension LocalizedStringResource {
    /// Under the name of an athlete the IBU records as deceased, agreeing with their gender
    /// where the language needs it ("Décédée" in French).
    static func deceased(_ gender: Gender?) -> LocalizedStringResource {
        switch gender {
        case .woman:
            LocalizedStringResource(
                "deceased.woman", defaultValue: "Deceased",
                comment: "Under the name of a woman athlete the IBU records as deceased.")
        case .man, nil:
            LocalizedStringResource(
                "Deceased", comment: "Under the name of an athlete the IBU records as deceased.")
        }
    }
}

extension Circuit {
    var title: LocalizedStringResource {
        switch self {
        case .worldCup: "World Cup"
        case .ibuCup: "IBU Cup"
        }
    }

    /// Under an athlete's results of the circuit: the races it counts.
    var racesFootnote: LocalizedStringResource {
        switch self {
        case .worldCup: "World Cup, World Championships and Olympic races."
        case .ibuCup: "IBU Cup and European Championships races."
        }
    }
}

/// The picker of the season a screen shows.
struct SeasonPicker: View {
    let seasons: [SeasonID]
    @Binding var selection: SeasonID

    var body: some View {
        Picker("Season", selection: $selection) {
            ForEach(seasons, id: \.self) { Text($0.displayName).tag($0) }
        }
    }
}

extension Binding {
    /// Whether `member` is in the set, as a toggle turns it on or off: on inserts it, off removes it.
    func contains<Member: Hashable & Sendable>(_ member: Member) -> Binding<Bool> where Value == Set<Member> {
        Binding<Bool> {
            wrappedValue.contains(member)
        } set: { isOn in
            if isOn {
                wrappedValue.insert(member)
            } else {
                wrappedValue.remove(member)
            }
        }
    }
}

extension Binding<SeasonID> {
    /// The season picked, or the one the screen opens on until one is.
    init(picked: Binding<SeasonID?>, opening: SeasonID) {
        self.init {
            picked.wrappedValue ?? opening
        } set: {
            picked.wrappedValue = $0
        }
    }
}

/// Where an event is held, as the calendar lists it: the host nation's flag and the place.
struct EventPlace: View {
    let event: BiathlonEvent

    var body: some View {
        Label(Nation.titled(event.shortDescription, nation: event.nation), systemImage: "mappin.and.ellipse")
    }
}

/// A name in a list row, bold with a star when it is a favorite's: the same mark on every list.
struct RowName: View {
    let name: String
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(name).fontWeight(highlighted ? .bold : .regular)
            if highlighted {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Favorite")
            }
        }
    }
}

extension CupRow {
    /// The standing in a phrase, "7 · 612 points", as the athlete's and the favorites' rows say it.
    var rankAndPoints: Text {
        let rank = Text(self.rank ?? "–")
        guard let score else { return rank }
        let points = Int(score).map { Text("\($0) points") } ?? Text(score)
        return Text("\(rank) · \(points)")
    }
}

/// A nation's flag, or its IOC code when no flag is known: a nation of the archives, the Soviet
/// Union's `URS`, or the neutral athletes' `AIN`. VoiceOver reads either by the nation's name, which
/// tells an athlete's nation: beside the nation's own name, hide it.
struct NationMark: View {
    let code: String?

    var body: some View {
        if let flag = Nation.flag(code) {
            Text(flag)
        } else if let code {
            // In a flag's width, so the names after it line up with those after a flag, and read
            // as a flag is, by the nation's name.
            Text(verbatim: "🇺🇳")
                .hidden()
                .overlay {
                    Text(code).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.5)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Nation.localizedName(code))
        }
    }
}

extension Text {
    /// A nation's name after its flag, as a title or a link shows it (`Nation.namedTitle`), which
    /// VoiceOver reads by the name alone: the flag reads as the nation's name too, « flag: France,
    /// France ».
    static func namedNation(_ code: String) -> Text {
        Text(verbatim: Nation.namedTitle(code)).accessibilityLabel(Nation.localizedName(code))
    }
}

struct LoadableView<Value, Content: View>: View {
    let state: Loadable<Value>
    let retry: () async -> Void
    /// What a failure other than the network's says.
    var unavailable: LocalizedStringKey = "Results are temporarily unavailable."
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .loading:
            LoadingPlaceholder()
        case .failed(let error):
            LoadFailure(error: error, unavailable: unavailable, retry: retry)
        case .loaded(let value):
            content(value)
        }
    }
}

/// What a screen shows in place of data that failed to load, with a button to try again.
struct LoadFailure: View {
    let error: any Error
    /// What a failure other than the network's says.
    let unavailable: LocalizedStringKey
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Unable to load", systemImage: "wifi.exclamationmark")
        } description: {
            message
        } actions: {
            Button("Try again") { Task { await retry() } }
        }
    }

    /// Network errors already carry a plain system message ("The Internet
    /// connection appears to be offline."); the details of any other error
    /// go to the log, not to the screen.
    private var message: Text {
        if let error = error as? URLError {
            Text(error.localizedDescription)
        } else {
            Text(unavailable)
        }
    }
}

/// How a list row lays out its columns. At the accessibility text sizes they
/// stack, text above the secondary columns, so the text keeps the row's whole
/// width (HIG Typography and Layout).
enum RowColumns: Equatable {
    case sideBySide
    case stacked

    init(_ size: DynamicTypeSize) {
        self = size.isAccessibilitySize ? .stacked : .sideBySide
    }

    func layout(spacing: CGFloat?) -> AnyLayout {
        switch self {
        case .sideBySide: AnyLayout(HStackLayout(spacing: spacing))
        case .stacked: AnyLayout(VStackLayout(alignment: .leading))
        }
    }

    /// The alignment of a trailing column's lines: on the row's trailing edge
    /// side by side, on the text above once stacked.
    var trailingAlignment: HorizontalAlignment {
        switch self {
        case .sideBySide: .trailing
        case .stacked: .leading
        }
    }
}

/// A row's columns, laid out for the current text size. The main text column
/// takes the free width (`.frame(maxWidth: .infinity, alignment: .leading)`)
/// rather than a `Spacer`, which would add height once the columns stack.
struct RowStack<Content: View>: View {
    /// The space between columns side by side.
    var spacing: CGFloat?
    @ViewBuilder let content: (RowColumns) -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = RowColumns(dynamicTypeSize)
        let layout = columns.layout(spacing: spacing)
        layout { content(columns) }
    }
}

/// What a first load shows: placeholder rows in the shape of the lists every screen holds,
/// rather than a spinner on an empty screen. VoiceOver reads it as the spinner it replaces.
private struct LoadingPlaceholder: View {
    private struct Row: Hashable {
        let title: String
        let detail: String
    }

    /// Varied lengths, so the rows look like content; redacted, they never show.
    private static let rows = [
        Row(title: "Sprint 10 km", detail: "Saturday, 29 November, 14:15"),
        Row(title: "Pursuit 12.5 km", detail: "Sunday, 30 November, 12:30"),
        Row(title: "Individual 20 km", detail: "Wednesday, 3 December, 11:45"),
        Row(title: "Relay 4 × 7.5 km", detail: "Saturday, 6 December, 14:30"),
        Row(title: "Mass start 15 km", detail: "Sunday, 7 December, 15:00"),
        Row(title: "Single mixed relay", detail: "Thursday, 11 December, 13:00"),
    ]

    var body: some View {
        List(Self.rows, id: \.self) { row in
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.title).font(.headline)
                Text(verbatim: row.detail).font(.subheadline)
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityRepresentation { ProgressView() }
    }
}

struct RaceRow: View {
    let race: Competition
    /// How much of the start to say: all of it, or the time alone under a header that gives the day.
    var start: RaceStart.Detail = .full

    var body: some View {
        RowStack { _ in
            VStack(alignment: .leading, spacing: 2) {
                Text(race.title).font(.headline)
                RaceStart(race: race, detail: start)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            race.state.badge?.font(.caption.bold())
        }
        // Read as one element even outside a link, as above the latest result.
        .accessibilityElement(children: .combine)
    }
}

/// When a race starts, as every race screen writes it.
struct RaceStart: View {
    let race: Competition
    var detail: Detail = .full

    enum Detail {
        /// Day, date and time, with the year, since the calendar goes back to 1957-58.
        case full
        /// The time alone, where a header already gives the day.
        case timeOnly
    }

    static let format = Date.FormatStyle.dateTime.weekday(.wide).day().month().year().hour().minute()
    static let timeFormat = Date.FormatStyle.dateTime.hour().minute()

    var body: some View {
        switch detail {
        case .full: Text(race.startTime, format: Self.format)
        case .timeOnly: Text(race.startTime, format: Self.timeFormat)
        }
    }
}
