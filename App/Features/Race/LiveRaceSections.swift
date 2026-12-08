import BiathlonKit
import Foundation
import SwiftUI

/// A race as it is run, shot by shot: who is on the range, then the standings at a timing point,
/// the last one anyone passed until the reader picks another.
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
                        title(of: option).tag(option.id)
                    }
                }
                .accessibilityIdentifier("timing-point")
                ForEach(race.standings(at: point)) { standing in
                    AthleteLink(id: standing.athlete.athleteID, name: standing.athlete.name) {
                        ResultLine(standing: standing, highlighted: favorites.contains(standing.athlete))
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

    /// A split by its distance, a shooting or a split without one by its number in the race, or the finish.
    private func title(of point: LiveRace.Point) -> Text {
        switch point.kind {
        case .split:
            guard let km = point.km else { return Text("Split \(race.number(of: point))") }
            return Text(
                Measurement(value: km, unit: UnitLength.kilometers),
                format: .measurement(
                    width: .abbreviated, usage: .asProvided,
                    numberFormatStyle: .number.precision(.fractionLength(0...1))
                ))
        case .shooting:
            return Text("Shooting \(race.number(of: point))")
        case .finish:
            return Text("Finish")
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

/// The five targets from left to right, filled once hit.
private struct Targets: View {
    let hits: [Bool]

    private var hitCount: Int { hits.count { $0 } }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(hits.indices, id: \.self) { index in
                if hits[index] {
                    Image(systemName: "circle.fill").foregroundStyle(.tint)
                } else {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(hitCount) of 5 targets hit"))
    }
}
