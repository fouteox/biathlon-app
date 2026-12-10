#if DEBUG
    import BiathlonKit
    import Foundation

    /// The crossings' measures, `-LabCrossingsMeasure YES` with any crossings mockup: whole races of
    /// each format head to head, second by second as the lab follows them, played by each style's
    /// planner on a simulated clock at ×1 and ×4. The report goes to the console and to
    /// `Documents/crossings-measure.txt`.
    enum LabCrossingMeasure {
        static var asked: Bool { UserDefaults.standard.bool(forKey: "LabCrossingsMeasure") }

        /// The race order as `LabRelayBoard` sets it, from the race alone: by the last point any of a
        /// team's legs passed, then the rank there, then the bib, those out of the race last.
        static func order(of race: LiveRace, course: LabCourse) -> [String] {
            let pointIndex = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            var keys: [String: (Int, Int, Int, Int)] = [:]
            for (bib, athletes) in Dictionary(grouping: race.athletes, by: { course.team(of: $0) }) {
                let last = athletes.flatMap { athlete in
                    athlete.passings.compactMap { passing in pointIndex[passing.point].map { ($0, passing.rank) } }
                }
                .max { $0.0 < $1.0 }
                let out = athletes.contains { $0.irm != nil }
                keys[bib] = (out ? 1 : 0, -(last?.0 ?? -1), last?.1 ?? .max, Int(bib) ?? .max)
            }
            return keys.keys.sorted { a, b in
                guard let a = keys[a], let b = keys[b] else { return false }
                return a < b
            }
        }

        /// A whole race second by second: the order at each second, and how many passings it brought.
        struct Timeline {
            var orders: [[String]] = []
            var passings: [Int] = []
        }

        static func timeline(of format: SampleRaceRun.Format) -> Timeline {
            let start = Date(timeIntervalSinceReferenceDate: 0)
            let run = SampleRaceRun(start: start, format: format)
            let course = LabCourse(run: run)
            let seconds = Int(run.end.timeIntervalSince(start).rounded(.up)) + 1
            var timeline = Timeline()
            var passed = 0
            for second in 0...seconds {
                let race = run.race(at: start + TimeInterval(second))
                let count = race.athletes.reduce(0) { $0 + $1.passings.count }
                timeline.orders.append(order(of: race, course: course))
                timeline.passings.append(count - passed)
                passed = count
            }
            return timeline
        }

        typealias Update = (at: TimeInterval, order: [String])

        /// The orders the lab shows at `rate`, each with the reader's date it comes at: its loop wakes
        /// every tenth of a second, or twentieth, and takes the race at the second it reached.
        static func updates(of timeline: Timeline, rate: Double) -> [Update] {
            let tick = min(0.1, max(0.05, 1 / rate))
            var updates: [Update] = []
            var step = 0
            while true {
                let second = Int((Double(step) * tick * rate).rounded(.down))
                guard second < timeline.orders.count else { break }
                if timeline.orders[second] != updates.last?.order {
                    updates.append((Double(step) * tick, timeline.orders[second]))
                }
                step += 1
            }
            return updates
        }

        struct Played {
            let phase: LabCrossingPhase
            let before: [String]
        }

        /// Every phase `style` begins for `updates`, in order, and for each update after the first how
        /// long until its moves are over on screen: until a phase that brings the list to its order,
        /// or a later one's, has slid.
        static func play(_ style: LabCrossingStyle, _ updates: [Update]) -> (played: [Played], shown: [TimeInterval]) {
            var planner = LabCrossingPlanner(style: style)
            var played: [Played] = []
            var shown: [TimeInterval] = []
            var waiting: [Int] = []
            func settle(through index: Int, at date: TimeInterval) {
                for update in waiting where update <= index { shown.append(date - updates[update].at) }
                waiting.removeAll { $0 <= index }
            }
            func begin(until date: TimeInterval) {
                while let next = planner.pending.first, next.start <= date {
                    let before = planner.shown
                    _ = planner.begin()
                    played.append(Played(phase: next, before: before))
                    if let reached = waiting.last(where: { updates[$0].order == next.order }) {
                        settle(through: reached, at: next.end)
                    }
                }
            }
            for (index, update) in updates.enumerated() {
                begin(until: update.at)
                planner.receive(update.order, at: update.at, reduceMotion: false)
                if index > 0 { waiting.append(index) }
                if planner.pending.isEmpty { settle(through: index, at: update.at) }
            }
            begin(until: .infinity)
            return (played, shown)
        }

        struct Figures {
            /// For each update, until the list stands still on the race's order of the moment.
            var still: [TimeInterval] = []
            /// Time with this many rows sliding at once, by count.
            var sliding: [Int: TimeInterval] = [:]
            var mostSliding = 0
            var mostMoved = 0
            var jumps = 0
            var rowsJumped = 0
            var slides = 0
        }

        static func figures(_ played: [Played], updates: [Update]) -> Figures {
            var figures = Figures()
            // Rows jumped: a phase that takes its order at once, but the first.
            for item in played where item.phase.motion == .jump {
                figures.jumps += 1
                figures.rowsJumped += LabCrossingPlanner.sliding(from: item.before, to: item.phase.order).count
            }
            figures.slides = played.count { if case .slide = $0.phase.motion { true } else { false } }

            // In motion: each row from the start of a slide that moves it to the end of that slide.
            var events: [(at: TimeInterval, sliding: [String], moved: [String], starts: Bool)] = []
            for item in played {
                guard case .slide = item.phase.motion else { continue }
                let sliding = Array(LabCrossingPlanner.sliding(from: item.before, to: item.phase.order))
                events.append((item.phase.start, sliding, item.phase.moved, true))
                events.append((item.phase.end, sliding, item.phase.moved, false))
            }
            events.sort { ($0.at, $0.starts ? 1 : 0) < ($1.at, $1.starts ? 1 : 0) }
            var slidingCount: [String: Int] = [:]
            var movedCount: [String: Int] = [:]
            var previous = events.first?.at ?? 0
            for event in events {
                let span = event.at - previous
                let now = slidingCount.count
                if now > 0, span > 0 { figures.sliding[now, default: 0] += span }
                previous = event.at
                for bib in event.sliding {
                    slidingCount[bib, default: 0] += event.starts ? 1 : -1
                    if slidingCount[bib] == 0 { slidingCount[bib] = nil }
                }
                for bib in event.moved {
                    movedCount[bib, default: 0] += event.starts ? 1 : -1
                    if movedCount[bib] == 0 { movedCount[bib] = nil }
                }
                figures.mostSliding = max(figures.mostSliding, slidingCount.count)
                figures.mostMoved = max(figures.mostMoved, movedCount.count)
            }

            // Caught up: the list still, on the race's order of the moment.
            var catches: [TimeInterval] = []
            var segment = 0
            for (index, item) in played.enumerated() {
                let until = index + 1 < played.count ? played[index + 1].phase.start : .infinity
                let from = item.phase.end
                guard from < until else { continue }
                while segment + 1 < updates.count, updates[segment + 1].at <= from { segment += 1 }
                var next = segment
                while next < updates.count, updates[next].at < until {
                    if updates[next].order == item.phase.order { catches.append(max(from, updates[next].at)) }
                    next += 1
                }
            }
            catches.sort()
            for update in updates.dropFirst() {
                guard let caught = catches.first(where: { $0 >= update.at - 1e-9 }) else { continue }
                figures.still.append(caught - update.at)
            }
            return figures
        }

        /// The report, for every format head to head: on the order `LabRelayBoard` sets, or on the one
        /// `make` gives a screen that orders its rows otherwise.
        static func report(
            timeline make: (SampleRaceRun.Format) -> Timeline = { LabCrossingMeasure.timeline(of: $0) }
        ) -> String {
            var lines: [String] = []
            for format in [SampleRaceRun.Format.pursuit, .massStart, .relay] {
                let timeline = make(format)
                let busy = timeline.passings.filter { $0 > 0 }
                lines.append(
                    "== \(format.rawValue): \(timeline.orders.count) s, \(busy.reduce(0, +)) passings in \(busy.count) s"
                )
                lines.append(
                    "passings per second with any: "
                        + histogram(Dictionary(grouping: busy, by: \.self).mapValues(\.count)))
                for rate in [1.0, 30.0] {
                    let updates = updates(of: timeline, rate: rate)
                    var moved: [Int: Int] = [:]
                    var sliding: [Int: Int] = [:]
                    var busiest: [(second: Int, moved: Int, sliding: Int, rows: ClosedRange<Int>)] = []
                    for (old, new) in zip(updates, updates.dropFirst()) {
                        let rows = LabCrossingPlanner.moved(from: old.order, to: new.order).count
                        let room = LabCrossingPlanner.sliding(from: old.order, to: new.order).count
                        moved[rows, default: 0] += 1
                        sliding[room, default: 0] += 1
                        let places = new.order.indices.filter {
                            !old.order.indices.contains($0) || old.order[$0] != new.order[$0]
                        }
                        busiest.append(
                            (Int((new.at * rate).rounded()), rows, room, (places.first ?? 0)...(places.last ?? 0)))
                    }
                    lines.append("×\(Int(rate)) rows moved per update: " + histogram(moved))
                    lines.append("×\(Int(rate)) rows sliding per update: " + histogram(sliding))
                    guard rate == 1 else { continue }
                    let top = busiest.sorted { ($0.moved, $0.sliding) > ($1.moved, $1.sliding) }.prefix(8)
                    lines.append(
                        "busiest, at race second (moved/sliding, rows from 0): "
                            + top.map {
                                "\($0.second) (\($0.moved)/\($0.sliding), \($0.rows.lowerBound)-\($0.rows.upperBound))"
                            }
                            .joined(separator: ", "))
                }
                for rate in [1.0, 4.0] {
                    let updates = updates(of: timeline, rate: rate)
                    // `marked` plays as `together`.
                    for style in LabCrossingStyle.allCases where style != .marked {
                        let (played, shown) = play(style, updates)
                        lines.append(line(style, rate: rate, shown: shown, figures: figures(played, updates: updates)))
                    }
                }
            }
            return lines.joined(separator: "\n")
        }

        private static func line(_ style: LabCrossingStyle, rate: Double, shown: [TimeInterval], figures: Figures)
            -> String
        {
            let busy = figures.sliding.values.reduce(0, +)
            var cumulative = 0.0
            let p95 =
                figures.sliding.keys.sorted().first { count in
                    cumulative += figures.sliding[count] ?? 0
                    return cumulative >= 0.95 * busy
                } ?? 0
            return "×\(Int(rate)) \(style.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0))"
                + " shown p50 \(quantile(shown, 0.5)) p90 \(quantile(shown, 0.9)) max \(quantile(shown, 1))"
                + " | still p90 \(quantile(figures.still, 0.9)) max \(quantile(figures.still, 1))"
                + " | sliding at once max \(figures.mostSliding) p95 \(p95)"
                + " | moved at once max \(figures.mostMoved)"
                + " | slides \(figures.slides) | jumps \(figures.jumps), \(figures.rowsJumped) rows"
        }

        private static func quantile(_ values: [TimeInterval], _ quantile: Double) -> String {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return "-" }
            return String(format: "%.2f", sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * quantile))])
        }

        private static func histogram(_ counts: [Int: Int]) -> String {
            let total = counts.values.reduce(0, +)
            let buckets = (0...7).map { bucket -> String in
                let count = bucket < 7 ? counts[bucket] ?? 0 : counts.filter { $0.key >= 7 }.values.reduce(0, +)
                return "\(bucket < 7 ? "\(bucket)" : "7+"): \(count)"
            }
            return buckets.joined(separator: ", ") + " (\(total) in all, largest \(counts.keys.max() ?? 0))"
        }

        /// Writes the report, and checks the order measured against the mockups' on the race at hand.
        static func run(model: LabModel) {
            let same = order(of: model.race, course: model.course) == LabRelayBoard(model: model).order
            let report = "order as LabRelayBoard's: \(same)\n" + report()
            print(report)
            let url = URL.documentsDirectory.appending(path: "crossings-measure.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }
    }
#endif
