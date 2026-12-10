#if DEBUG
    import BiathlonKit
    import Foundation

    /// The « Pelotons »' measures, `-LabPacksMeasure YES` with any of their mockups: whole races of
    /// each format head to head, second by second as the lab follows them at ×1, each update played
    /// by each style's rule. The report goes to the console and to `Documents/packs-measure.txt`.
    enum LabPackMeasure {
        static var asked: Bool { UserDefaults.standard.bool(forKey: "LabPacksMeasure") }

        /// Where the reader looks, by place: the rows an iPhone shows under the folded track.
        static let visible = 0..<9

        static func report() -> String {
            var lines: [String] = []
            for format in [SampleRaceRun.Format.pursuit, .massStart, .relay] {
                let start = Date(timeIntervalSinceReferenceDate: 0)
                let run = SampleRaceRun(start: start, format: format)
                let course = LabCourse(run: run)
                let favorite =
                    run.race(at: start).athletes.first { $0.athleteID == "BTFRASM02" }.map { course.team(of: $0) }
                let timeline = LabCrossingMeasure.timeline(of: format)
                lines.append("== \(format.rawValue)")
                // An update a second, as the server sends them; then one for 5 s and for 30 s of the
                // race, as after a feed silent that long, a reconnection, or the app back in front.
                for span in [1, 5, 30] {
                    let orders = stride(from: 0, to: timeline.orders.count, by: span).map { timeline.orders[$0] }
                    var updates: [(second: Int, order: [String])] = []
                    for (index, order) in orders.enumerated() where order != updates.last?.order {
                        updates.append((index * span, order))
                    }
                    lines.append("-- an update every \(span) s: \(updates.count - 1) change the order")

                    // What the race does: rows moved, rows sliding, and the largest.
                    var moved: [Int] = []
                    var sliding: [Int] = []
                    // The farthest a row moved travels, in places.
                    var travel: [Int] = []
                    var largest: (second: Int, moved: Int, sliding: Int) = (0, 0, 0)
                    for (old, new) in zip(updates, updates.dropFirst()) {
                        let move = LabPackPlanner.move(from: old.order, to: new.order, style: .groups, visible: visible)
                        moved.append(move.moved.count)
                        sliding.append(move.sliding)
                        let before = Dictionary(uniqueKeysWithValues: old.order.enumerated().map { ($1, $0) })
                        travel.append(
                            new.order.enumerated().compactMap { place, bib in
                                move.moved.contains(bib) ? before[bib].map { abs($0 - place) } : nil
                            }
                            .max() ?? 0)
                        if (move.moved.count, move.sliding) > (largest.moved, largest.sliding) {
                            largest = (new.second, move.moved.count, move.sliding)
                        }
                    }
                    lines.append("rows moved per update: " + histogram(moved))
                    lines.append("rows sliding per update: " + histogram(sliding))
                    lines.append(
                        "farthest travel per update, in places: " + histogram(travel)
                            + "; over 5: \(travel.count { $0 > 5 }), over 10: \(travel.count { $0 > 10 })")
                    lines.append(
                        "updates moving more than \(LabPackPlanner.cap): \(moved.count { $0 > LabPackPlanner.cap }),"
                            + " more than 4: \(moved.count { $0 > 4 }); largest at race second \(largest.second),"
                            + " \(largest.moved) moved, \(largest.sliding) sliding")

                    // What each style sets travelling, and fades.
                    for style in [LabPackStyle.cap, .screen, .summary] {
                        var travelling: [Int] = []
                        var fading: [Int] = []
                        for (old, new) in zip(updates, updates.dropFirst()) {
                            let move = LabPackPlanner.move(
                                from: old.order, to: new.order, style: style,
                                favorites: Set([favorite].compactMap(\.self)), visible: visible)
                            travelling.append(move.travelling.count)
                            fading.append(move.fading.count)
                        }
                        lines.append(
                            "\(style.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) travelling: "
                                + histogram(travelling) + " | fading: \(fading.reduce(0, +)) rows in"
                                + " \(fading.count { $0 > 0 }) updates")
                    }
                }

                // The packs: how many, and how many rows change pack in an update.
                var packCounts: [Int] = []
                var changes: [Int] = []
                var previous: [String: Set<String>] = [:]
                for second in stride(from: 0, to: timeline.orders.count, by: 1) {
                    let race = run.race(at: start + TimeInterval(second))
                    let order = timeline.orders[second]
                    let packs = LabPackPlanner.packs(of: LabPackPlanner.rows(of: race, order: order, course: course))
                    let mates = LabPackPlanner.mates(packs)
                    if !previous.isEmpty, second > 0, order != timeline.orders[second - 1] {
                        let moved = LabCrossingPlanner.moved(from: timeline.orders[second - 1], to: order)
                        changes.append(
                            moved.count { LabPackPlanner.changesPack(from: previous[$0] ?? [], to: mates[$0] ?? []) })
                    }
                    if second % 10 == 0 {
                        packCounts.append(packs.count { if case .course = $0.kind { true } else { false } })
                    }
                    previous = mates
                }
                lines.append("packs on the course, every 10 s: " + histogram(packCounts))
                lines.append("groups: rows changing pack per update, marked: " + histogram(changes))
            }
            return lines.joined(separator: "\n")
        }

        private static func histogram(_ values: [Int]) -> String {
            let counts = Dictionary(grouping: values, by: { min($0, 9) }).mapValues(\.count)
            let sorted = values.sorted()
            let p95 = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * 0.95)]
            return counts.keys.sorted().map { "\($0 == 9 ? "9+" : "\($0)"): \(counts[$0] ?? 0)" }
                .joined(separator: ", ") + " (p95 \(p95), max \(sorted.last ?? 0))"
        }

        static func run(model: LabModel) {
            let report = report()
            print(report)
            let url = URL.documentsDirectory.appending(path: "packs-measure.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }
    }
#endif
