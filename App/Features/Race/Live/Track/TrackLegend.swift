import SwiftUI

/// What the unfolded track's marks mean, as the design lab's combinaison E tells it: a solid dot where
/// the race timed the athlete, a pale ringed one where their place is estimated, a star for the
/// favourites; a tap on a dot tells who it is. Where the course's relief places the dots, that it does, and
/// its sources as their licences ask (`CourseRelief.attribution`); nothing of it on a flat course.
/// Replayed, the pale dot is a place no timing point gave: mostly drawn from the times at the passings
/// on either side, past the last passing of one who stopped still estimated. Its words say what both
/// share, "Not timed", and VoiceOver tells both.
struct TrackLegend: View {
    /// What the relief's sources ask the app to show, while it places the dots: `nil` on a flat course.
    let attribution: [String]?
    /// A race replayed, rather than one being run.
    var replayed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The marks and the hint read as one, the marks in words.
            VStack(alignment: .leading, spacing: 6) {
                // On one line where it fits, else a mark a line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { marks }
                    VStack(alignment: .leading, spacing: 4) { marks }
                }
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    replayed
                        ? Text(
                            "Solid dot: place timed. Pale dot: place not timed, drawn between two timing points from their times, or estimated after an athlete's last one. Star: a favorite.",
                            comment:
                                "For VoiceOver, the legend of a replayed race's track unfolded: what its dots mean."
                        )
                        : Text(
                            "Solid dot: place timed. Pale dot: place estimated between two timing points. Star: a favorite.",
                            comment: "For VoiceOver, the legend of the live track unfolded: what its dots mean.")
                )
                Text("Tap a dot to see who it is.", comment: "The legend of the live track unfolded.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("track-legend")
            if let attribution {
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text(
                            "The dots follow the climbs and descents of the course.",
                            comment: "The legend of the live track unfolded, where the relief places the dots.")
                    } icon: {
                        Image(systemName: "mountain.2")
                    }
                    ForEach(attribution, id: \.self) { source in
                        Text(verbatim: source)
                            .font(.caption2)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("track-relief")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var marks: some View {
        item(Text("Timed", comment: "The legend of the live track: a solid dot, a place the race timed.")) {
            Circle().fill(Color(uiColor: .systemGray))
        }
        item(
            replayed
                ? Text(
                    "Not timed",
                    comment:
                        "The legend of a replayed race's track: a pale ringed dot, a place no timing point gave, whether drawn between two or estimated after the last."
                )
                : Text("Estimated", comment: "The legend of the live track: a pale ringed dot, a place estimated.")
        ) {
            Circle()
                .fill(Color(uiColor: .systemGray).opacity(0.35))
                .strokeBorder(Color(uiColor: .systemGray), lineWidth: 1.2)
        }
        HStack(spacing: 4) {
            Image(systemName: "star.fill")
                .foregroundStyle(.tint)
            Text("Favorite")
        }
    }

    private func item(_ title: Text, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 4) {
            mark().frame(width: 9, height: 9)
            title
        }
    }
}
