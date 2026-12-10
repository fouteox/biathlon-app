#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - The teams

    /// A relay team as its row tells it: its four legs, the one under way, its place and gap at the
    /// last point any of its legs passed, and its shootings so far. Outside a relay, an athlete alone,
    /// a team of one leg.
    struct LabRelayTeam {
        struct Shot {
            /// From 1.
            let leg: Int
            let rounds: LabRounds
        }

        struct Leg {
            let athlete: LiveRace.Athlete
            let live: LabLiveState
            /// From the tag to the exchange, once over.
            let time: Duration?
            /// Its time's rank among the same leg of every team, once over.
            let rank: Int?
            /// Its shootings begun.
            let shots: [LabRounds]
        }

        let bib: String
        let nation: String?
        let legs: [Leg]
        /// The leg under way, from 1: the last one once the team finished or left the race.
        let leg: Int
        let point: LiveRace.Point?
        let passing: LiveRace.Passing?
        /// The shootings over, in order.
        let shots: [Shot]
        /// When the leg under way set off, in a relay, for the tag.
        let tag: Date?
        /// Whether the team passed a point, or tagged, a moment ago.
        let fresh: Bool
        let highlighted: Bool

        var current: Leg { legs[leg - 1] }
        var athlete: LiveRace.Athlete { current.athlete }
        var live: LabLiveState { current.live }
        var isRelay: Bool { legs.count > 1 }
        /// LAP, DNF…: the leg out of the race.
        var out: String? { legs.lazy.compactMap(\.athlete.irm).first }

        /// The shooting under way, on the range.
        var onRange: LabRounds? {
            guard live.isOnRange, let last = current.shots.last, !last.done else { return nil }
            return last
        }

        /// The team's name: its nation's in a relay, "Norvège"; the athlete's otherwise.
        var name: String {
            guard isRelay, let nation else { return athlete.shortName ?? athlete.name }
            return Nation.localizedName(nation, locale: LabText.locale)
        }

        /// "Relais 2/4".
        var legTitle: String { "Relais \(leg)/\(legs.count)" }

        /// As the results write a team: the penalties and spare rounds of its prone shootings, then of
        /// its standing ones, "0+3 1+5"; an athlete's, "0+1+0", outside a relay. `nil` before the first.
        var totals: String? {
            guard !shots.isEmpty else { return nil }
            guard shots.contains(where: \.rounds.hasSpares) else {
                return shots.map { String($0.rounds.penalties) }.joined(separator: "+")
            }
            let prone = shots.filter { $0.rounds.position == .prone }.map(\.rounds)
            let standing = shots.filter { $0.rounds.position == .standing }.map(\.rounds)
            func sum(_ rounds: [LabRounds]) -> String {
                "\(rounds.reduce(0) { $0 + $1.penalties })+\(rounds.reduce(0) { $0 + $1.sparesUsed })"
            }
            return [prone, standing].filter { !$0.isEmpty }.map(sum).joined(separator: " ")
        }

        /// What VoiceOver says of `totals`: "couché, 0 tour de pénalité, 3 balles de pioche ; debout…".
        var spokenTotals: String? {
            guard !shots.isEmpty, shots.contains(where: \.rounds.hasSpares) else { return totals }
            return [SampleRaceRun.Course.Position.prone, .standing].compactMap { position in
                let rounds = shots.map(\.rounds).filter { $0.position == position }
                guard !rounds.isEmpty else { return nil }
                let penalties = rounds.reduce(0) { $0 + $1.penalties }
                let spares = rounds.reduce(0) { $0 + $1.sparesUsed }
                return (position == .prone ? "couché, " : "debout, ")
                    + (penalties == 0 ? "sans pénalité" : LabShotText.loops(penalties)) + ", "
                    + LabShotText.spares(spares)
            }
            .joined(separator: " ; ")
        }

        /// Whether the leg under way set off a moment ago: the tag.
        func tagged(now: Date, within seconds: TimeInterval) -> Bool {
            guard leg > 1, let tag else { return false }
            return now.timeIntervalSince(tag) < seconds
        }
    }

    /// Every team in race order, the furthest along first, by the last point any of its legs passed
    /// then by rank there; those not yet timed by bib; those out of the race last. A row moves when its
    /// team passes a point.
    struct LabRelayBoard {
        let teams: [String: LabRelayTeam]
        let order: [String]

        init(model: LabModel) {
            let race = model.race
            let course = model.course
            let live = model.liveStates()
            let now = model.raceNow
            let pointIndex = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            let byTeam = Dictionary(grouping: race.athletes) { course.team(of: $0) }
            // Each leg's time, from its set-off to its last point, then its rank among the same leg's.
            var legTimes: [String: Duration] = [:]
            for athlete in race.athletes {
                let leg = course.leg(of: athlete)
                guard let end = course.points(ofLeg: leg, in: race).last, let passing = athlete.passing(at: end)
                else { continue }
                let before =
                    leg > 1
                    ? byTeam[course.team(of: athlete)]?.first { course.leg(of: $0) == leg - 1 }
                        .flatMap { previous in
                            course.points(ofLeg: leg - 1, in: race).last.flatMap { previous.passing(at: $0)?.time }
                        } : Duration.zero
                if let before { legTimes[athlete.bib] = passing.time - before }
            }
            func legRank(_ athlete: LiveRace.Athlete) -> Int? {
                guard let time = legTimes[athlete.bib] else { return nil }
                let leg = course.leg(of: athlete)
                return race.athletes.count {
                    course.leg(of: $0) == leg && (legTimes[$0.bib].map { $0 < time } ?? false)
                }
                    + 1
            }

            var teams: [String: LabRelayTeam] = [:]
            var keys: [String: (group: Int, point: Int, rank: Int, bib: Int)] = [:]
            for (bib, athletes) in byTeam {
                let athletes = athletes.sorted { course.leg(of: $0) < course.leg(of: $1) }
                let legs = athletes.map { athlete in
                    LabRelayTeam.Leg(
                        athlete: athlete, live: live[athlete.bib] ?? .waiting(start: athlete.start),
                        time: legTimes[athlete.bib], rank: legRank(athlete),
                        shots: athlete.shootings.enumerated().map {
                            LabRounds($0.element, number: $0.offset + 1, course: course)
                        })
                }
                // The first leg not over, or out of the race; the last one once they all are.
                let current =
                    legs.firstIndex {
                        if case .finished = $0.live { return false }
                        return true
                    } ?? legs.count - 1
                let passings = athletes.flatMap { athlete in
                    athlete.passings.compactMap { passing in
                        pointIndex[passing.point].map { (index: $0, athlete: athlete, passing: passing) }
                    }
                }
                let last = passings.max { $0.index < $1.index }
                let point = last.map { race.points[$0.index] }
                let date = last.flatMap { course.date(of: $0.passing, by: $0.athlete, in: race) }
                let tag = current > 0 ? course.setOff(of: athletes[current], in: race) : nil
                let shots = legs.enumerated().flatMap { index, leg in
                    leg.shots.filter(\.done).map { LabRelayTeam.Shot(leg: index + 1, rounds: $0) }
                }
                let team = LabRelayTeam(
                    bib: bib, nation: athletes.first?.nation, legs: legs, leg: current + 1, point: point,
                    passing: last?.passing, shots: shots, tag: tag,
                    fresh: [date, tag].compactMap(\.self).contains { now.timeIntervalSince($0) < model.freshness },
                    highlighted: athletes.contains { model.favorites.contains($0) })
                teams[bib] = team
                keys[bib] = (
                    team.out == nil ? 0 : 1, -(last?.index ?? -1), last?.passing.rank ?? .max, Int(bib) ?? .max
                )
            }
            self.teams = teams
            order = teams.keys.sorted { a, b in
                guard let a = keys[a], let b = keys[b] else { return false }
                return (a.group, a.point, a.rank, a.bib) < (b.group, b.point, b.rank, b.bib)
            }
        }

        /// The teams on the range now.
        var shooting: [LabRelayTeam] { order.compactMap { teams[$0] }.filter { $0.onRange != nil } }
    }

    // MARK: - A team's row

    /// Where a row's rank comes from.
    enum LabRankSource: Equatable {
        /// The rank at the team's own last point, as the feed gives it.
        case lastPoint
        /// Head to head, its place in the race order among those still ranked, which the screen
        /// numbers as the IBU ranks a race stopped on the way (ECR 9.2.8); `nil` for none.
        case order(Int?)

        /// "2 places gagnées", "1 place perdue".
        static func spokenMove(_ places: Int) -> String {
            places > 0
                ? labCount(places, "place gagnée", "places gagnées")
                : labCount(-places, "place perdue", "places perdues")
        }
    }

    /// A team's line, three lines long, each with its own trailing part: its flag and nation, its place
    /// at its last point and its gap there, or the targets while its athlete shoots; the athlete under
    /// way and the leg, where they are; then the shootings so far. At the tag, a moment, the athlete
    /// who handed over and their leg's time.
    struct LabTeamRow: View {
        enum Layout {
            /// The targets at the end of the name's line, in the gap's room.
            case slot
            /// A strip of the four legs under the name, the targets in its room while the athlete
            /// shoots; the gap always at the end of the name's line.
            case strip
        }

        let team: LabRelayTeam
        let course: LabCourse
        var style: LabSpareStyle = .marked
        var layout = Layout.slot
        /// While many shoot at once, the targets as a count, "3/5", the range's overview drawing them.
        var quiet = false
        /// Where the rank comes from: the team's own last point unless the screen numbers its order.
        var rankSource = LabRankSource.lastPoint
        /// The places it gained, positive, or lost a moment ago, which VoiceOver says after its rank.
        var move: Int?
        /// Whether the row keeps its height through an exchange: the tag's symbol, a little taller than
        /// the caption's line, drawn over the line rather than in it.
        var steadyHeight = false
        @Environment(LabModel.self) private var model
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            let tagged = team.tagged(now: model.raceNow, within: 2 * model.freshness)
            let glyph = layout == .slot && !quiet && team.onRange != nil
            RowStack(spacing: 12) { _ in
                HStack(spacing: 12) {
                    LabRank(rank: rank)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: team.nation)
                }
                VStack(alignment: .leading, spacing: 2) {
                    line {
                        RowName(name: team.name, highlighted: team.highlighted)
                    } trailing: {
                        // Under the name at the accessibility sizes: there, at its start.
                        ZStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing) {
                            Text(verbatim: standing)
                                .font(.subheadline.monospacedDigit())
                                .labShown(!glyph)
                            LabFittingGlyph(
                                rounds: team.onRange ?? LabRounds.empty(course: course), style: style,
                                font: .footnote
                            )
                            .labShown(glyph)
                        }
                    }
                    Group {
                        line {
                            if layout == .strip {
                                stripLine
                            } else {
                                legText
                            }
                        } trailing: {
                            Text(verbatim: place)
                        }
                        if layout == .strip {
                            line {
                                if tagged {
                                    tagLabel
                                } else {
                                    legText
                                }
                            } trailing: {
                                Text(verbatim: team.totals ?? " ")
                            }
                        } else {
                            detailLine(tagged: tagged)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .opacity(team.out == nil ? 1 : 0.5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spokenLabel))
            .accessibilityValue(Text(verbatim: spokenValue(tagged: tagged)))
        }

        private var rank: Int? {
            switch rankSource {
            case .lastPoint: team.out == nil ? team.passing?.rank : nil
            case .order(let rank): rank
            }
        }

        /// A line of the row, its trailing part at its end; at the accessibility sizes, under it, within
        /// the row's width: as wide as it would be, the targets and their spare rounds overflowed the
        /// row at the largest, the row then sliding left past the card's edge.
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

        /// "Relais 2/4 · DUMONT L."; outside a relay where the athlete is, "Tir 1 · couloir 7 · 3/5"
        /// once the targets give way to the range's overview.
        private var legLine: String {
            guard team.isRelay else {
                switch team.live {
                case .range(let number, _, _):
                    return "Tir \(number)" + (quiet ? team.onRange.map { " · \($0.down)/5" } ?? "" : "")
                case .course(_, let lap): return "Tour \(lap) sur \(course.laps)"
                case .penaltyLoop(_, let after): return "Tir \(after)"
                default: return team.live.place
                }
            }
            // At the accessibility sizes a line holds a dozen letters: the athlete under the leg,
            // whole, rather than cut after a few.
            let separator = dynamicTypeSize.isAccessibilitySize ? "\n" : " · "
            return team.legTitle + separator + (team.athlete.shortName ?? team.athlete.name)
        }

        /// The leg's line: two lines in a relay at the accessibility sizes, always, so that the row
        /// keeps its height whoever skis.
        private var legText: some View {
            Text(verbatim: legLine)
                .contentTransition(.numericText())
                .lineLimit(
                    team.isRelay && dynamicTypeSize.isAccessibilitySize ? 2 : 1,
                    reservesSpace: team.isRelay && dynamicTypeSize.isAccessibilitySize)
        }

        /// Under the leg: in a relay the shooting and lane on the range, the tag a moment; else the
        /// shootings so far.
        private func detailLine(tagged: Bool) -> some View {
            ZStack(alignment: .leading) {
                if tagged {
                    tagLabel
                } else if team.isRelay, let rounds = team.onRange {
                    Text(verbatim: rangeLine(rounds))
                } else {
                    Text(verbatim: team.totals.map { "Tirs \($0)" } ?? " ")
                }
            }
        }

        /// The tag, a moment: who handed over, and their leg's time, "⇄ MARTEL H. 19:10.8".
        @ViewBuilder private var tagLabel: some View {
            if let before = team.legs.prefix(team.leg - 1).last {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left.arrow.right")
                        .frame(height: steadyHeight ? 0 : nil)
                    Text(verbatim: "\(before.athlete.shortName ?? before.athlete.name) \(before.time?.raceTime ?? "")")
                }
                .foregroundStyle(.tint)
            }
        }

        /// "Tir couché", "Tir couché · 3/5 · pioche +1" when the targets give way to the range's
        /// overview.
        private func rangeLine(_ rounds: LabRounds) -> String {
            var parts = ["Tir \(rounds.positionName)"]
            if quiet {
                parts.append("\(rounds.down)/5")
                if rounds.sparesUsed > 0 || rounds.sparing { parts.append("pioche +\(rounds.sparesUsed)") }
            }
            return parts.joined(separator: " · ")
        }

        /// The legs, and the targets in the same room while the athlete shoots.
        private var stripLine: some View {
            ZStack(alignment: .leading) {
                LabLegStrip(team: team, course: course)
                    .labShown(team.onRange == nil || quiet)
                LabFittingGlyph(rounds: team.onRange ?? LabRounds.empty(course: course), style: style, font: .caption)
                    .labShown(team.onRange != nil && !quiet)
            }
        }

        /// The time of the first at the point, the gap of the others, LAP for a team lapped.
        private var standing: String {
            if let out = team.out { return out }
            guard let passing = team.passing else { return " " }
            return passing.behind > .zero ? passing.behind.raceGap : passing.time.raceTime
        }

        /// Where the athlete under way is: "km 3,2", "Anneau ×2", "couloir 3", "Arrivée".
        private var place: String {
            switch team.live {
            case .waiting: "Départ"
            case .course(let km, _): LabText.km(km)
            case .range(_, let lane, _): lane.map { "couloir \($0)" } ?? "Au tir"
            case .penaltyLoop(let loops, _): LabText.penaltyLoop(loops)
            case .finished: "Arrivée"
            case .out: " "
            }
        }

        /// "Norvège, 3e" or "France, en tête"; "Norvège, 3e, 2 places gagnées" just after a move.
        private var spokenLabel: String {
            let place = rank.map { $0 == 1 ? "en tête" : "\($0)e" } ?? team.out ?? ""
            return [team.name + (team.highlighted ? ", favori" : ""), place, move.map(LabRankSource.spokenMove) ?? ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }

        /// "Relais 2 sur 4, DUMONT L., tir couché en cours, 4 cibles sur 5, 1 balle de pioche, couché…".
        private func spokenValue(tagged: Bool) -> String {
            var parts: [String] = []
            if team.isRelay {
                parts.append(
                    "Relais \(team.leg) sur \(team.legs.count), \(team.athlete.shortName ?? team.athlete.name)")
            }
            if tagged, let before = team.legs.prefix(team.leg - 1).last {
                parts.append(
                    "passage de relais, \(before.athlete.shortName ?? before.athlete.name)"
                        + (before.time.map { " en \(LabReplayTime.spoken($0.seconds))" } ?? ""))
            }
            if let rounds = team.onRange {
                parts.append(rounds.spokenLabel.lowercased() + ", " + rounds.spokenValue)
            } else if team.out == nil, let passing = team.passing, passing.behind > .zero {
                parts.append("à \(LabReplayTime.spoken(passing.behind.seconds)), \(place)")
            } else {
                parts.append(place)
            }
            if let totals = team.spokenTotals { parts.append("tirs : \(totals)") }
            return parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ")
        }
    }

    /// A shooting's targets as `LabShootingGlyph` draws them; at the accessibility sizes, as large as
    /// the row lets them be: at the largest, the five targets and the spare rounds' capsule are wider
    /// than a row.
    struct LabFittingGlyph: View {
        let rounds: LabRounds
        let style: LabSpareStyle
        let font: Font
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            if dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    glyph
                    glyph.dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    glyph.dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
            } else {
                glyph
            }
        }

        private var glyph: some View {
            LabShootingGlyph(rounds: rounds, style: style, font: font)
        }
    }

    /// A team's four legs as a strip: each leg a segment, full once relayed, filled as far as the
    /// athlete under way, empty for those to come, notched at the ranges.
    struct LabLegStrip: View {
        let team: LabRelayTeam
        let course: LabCourse
        @Environment(LabModel.self) private var model
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .caption) private var width = 112.0
        @ScaledMetric(relativeTo: .caption) private var height = 6.0

        var body: some View {
            let fractions = team.legs.indices.map(fraction)
            Canvas { context, size in
                let count = fractions.count
                let gap = 3.0
                let segment = (size.width - gap * Double(count - 1)) / Double(count)
                for (index, fill) in fractions.enumerated() {
                    let x = Double(index) * (segment + gap)
                    let track = CGRect(x: x, y: 0, width: segment, height: size.height)
                    let radius = size.height / 2
                    context.fill(Path(roundedRect: track, cornerRadius: radius), with: .style(.quaternary))
                    let style: AnyShapeStyle =
                        index == team.leg - 1 && team.out != nil
                        ? AnyShapeStyle(.red) : index == team.leg - 1 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)
                    context.fill(
                        Path(
                            roundedRect: CGRect(x: x, y: 0, width: segment * fill, height: size.height),
                            cornerRadius: radius),
                        with: .style(style))
                    for lap in 1..<max(course.laps, 1) {
                        let mark = x + segment * Double(lap) / Double(course.laps)
                        context.blendMode = .destinationOut
                        context.fill(
                            Path(CGRect(x: mark - 0.5, y: 0, width: 1, height: size.height)), with: .color(.black))
                        context.blendMode = .normal
                    }
                }
            }
            // At the accessibility sizes, no wider than the row: scaled with the text, it outgrew the
            // row at the two largest.
            .frame(
                minWidth: dynamicTypeSize.isAccessibilitySize ? 0 : full, idealWidth: full, maxWidth: full,
                minHeight: height, maxHeight: height
            )
            .accessibilityHidden(true)
        }

        /// The strip's width as the text scales it.
        private var full: CGFloat { team.isRelay ? width : width / 2 }

        private func fraction(_ index: Int) -> Double {
            let leg = team.legs[index]
            let km: Double =
                switch leg.live {
                case .waiting: 0
                case .course(let km, _): km
                case .range(let number, _, _): course.rangeKm(number)
                case .penaltyLoop(_, let after): course.rangeKm(after)
                case .finished: course.totalKm
                case .out:
                    leg.athlete.passings.last
                        .flatMap { passing in model.race.points.first { $0.id == passing.point } }
                        .map { course.km(of: $0, in: model.race) } ?? 0
                }
            return course.totalKm > 0 ? min(max(km / course.totalKm, 0), 1) : 0
        }
    }

    // MARK: - A leg's row

    /// One of a team's four legs, under its row once disclosed: the leg, the athlete, their shootings
    /// and their leg's time and rank once over; what they do while under way; "À venir" before.
    struct LabLegRow: View {
        let leg: LabRelayTeam.Leg
        let number: Int
        let style: LabSpareStyle
        let course: LabCourse
        let highlighted: Bool
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0
        @ScaledMetric(relativeTo: .caption) private var positionWidth = 44.0

        var body: some View {
            RowStack(spacing: 12) { columns in
                Text(verbatim: "\(number)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: rankWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    RowName(name: leg.athlete.shortName ?? leg.athlete.name, highlighted: highlighted)
                        .font(.subheadline)
                        .opacity(waiting ? 0.45 : 1)
                    // A line a shooting, its position first: two side by side don't fit beside the time.
                    // Where the targets don't fit beside it, at the largest sizes, they go under it.
                    ForEach(leg.shots.indices, id: \.self) { index in
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                position(index)
                                    .frame(minWidth: positionWidth, alignment: .leading)
                                glyph(index)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                position(index)
                                glyph(index)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: columns.trailingAlignment, spacing: 2) {
                    Text(verbatim: trailing)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(leg.time == nil ? .secondary : .primary)
                    if let rank = leg.rank {
                        Text(verbatim: rank == 1 ? "meilleur temps" : "\(rank)e temps")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }

        private func position(_ index: Int) -> some View {
            Text(verbatim: leg.shots[index].positionName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }

        private func glyph(_ index: Int) -> some View {
            LabShootingGlyph(rounds: leg.shots[index], style: style, font: .caption, notation: true)
                .fixedSize()
        }

        private var waiting: Bool {
            if case .waiting = leg.live { return true }
            return false
        }

        private var trailing: String {
            if let time = leg.time { return time.raceTime }
            switch leg.live {
            case .waiting: return "À venir"
            case .course(let km, _): return LabText.km(km)
            case .range: return "Au tir"
            case .penaltyLoop(let loops, _): return LabText.penaltyLoop(loops)
            case .finished: return "Relayé"
            case .out(let irm): return irm
            }
        }
    }
#endif
