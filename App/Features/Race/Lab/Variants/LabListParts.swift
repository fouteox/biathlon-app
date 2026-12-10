#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// How the standings' mockups write places, times and counts: in French whatever the device's
    /// language, without a key in the string catalog.
    enum LabText {
        static let locale = Locale(identifier: "fr_FR")

        /// A place on the course to the 100 m: "km 6,4".
        static func km(_ km: Double) -> String {
            "km " + km.formatted(.number.precision(.fractionLength(1)).locale(locale))
        }

        /// A time of day to the second: "14:21:40".
        static func clockTime(_ date: Date) -> String {
            date.formatted(.dateTime.hour().minute().second().locale(locale))
        }

        /// A timing point: "km 6", "Tir 2", "Arrivée"; in a relay, with its leg: "Relais 2 · km 1,8",
        /// "Relais 2 · tir 1", "Passage 2".
        static func point(_ point: LiveRace.Point, in race: LiveRace) -> String {
            if let leg = point.leg, let relay = relayPoint(point, leg: leg, in: race) {
                return switch relay {
                case .split(let km): "Relais \(leg) · " + Self.km(km, digits: 0...1)
                case .shooting(let number): "Relais \(leg) · tir \(number)"
                case .exchange: "Passage \(leg)"
                }
            }
            return switch point.kind {
            case .split:
                point.km.map { Self.km($0, digits: 0...1) } ?? "Intermédiaire \(race.number(of: point))"
            case .shooting: "Tir \(race.number(of: point))"
            case .finish: "Arrivée"
            }
        }

        /// Where a time was taken: "au km 6", "au tir 2", "à l'arrivée"; in a relay "au km 1,8 du
        /// relais 2", "au passage du relais 2".
        static func at(_ point: LiveRace.Point, in race: LiveRace) -> String {
            if let leg = point.leg, let relay = relayPoint(point, leg: leg, in: race) {
                return switch relay {
                case .split(let km): "au \(Self.km(km, digits: 0...1)) du relais \(leg)"
                case .shooting(let number): "au tir \(number) du relais \(leg)"
                case .exchange: "au passage du relais \(leg)"
                }
            }
            return switch point.kind {
            case .split where point.km == nil: "à l’intermédiaire \(race.number(of: point))"
            case .split, .shooting: "au " + self.point(point, in: race).lowercased()
            case .finish: "à l’arrivée"
            }
        }

        /// A point of a relay's leg but its finish: a split, a shooting numbered in the leg, or the
        /// exchange, the leg's last point.
        private enum RelayPoint {
            case split(km: Double)
            case shooting(number: Int)
            case exchange
        }

        private static func relayPoint(_ point: LiveRace.Point, leg: Int, in race: LiveRace) -> RelayPoint? {
            let ofLeg = race.points.filter { $0.leg == leg }
            switch point.kind {
            case .finish: return nil
            case .split where point == ofLeg.last: return .exchange
            case .split: return point.km.map { .split(km: $0) }
            case .shooting: return .shooting(number: ofLeg.prefix { $0 != point }.count { $0.kind == .shooting } + 1)
            }
        }

        private static func km(_ km: Double, digits: ClosedRange<Int>) -> String {
            "km " + km.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        }

        /// "0 cible touchée sur 5", "4 cibles touchées sur 5".
        static func hits(_ count: Int) -> String {
            count > 1 ? "\(count) cibles touchées sur 5" : "\(count) cible touchée sur 5"
        }

        /// "1 faute", "2 fautes".
        static func misses(_ count: Int) -> String {
            count > 1 ? "\(count) fautes" : "\(count) faute"
        }

        /// "Anneau ×2"
        static func penaltyLoop(_ laps: Int) -> String { "Anneau ×\(laps)" }
    }

    /// A target as the reader sees it: hit, missed once its shot is fired, or still standing.
    enum LabTarget: Equatable {
        case hit
        case missed
        case standing
    }

    extension LiveRace.Shooting {
        /// The five targets from left to right; a target still up is missed once the shot that aims at
        /// it is fired, the athletes shooting from the left.
        var labTargets: [LabTarget] {
            let hits = hitTargets ?? Array(repeating: false, count: 5)
            let fired = done ? 5 : min(shots?.count ?? 0, 5)
            return hits.indices.map { hits[$0] ? .hit : $0 < fired ? .missed : .standing }
        }
    }

    /// The five targets of a shooting under way: filled once hit, a plain ring once missed, a dotted one
    /// still to shoot, so that their shape tells them apart, not only their colour.
    struct LabTargets: View {
        let targets: [LabTarget]
        /// The shooting's number in the race, from 1, for VoiceOver.
        let shooting: Int
        /// Small, inline in a line of text, rather than a column of its own.
        var compact = false
        /// The targets' size, as a text style's, standing alone.
        var font: Font = .subheadline

        private var hitCount: Int { targets.count { $0 == .hit } }

        var body: some View {
            HStack(spacing: compact ? 1 : 3) {
                ForEach(0..<5, id: \.self) { index in
                    let target = targets.indices.contains(index) ? targets[index] : .standing
                    Image(systemName: Self.symbol(target))
                        .foregroundStyle(Self.style(target))
                }
            }
            .font(compact ? .caption2 : font)
            .imageScale(compact ? .small : .medium)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Tir \(shooting), \(LabText.hits(hitCount))"))
        }

        private static func symbol(_ target: LabTarget) -> String {
            switch target {
            case .hit: "circle.fill"
            case .missed: "circle"
            case .standing: "circle.dotted"
            }
        }

        private static func style(_ target: LabTarget) -> AnyShapeStyle {
            switch target {
            case .hit: AnyShapeStyle(.tint)
            case .missed: AnyShapeStyle(.red)
            case .standing: AnyShapeStyle(.tertiary)
            }
        }
    }

    /// How far along the course an athlete is: a thin bar, notched where the ranges are.
    struct LabCourseBar: View {
        /// From 0 at the start to 1 at the finish.
        let fraction: Double
        /// Where the ranges are, from 0 to 1.
        let marks: [Double]
        @ScaledMetric(relativeTo: .caption2) private var width = 50.0
        @ScaledMetric(relativeTo: .caption2) private var height = 4.0

        var body: some View {
            Canvas { context, size in
                let radius = size.height / 2
                context.fill(
                    Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius),
                    with: .style(.quaternary))
                context.fill(
                    Path(
                        roundedRect: CGRect(x: 0, y: 0, width: size.width * fraction, height: size.height),
                        cornerRadius: radius),
                    with: .style(.secondary))
                context.blendMode = .destinationOut
                for mark in marks {
                    context.fill(
                        Path(CGRect(x: size.width * mark - 0.75, y: 0, width: 1.5, height: size.height)),
                        with: .color(.black))
                }
            }
            .frame(width: width, height: height)
            .accessibilityHidden(true)
        }
    }

    /// What an athlete is doing at the race's date, as the standings' mockups tell it.
    enum LabLiveState: Equatable {
        case waiting(start: Date?)
        case course(km: Double, lap: Int)
        case range(number: Int, lane: Int?, targets: [LabTarget])
        case penaltyLoop(laps: Int, after: Int)
        case finished
        /// Out of the race, and why: DNF…
        case out(String)

        init(athlete: LiveRace.Athlete, position: LabPosition, course: LabCourse) {
            switch position.state {
            case .waiting:
                self = .waiting(start: athlete.start)
            case .course:
                self = .course(km: position.km, lap: course.lap(at: position.km))
            case .range(let number):
                let shooting = athlete.shootings.last
                self = .range(
                    number: number, lane: shooting?.lane,
                    targets: shooting?.labTargets ?? Array(repeating: .standing, count: 5))
            case .penaltyLoop(let laps):
                self = .penaltyLoop(laps: laps, after: athlete.shootings.count)
            case .finished:
                self = .finished
            case .out:
                self = .out(athlete.irm ?? "")
            }
        }

        var isOnRange: Bool {
            if case .range = self { return true }
            return false
        }

        /// The shooting under way and its targets, on the range.
        var shooting: (number: Int, targets: [LabTarget])? {
            if case .range(let number, _, let targets) = self { return (number, targets) }
            return nil
        }

        /// Where the athlete is, in a few words: "Tir 2 · couloir 7", "km 6,4 · tour 2", "Anneau ×2".
        var place: String {
            switch self {
            case .waiting(let start):
                start.map { "Départ à \(LabText.clockTime($0))" } ?? "Pas encore parti"
            case .course(let km, let lap):
                "\(LabText.km(km)) · tour \(lap)"
            case .range(let number, let lane, _):
                lane.map { "Tir \(number) · couloir \($0)" } ?? "Tir \(number)"
            case .penaltyLoop(let loops, let after):
                "\(LabText.penaltyLoop(loops)) · tir \(after)"
            case .finished:
                "Arrivé"
            case .out(let irm):
                irm
            }
        }
    }

    extension LabModel {
        /// The race's date, to the second of the race.
        var raceNow: Date { race.updatedAt ?? clock.raceDate() }

        /// What each athlete is doing now, by bib.
        func liveStates() -> [String: LabLiveState] {
            let now = raceNow
            return Dictionary(
                uniqueKeysWithValues: race.athletes.map { athlete in
                    (
                        athlete.bib,
                        LabLiveState(
                            athlete: athlete, position: course.position(of: athlete, in: race, at: now), course: course)
                    )
                })
        }

        /// How long a row that just changed stays tinted, in seconds of the race: two seconds of the
        /// reader's at any speed.
        var freshness: TimeInterval { 2 * max(1, clock.rate) }
    }

    extension LabModel {
        /// When `athlete` passed `point`, `nil` before.
        func date(of athlete: LiveRace.Athlete, at point: LiveRace.Point) -> Date? {
            athlete.passing(at: point).flatMap { course.date(of: $0, by: athlete, in: race) }
        }
    }

    extension View {
        /// Shown or hidden in place: hidden, it keeps its room, so the row keeps its size, and
        /// VoiceOver skips it.
        func labShown(_ shown: Bool) -> some View {
            opacity(shown ? 1 : 0).accessibilityHidden(!shown)
        }

        /// A row that just changed, tinted a moment, still.
        func labFresh(_ fresh: Bool) -> some View {
            listRowBackground(fresh ? Color.accentColor.opacity(0.12) : nil)
        }
    }

    /// The order the rows show, by bib: a single row that moves slides to its place, briefly; anything
    /// more, or with Reduce Motion, takes its place at once.
    enum LabReorder {
        static func show(_ new: [String], in order: Binding<[String]>, reduceMotion: Bool) {
            let old = order.wrappedValue
            guard new != old else { return }
            let animated = !reduceMotion && movesOneRow(from: old, to: new)
            withAnimation(animated ? .snappy(duration: 0.3) : nil) {
                order.wrappedValue = new
            }
        }

        /// Whether `new` is `old` with a single row moved elsewhere.
        static func movesOneRow(from old: [String], to new: [String]) -> Bool {
            guard old.count == new.count, Set(old) == Set(new),
                let first = old.indices.first(where: { old[$0] != new[$0] })
            else { return false }
            return [old[first], new[first]].contains { moved in
                old.filter { $0 != moved } == new.filter { $0 != moved }
            }
        }
    }

    /// Everyone's line at a timing point, for the mockups that keep the picker: those timed there by
    /// rank, then the others in start order, who reach it in about that order, those out of the race
    /// last. A row moves only when its athlete passes the point.
    struct LabPointBoard {
        struct Row {
            let athlete: LiveRace.Athlete
            /// At the point, `nil` until the athlete passes it.
            let passing: LiveRace.Passing?
            /// The penalties before the point: "0+1".
            let shootings: String?
            let live: LabLiveState
            /// Whether the athlete passed the point a moment ago.
            let fresh: Bool

            var gap: Duration? {
                guard let behind = passing?.behind, behind > .zero else { return nil }
                return behind
            }
        }

        let rows: [String: Row]
        let order: [String]

        init(model: LabModel, point: LiveRace.Point?) {
            let race = model.race
            let live = model.liveStates()
            let now = model.raceNow
            var rows: [String: Row] = [:]
            for athlete in race.athletes {
                let passing = point.flatMap { athlete.passing(at: $0) }
                let date = point.flatMap { model.date(of: athlete, at: $0) }
                rows[athlete.bib] = Row(
                    athlete: athlete, passing: passing,
                    shootings: point.flatMap { race.shootingSummary(of: athlete, at: $0) },
                    live: live[athlete.bib] ?? .waiting(start: athlete.start),
                    fresh: date.map { now.timeIntervalSince($0) < model.freshness } ?? false)
            }
            let timed = race.athletes.compactMap { athlete in rows[athlete.bib]?.passing.map { (athlete.bib, $0) } }
                .sorted { ($0.1.rank, $0.1.time) < ($1.1.rank, $1.1.time) }
                .map(\.0)
            let untimed = race.athletes.filter { rows[$0.bib]?.passing == nil }
            self.rows = rows
            order = timed + untimed.filter { $0.irm == nil }.map(\.bib) + untimed.filter { $0.irm != nil }.map(\.bib)
        }
    }

    /// The timing point whose standings show, the last one anyone passed until the reader picks another.
    struct LabPointPicker: View {
        let race: LiveRace
        let point: LiveRace.Point
        @Binding var picked: LiveRace.Point.ID?

        var body: some View {
            Picker(
                selection: Binding {
                    point.id
                } set: {
                    picked = $0
                }
            ) {
                ForEach(race.points) { option in
                    Text(verbatim: LabText.point(option, in: race)).tag(option.id)
                }
            } label: {
                Text(verbatim: "Point de passage")
            }
        }
    }

    extension View {
        /// For screenshots below the fold: `-LabListScrollTo <n>` scrolls the list to its nth row,
        /// from 0, once it shows.
        func labScrolled(to order: [String]) -> some View {
            ScrollViewReader { proxy in
                task(id: order.isEmpty) {
                    let index = UserDefaults.standard.integer(forKey: "LabListScrollTo")
                    guard index > 0, order.indices.contains(index) else { return }
                    try? await Task.sleep(for: .milliseconds(400))
                    proxy.scrollTo(order[index], anchor: .top)
                }
            }
        }
    }

    /// An athlete's rank, its digits rolling when it changes.
    struct LabRank: View {
        let rank: Int?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Text(verbatim: rank.map(String.init) ?? "")
                .font(.headline.monospacedDigit())
                .contentTransition(.numericText(value: Double(rank ?? 0)))
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: rank)
        }
    }
#endif
