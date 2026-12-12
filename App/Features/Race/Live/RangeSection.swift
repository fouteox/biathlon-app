import BiathlonKit
import SwiftUI

/// Who is on the range, on demand, above a relay's standings or a race's whose format can't be told,
/// which list only those timed at the point: the standings' header says how many shoot, and a tap on
/// it opens the range above them (`RangeHeader`). The standings at a point held and the race order list
/// everyone, and show each athlete's shooting on their own row instead (`RowShootingDetail`). Closed, the range takes no room in the list, so that athletes
/// coming onto it or leaving it never move the standings. Open, whoever shoots, by lane, each with the
/// shooting, the lane and the targets as they fall; nobody, it says so.
///
/// Open, the button that closes it is in the range's own header, which takes the standings' header's
/// place: where the reader tapped, above the rows that come and go, so that it never moves under the
/// finger nor sinks below the screen's edge.
struct RangeSection: View {
    let athletes: [LiveRace.Athlete]
    let favorites: FavoriteSet
    /// Whether the race is a relay, whose lines keep room for the spare rounds.
    var relay = false
    /// Whether the range shows, the reader having opened it: `nil` while it shows unasked, with no header
    /// to open it from.
    var open: Binding<Bool>? = nil

    var body: some View {
        Section {
            if athletes.isEmpty {
                Text("Nobody shooting", comment: "In a race being run, no athlete is on the range now.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(athletes) { athlete in
                    RangeAthleteLink(athlete: athlete) {
                        RangeLine(athlete: athlete, highlighted: favorites.contains(athlete), relay: relay)
                    }
                }
            }
        } header: {
            if let open {
                RangeButtonHeader(shooting: athletes.count, open: open) { RangeTitle() }
            } else {
                Text("Range")
            }
        }
    }
}

/// A line of the range that opens the athlete's sheet over the race (`openAthleteRace`), VoiceOver's
/// actions opening the sheet or their profile; outside a race's screen, their profile, as before.
private struct RangeAthleteLink<Label: View>: View {
    let athlete: LiveRace.Athlete
    @ViewBuilder let label: Label
    @Environment(\.openAthleteRace) private var open

    var body: some View {
        if let open {
            Button {
                open(athlete.bib)
            } label: {
                // A chevron at its end, as the standings' rows and the links it stood for have.
                HStack(spacing: 8) {
                    label
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .athleteRaceActions(name: athlete.name, athleteID: athlete.athleteID) { open(athlete.bib) }
            .accessibilityIdentifier("range-athlete")
        } else {
            AthleteLink(id: athlete.athleteID, name: athlete.name) { label }
        }
    }
}

/// A standings' header: its title, then while the range is closed, the button that opens it above the
/// standings. Open, the title alone: the button is in the range's header, in its place (`RangeSection`).
struct RangeHeader<Title: View>: View {
    /// How many athletes are on the range.
    let shooting: Int
    @Binding var open: Bool
    @ViewBuilder let title: Title

    var body: some View {
        if open {
            StandingsTitle { title }
        } else {
            RangeButtonHeader(shooting: shooting, open: $open) { StandingsTitle { title } }
        }
    }
}

/// What the range's button's two headers, the standings' and the range's, share: where VoiceOver's
/// focus goes when a tap takes the button away for its twin in the other header, and at the
/// accessibility sizes, the room for the title above the button, the same in both headers so that the
/// button stays in place.
@Observable final class RangeHeaders {
    /// Whether the next button to show takes VoiceOver's focus.
    var handedOver = false
    /// At the accessibility sizes, the height of the standings' title, the range's taken in it.
    var titleHeight: CGFloat?
}

/// A standings' title, at the accessibility sizes as tall as the range's at least, the range's unseen
/// in it, and its height kept for the range's header (`RangeHeaders`).
private struct StandingsTitle<Title: View>: View {
    @ViewBuilder let title: Title
    @Environment(RangeHeaders.self) private var headers: RangeHeaders?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // The range's title as it is, not as tall as this one, which would keep this one from shrinking.
            ZStack(alignment: .topLeading) {
                Text("Range").hidden()
                title
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                headers?.titleHeight = $0
            }
        } else {
            title
        }
    }
}

