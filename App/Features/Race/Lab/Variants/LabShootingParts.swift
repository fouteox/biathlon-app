#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - A shooting, round by round

    /// A shooting read round by round, as the spare rounds' mockups draw it: what each target owes to
    /// the magazine or to a spare round, each spare slot, and how the results write it, "0+2".
    ///
    /// The feed says which round hit each target, the app's model only whether it is down: as
    /// `LiveRace.Shooting.hitTargets` does, the magazine is read as aimed at the targets from the
    /// left, each spare round at the first one still standing.
    struct LabRounds: Equatable {
        enum Target: Equatable {
            /// Hit by one of the magazine's five rounds.
            case hit
            /// Missed by the magazine, then hit by a spare round.
            case cleared
            /// Missed and still standing: a penalty once the athlete leaves.
            case missed
            /// Not shot at yet.
            case standing
        }

        enum Spare: Equatable {
            case hit
            case missed
            /// The next round to load by hand: the magazine is spent and a target stands.
            case ready
            /// Not needed, not yet, or never fired.
            case idle
        }

        let targets: [Target]
        /// Three in a relay, none otherwise.
        let spares: [Spare]
        /// Every round in order, spare rounds included: `true` for a hit.
        let shots: [Bool]
        let done: Bool
        /// The targets standing: final once `done`.
        let penalties: Int
        let sparesUsed: Int
        let position: SampleRaceRun.Course.Position
        /// A minute for each miss, as in the individual, rather than a penalty loop.
        let penaltyMinute: Bool

        /// The targets down, by the magazine or a spare round.
        var down: Int { targets.count { $0 == .hit || $0 == .cleared } }
        var hasSpares: Bool { !spares.isEmpty }
        /// Whether the athlete loads spare rounds now.
        var sparing: Bool { !done && spares.contains(.ready) }

        /// "couché", "debout".
        var positionName: String { position == .prone ? "couché" : "debout" }

        /// As the results write it: "0+2" in a relay, the penalties alone otherwise.
        var notation: String { hasSpares ? "\(penalties)+\(sparesUsed)" : String(penalties) }

        /// What VoiceOver names: "Tir couché", "Tir debout en cours".
        var spokenLabel: String { "Tir \(positionName)" + (done ? "" : " en cours") }

        /// What VoiceOver tells of it: "5 cibles sur 5, 2 balles de pioche"; under way, "2 cibles sur 5
        /// après 3 balles", "3 cibles sur 5, 1 balle de pioche, en charge une autre"; once over with a
        /// miss, "…, 1 tour de pénalité" or "1 minute de pénalité".
        var spokenValue: String {
            var parts = [LabShotText.targetsDown(down)]
            if !done && shots.count < 5 {
                parts[0] += " après " + LabShotText.rounds(shots.count)
            }
            if hasSpares && (done || sparesUsed > 0) {
                parts.append(LabShotText.spares(sparesUsed))
            }
            if sparing {
                parts.append(sparesUsed == 0 ? "charge une balle de pioche" : "en charge une autre")
            }
            if done && penalties > 0 {
                parts.append(penaltyMinute ? LabShotText.minutes(penalties) : LabShotText.loops(penalties))
            }
            return parts.joined(separator: ", ")
        }
    }

    extension LabRounds {
        init(_ shooting: LiveRace.Shooting, number: Int, course: LabCourse) {
            let shots = shooting.shots ?? []
            let down = shooting.hitTargets ?? Array(repeating: false, count: 5)
            // The magazine's rounds fired: all five once the athlete leaves, told or not.
            let magazine = shooting.done && shooting.shots == nil ? 5 : min(shots.count, 5)
            let targets: [Target] = (0..<5).map { index in
                if shots.indices.contains(index), shots[index] { return .hit }
                if down[index] { return index < magazine ? .cleared : .hit }
                return index < magazine ? .missed : .standing
            }
            let standing = down.count { !$0 }
            self.targets = targets
            spares = (0..<course.spareRounds).map { slot in
                let index = 5 + slot
                if shots.indices.contains(index) { return shots[index] ? .hit : .missed }
                return !shooting.done && magazine == 5 && standing > 0 && index == shots.count ? .ready : .idle
            }
            self.shots = shots
            done = shooting.done
            penalties = shooting.done ? shooting.penalties : targets.count { $0 == .missed }
            sparesUsed = shooting.spares ?? max(0, shots.count - 5)
            position = course.position(ofShooting: number)
            penaltyMinute = course.penaltyMinute
        }

        /// A shooting not begun, for a drawing hidden in its room.
        static func empty(course: LabCourse) -> LabRounds {
            LabRounds(
                targets: Array(repeating: .standing, count: 5),
                spares: Array(repeating: .idle, count: course.spareRounds),
                shots: [], done: false, penalties: 0, sparesUsed: 0, position: .prone,
                penaltyMinute: course.penaltyMinute)
        }
    }

    /// How the shooting mockups write and say counts, in French.
    enum LabShotText {
        /// "0 cible sur 5", "4 cibles sur 5".
        static func targetsDown(_ count: Int) -> String {
            count > 1 ? "\(count) cibles sur 5" : "\(count) cible sur 5"
        }

        /// "1 balle", "3 balles".
        static func rounds(_ count: Int) -> String {
            count > 1 ? "\(count) balles" : "\(count) balle"
        }

        /// "sans balle de pioche", "1 balle de pioche", "2 balles de pioche".
        static func spares(_ count: Int) -> String {
            switch count {
            case 0: "sans balle de pioche"
            case 1: "1 balle de pioche"
            default: "\(count) balles de pioche"
            }
        }

        /// "1 tour de pénalité", "2 tours de pénalité".
        static func loops(_ count: Int) -> String {
            count > 1 ? "\(count) tours de pénalité" : "1 tour de pénalité"
        }

        /// "1 minute de pénalité", "2 minutes de pénalité".
        static func minutes(_ count: Int) -> String {
            count > 1 ? "\(count) minutes de pénalité" : "1 minute de pénalité"
        }

        /// What an individual's misses add to the time: "+1 min", "+3 min".
        static func penaltyMinutes(_ count: Int) -> String { "+\(count) min" }
    }

    // MARK: - Three drawings

    /// How a mockup draws a shooting with spare rounds.
    enum LabSpareStyle: CaseIterable {
        /// The five targets, then three smaller spare slots that fill as the rounds are fired, as
        /// the broadcasts' graphics do.
        case slots
        /// The five targets alone, those a spare round cleared marked apart, and a badge counting
        /// the spare rounds that turns into the results' "0+2" once the athlete leaves.
        case marked
        /// Every round in the order it was fired, up to eight, a miss a cross: the spare rounds
        /// after a rule.
        case sequence

        var title: String {
            switch self {
            case .slots: "Cinq cibles et trois emplacements"
            case .marked: "Cibles marquées et badge"
            case .sequence: "Les balles dans l’ordre"
            }
        }
    }

    /// A shooting under way or over, in one of the three drawings: shape tells each state apart,
    /// colour only adds to it. VoiceOver reads it as one element: "Tir couché", "5 cibles sur 5, 2
    /// balles de pioche".
    struct LabShootingGlyph: View {
        let rounds: LabRounds
        var style: LabSpareStyle = .marked
        /// The targets' size, as a text style's; the spare rounds a size smaller.
        var font: Font = .footnote
        /// The results' notation after the drawing once the athlete leaves: "0+2".
        var notation = false

        var body: some View {
            HStack(spacing: 6) {
                switch style {
                case .slots: slots
                case .marked: marked
                case .sequence: sequence
                }
                if notation && style != .marked {
                    Text(verbatim: rounds.notation)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .labShown(rounds.done)
                }
            }
            .font(font)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: rounds.spokenLabel))
            .accessibilityValue(Text(verbatim: rounds.spokenValue))
        }

        // A spare round cleared a target: down, as the magazine's are; the slots say what it cost.
        private var slots: some View {
            HStack(spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(rounds.targets.indices, id: \.self) { index in
                        let target = rounds.targets[index]
                        Self.target(target == .cleared ? .hit : target)
                    }
                }
                if rounds.hasSpares {
                    HStack(spacing: 1) {
                        ForEach(rounds.spares.indices, id: \.self) { index in
                            Self.spare(rounds.spares[index])
                                .imageScale(.small)
                        }
                    }
                }
            }
        }

        private var marked: some View {
            HStack(spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(rounds.targets.indices, id: \.self) { index in
                        Self.target(rounds.targets[index])
                    }
                }
                if rounds.hasSpares {
                    LabSpareBadge(rounds: rounds)
                }
            }
        }

        // The magazine's five, then a rule and the spare rounds fired, a ring for the one loading.
        private var sequence: some View {
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    Self.round(Self.shot(rounds.shots.indices.contains(index) ? rounds.shots[index] : nil))
                }
                if rounds.hasSpares {
                    Self.round(
                        Capsule()
                            .fill(.tertiary)
                            .frame(width: 1.5)
                    )
                    .frame(width: 5)
                    ForEach(rounds.spares.indices, id: \.self) { index in
                        Self.round(
                            Group {
                                switch rounds.spares[index] {
                                case .hit: Self.shot(true)
                                case .missed: Self.shot(false)
                                case .ready: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
                                case .idle: EmptyView()
                                }
                            }
                        )
                        .imageScale(.small)
                    }
                }
            }
        }

        /// A mark in the room of a ring of the font, so that a cross takes a target's width.
        private static func round(_ mark: some View) -> some View {
            Image(systemName: "circle")
                .hidden()
                .overlay { mark }
        }

        @ViewBuilder static func target(_ target: LabRounds.Target) -> some View {
            switch target {
            case .hit: Image(systemName: "circle.fill").foregroundStyle(.tint)
            // A ring, missed by the magazine, a dot in it, hit by a spare round.
            case .cleared: Image(systemName: "smallcircle.filled.circle").foregroundStyle(.orange)
            case .missed: Image(systemName: "circle").foregroundStyle(.red)
            case .standing: Image(systemName: "circle.dotted").foregroundStyle(.tertiary)
            }
        }

        @ViewBuilder static func spare(_ spare: LabRounds.Spare) -> some View {
            switch spare {
            case .hit: Image(systemName: "circle.fill").foregroundStyle(.tint)
            case .missed: Image(systemName: "circle").foregroundStyle(.red)
            case .ready: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
            case .idle: Image(systemName: "circle.dotted").foregroundStyle(.quaternary)
            }
        }

        /// A round: a dot for a hit, a cross for a miss, a dotted ring before it is fired.
        @ViewBuilder static func shot(_ hit: Bool?) -> some View {
            switch hit {
            case true: Image(systemName: "circle.fill").foregroundStyle(.tint)
            case false: Image(systemName: "xmark").fontWeight(.bold).imageScale(.small).foregroundStyle(.red)
            case nil: Image(systemName: "circle.dotted").foregroundStyle(.tertiary)
            }
        }
    }

    /// The spare rounds a shooting used, "+2", in a capsule; dashed, the one the athlete loads now;
    /// once over, the results' notation, "0+2". Its room kept when there is nothing to say.
    private struct LabSpareBadge: View {
        let rounds: LabRounds

        var body: some View {
            let text = rounds.done ? rounds.notation : "+\(rounds.sparesUsed + (rounds.sparing ? 1 : 0))"
            // The widest it gets kept, so that nothing moves when it shows.
            ZStack {
                Text(verbatim: "0+0").hidden()
                Text(verbatim: text)
            }
            .font(.caption2.bold().monospacedDigit())
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background {
                Capsule()
                    .strokeBorder(
                        rounds.penalties > 0 && rounds.done ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary),
                        style: StrokeStyle(lineWidth: 1, dash: rounds.sparing ? [2, 2] : []))
            }
            .foregroundStyle(.secondary)
            .labShown(rounds.done || rounds.sparesUsed > 0 || rounds.sparing)
        }
    }

    // MARK: - The plate

    /// Shootings of the sample at the moments that tell the drawings apart: the magazine under way, a
    /// spare round to load, one fired, then over clean, with spare rounds, and with a penalty despite
    /// them. Outside a relay, the magazine and a miss.
    struct LabShootingSpecimens {
        struct Specimen: Identifiable {
            let id: String
            let athlete: String
            let rounds: LabRounds
        }

        let specimens: [Specimen]

        init(model: LabModel) {
            let run = model.run
            let course = model.course
            let final = run.race(at: run.end)
            let over = final.athletes.flatMap { athlete in
                athlete.shootings.enumerated().map { (athlete: athlete, number: $0.offset + 1, shooting: $0.element) }
            }
            .filter(\.shooting.done)
            func specimen(
                _ title: String, _ shooting: (athlete: LiveRace.Athlete, number: Int, shooting: LiveRace.Shooting)?
            )
                -> Specimen?
            {
                shooting.map {
                    Specimen(
                        id: title, athlete: $0.athlete.shortName ?? $0.athlete.name,
                        rounds: LabRounds($0.shooting, number: $0.number, course: course))
                }
            }
            var specimens: [Specimen?] = []
            // The magazine under way, then the spare rounds, of a shooting that needed two at least.
            let spared = over.first { $0.shooting.penalties > 0 && ($0.shooting.spares ?? 0) == course.spareRounds }
            let live = course.spareRounds > 0 ? spared : over.first { $0.shooting.penalties > 0 }
            if let live, let visit = run.rangeVisit(of: live.athlete.bib, shooting: live.number) {
                var found: [Int: LiveRace.Shooting] = [:]
                var date = visit.lowerBound
                while date < visit.upperBound, found.count < 3 {
                    let race = run.race(at: date)
                    if let shooting = race.athletes.first(where: { $0.bib == live.athlete.bib })?
                        .shootings.dropFirst(live.number - 1).first, !shooting.done
                    {
                        let fired = shooting.shots?.count ?? 0
                        for count in [3, 5, 6] where fired == count && found[count] == nil {
                            found[count] = shooting
                        }
                    }
                    date += 0.5
                }
                specimens.append(
                    specimen("Au chargeur, 3 balles tirées", found[3].map { (live.athlete, live.number, $0) }))
                if course.spareRounds > 0 {
                    specimens.append(
                        specimen("Chargeur vide, pioche à charger", found[5].map { (live.athlete, live.number, $0) }))
                    specimens.append(
                        specimen("Première balle de pioche tirée", found[6].map { (live.athlete, live.number, $0) }))
                }
            }
            specimens.append(
                specimen("Sans faute", over.first { $0.shooting.penalties == 0 && ($0.shooting.spares ?? 0) == 0 }))
            if course.spareRounds > 0 {
                specimens.append(
                    specimen(
                        "Deux balles de pioche", over.first { $0.shooting.penalties == 0 && $0.shooting.spares == 2 }))
                specimens.append(
                    specimen(
                        "Les trois balles de pioche",
                        over.first { $0.shooting.penalties == 0 && $0.shooting.spares == 3 }))
                specimens.append(specimen("Anneau malgré la pioche", spared))
            } else {
                specimens.append(
                    specimen(
                        course.penaltyMinute ? "Deux minutes" : "Deux tours", over.first { $0.shooting.penalties == 2 })
                )
            }
            self.specimens = specimens.compactMap(\.self)
        }
    }

    /// The plate: each specimen in each drawing, the one the variant shows first, and what VoiceOver
    /// says of it, to compare them at rest.
    struct LabShootingPlate: View {
        let style: LabSpareStyle
        @Environment(LabModel.self) private var model
        @State private var specimens: LabShootingSpecimens?

        var body: some View {
            Group {
                if let specimens {
                    ForEach([style] + LabSpareStyle.allCases.filter { $0 != style }, id: \.self) { style in
                        Section {
                            ForEach(specimens.specimens) { specimen in
                                LabSpecimenRow(specimen: specimen, style: style)
                            }
                        } header: {
                            Text(verbatim: style.title)
                        }
                    }
                } else {
                    Section {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .task {
                if specimens == nil { specimens = LabShootingSpecimens(model: model) }
            }
        }
    }

    private struct LabSpecimenRow: View {
        let specimen: LabShootingSpecimens.Specimen
        let style: LabSpareStyle

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(verbatim: specimen.id)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        LabShootingGlyph(rounds: specimen.rounds, style: style, font: .subheadline, notation: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: specimen.id)
                            .font(.subheadline)
                        LabShootingGlyph(rounds: specimen.rounds, style: style, font: .subheadline, notation: true)
                    }
                }
                Text(
                    verbatim:
                        "« \(specimen.athlete), \(specimen.rounds.spokenLabel.lowercased()) », « \(specimen.rounds.spokenValue) »"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
#endif
