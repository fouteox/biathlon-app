#if DEBUG
    import BiathlonKit
    import SwiftUI

    // The « bloc »'s parts: those on a range folded into one row of the board, at the place the first
    // of them held as they came onto it, as `LabRangeBlocks` orders them. `LabFinalOrderSections` lays
    // them out.

    /// `labProbed`, on a condition.
    struct LabProbedIf: ViewModifier {
        let id: String
        let probed: Bool

        func body(content: Content) -> some View {
            if probed {
                content.labProbed(id)
            } else {
                content
            }
        }
    }

    // MARK: - A range's block

    /// Those on a range, folded into one row as tall as a team's: the range and how many, then the
    /// favourite if they shoot there, else the first who came, their lane and targets, then the others
    /// in the order they came.
    struct LabRangeBlockRow: View {
        let key: LabRangeKey?
        /// In the order they came onto the range.
        let teams: [LabRelayTeam]
        let relay: Bool
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0

        var body: some View {
            let named = teams.first(where: \.highlighted) ?? teams.first
            let others = teams.filter { $0.bib != named?.bib }
            RowStack(spacing: 12) { _ in
                HStack(spacing: 12) {
                    Image(systemName: "scope")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: named?.nation)
                }
                VStack(alignment: .leading, spacing: 2) {
                    line {
                        Text(verbatim: title)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    } trailing: {
                        if let named, let rounds = named.onRange {
                            LabShootingGlyph(rounds: rounds, style: .marked)
                        } else {
                            Text(verbatim: named.map { LabFavoriBlockText.state($0) } ?? " ")
                                .font(.subheadline)
                        }
                    }
                    Group {
                        line {
                            HStack(spacing: 4) {
                                if let named {
                                    RowName(name: named.name, highlighted: named.highlighted)
                                }
                            }
                        } trailing: {
                            Text(verbatim: named.map { LabFavoriBlockText.lane($0) } ?? " ")
                        }
                        line {
                            Text(
                                verbatim: others.isEmpty
                                    ? count : "\(count) · puis " + others.map(\.name).joined(separator: ", "))
                        } trailing: {
                            Text(verbatim: "")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spoken(named: named)))
        }

        /// « Au tir 1 », « Relais 2 · tir 1 ».
        private var title: String {
            guard let key else { return "Au tir" }
            return relay ? "Relais \(key.leg) · tir \(key.number)" : "Au tir \(key.number)"
        }

        /// « 18 athlètes », « 3 équipes ».
        private var count: String {
            relay ? labCount(teams.count, "équipe", "équipes") : labCount(teams.count, "athlète", "athlètes")
        }

        private func spoken(named: LabRelayTeam?) -> String {
            var parts = [title.replacingOccurrences(of: " · ", with: ", "), count]
            if let named {
                parts.append(
                    (named.highlighted ? "dont \(named.name), favori" : "en tête \(named.name)") + ", "
                        + LabFavoriBlockText.lane(named))
                if let rounds = named.onRange { parts.append(rounds.spokenValue) }
            }
            return parts.joined(separator: ", ")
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

    private enum LabFavoriBlockText {
        /// « couloir 2 », « Anneau ×1 ».
        static func lane(_ team: LabRelayTeam) -> String {
            switch team.live {
            case .range(_, let lane, _): lane.map { "couloir \($0)" } ?? "Au tir"
            case .penaltyLoop(let loops, _): LabText.penaltyLoop(loops)
            default: " "
            }
        }

        /// Off the targets: on the penalty loop.
        static func state(_ team: LabRelayTeam) -> String {
            if case .penaltyLoop = team.live { return "Anneau" }
            return " "
        }
    }
#endif
