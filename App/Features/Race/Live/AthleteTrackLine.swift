import BiathlonKit
import SwiftUI

/// The screen's track as an athlete's sheet reads it: the model `TrackSection` draws, placed on the
/// venue's relief once it loads, held here for the sheet rather than built anew, which would place the
/// athlete on a flat course. The screen holds it as it holds the sheet (`liveAthleteSheet`), and the
/// track section hands it its model at each race. Never observed: the track moves its model on at its
/// own pace, and the sheet reads it once a second (`AthleteTrackLine`).
final class LiveTrack {
    /// The track section's model: `nil` until it shows, and for a race it can't draw.
    private var model: TrackModel?

    /// Holds the model the track section draws, the latest one it built.
    func hold(_ model: TrackModel) {
        self.model = model
    }

    /// Where the athlete of `bib` is at `now`, as the track places them, and what they are doing:
    /// `nil` where the track places no one of that bib, or isn't drawn.
    func place(of bib: String, at now: Date) -> (placement: TrackPlacement, state: TrackPlacement.State)? {
        guard let model, let placement = model.placement(of: bib, at: now) else { return nil }
        return (placement, model.state(of: bib, placement))
    }
}

extension EnvironmentValues {
    /// The live screen's, or the replay's (`liveAthleteSheet`): `nil` elsewhere, where no track is drawn.
    @Entry var liveTrack: LiveTrack? = nil
}

extension TrackWords {
    /// Where an athlete is on the course, in a line for their sheet, in the track's words: "Lap 2 ·
    /// 3.4 km · estimated, within 20 m"; a replay's place drawn between two passings "between timing
    /// points"; one timed a moment ago "at a timing point". `nil` off the course, before the start, on
    /// the range or its penalty loop, through the finish or out of the race: the sheet's head says so.
    static func line(of placement: TrackPlacement, state: TrackPlacement.State, locale: Locale = .current)
        -> String?
    {
        guard case .course = state else { return nil }
        func string(_ resource: LocalizedStringResource) -> String {
            var resource = resource
            resource.locale = locale
            return String(localized: resource)
        }
        let km = Measurement(value: placement.km, unit: UnitLength.kilometers).formatted(
            .measurement(
                width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))
            )
            .locale(locale))
        var certainty: [String] = []
        if placement.estimated {
            certainty.append(
                placement.interpolated
                    ? string(
                        LocalizedStringResource(
                            "between timing points",
                            comment:
                                "On a replayed race's track, the athlete's place drawn from their times at the timing points before and after it."
                        ))
                    : string(
                        LocalizedStringResource(
                            "estimated",
                            comment: "On the live track, the athlete's place is estimated between two timing points.")))
            if let margin = placement.margin {
                certainty.append(
                    string(
                        LocalizedStringResource(
                            "within \(margin) m",
                            comment: "On the live track, how close the athlete is to that place 8 times out of 10.")))
            }
        } else {
            certainty.append(
                string(
                    LocalizedStringResource(
                        "at a timing point",
                        comment: "On the live track, the athlete was timed a moment ago: their place isn't estimated."))
            )
        }
        return [string(LocalizedStringResource("Lap \(placement.lap)")), km, certainty.joined(separator: ", ")]
            .joined(separator: " · ")
    }
}

/// Where the athlete is on the track, in their sheet's head: « Tour 2 · 3,4 km · estimé, à 20 m
/// près », live; « entre deux passages » in a replay. Read from the screen's track once a second, and
/// at each update of the race, never at the pace the track draws: nothing else of the sheet is drawn
/// again for it. Nothing while the track doesn't place the athlete on the course.
struct AthleteTrackLine: View {
    let track: LiveTrack
    let bib: String
    /// The race's latest update, for the line to read the track anew at each.
    let updatedAt: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let place = track.place(of: bib, at: context.date),
                let line = TrackWords.line(of: place.placement, state: place.state)
            {
                Text(verbatim: line)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("athlete-race-track")
            }
        }
    }
}
