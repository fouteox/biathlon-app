import BiathlonKit
import Foundation
import SwiftUI

/// A race as it is run, shot by shot: who is on the range, then the standings at a timing point,
/// the last one anyone passed until the reader picks another, in one card whose rows slide to their
/// new places (`StandingsBoard`).
struct LiveRaceSections: View {
    let race: LiveRace
    let favorites: FavoriteSet
    /// The point the reader picked, `nil` to follow the race.
    @State private var pickedPointID: LiveRace.Point.ID?

    /// The point picked, as long as the race has it.
    private var point: LiveRace.Point? {
        race.points.first { $0.id == pickedPointID } ?? race.latestPoint
    }

    var body: some View {
        let shooting = race.onRange
        if !shooting.isEmpty {
            Section("Range") {
                ForEach(shooting) { athlete in
                    AthleteLink(id: athlete.athleteID, name: athlete.name) {
                        RangeLine(athlete: athlete, highlighted: favorites.contains(athlete))
                    }
                }
            }
        }
        if let point {
            let standings = race.standings(at: point)
            Section {
                Picker(
                    "Timing point",
                    selection: Binding {
                        point.id
                    } set: {
                        pickedPointID = $0
                    }
                ) {
                    ForEach(race.points) { option in
                        Text(timingPoint: option.kind, number: race.number(of: option), km: option.km).tag(option.id)
                    }
                }
                .accessibilityIdentifier("timing-point")
                if !standings.isEmpty {
                    StandingsBoard(
                        items: standings, context: point.id,
                        timed: Set(standings.filter { $0.passing != nil }.map(\.id))
                    ) { standing in
                        BoardAthleteLink(id: standing.athlete.athleteID, name: standing.athlete.name) {
                            ResultLine(standing: standing, highlighted: favorites.contains(standing.athlete))
                        }
                        .accessibilityIdentifier("standing")
                    }
                }
            } header: {
                Text("Live")
            } footer: {
                if let updatedAt = race.updatedAt {
                    Text("Updated at \(updatedAt, format: .dateTime.hour().minute().second())")
                }
            }
        }
    }
}

extension ResultLine {
    /// An athlete's line in the standings at a point of a race being run.
    init(standing: LiveRace.Standing, highlighted: Bool) {
        self.init(
            rank: standing.rank, nation: standing.athlete.nation,
            name: standing.athlete.shortName ?? standing.athlete.name, shootings: standing.shootings,
            time: standing.passing?.time.raceTime, behind: standing.gap?.raceGap, highlighted: highlighted)
    }
}

/// A row of a standings board leading to the athlete `id`, when there is one, as a list row does: a
/// chevron at its end, grey while pressed.
private struct BoardAthleteLink<Label: View>: View {
    let id: String?
    /// The athlete's screen's title until it loads.
    let name: String
    @ViewBuilder let label: Label

    var body: some View {
        if let id {
            NavigationLink(value: Route.athlete(id: id, name: name)) {
                HStack(spacing: 8) {
                    label
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .standingsBoardCell()
            }
            .buttonStyle(StandingsBoardPress())
            // The list would add its own at the card's edge.
            .navigationLinkIndicatorVisibility(.hidden)
        } else {
            label.standingsBoardCell()
        }
    }
}

/// An athlete on the range: which shooting, on which lane, with the spare rounds of a relay, then
/// the five targets as they fall.
private struct RangeLine: View {
    let athlete: LiveRace.Athlete
    let highlighted: Bool

    var body: some View {
        RowStack(spacing: 12) { _ in
            NationMark(code: athlete.nation)
            VStack(alignment: .leading, spacing: 2) {
                RowName(name: athlete.shortName ?? athlete.name, highlighted: highlighted)
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let targets = athlete.shootings.last?.hitTargets {
                Targets(hits: targets)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Shooting 2 · Lane 9 · 1 spare round"
    private var detail: Text {
        let shooting = athlete.shootings.last
        var parts = [Text("Shooting \(athlete.shootings.count)")]
        if let lane = shooting?.lane { parts.append(Text("Lane \(lane)")) }
        if let spares = shooting?.spares, spares > 0 { parts.append(Text("\(spares) spare rounds")) }
        return parts.dropFirst().reduce(parts[0]) { Text("\($0) · \($1)") }
    }
}
