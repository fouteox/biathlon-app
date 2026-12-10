#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - Rules

    /// What a mockup does with the row of a team, or an athlete alone, that leaves the race head to
    /// head: the IBU ranks a race stopped on the way by the further point, then the time there (ECR
    /// 9.2.8), keeps a lapped relay team ranked where it was lapped (ECR 9.2.4.1.1), and lists the
    /// lapped after those who finish, then those who give up, then those who never started.
    enum LabOutRule: CaseIterable {
        /// Combination C's: below at once, the lapped too. Only for the measurements.
        case atOnce
        /// In place, dimmed with the reason, ten seconds of the reader's, then it slides below.
        case slide
        /// Folded in place into a single line at once; ten seconds later it fades there and shows below.
        case fold
        /// Never leaves the order: at its last point, dimmed, it sinks as the others pass further.
        case distance
        /// Below at once, its row fading where it was; a banner under the list tells it ten seconds.
        case banner

        /// The mockup's name, for the measurements.
        var name: String {
            switch self {
            case .atOnce: "C actuelle"
            case .slide: "glisse"
            case .fold: "repli"
            case .distance: "distance"
            case .banner: "bandeau"
            }
        }
    }

    // MARK: - Order

    /// Every team, or athlete alone, in race order as the IBU ranks a race stopped on the way: the
    /// further point first, then the time there, those not yet timed by bib. Those out of the race
    /// stand at their last point too: each rule then decides what to do with them.
    struct LabOutOrder {
        /// Team bibs, or athletes' outside a relay.
        let order: [String]
        /// Why each team out of the race is: its first leg out's IRM, LAP, DNF…
        let out: [String: String]

        init(race: LiveRace, course: LabCourse) {
            let indices = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            var last: [String: (point: Int, rank: Int)] = [:]
            var out: [String: (leg: Int, irm: String)] = [:]
            for athlete in race.athletes {
                let team = course.team(of: athlete)
                for passing in athlete.passings {
                    guard let point = indices[passing.point], point > last[team]?.point ?? -1 else { continue }
                    last[team] = (point, passing.rank)
                }
                let leg = course.leg(of: athlete)
                if let irm = athlete.irm, out[team].map({ leg < $0.leg }) ?? true {
                    out[team] = (leg, irm)
                }
            }
            func key(_ team: String) -> (Int, Int, Int) {
                (-(last[team]?.point ?? -1), last[team]?.rank ?? .max, Int(team) ?? .max)
            }
            order = Set(race.athletes.map(course.team(of:))).sorted { key($0) < key($1) }
            self.out = out.mapValues(\.irm)
        }

        /// Whether a team out of the race keeps its place in the order: the lapped, whom the results
        /// list after those who finish, by how far they went.
        static func keepsPlace(_ irm: String) -> Bool { irm == "LAP" }

        /// Whether it keeps its rank as well: a relay team lapped, ranked where it was lapped (ECR
        /// 9.2.4.1.1). An athlete lapped in a pursuit or a mass start has none in the IBU's results.
        static func keepsRank(_ irm: String, relay: Bool) -> Bool { relay && irm == "LAP" }
    }

    // MARK: - What the reader knows

    /// Teams the reader learns at the same moment are out of the race: one announcement for them all.
    struct LabOutNews: Hashable {
        let bibs: [String]
        /// The race's date it showed.
        let date: Date
    }

    /// Since when the reader knows each team is out of the race: the race's date it first showed, or
    /// long before for those out when the screen opened, below from the start.
    final class LabOutLedger {
        private(set) var told: [String: Date] = [:]
        /// The last batch told while the screen was open.
        private(set) var news: LabOutNews?
        private var watching = false

        /// Notes those out of the race at `now`, and returns the last batch told.
        func note(_ out: [String: String], at now: Date) -> LabOutNews? {
            told = told.filter { out[$0.key] != nil }
            let fresh = out.keys.filter { told[$0] == nil }.sorted { (Int($0) ?? .max) < (Int($1) ?? .max) }
            for bib in fresh {
                told[bib] = watching ? now : .distantPast
            }
            if watching, !fresh.isEmpty { news = LabOutNews(bibs: fresh, date: now) }
            watching = true
            return news
        }
    }

    /// The rows a mockup shows: the race order's, and below it those set aside, out of the race.
    struct LabOutLayout: Hashable {
        var main: [String] = []
        var aside: [String] = []
        /// Out of the race but still in the race order, shown as out.
        var held: Set<String> = []

        /// Every row, in the order they show.
        var rows: [String] { main + aside }
    }

    extension LabOutLayout {
        /// `order` as `rule` shows it at `now`: those out of the race since `grace` seconds of the race
        /// or more set aside, if the rule sets them aside, but those who keep their place.
        init(order: LabOutOrder, told: [String: Date], now: Date, grace: TimeInterval, rule: LabOutRule) {
            self.init(order: order) { bib, irm in
                switch rule {
                case .atOnce: true
                case .banner: !LabOutOrder.keepsPlace(irm)
                case .slide, .fold: !LabOutOrder.keepsPlace(irm) && now >= (told[bib] ?? .distantPast) + grace
                case .distance: false
                }
            }
        }

        /// `order` with those out of the race `isAside` tells below, in the same order.
        init(order: LabOutOrder, isAside: (_ bib: String, _ irm: String) -> Bool) {
            for bib in order.order {
                if let irm = order.out[bib] {
                    if isAside(bib, irm) {
                        aside.append(bib)
                    } else {
                        main.append(bib)
                        held.insert(bib)
                    }
                } else {
                    main.append(bib)
                }
            }
        }

        /// Ten seconds of the reader's, at any speed, in seconds of the race.
        static func grace(rate: Double) -> TimeInterval { 10 * max(1, rate) }
    }

    // MARK: - Words

    /// How the mockups say who is out of the race, why and where.
    enum LabOutText {
        /// "Abandon", "Doublé", "Doublée" for a relay team, "Non partant"…
        static func reason(_ irm: String, team: Bool) -> String {
            switch irm {
            case "LAP": team ? "Doublée" : "Doublé"
            case "DSQ": team ? "Disqualifiée" : "Disqualifié"
            case "DNS": team ? "Non partante" : "Non partant"
            case "DNF": "Abandon"
            default: irm
            }
        }

        /// Where the team was last timed: "Dernier temps au km 3,4", "Pas de temps".
        static func lastTimed(_ team: LabRelayTeam, race: LiveRace) -> String {
            team.point.map { "Dernier temps " + LabText.at($0, in: race) } ?? "Pas de temps"
        }

        /// A point in a few words, its relay's leg dropped where the row already tells it: "km 3,4",
        /// "tir 1", "Passage 2".
        static func place(_ point: LiveRace.Point, in race: LiveRace) -> String {
            let name = LabText.point(point, in: race)
            return point.leg == nil ? name : name.components(separatedBy: " · ").last ?? name
        }

        /// The time of the first at the team's last point, or the team's gap there.
        static func gap(_ team: LabRelayTeam) -> String {
            guard let passing = team.passing else { return " " }
            return passing.behind > .zero ? passing.behind.raceGap : passing.time.raceTime
        }

        /// What VoiceOver names: "Belgique, 21e, doublée", "RIVAL L., favori, abandon".
        static func label(_ team: LabRelayTeam, rank: Int?) -> String {
            [
                team.name + (team.highlighted ? ", favori" : ""), rank.map { "\($0)e" },
                reason(team.out ?? "", team: team.isRelay).lowercased(),
            ]
            .compactMap(\.self).joined(separator: ", ")
        }

        /// What VoiceOver tells of it: "relais 2 sur 4, DUMONT L., dernier temps au km 3,4 du relais 2,
        /// à 1 min 23 s".
        static func value(_ team: LabRelayTeam, race: LiveRace) -> String {
            var parts: [String] = []
            if team.isRelay {
                parts.append(
                    "relais \(team.leg) sur \(team.legs.count), \(team.athlete.shortName ?? team.athlete.name)")
            }
            parts.append(lastTimed(team, race: race).lowercased())
            if let passing = team.passing, passing.behind > .zero {
                parts.append("à \(LabReplayTime.spoken(passing.behind.seconds))")
            }
            if let totals = team.spokenTotals { parts.append("tirs : \(totals)") }
            return parts.joined(separator: ", ")
        }

        /// Said once, as the reader learns it: "Abandon : RIVAL L., dernier temps au km 3,4.", "Doublée :
        /// Belgique, relais 3, classée 21e au km 1,8 du relais 3."
        static func announcement(_ teams: [LabRelayTeam], race: LiveRace) -> String {
            teams.map { team in
                let irm = team.out ?? ""
                var who = team.name
                if team.isRelay { who += ", relais \(team.leg), \(team.athlete.shortName ?? team.athlete.name)" }
                let rank = LabOutOrder.keepsRank(irm, relay: team.isRelay) ? team.passing?.rank : nil
                let place =
                    if let rank, let point = team.point {
                        "classée \(rank)e " + LabText.at(point, in: race)
                    } else {
                        lastTimed(team, race: race).lowercased()
                    }
                return "\(reason(irm, team: team.isRelay)) : \(who), \(place)"
            }
            .joined(separator: " ; ") + "."
        }

        /// The banner's line: "Abandon · RIVAL L. · km 3,4"; several, "Doublés · BAKKEN E., HOLM L.".
        static func banner(_ teams: [LabRelayTeam], race: LiveRace) -> String {
            guard let first = teams.first else { return "" }
            let reason = reason(first.out ?? "", team: first.isRelay)
            guard teams.count == 1 else {
                let same = teams.allSatisfy { $0.out == first.out }
                let names = teams.map(\.name).joined(separator: ", ")
                return same ? "\(reason)s · \(names)" : "Hors course · \(names)"
            }
            return ([reason, first.name] + (first.point.map { [LabText.point($0, in: race)] } ?? []))
                .joined(separator: " · ")
        }
    }

    // MARK: - Rows

    /// Why a team is out, a word in a capsule, tinted red, orange for the lapped whose race simply
    /// ended: the word tells it, the tint only adds to it.
    struct LabOutBadge: View {
        let irm: String
        let team: Bool

        var body: some View {
            let tint: Color = irm == "LAP" ? .orange : .red
            Text(verbatim: LabOutText.reason(irm, team: team))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(tint.opacity(0.2), in: .capsule)
        }
    }

    /// A team out of the race in its row's three lines: dimmed, the reason where the gap was, where it
    /// was last timed with its gap there, then the strip of its legs, stopped there. A relay team
    /// lapped keeps its rank.
    struct LabOutTeamRow: View {
        let team: LabRelayTeam
        let course: LabCourse
        /// Where a lapped relay team's rank comes from: its own last point unless the screen numbers its
        /// order.
        var rankSource = LabRankSource.lastPoint
        @Environment(LabModel.self) private var model
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            let race = model.race
            let irm = team.out ?? ""
            let rank: Int? =
                switch rankSource {
                case .lastPoint: LabOutOrder.keepsRank(irm, relay: team.isRelay) ? team.passing?.rank : nil
                case .order(let rank): rank
                }
            RowStack(spacing: 12) { _ in
                HStack(spacing: 12) {
                    LabRank(rank: rank)
                        .foregroundStyle(.secondary)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: team.nation)
                        .opacity(0.45)
                }
                VStack(alignment: .leading, spacing: 2) {
                    line {
                        RowName(name: team.name, highlighted: team.highlighted)
                            .foregroundStyle(.secondary)
                    } trailing: {
                        LabOutBadge(irm: irm, team: team.isRelay)
                    }
                    Group {
                        line {
                            // At the accessibility sizes, the leg over the athlete: on one line, the name
                            // would be cut.
                            Text(
                                verbatim: team.isRelay
                                    ? team.legTitle + (dynamicTypeSize.isAccessibilitySize ? "\n" : " · ")
                                        + (team.athlete.shortName ?? team.athlete.name)
                                    : LabOutText.lastTimed(team, race: race)
                            )
                            .lineLimit(team.isRelay && dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        } trailing: {
                            Text(verbatim: LabOutText.gap(team))
                        }
                        // Never started: nothing to draw.
                        if team.point != nil {
                            line {
                                LabLegStrip(team: team, course: course)
                            } trailing: {
                                Text(
                                    verbatim: team.isRelay
                                        ? team.point.map { LabOutText.place($0, in: race) } ?? " "
                                        : team.totals.map { "Tirs \($0)" } ?? " ")
                            }
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: LabOutText.label(team, rank: rank)))
            .accessibilityValue(Text(verbatim: LabOutText.value(team, race: race)))
        }

        /// A line of the row, its trailing part at its end; at the accessibility sizes, under it.
        private func line(@ViewBuilder _ leading: () -> some View, @ViewBuilder trailing: () -> some View)
            -> some View
        {
            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
            return layout {
                leading()
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
                    .fixedSize()
            }
        }
    }

    /// A team out of the race folded into a single line: its flag and name, the reason and where it
    /// was last timed. At the accessibility sizes, the reason under the name; the flag at the row's
    /// edge rather than past a rank's room, the rows above setting their rank on a line of its own
    /// there, and the name whole, on two lines if need be: the room cut it to « Tché… » at the largest.
    struct LabOutFoldedRow: View {
        let team: LabRelayTeam
        @Environment(LabModel.self) private var model
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            let race = model.race
            RowStack(spacing: 12) { columns in
                HStack(spacing: 12) {
                    if columns == .sideBySide {
                        Color.clear
                            .frame(width: rankWidth, height: 1)
                    }
                    NationMark(code: team.nation)
                        .opacity(0.45)
                    RowName(name: team.name, highlighted: team.highlighted)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(columns == .sideBySide ? 1 : nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    LabOutBadge(irm: team.out ?? "", team: team.isRelay)
                    if let point = team.point {
                        Text(verbatim: LabOutText.place(point, in: race))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: LabOutText.label(team, rank: nil)))
            .accessibilityValue(Text(verbatim: LabOutText.value(team, race: race)))
        }
    }

    /// A leg of a relay team out of the race, under its row once disclosed: the one that stopped, the
    /// reason and its last point; those to come, that never set off.
    struct LabOutLegRow: View {
        let team: LabRelayTeam
        /// From 1, the team's leg under way or after it.
        let number: Int
        let highlighted: Bool
        @Environment(LabModel.self) private var model
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0
        @ScaledMetric(relativeTo: .caption) private var positionWidth = 44.0

        var body: some View {
            let leg = team.legs[number - 1]
            let stopped = number == team.leg
            let point = leg.athlete.passings.last.flatMap { passing in
                model.race.points.first { $0.id == passing.point }
            }
            RowStack(spacing: 12) { columns in
                Text(verbatim: "\(number)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: rankWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    RowName(name: leg.athlete.shortName ?? leg.athlete.name, highlighted: highlighted)
                        .font(.subheadline)
                        .opacity(0.45)
                    ForEach(leg.shots.indices, id: \.self) { index in
                        HStack(spacing: 6) {
                            Text(verbatim: leg.shots[index].positionName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: positionWidth, alignment: .leading)
                                .accessibilityHidden(true)
                            LabShootingGlyph(rounds: leg.shots[index], style: .marked, font: .caption, notation: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: columns.trailingAlignment, spacing: 2) {
                    Text(verbatim: stopped ? LabOutText.reason(team.out ?? "", team: false) : "Ne part pas")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if stopped, let point {
                        Text(verbatim: LabOutText.place(point, in: model.race))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text(verbatim: "dernier temps " + LabText.at(point, in: model.race)))
                    }
                }
                .fixedSize()
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Under the list, ten seconds: who just left the race, and a button that shows their row.
    struct LabOutBanner: View {
        let text: String
        /// What VoiceOver reads, the announcement's words.
        let spoken: String
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Label {
                    Text(verbatim: text + " · Voir")
                        .lineLimit(2)
                } icon: {
                    Image(systemName: "person.fill.xmark")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(.bottom, 4)
            .accessibilityLabel(Text(verbatim: spoken))
            .accessibilityHint(Text(verbatim: "Affiche sa ligne"))
        }
    }
#endif
