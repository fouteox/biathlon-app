#if DEBUG
    import BiathlonKit
    import SwiftUI

    // MARK: - Orders

    /// Everyone in one order that moves a row only when its athlete is timed, each by their standing at
    /// their own last timing point, the "current rank at last split" of a TV graphic.
    ///
    /// Head to head, in a pursuit, a mass start or a relay, as the IBU ranks a race stopped on the way
    /// (ECR 9.2.8): the further point first, then the time there, which is the order on the course.
    /// With an interval start, a sprint or an individual, by rank at that point, the further point
    /// first among equal ranks: the leaders at each point on top, the furthest first. There, an athlete
    /// timed takes their place among the others, who stay put: one beaten at their own point keeps
    /// their row, its rank one more, until their next point. Once all have finished, the results.
    final class LabVirtualOrder {
        private typealias Key = (rank: Int, point: Int, time: Duration, start: Int)

        private var order: [String] = []
        /// Each athlete's last point when the order was last set.
        private var lastPoint: [String: String] = [:]
        private var date: Date?

        func order(of race: LiveRace, course: LabCourse) -> [String] {
            if course.timesFromFirstStart { return Self.headToHead(race) }
            let indices = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            var keys: [String: Key] = [:]
            for (start, athlete) in race.athletes.enumerated() {
                keys[athlete.bib] =
                    if let last = athlete.passings.last, let point = indices[last.point] {
                        (last.rank, -point, last.time, start)
                    } else {
                        (.max, 0, .zero, start)
                    }
            }
            func before(_ a: String, _ b: String) -> Bool {
                guard let a = keys[a], let b = keys[b] else { return false }
                return (a.rank, a.point, a.time, a.start) < (b.rank, b.point, b.time, b.start)
            }
            let now = race.updatedAt ?? .distantFuture
            // At first, played back or for another race: everyone in place at once.
            if Set(race.athletes.map(\.bib)) != Set(order) || date.map({ now < $0 }) == true {
                order = race.athletes.map(\.bib).sorted(by: before)
            } else {
                // Those timed since, in the order they were, each before the first that comes after them.
                let timed = race.athletes.filter { ($0.passings.last?.point ?? "") != lastPoint[$0.bib] }
                    .map { athlete in
                        (
                            bib: athlete.bib,
                            at: athlete.passings.last.flatMap { course.date(of: $0, by: athlete, in: race) }
                        )
                    }
                    .sorted { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
                for athlete in timed {
                    order.removeAll { $0 == athlete.bib }
                    let place = order.firstIndex { before(athlete.bib, $0) } ?? order.count
                    order.insert(athlete.bib, at: place)
                }
            }
            date = now
            lastPoint = Dictionary(uniqueKeysWithValues: race.athletes.map { ($0.bib, $0.passings.last?.point ?? "") })
            return order
        }

        /// The further point first, then the time there; those not yet timed after, in start order.
        static func headToHead(_ race: LiveRace) -> [String] {
            let indices = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            let keyed = race.athletes.enumerated().map { start, athlete in
                let last = athlete.passings.compactMap { passing in indices[passing.point].map { ($0, passing.time) } }
                    .max { $0.0 < $1.0 }
                return (bib: athlete.bib, point: -(last?.0 ?? -1), time: last?.1 ?? .zero, start: start)
            }
            return keyed.sorted { ($0.point, $0.time, $0.start) < ($1.point, $1.time, $1.start) }.map(\.bib)
        }
    }

    /// The rows on screen: the standings', and those set aside below them, out of the race.
    struct LabShownRows: Hashable {
        var main: [String] = []
        var aside: [String] = []
    }

    /// Who is out of the race, and since when the reader knows it. A row whose athlete leaves the race
    /// stays in place a moment, dimmed with the reason, then goes to the section below, never at once.
    /// A lapped athlete keeps their place at their last time, as the IBU and the FIS rank them; those
    /// already out when the screen opens are below from the start.
    final class LabOutWatch {
        private var seen: [String: Date] = [:]
        private var watching = false

        /// `order` with those out of the race set aside but the lapped and the `kept`: those timed at
        /// the point the standings hold, whose time there stands.
        func split(_ order: [String], model: LabModel, keeping kept: Set<String> = []) -> LabShownRows {
            let race = model.race
            let now = model.raceNow
            // Ten seconds of the reader's, at any speed.
            let grace = 10 * max(1, model.clock.rate)
            let out = race.athletes.filter { $0.irm != nil }
            let outBibs = Set(out.map(\.bib))
            seen = seen.filter { outBibs.contains($0.key) }
            for athlete in out where seen[athlete.bib] == nil {
                seen[athlete.bib] = watching ? now : .distantPast
            }
            watching = true
            let aside = Set(
                out.filter { athlete in
                    athlete.irm != "LAP" && !kept.contains(athlete.bib)
                        && now >= (seen[athlete.bib] ?? .distantPast) + grace
                }
                .map(\.bib))
            return LabShownRows(
                main: order.filter { !aside.contains($0) }, aside: race.athletes.map(\.bib).filter(aside.contains))
        }
    }

    /// How the stable standings say why an athlete is out of the race.
    enum LabOut {
        /// "Abandon", "Non partant", "Doublé"…
        static func reason(_ irm: String) -> String {
            switch irm {
            case "DNS": "Non partant"
            case "DNF": "Abandon"
            case "LAP": "Doublé"
            case "DSQ": "Disqualifié"
            default: irm
            }
        }

        /// The reason and where the athlete was last timed: "Abandon · tir 1".
        static func caption(of athlete: LiveRace.Athlete, in race: LiveRace) -> String {
            let reason = reason(athlete.irm ?? "")
            guard let last = athlete.passings.last.flatMap({ passing in race.points.first { $0.id == passing.point } })
            else { return reason }
            return "\(reason) · \(LabText.point(last, in: race).lowercased())"
        }
    }

    // MARK: - Lines

    /// A line of the stable standings, whichever order it stands in.
    struct LabStableLine {
        let athlete: LiveRace.Athlete
        let rank: Int?
        /// At full strength: in the race, and timed where the standings rank them.
        let strong: Bool
        let caption: String
        /// The time or the gap, and a word under it.
        let standing: (top: String, bottom: String)?
        /// In the slot without a standing: the start time, the km, "DNF"…
        let note: String?
        let live: LabLiveState
        let fresh: Bool
    }

    extension LabStableLine {
        /// At the point the standings hold, as the single list's rows.
        init(row: LabPointBoard.Row, fresh: Bool, laps: Int, race: LiveRace) {
            let timed = row.passing != nil
            athlete = row.athlete
            rank = row.passing?.rank
            strong = timed && row.athlete.irm == nil
            live = row.live
            self.fresh = fresh
            standing = row.passing.map { ($0.time.raceTime, row.gap?.raceGap ?? " ") }
            if let irm = row.athlete.irm {
                caption = LabOut.caption(of: row.athlete, in: race)
                note = timed ? nil : irm
            } else if row.live.isOnRange {
                caption = row.live.place
                note = nil
            } else if timed {
                caption = row.shootings ?? ""
                note = nil
            } else {
                caption =
                    switch row.live {
                    case .waiting: "Dossard \(row.athlete.bib)"
                    case .course(_, let lap): "Tour \(lap) sur \(laps)"
                    case .penaltyLoop(let loops, let after): "Tir \(after) · \(LabText.misses(loops))"
                    default: row.live.place
                    }
                note = Self.note(row.live)
            }
        }

        /// At the athlete's own last point: their rank and gap there, the point named under the gap,
        /// where they are now under their name.
        init(virtual athlete: LiveRace.Athlete, live: LabLiveState, fresh: Bool, race: LiveRace) {
            let passing = athlete.passings.last
            let point = passing.flatMap { passing in race.points.first { $0.id == passing.point } }
            self.athlete = athlete
            self.live = live
            self.fresh = fresh
            rank = athlete.irm == nil ? passing?.rank : nil
            strong = passing != nil && athlete.irm == nil
            if let irm = athlete.irm {
                caption = LabOut.caption(of: athlete, in: race)
                standing = nil
                note = irm
                return
            }
            standing = passing.map { passing in
                (
                    passing.behind > .zero ? passing.behind.raceGap : passing.time.raceTime,
                    point.map { LabText.at($0, in: race) } ?? " "
                )
            }
            note = standing == nil ? Self.note(live) : nil
            let done = athlete.shootings.filter(\.done)
            caption =
                switch live {
                case .waiting: "Dossard \(athlete.bib)"
                case .finished where !done.isEmpty:
                    "Arrivé · " + done.map { String($0.penalties) }.joined(separator: "+")
                default: live.place
                }
        }

        /// What an athlete not timed where the standings rank them is doing, but the range's targets.
        private static func note(_ live: LabLiveState) -> String? {
            switch live {
            case .waiting(let start): start.map(LabText.clockTime)
            case .course(let km, _): LabText.km(km)
            case .penaltyLoop(let loops, _): LabText.penaltyLoop(loops)
            case .finished: "Arrivé"
            case .out(let irm): irm
            case .range: nil
            }
        }
    }

    /// The stable standings' lines and the order they should take.
    struct LabStableContent {
        let lines: [String: LabStableLine]
        let target: LabShownRows
        /// How many are timed at the point held, none in the virtual standings.
        var timed = 0

        /// Everyone by their own last point, in `virtual`'s order.
        init(model: LabModel, virtual: LabVirtualOrder, watch: LabOutWatch) {
            let race = model.race
            let live = model.liveStates()
            let now = model.raceNow
            var lines: [String: LabStableLine] = [:]
            for athlete in race.athletes {
                let date = athlete.passings.last.flatMap { passing in
                    model.course.date(of: passing, by: athlete, in: race)
                }
                lines[athlete.bib] = LabStableLine(
                    virtual: athlete, live: live[athlete.bib] ?? .waiting(start: athlete.start),
                    fresh: date.map { now.timeIntervalSince($0) < model.freshness } ?? false, race: race)
            }
            self.lines = lines
            target = watch.split(virtual.order(of: race, course: model.course), model: model)
        }

        /// At `point`, held: those timed there by rank, then the others, who keep their row until they
        /// pass it. Those others in start order, or `untimedByPrevious` by rank at the point before, the
        /// order on the course head to head.
        init(model: LabModel, point: LiveRace.Point?, untimedByPrevious: Bool, watch: LabOutWatch) {
            let race = model.race
            let now = model.raceNow
            let board = LabPointBoard(model: model, point: point)
            let previous = point.flatMap { point -> LiveRace.Point? in
                let points = model.course.points(ofLeg: point.leg ?? 1, in: race)
                return points.firstIndex(of: point).flatMap { $0 > 0 ? points[$0 - 1] : nil }
            }
            var lines: [String: LabStableLine] = [:]
            var keys: [String: (group: Int, rank: Int, time: Duration, start: Int)] = [:]
            for (start, athlete) in race.athletes.enumerated() {
                guard let row = board.rows[athlete.bib] else { continue }
                let earlier = untimedByPrevious ? previous.flatMap { athlete.passing(at: $0) } : nil
                // A row that moves is tinted a moment: past the point, or past the one before it.
                let movedAt = row.passing == nil ? previous.flatMap { model.date(of: athlete, at: $0) } : nil
                let fresh =
                    row.fresh || (earlier != nil && movedAt.map { now.timeIntervalSince($0) < model.freshness } == true)
                lines[athlete.bib] = LabStableLine(row: row, fresh: fresh, laps: model.course.laps, race: race)
                keys[athlete.bib] =
                    if let passing = row.passing {
                        (0, passing.rank, passing.time, start)
                    } else if let earlier {
                        (1, earlier.rank, earlier.time, start)
                    } else {
                        (2, 0, .zero, start)
                    }
            }
            let order = race.athletes.map(\.bib).sorted { a, b in
                guard let a = keys[a], let b = keys[b] else { return false }
                return (a.group, a.rank, a.time, a.start) < (b.group, b.rank, b.time, b.start)
            }
            let timedHere = Set(race.athletes.filter { board.rows[$0.bib]?.passing != nil }.map(\.bib))
            self.lines = lines
            timed = timedHere.count
            target = watch.split(order, model: model, keeping: timedHere)
        }
    }

    // MARK: - Rows

    /// A line of the stable standings: rank, flag, name and a caption, then in the same room the time
    /// and gap, the targets while the athlete shoots, or a word on where they are. Dimmed until timed
    /// where the standings rank them, and out of the race, the reason in words.
    struct LabStableRow: View {
        let line: LabStableLine
        let highlighted: Bool
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .headline) private var rankWidth = 36.0
        @ScaledMetric(relativeTo: .subheadline) private var slotWidth = 96.0

        var body: some View {
            RowStack(spacing: 12) { columns in
                HStack(spacing: 12) {
                    LabRank(rank: line.rank)
                        .frame(width: rankWidth, alignment: .leading)
                    NationMark(code: line.athlete.nation)
                        .opacity(line.strong ? 1 : 0.45)
                }
                VStack(alignment: .leading, spacing: 2) {
                    RowName(name: line.athlete.shortName ?? line.athlete.name, highlighted: highlighted)
                        .opacity(line.strong ? 1 : 0.45)
                    // An empty line keeps its height, so that the row keeps its own.
                    Text(verbatim: line.caption.isEmpty ? " " : line.caption)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                slot(columns)
                    .frame(
                        width: columns == .sideBySide ? slotWidth : nil,
                        alignment: columns == .sideBySide ? .trailing : .leading)
            }
            .accessibilityElement(children: .combine)
        }

        /// The same room whatever it shows: the layers all stay, one of them shown.
        private func slot(_ columns: RowColumns) -> some View {
            ZStack(alignment: columns == .sideBySide ? .trailing : .leading) {
                VStack(alignment: columns.trailingAlignment, spacing: 2) {
                    Text(verbatim: line.standing?.top ?? " ")
                        .font(.subheadline.monospacedDigit())
                    Text(verbatim: line.standing?.bottom ?? " ")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .labShown(line.standing != nil && !line.live.isOnRange)
                LabTargets(
                    targets: line.live.shooting?.targets ?? [], shooting: line.live.shooting?.number ?? 0
                )
                .labShown(line.live.isOnRange)
                Text(verbatim: line.note ?? " ")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .labShown(line.standing == nil && !line.live.isOnRange && line.note != nil)
            }
        }
    }

    /// The lines of `ids`, in that order.
    struct LabStableRows: View {
        let ids: [String]
        let lines: [String: LabStableLine]
        @Environment(LabModel.self) private var model

        var body: some View {
            ForEach(ids, id: \.self) { bib in
                if let line = lines[bib] {
                    LabStableRow(line: line, highlighted: model.favorites.contains(line.athlete))
                        .labFresh(line.fresh)
                }
            }
        }
    }

    /// Those out of the race but the lapped, below the standings, once their row has stayed a moment
    /// in place.
    struct LabAsideSection: View {
        let ids: [String]
        let lines: [String: LabStableLine]

        var body: some View {
            if !ids.isEmpty {
                Section {
                    LabStableRows(ids: ids, lines: lines)
                } header: {
                    Text(verbatim: "Hors course")
                } footer: {
                    Text(
                        verbatim:
                            "Une ligne reste un moment à sa place, grisée, avec la raison, avant de venir ici. Un athlète doublé garde sa place à son dernier temps."
                    )
                }
            }
        }
    }

    // MARK: - Motion

    extension View {
        /// `shown` catching up with `target`: a row that moves slides to its place in a quarter of a
        /// second; several move one after the other, from the top, or at once for a new `reference`
        /// unless `cascades` both before and after it. Nothing moves while `held`, the reader's finger
        /// on the list; once let go, the rows take their places at once. Under Reduce Motion, always at
        /// once.
        func labStepped(
            _ target: LabShownRows, in shown: Binding<LabShownRows>, reference: String?, cascades: Bool, held: Bool
        ) -> some View {
            modifier(
                LabSteppedRows(target: target, shown: shown, reference: reference, cascades: cascades, held: held))
        }
    }

    private struct LabSteppedRows: ViewModifier {
        private struct Trigger: Hashable {
            let target: LabShownRows
            let reference: String?
            let held: Bool
        }

        let target: LabShownRows
        @Binding var shown: LabShownRows
        let reference: String?
        let cascades: Bool
        let held: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var applied: (reference: String?, cascades: Bool)?
        @State private var wasHeld = false

        func body(content: Content) -> some View {
            content.task(id: Trigger(target: target, reference: reference, held: held)) {
                await follow()
            }
        }

        private func follow() async {
            guard !held else {
                wasHeld = true
                return
            }
            let first = applied == nil || shown.main.isEmpty
            let newReference = applied.map { $0.reference != reference } ?? false
            let cascade = !newReference || (cascades && applied?.cascades == true)
            let jump = first || reduceMotion || wasHeld || !cascade
            applied = (reference, cascades)
            wasHeld = false
            let steps = LabSteps.steps(from: shown, to: target)
            guard !steps.isEmpty else { return }
            if first || reduceMotion || (jump && steps.count > 1) {
                shown = target
                return
            }
            // A quarter of a second between two, two seconds in all for many.
            let pause = min(0.25, max(0.06, 2 / Double(steps.count)))
            for (index, step) in steps.enumerated() {
                if index > 0 {
                    try? await Task.sleep(for: .seconds(pause))
                    if Task.isCancelled { return }
                }
                withAnimation(.snappy(duration: 0.25)) { shown = step }
            }
        }
    }

    /// The moves from one order to another, one row at a time: first those that leave or arrive, then
    /// each row out of place, from the top, those that keep their order among themselves staying put.
    enum LabSteps {
        static func steps(from old: LabShownRows, to new: LabShownRows) -> [LabShownRows] {
            guard old != new else { return [] }
            var steps: [LabShownRows] = []
            let wanted = Set(new.main)
            var current = old.main.filter(wanted.contains)
            let present = Set(current)
            for (index, bib) in new.main.enumerated() where !present.contains(bib) {
                let after = index > 0 ? current.firstIndex(of: new.main[index - 1]) : nil
                current.insert(bib, at: after.map { $0 + 1 } ?? 0)
            }
            if current != old.main || new.aside != old.aside {
                steps.append(LabShownRows(main: current, aside: new.aside))
            }
            let position = Dictionary(uniqueKeysWithValues: new.main.enumerated().map { ($1, $0) })
            let kept = longestIncreasing(current.compactMap { position[$0] })
            for (index, bib) in new.main.enumerated() where !kept.contains(index) {
                guard let from = current.firstIndex(of: bib) else { continue }
                var next = current
                next.remove(at: from)
                let to = index == 0 ? 0 : next.firstIndex(of: new.main[index - 1]).map { $0 + 1 } ?? 0
                next.insert(bib, at: to)
                guard next != current else { continue }
                current = next
                steps.append(LabShownRows(main: current, aside: new.aside))
            }
            return steps
        }

        /// The values of a longest increasing subsequence of `values`.
        static func longestIncreasing(_ values: [Int]) -> Set<Int> {
            guard !values.isEmpty else { return [] }
            var length = Array(repeating: 1, count: values.count)
            var previous = Array(repeating: -1, count: values.count)
            for i in values.indices {
                for j in 0..<i where values[j] < values[i] && length[j] + 1 > length[i] {
                    length[i] = length[j] + 1
                    previous[i] = j
                }
            }
            var index = length.indices.max { length[$0] < length[$1] } ?? 0
            var kept: Set<Int> = []
            while index >= 0 {
                kept.insert(values[index])
                index = previous[index]
            }
            return kept
        }
    }
#endif
