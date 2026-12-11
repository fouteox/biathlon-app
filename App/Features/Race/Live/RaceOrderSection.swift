import BiathlonKit
import SwiftUI

/// A pursuit or a mass start as it is run, in race order (`LiveRaceOrder`): the furthest along first,
/// each row ranked by its place among those still ranked, numbered without gaps, and telling the
/// point it last passed with its time and gap there. One card whose rows slide to their new places
/// (`StandingsBoard`): no point to pick, each row standing at its own.
///
/// Those out of the race stay in place, at their last point, unranked but for their status: those who
/// pass on go ahead of them. A relay, whose teams' rows are still to come, has none of this.
struct RaceOrderSection: View {
    let race: LiveRace
    let favorites: FavoriteSet
    /// Whose race it is, which a status agrees with in French: « Doublée » in a women's race.
    let category: RaceCategory?

    var body: some View {
        let entries = RaceOrderEntry.entries(of: race, favorites: favorites)
        Section {
            if !entries.isEmpty {
                StandingsBoard(items: entries, context: "race-order") { entry in
                    BoardAthleteLink(id: entry.athleteID, name: entry.name) {
                        RaceOrderLine(entry: entry, women: category == .women)
                    }
                    .accessibilityIdentifier("race-order")
                }
            }
        } header: {
            Text(
                "Race order",
                comment: "Header of a pursuit or a mass start being run, everyone in the order they race in.")
        } footer: {
            if let updatedAt = race.updatedAt {
                Text("Updated at \(updatedAt, format: .dateTime.hour().minute().second())")
            }
        }
    }
}

/// A row of the race order, everything it shows in one value: its words change in the same update as
/// its place.
struct RaceOrderEntry: Identifiable, Equatable {
    let row: LiveRaceOrder.Row
    let athleteID: String?
    /// The athlete's full name, the athlete's screen's title until it loads.
    let name: String
    let shortName: String?
    let nation: String?
    /// The point's number among the race's points of its kind: "Shooting 3".
    let number: Int?
    /// The shootings before the point, as the results write them: "0+1+0".
    let shootings: String?
    let highlighted: Bool

    var id: String { row.id }

    /// Everyone in `race`, in race order.
    static func entries(of race: LiveRace, favorites: FavoriteSet) -> [RaceOrderEntry] {
        let athletes = Dictionary(race.athletes.map { ($0.bib, $0) }) { first, _ in first }
        return LiveRaceOrder(race, relay: false).rows.compactMap { row in
            guard let athlete = athletes[row.id] else { return nil }
            return RaceOrderEntry(
                row: row, athleteID: athlete.athleteID, name: athlete.name, shortName: athlete.shortName,
                nation: athlete.nation, number: row.point.map(race.number(of:)),
                shootings: row.point.flatMap { race.shootingSummary(of: athlete, at: $0) },
                highlighted: favorites.contains(athlete))
        }
    }
}

/// An athlete's row in the race order, in three lines each with its trailing part: the name and the
/// time at the last point passed; that point and the gap there; the shootings so far. Out of the race,
/// dimmed and unranked, the status where the time was. The rows keep their three lines whatever they
/// tell, so that a row never changes height as the athlete races on.
struct RaceOrderLine: View {
    let entry: RaceOrderEntry
    /// Whether the athlete is a woman, whom a status agrees with in French.
    let women: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