/// The range's title, at the accessibility sizes as tall as the standings' (`StandingsTitle`).
private struct RangeTitle: View {
    @Environment(RangeHeaders.self) private var headers: RangeHeaders?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text("Range")
            .frame(
                minHeight: dynamicTypeSize.isAccessibilitySize ? headers?.titleHeight : nil, alignment: .topLeading)
    }
}

/// A header with the range's button on its trailing side. The title wraps under the button's room
/// rather than push it. At the accessibility sizes, the button under the title, which a word too long
/// for what the button leaves would otherwise break.
private struct RangeButtonHeader<Title: View>: View {
    /// How many athletes are on the range.
    let shooting: Int
    @Binding var open: Bool
    @ViewBuilder let title: Title
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                title
                RangeToggle(shooting: shooting, open: $open)
                    .fixedSize()
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title
                    .frame(maxWidth: .infinity, alignment: .leading)
                RangeToggle(shooting: shooting, open: $open)
                    .fixedSize()
            }
        }
    }
}

/// The button that opens the range: how many shoot, "Nobody shooting" while none does. Always as wide,
/// whatever it says: its widest words, unseen, give its room, so that the header beside it never
/// reflows as athletes come and go. At the accessibility sizes, the count alone, from the leading edge
/// of the room, the button being under the title (`RangeButtonHeader`). At once under Reduce Motion,
/// the range shows or goes without the rows below sliding.
private struct RangeToggle: View {
    let shooting: Int
    @Binding var open: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(RangeHeaders.self) private var headers: RangeHeaders?
    @AccessibilityFocusState private var focused: Bool

    /// The most a range holds at once, two digits as any count it shows.
    private static let lanes = 30

    var body: some View {
        let large = dynamicTypeSize.isAccessibilitySize
        Button {
            // The tap takes this button away for its twin in the other header.
            headers?.handedOver = voiceOver
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { open.toggle() }
        } label: {
            ZStack(alignment: large ? .leading : .trailing) {
                Group {
                    label(Self.lanes, large: large)
                    if !large { label(0, large: false) }
                }
                .hidden()
                label(shooting, large: large)
            }
            .lineLimit(1)
        }
        .font(.subheadline)
        .textCase(nil)
        .accessibilityLabel(open ? Text("Hide the range") : Text("Show the range"))
        .accessibilityValue(Self.words(shooting))
        .accessibilityIdentifier("range-toggle")
        .accessibilityFocused($focused)
        .onAppear {
            guard let headers, headers.handedOver else { return }
            headers.handedOver = false
            focused = true
        }
    }

    private func label(_ count: Int, large: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "scope")
            Group {
                if large {
                    Text(count, format: .number)
                } else {
                    Self.words(count)
                }
            }
            .monospacedDigit()
            Image(systemName: open ? "chevron.up" : "chevron.down")
                .imageScale(.small)
        }
    }

    /// "3 shooting", "Nobody shooting".
    private static func words(_ count: Int) -> Text {
        count == 0
            ? Text("Nobody shooting", comment: "In a race being run, no athlete is on the range now.")
            : Text(
                "\(count) shooting",
                comment:
                    "In a race being run, on the button over the standings that shows the range: how many athletes are on it now."
            )
    }
}

/// An athlete on the range: which shooting, on which lane, with the spare rounds of a relay, then
/// the shots as they are fired.
private struct RangeLine: View {
    let athlete: LiveRace.Athlete
    let highlighted: Bool
    let relay: Bool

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
            if let shooting = athlete.shootings.last, shooting.hitTargets != nil {
                Targets(shooting: shooting, relay: relay)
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
