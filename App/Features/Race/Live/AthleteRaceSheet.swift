import BiathlonKit
import SwiftUI

/// An athlete's race as their sheet tells it, from the race being run: who they are and where they are
/// now (`FavoritePin`, the favourite's bar's words), each timing point they passed, and each shooting.
struct AthleteRaceDetail: Equatable {
    /// Their rank, who they are and where they are now, as the favourite's bar says it.
    let pin: FavoritePin
    let athlete: LiveRace.Athlete
    /// The points passed, in race order.
    let passings: [Passing]
    /// The shootings begun, in order: the last one may be under way.
    let shootings: [Shooting]

    /// A point passed: the time, the rank and the gap there, and the places won or lost since the point
    /// passed before it.
    struct Passing: Equatable, Identifiable {
        let point: LiveRace.Point
        /// The point's number among the race's points of its kind: "Shooting 2".
        let number: Int
        let time: Duration
        let rank: Int
        /// The gap to the first there, `nil` for the first.
        let gap: Duration?
        /// The places gained since the point passed before, positive, or lost, negative; `nil` at the
        /// first point passed.
        let gained: Int?

        var id: String { point.id }
    }

    /// A shooting begun, numbered from 1 as the range's rows number it.
    struct Shooting: Equatable, Identifiable {
        let number: Int
        let shooting: LiveRace.Shooting

        var id: Int { number }

        /// The time from the range's entry to its exit, when the feed tells both.
        var rangeTime: Duration? {
            guard let arrival = shooting.arrival, let departure = shooting.departure, departure > arrival else {
                return nil
            }
            return .milliseconds(Int64((departure.timeIntervalSince(arrival) * 1_000).rounded()))
        }

        /// The targets left standing, once the athlete has left the range: until then they can still fall.
        var penalties: Int? { shooting.done ? shooting.penalties : nil }
    }

    /// The athlete of `bib` in `race`, `nil` once the race no longer has them. Head to head, their rank in
    /// the race order, as their row there gives it; else their rank at the furthest point they passed.
    /// Out of the race, no rank, but a lapped relay team's.
    init?(bib: String, in race: LiveRace, headToHead: Bool, women: Bool) {
        guard let athlete = race.athletes.first(where: { $0.bib == bib }) else { return nil }
        let relay = LiveRaceOrder.isRelay(race)
        let points = Dictionary(race.points.map { ($0.id, $0) }) { first, _ in first }
        var passings: [Passing] = []
        for passing in athlete.passings {
            guard let point = points[passing.point] else { continue }
            passings.append(
                Passing(
                    point: point, number: race.number(of: point), time: passing.time, rank: passing.rank,
                    gap: passing.behind > .zero ? passing.behind : nil,
                    gained: passings.last.map { $0.rank - passing.rank }))
        }
        let furthest = passings.last
        let rank: Int?
        if headToHead {
            rank = LiveRaceOrder(race, relay: relay).rows.first { $0.id == bib }?.rank
        } else if let irm = athlete.irm, !LiveRaceOrder.keepsRank(irm, relay: relay) {
            rank = nil
        } else {
            rank = furthest?.rank
        }
        pin = FavoritePin(athlete, rank: rank, gap: furthest?.gap, of: race, on: .main, women: women)
        self.athlete = athlete
        self.passings = passings
        shootings = athlete.shootings.enumerated().map { Shooting(number: $0.offset + 1, shooting: $0.element) }
    }
}

/// The athlete whose sheet is open over a race being run: their bib.
struct PresentedAthlete: Identifiable, Hashable {
    let bib: String

    var id: String { bib }
}

/// Opens the sheet of an athlete of the race being run, by their bib: what a tap on their row, their
/// line on the range or in the favourite's bar, or their dot named on the track does. A binding to the
/// screen's state, which the rows only write: none reads it, so none is drawn again as it changes.
struct OpenAthleteRace {
    fileprivate let presented: Binding<PresentedAthlete?>

    func callAsFunction(_ bib: String) {
        presented.wrappedValue = PresentedAthlete(bib: bib)
    }
}

extension EnvironmentValues {
    /// The live screen's, or the replay's (`liveAthleteSheet`): `nil` elsewhere, where a row opens the
    /// athlete's profile as before.
    @Entry var openAthleteRace: OpenAthleteRace? = nil
}