    var body: some View {
        let row = entry.row
        let out = row.irm
        RowStack(spacing: 12) { _ in
            HStack(spacing: 12) {
                // Empty rather than absent without a rank, so that the flag and the name stay in their
                // column.
                Text(verbatim: row.rank.map(String.init) ?? "")
                    .font(.headline.monospacedDigit())
                    .frame(width: rankWidth, alignment: .leading)
                    .accessibilityHidden(row.rank == nil)
                NationMark(code: entry.nation)
                    .opacity(out == nil ? 1 : 0.45)
            }
            VStack(alignment: .leading, spacing: 2) {
                line {
                    RowName(name: entry.shortName ?? entry.name, highlighted: entry.highlighted)
                        .foregroundStyle(out == nil ? .primary : .secondary)
                } trailing: {
                    if let out {
                        OutOfRaceBadge(irm: out, women: women)
                    } else if let passing = row.passing {
                        Text(passing.time.raceTime)
                            .font(.subheadline.monospacedDigit())
                    }
                }
                Group {
                    line {
                        place
                    } trailing: {
                        if let gap {
                            Text(gap)
                        }
                    }
                    if let shootings = entry.shootings {
                        Text(shootings)
                    } else {
                        // Holds the line's room, which the first shooting takes.
                        Text(verbatim: " ")
                            .accessibilityHidden(true)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The point last passed, "Shooting 3", "7.5 km", "Finish"; before the first, none yet.
    @ViewBuilder private var place: some View {
        if let point = entry.row.point, let number = entry.number {
            Text(timingPoint: point.kind, number: number, km: point.km)
        } else if entry.row.irm == nil {
            Text("No time yet", comment: "In a race being run, an athlete not yet timed at any point.")
        } else {
            Text(verbatim: " ")
                .accessibilityHidden(true)
        }
    }

    /// The gap to the first at the point; out of the race, the time there for the first, the status
    /// taking the time's place.
    private var gap: String? {
        guard let passing = entry.row.passing else { return nil }
        if passing.behind > .zero { return passing.behind.raceGap }
        return entry.row.irm == nil ? nil : passing.time.raceTime
    }

    /// A line of the row, its trailing part at its end; at the accessibility sizes, under it, within
    /// the row's width.
    private func line(@ViewBuilder _ leading: () -> some View, @ViewBuilder trailing: () -> some View)
        -> some View
    {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout =
            stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            leading()
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize(horizontal: !stacked, vertical: true)
        }
    }
}

/// Why an athlete is out of the race, in a capsule tinted red, orange for the lapped, whose race simply
/// ended there: the words tell it, the tint only adds to it.
struct OutOfRaceBadge: View {
    let irm: String
    let women: Bool

    var body: some View {
        Group {
            if let status = LocalizedStringResource.outOfRace(irm, women: women) {
                Text(status)
            } else {
                Text(verbatim: irm)
            }
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background((irm == "LAP" ? Color.orange : .red).opacity(0.2), in: .capsule)
    }
}

extension LocalizedStringResource {
    /// Why an athlete is out of the race, as the IBU codes it (DNF, LAP…), in words: "Did not finish",
    /// "Lapped", agreeing with a woman where the language needs it, as « Doublée » in French. `nil` for
    /// a code the IBU rarely gives, which reads as is.
    static func outOfRace(_ irm: String, women: Bool) -> LocalizedStringResource? {
        switch irm {
        case "DNF":
            LocalizedStringResource(
                "Did not finish", comment: "The status of an athlete who gave up during a race being run.")
        case "LAP" where women:
            LocalizedStringResource(
                "lapped.woman", defaultValue: "Lapped",
                comment: "The status of a woman lapped by the leader, and so out of a pursuit being run.")
        case "LAP":
            LocalizedStringResource(
                "Lapped", comment: "The status of an athlete lapped by the leader, and so out of a pursuit being run.")
        case "DSQ" where women:
            LocalizedStringResource(
                "disqualified.woman", defaultValue: "Disqualified",
                comment: "The status of a woman disqualified from a race being run.")
        case "DSQ":
            LocalizedStringResource(
                "Disqualified", comment: "The status of an athlete disqualified from a race being run.")
        case "DNS" where women:
            LocalizedStringResource(
                "didNotStart.woman", defaultValue: "Did not start",
                comment: "The status of a woman on the start list of a race being run who didn't start.")
        case "DNS":
            LocalizedStringResource(
                "Did not start",
                comment: "The status of an athlete on the start list of a race being run who didn't start.")
        default: nil
        }
    }
}
