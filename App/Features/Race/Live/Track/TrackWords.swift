import BiathlonKit
import Foundation

/// The track in words: where an athlete is, the race in a line, and the whole track for VoiceOver. The
/// margin of an estimated place is said, never drawn: on a phone's line the dot is wider than the band
/// nearly every time.
enum TrackWords {
    /// What the athlete is doing, in parts: "Leading", "Lap 2", "5.3 km", "estimated", "within 20 m".
    /// Where the place isn't estimated, timed a moment ago or held on the range, it says so, and no
    /// margin. `women` agrees a status with a woman, as « Doublée » in French. A replay's place drawn
    /// from the times at the passings on either side (`TrackPlacement.interpolated`) is no guess at
    /// where the athlete will be: "between timing points", never "estimated". Past the last passing of
    /// one who stopped, a replay still guesses, and says so.
    static func parts(
        of placement: TrackPlacement, state: TrackPlacement.State, athlete: LiveRace.Athlete, leader: Bool, women: Bool
    ) -> [String] {
        var parts =
            leader
            ? [String(localized: "Leading", comment: "On the live track, the athlete tapped leads the race.")] : []
        switch state {
        case .waiting:
            if let start = athlete.start {
                let time = start.formatted(.dateTime.hour().minute().second())
                parts.append(
                    String(
                        localized: "Starts at \(time)",
                        comment: "In an interval start being run, when an athlete not yet started starts."))
            } else {
                parts.append(
                    String(
                        localized: "Before the start", comment: "On the live track, the athlete tapped hasn't started.")
                )
            }
        case .course:
            parts.append(String(localized: "Lap \(placement.lap)"))
            parts.append(
                Measurement(value: placement.km, unit: UnitLength.kilometers).formatted(
                    .measurement(
                        width: .abbreviated, usage: .asProvided,
                        numberFormatStyle: .number.precision(.fractionLength(1))
                    )))
            if placement.estimated {
                parts.append(
                    placement.interpolated
                        ? String(
                            localized: "between timing points",
                            comment:
                                "On a replayed race's track, the athlete's place drawn from their times at the timing points before and after it."
                        )
                        : String(
                            localized: "estimated",
                            comment: "On the live track, the athlete's place is estimated between two timing points."))
                if let margin = placement.margin {
                    parts.append(
                        String(
                            localized: "within \(margin) m",
                            comment: "On the live track, how close the athlete is to that place 8 times out of 10."))
                }
            } else {
                parts.append(
                    String(
                        localized: "at a timing point",
                        comment: "On the live track, the athlete was timed a moment ago: their place isn't estimated."))
            }
        case .range(let number):
            parts.append(String(localized: "Shooting \(number)"))
            if let lane = athlete.shootings.last?.lane { parts.append(String(localized: "Lane \(lane)")) }
        case .penaltyLoop(let laps):
            parts.append(
                String(
                    localized: "\(laps) penalty loops",
                    comment: "On the live track, the athlete tapped skis their penalty loops after a shooting."))
        case .finished:
            parts.append(String(localized: "Finish"))
            if let time = athlete.passings.last?.time { parts.append(time.raceTime) }
        case .out:
            if let irm = athlete.irm {
                parts.append(LocalizedStringResource.outOfRace(irm, women: women).map { String(localized: $0) } ?? irm)
            }
        }
        return parts
    }

    /// The race beside the track: "12 racing · 20 yet to start · 5 finished", without "0 racing" before
    /// the start or once the race is over.
    static func status(of placements: [String: TrackPlacement], in model: TrackModel) -> [String] {
        var racing = 0
        var waiting = 0
        var finished = 0
        var out = 0
        for (bib, placement) in placements {
            switch model.state(of: bib, placement) {
            case .course, .range, .penaltyLoop: racing += 1
            case .waiting: waiting += 1
            case .finished: finished += 1
            case .out: out += 1
            }
        }
        let racingWords = String(
            localized: "\(racing) racing", comment: "On the live track, how many athletes are on the course.")
        var parts = racing > 0 ? [racingWords] : []
        if waiting > 0 { parts.append(yetToStart(waiting)) }
        if finished > 0 { parts.append(Self.finished(finished)) }
        if out > 0 {
            parts.append(
                String(
                    localized: "\(out) out of the race",
                    comment: "On the live track, how many gave up, were lapped or disqualified."))
        }
        return parts.isEmpty ? [racingWords] : parts
    }