extension View {
    /// The sheet of the athlete `presented`, over a race being run or replayed: it follows `race` as the
    /// screen does, never a feed of its own. Its button to the athlete's profile closes it, then pushes
    /// the profile onto the screen's stack. Its button to follow them live locks the screen on them,
    /// `locked`, by bib, then closes it; the screen's views read the lock as `liveLock`.
    func liveAthleteSheet(
        _ presented: Binding<PresentedAthlete?>, locked: Binding<String?>, race: LiveRace, format: RaceFormat?,
        category: RaceCategory?, favorites: FavoriteSet
    ) -> some View {
        modifier(
            LiveAthleteSheet(
                presented: presented, locked: locked, race: race, format: format, category: category,
                favorites: favorites))
    }

    /// What VoiceOver offers on a line that opens an athlete's sheet, as its actions: "Open MARTIN Lou's
    /// race", which a double tap does too, and "View MARTIN Lou's profile", the profile reached as before.
    func athleteRaceActions(name: String, athleteID: String?, open: @escaping () -> Void) -> some View {
        modifier(AthleteRaceActions(name: name, athleteID: athleteID, open: open))
    }
}

/// See `liveAthleteSheet(_:locked:race:format:category:favorites:)`.
private struct LiveAthleteSheet: ViewModifier {
    @Binding var presented: PresentedAthlete?
    @Binding var locked: String?
    let race: LiveRace
    let format: RaceFormat?
    let category: RaceCategory?
    let favorites: FavoriteSet
    @Environment(\.pushRoute) private var push
    /// The profile asked for from the sheet, pushed once it has closed.
    @State private var profile: Route?
    /// The screen's track, which the sheet reads where the athlete is from.
    @State private var track = LiveTrack()

    func body(content: Content) -> some View {
        let lock = LiveLock($locked, women: category == .women)
        content
            .environment(\.openAthleteRace, OpenAthleteRace(presented: $presented))
            .environment(\.liveLock, lock)
            .environment(\.liveTrack, track)
            .sheet(item: $presented) {
                if let profile {
                    self.profile = nil
                    push?(profile)
                }
            } content: { athlete in
                AthleteRaceSheet(
                    race: race, bib: athlete.bib, headToHead: LiveRaceSections.showsRaceOrder(race, format: format),
                    women: category == .women, favorites: favorites, track: track, locked: locked == athlete.bib,
                    follow: { name in
                        if locked == athlete.bib {
                            lock.release(name: name)
                        } else {
                            lock.lock(athlete.bib, name: name)
                        }
                        presented = nil
                    },
                    profile: push == nil
                        ? nil
                        : { id, name in
                            profile = .athlete(id: id, name: name)
                            presented = nil
                        })
            }
    }
}

/// See `athleteRaceActions(name:athleteID:open:)`.
private struct AthleteRaceActions: ViewModifier {
    let name: String
    let athleteID: String?
    let open: () -> Void
    @Environment(\.pushRoute) private var push

    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: Text.openAthleteRace(name), open)
            .accessibilityActions {
                if let athleteID, let push {
                    Button {
                        push(.athlete(id: athleteID, name: name))
                    } label: {
                        Text(
                            "View \(name)'s profile",
                            comment:
                                "VoiceOver, an action on an athlete's line in a race being run: opens their profile. The argument is the athlete."
                        )
                    }
                }
            }
    }
}

extension Text {
    /// "Rank 4", in the sheet of an athlete of a race being run.
    fileprivate static func rank(_ rank: Int) -> Text {
        Text(
            "Rank \(rank)",
            comment: "In the sheet of an athlete of a race being run: their rank now, or at a point they passed.")
    }

    /// "Bib 12", or a relay leg's "Bib 3-2".
    fileprivate static func bib(_ bib: String) -> Text {
        Text(
            "Bib \(bib)",
            comment: "In the sheet of an athlete of a race being run: their bib, \"12\" or a relay leg's \"3-2\".")
    }

    /// "Open MARTIN Lou's race": what a tap on an athlete's line in a race being run does.
    static func openAthleteRace(_ name: String) -> Text {
        Text(
            "Open \(name)'s race",
            comment:
                "VoiceOver, an action on an athlete's line in a race being run: opens their sheet, their race as it goes. The argument is the athlete."
        )
    }
}

/// An athlete's race as it is run, in a sheet over the race's screen, which stays in view at its
/// medium height: their rank, who they are and where they are now, and under it the way to their
/// profile; each point passed, with the time, the rank, the gap and the places won or lost since the
/// point before; each shooting, its targets, its lane, its time on the range and its penalties. It follows the
/// race the screen reads, live or replayed, and closes from its bar, whose trailing side locks the screen
/// on the athlete, « Suivre dans le direct », or lets them go once locked, closing the sheet either way.
struct AthleteRaceSheet: View {
    let race: LiveRace
    let bib: String
    /// Whether the race reads in race order, whose rank the sheet gives.
    let headToHead: Bool
    /// Whether it is a women's race, which a status agrees with in French.
    let women: Bool
    let favorites: FavoriteSet
    /// The screen's track, which tells where the athlete is on it: `nil` where none is drawn.
    var track: LiveTrack? = nil
    /// Whether the screen is locked on the athlete.
    var locked = false
    /// Locks the screen on the athlete, or lets them go once locked, by their name, and closes the
    /// sheet: `nil` where nothing locks.
    var follow: ((_ name: String) -> Void)? = nil
    /// Closes the sheet for the profile of the athlete, by their ID and name: `nil` where no stack takes it.
    let profile: ((_ id: String, _ name: String) -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let detail = AthleteRaceDetail(bib: bib, in: race, headToHead: headToHead, women: women)
        NavigationStack {
            Group {
                if let detail {
                    content(detail)
                } else {
                    ContentUnavailableView(
                        String(
                            localized: "Not in this race",
                            comment:
                                "In the sheet of an athlete of a race being run, once the race no longer lists them."),
                        systemImage: "person.slash")
                }
            }
            // No title: the head names the athlete, the line under the bar.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                        .accessibilityIdentifier("athlete-race-close")
                }
                if let follow, let detail {
                    ToolbarItem(placement: .primaryAction) {
                        let name = detail.athlete.shortName ?? detail.athlete.name
                        Button {
                            follow(name)
                        } label: {
                            Label {
                                locked ? Text.stopFollowing : Text.followLive
                            } icon: {
                                Image(systemName: locked ? "xmark.circle" : "scope")
                            }
                        }
                        .labelStyle(.titleAndIcon)
                        .accessibilityIdentifier(locked ? "athlete-race-unfollow" : "athlete-race-follow")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func content(_ detail: AthleteRaceDetail) -> some View {
        let relay = LiveRaceOrder.isRelay(race)
        return List {
            Section {
                AthleteRaceHeader(
                    detail: detail, highlighted: favorites.contains(detail.athlete), relay: relay, track: track,
                    updatedAt: race.updatedAt)
                if let id = detail.athlete.athleteID, let profile {
                    Button {
                        profile(id, detail.athlete.name)
                    } label: {
                        Label {
                            Text(
                                "View profile",
                                comment: "In the sheet of an athlete of a race being run: opens their profile.")
                        } icon: {
                            Image(systemName: "person.crop.circle")
                        }
                    }
                    .accessibilityIdentifier("athlete-profile")
                }
            }
            Section {
                if detail.passings.isEmpty {
                    Text("No time yet", comment: "In a race being run, an athlete not yet timed at any point.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(detail.passings) { passing in
                        AthletePassingLine(passing: passing)
                    }
                }
            } header: {
                Text(
                    "Timing points", comment: "In the sheet of an athlete of a race being run: the points they passed.")
            }
            if !detail.shootings.isEmpty {
                Section {
                    ForEach(detail.shootings) { shooting in
                        AthleteShootingLine(shooting: shooting, relay: relay)
                    }
                } header: {
                    Text("Shootings", comment: "In the sheet of an athlete of a race being run: their shootings.")
                }
            }
        }
        .accessibilityIdentifier("athlete-race")
    }
}

/// The sheet's head: the rank, then the athlete, their nation and bib, and where they are now, with their
/// targets while they shoot, and their place on the track while they ski (`AthleteTrackLine`). At the
/// accessibility sizes, the rank above the rest.
private struct AthleteRaceHeader: View {
    let detail: AthleteRaceDetail
    let highlighted: Bool
    let relay: Bool
    let track: LiveTrack?
    /// The race's latest update, for the track's line to read it anew.
    let updatedAt: Date?

    var body: some View {
        let pin = detail.pin
        RowStack(spacing: 14) { _ in
            Text(verbatim: pin.rank.map(String.init) ?? "–")
                .font(.largeTitle.bold().monospacedDigit())
                .accessibilityLabel(pin.rank.map { Text.rank($0) } ?? Text("Not ranked"))
            VStack(alignment: .leading, spacing: 4) {
                RowName(name: detail.athlete.name, highlighted: highlighted)
                    .font(.title3)
                HStack(spacing: 6) {
                    NationMark(code: detail.athlete.nation)
                    Group {
                        if let nation = detail.athlete.nation {
                            Text("\(Text(verbatim: Nation.localizedName(nation))) · \(Text.bib(detail.athlete.bib))")
                        } else {
                            Text.bib(detail.athlete.bib)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                pin.detail
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                if let track {
                    AthleteTrackLine(track: track, bib: detail.athlete.bib, updatedAt: updatedAt)
                }
                if let shooting = pin.shooting {
                    Targets(shooting: shooting, relay: relay)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("athlete-race-header")
    }
}

/// A point passed: its name and the time there, then the rank, the gap and the places won or lost since
/// the point before.
private struct AthletePassingLine: View {
    let passing: AthleteRaceDetail.Passing

    var body: some View {
        RowStack(spacing: 12) { columns in
            VStack(alignment: .leading, spacing: 2) {
                Text(timingPoint: passing.point.kind, number: passing.number, km: passing.point.km)
                    .font(.headline)
                Text(passing.time.raceTime)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: columns.trailingAlignment, spacing: 2) {
                HStack(spacing: 6) {
                    if let gained = passing.gained, gained != 0 {
                        AthleteMoveMark(places: gained)
                    }
                    Text.rank(passing.rank)
                        .font(.subheadline.monospacedDigit())
                }
                if let gap = passing.gap {
                    Text(gap.raceGap)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("athlete-passing")
    }
}

/// The places gained or lost since the point before, as the standings' rows mark them: ▲2, ▼1.
private struct AthleteMoveMark: View {
    let places: Int

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: places > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .imageScale(.small)
            Text(abs(places), format: .number)
                .monospacedDigit()
        }
        .font(.caption.bold())
        .foregroundStyle(places > 0 ? Color.green : Color.orange)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(places > 0 ? Text("gains \(places) places") : Text("loses \(-places) places"))
    }
}

/// A shooting: its number and lane, its time on the range and its penalties once over, its targets
/// beside, or under the rest at the accessibility sizes.
private struct AthleteShootingLine: View {
    let shooting: AthleteRaceDetail.Shooting
    let relay: Bool

    var body: some View {
        RowStack(spacing: 12) { _ in
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.headline)
                if let detail {
                    detail
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if shooting.shooting.hitTargets != nil {
                Targets(shooting: shooting.shooting, relay: relay)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("athlete-shooting")
    }

    /// "Shooting 2 · Lane 4".
    private var title: Text {
        let number = Text("Shooting \(shooting.number)")
        guard let lane = shooting.shooting.lane else { return number }
        return Text("\(number) · \(Text("Lane \(lane)"))")
    }

    /// "Range time 28.4 · 1 penalty · 1 spare round", what is known of it; "On the range" while under way.
    private var detail: Text? {
        var parts: [Text] = []
        if !shooting.shooting.done {
            parts.append(
                Text("On the range", comment: "In the sheet of an athlete of a race being run: a shooting under way."))
        }
        if let time = shooting.rangeTime {
            parts.append(
                Text(
                    "Range time \(time.raceTime)",
                    comment:
                        "In the sheet of an athlete of a race being run: the time from a range's entry to its exit. The argument is the time: 28.4, 1:02.3."
                ))
        }
        if let penalties = shooting.penalties {
            parts.append(Text("\(penalties) penalties"))
        }
        if let spares = shooting.shooting.spares, spares > 0 {
            parts.append(Text("\(spares) spare rounds"))
        }
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { Text("\($0) · \($1)") }
    }
}