    /// "20 yet to start".
    static func yetToStart(_ count: Int) -> String {
        String(localized: "\(count) yet to start", comment: "On the live track, how many haven't started.")
    }

    /// "5 finished".
    static func finished(_ count: Int) -> String {
        String(localized: "\(count) finished", comment: "On the live track, how many are through the finish.")
    }

    /// The track for VoiceOver: the athlete picked, the leader and the favourite furthest along, the
    /// names it shows, each where they are and how sure that is, then the race in a line, how many
    /// shoot at each range, and folded how many ski in each pack, unfolded how many are on each lap:
    /// every count the track draws in its `form`.
    static func summary(
        of model: TrackModel, placements: [String: TrackPlacement], selection: String?, women: Bool,
        form: TrackForm = .folded
    ) -> String {
        let athletes = Dictionary(model.race.athletes.map { ($0.bib, $0) }) { first, _ in first }
        func said(_ bib: String) -> String? {
            guard let athlete = athletes[bib], let placement = placements[bib] else { return nil }
            let parts = parts(
                of: placement, state: model.state(of: bib, placement), athlete: athlete, leader: bib == model.leader,
                women: women)
            return ([athlete.shortName ?? athlete.name] + parts).joined(separator: ", ")
        }
        var sentences: [(bib: String, said: String)] = []
        if let leader = model.leader, let said = said(leader) { sentences.append((leader, said)) }
        let favorite = model.bestFavorite(in: placements)
        if let favorite, favorite != model.leader, let said = said(favorite) {
            let words =
                women
                ? String(
                    localized: "favorite.woman", defaultValue: "Favorite: \(said)",
                    comment: "For VoiceOver, on the live track of a women's race: the favourite and where she is.")
                : String(
                    localized: "Favorite: \(said)",
                    comment: "For VoiceOver, on the live track: the favourite and where they are.")
            sentences.append((favorite, words))
        }
        // The athlete picked first, by a tap or a swipe, whom VoiceOver then reads out at once.
        if let selection {
            if let index = sentences.firstIndex(where: { $0.bib == selection }) {
                sentences.insert(sentences.remove(at: index), at: 0)
            } else if let said = said(selection) {
                sentences.insert((selection, said), at: 0)
            }
        }
        // The counts beside the marks, each for the shooting its athletes are at: a mass start 60's
        // first two marks both the first shooting.
        let shooting = model.shooting(in: placements)
        let ranges = model.ranges.compactMap { km in
            shooting[km].map { count in
                String(
                    localized: "\(count) at shooting \(model.shootings[km] ?? 0)",
                    comment: "For VoiceOver, on the live track: how many shoot at a range, the count beside its mark.")
            }
        }
        // Folded, the counts on the pills, from the start, as the latest estimate drew them; unfolded,
        // every lap, those on it.
        let counts: [String] =
            switch form {
            case .folded:
                (model.current(.folded)?.packs ?? []).sorted { $0.minX < $1.minX }.map { pack in
                    String(
                        localized: "\(pack.members.count) in a pack",
                        comment: "For VoiceOver, on the live track: how many ski together, the count on their pill.")
                }
            case .unfolded:
                model.racing(byLap: placements).enumerated().map { index, count in
                    String(
                        localized: "\(count) on lap \(index + 1)",
                        comment: "For VoiceOver, on the live track unfolded: how many race on a lap, its line.")
                }
            }
        let race = (status(of: placements, in: model) + ranges + counts).joined(separator: ", ")
        return (sentences.map(\.said) + [race]).joined(separator: ". ")
    }

    /// A name over the track: "★ 1st BOE J." for a favourite leading the race.
    static func label(_ text: TrackLabelText, women: Bool) -> String {
        let name =
            switch (text.leader, women) {
            case (true, true):
                String(
                    localized: "leader.woman", defaultValue: "1st \(text.name)",
                    comment: "On the live track, the name of the woman leading the race.")
            case (true, false):
                String(
                    localized: "1st \(text.name)",
                    comment: "On the live track, the name of the athlete leading the race.")
            case (false, _): text.name
            }
        return text.favorite ? "★ " + name : name
    }
}
