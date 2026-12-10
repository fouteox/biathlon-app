#if DEBUG
    import BiathlonKit
    import Foundation

    /// The « Favori »'s measures, `-LabFavoriMeasure YES` with any of their mockups: whole races head to
    /// head, the list at its top as it opens, the race told every second as the server tells it, then
    /// every 30 s as after a silent feed. For `combinaison-e` as it was, each mockup and the final
    /// screen: how long the favourite's line is off the rows on screen, and with no trace of them
    /// anywhere; how many updates each tells in words, and in how many résumés once those a few seconds
    /// apart make one; and how many rows still travel more than the rows on screen in one slide. The
    /// report goes to the console and to `Documents/favori-measure.txt`.
    enum LabFavoriMeasure {
        static var asked: Bool { UserDefaults.standard.bool(forKey: "LabFavoriMeasure") }

        /// A screen measured: `combinaison-e` as it was, `nil`, a mockup, or the final screen.
        struct Screen {
            let style: LabFavoriStyle?
            /// The final screen, `combinaison-e` now: the pin, the résumé where it takes no room.
            var final = false

            var name: String { final ? "ecran-final" : style?.name ?? "e-avant" }

            /// The rows at least half on screen under the folded track at the default text size, on an
            /// iPhone 17 Pro, as the probe's `LABROWS` find them: the résumé's line over the board
            /// takes the fifth's sliver, the capsule's bar under the list the fourth.
            var visible: Int {
                switch style {
                case nil: 4
                case .pin, .track, .block: 4
                case .capsule: 3
                }
            }

            /// Whether the screen shows the favourite elsewhere while their line is off screen.
            var standsIn: Bool { final || style.map { $0 != .block } ?? false }

            var trigger: LabSummaryTrigger? { final ? .travel : style?.trigger }
        }

        static let screens =
            [Screen(style: nil)] + LabFavoriStyle.allCases.map { Screen(style: $0) } + [Screen(style: nil, final: true)]

        /// A second of the race as the board shows it.
        private struct Second {
            /// The main card's lines, in the race order or with the ranges' blocks.
            let order: [String]
            let blocks: [String]
            /// The favourite's line in each, `nil` once set aside or absent.
            let favorite: Int?
            let favoriteInBlocks: Int?
            /// The favourite on the range or its penalty loop.
            let shooting: Bool
        }

        /// Each second of the race, the board as the last update told every `span` seconds left it.
        private static func seconds(of format: SampleRaceRun.Format, every span: Int) -> [Second] {
            let start = Date(timeIntervalSinceReferenceDate: 0)
            let run = SampleRaceRun(start: start, format: format)
            let course = LabCourse(run: run)
            let ledger = LabOutLedger()
            let favorite = run.race(at: start).athletes.first { $0.athleteID == "BTFRASM02" }.map(course.team(of:))
            var seconds: [Second] = []
            var board: (order: [String], blocks: [String], favorite: Int?, inBlocks: Int?) = ([], [], nil, nil)
            for second in 0...(Int(run.end.timeIntervalSince(start).rounded(.up)) + 1) {
                let now = start + TimeInterval(second)
                let race = run.race(at: now)
                let stands = LabRangeBlocks.stands(race: race, course: course)
                var shooting = false
                if let favorite, case .shooting = stands[favorite] { shooting = true }
                if second % span == 0 {
                    let order = LabOutOrder(race: race, course: course)
                    _ = ledger.note(order.out, at: now)
                    let layout = LabOutLayout(
                        order: order, told: ledger.told, now: now, grace: LabOutLayout.grace(rate: 1), rule: .fold)
                    // The lines in the race: passing a row out of the race gains none.
                    let main = layout.main.filter { order.out[$0] == nil }
                    let blocks = LabRangeBlocks.lines(main: main, stands: stands)
                    var inBlocks: Int?
                    if let favorite {
                        if case .shooting(let key, _) = stands[favorite] {
                            inBlocks = blocks.lines.firstIndex(of: key.id)
                        } else {
                            inBlocks = blocks.lines.firstIndex(of: favorite)
                        }
                    }
                    board = (main, blocks.lines, favorite.flatMap { main.firstIndex(of: $0) }, inBlocks)
                }
                seconds.append(
                    Second(
                        order: board.order, blocks: board.blocks, favorite: board.favorite,
                        favoriteInBlocks: board.inBlocks, shooting: shooting))
            }
            return seconds
        }

        static func report() -> String {
            var lines: [String] = []
            for format in [SampleRaceRun.Format.pursuit, .massStart, .relay] {
                for span in [1, 30] {
                    let seconds = seconds(of: format, every: span)
                    if span == 1 { lines.append("== \(format.rawValue): \(seconds.count) s") }
                    lines.append("-- told every \(span) s")
                    for screen in screens {
                        lines.append(line(screen, seconds: seconds, span: span))
                    }
                }
            }
            return lines.joined(separator: "\n")
        }

        private static func line(_ screen: Screen, seconds: [Second], span: Int) -> String {
            let blocks = screen.style?.blocks ?? false
            // Each second, the update it shows: the last the feed told.
            var offScreen = 0
            var offShooting = 0
            var traceless = 0
            // Off screen while shooting, having come onto the range on screen: sunk by those leaving it.
            var sunk = 0
            var cameOnScreen = false
            var wasShooting = false
            for second in seconds {
                let place = blocks ? second.favoriteInBlocks : second.favorite
                let off = place.map { $0 >= screen.visible } ?? false
                if second.shooting, !wasShooting { cameOnScreen = !off && place != nil }
                wasShooting = second.shooting
                guard off else { continue }
                offScreen += 1
                if second.shooting { offShooting += 1 }
                if second.shooting, cameOnScreen { sunk += 1 }
                if !screen.standsIn { traceless += 1 }
            }
            // Each update that changes the order: told in words, or slid.
            let updates = stride(from: 0, to: seconds.count, by: span).map { seconds[$0] }
            var changes = 0
            var told: [LabSummaryTrigger: Int] = [:]
            var far = 0
            var farUpdates = 0
            var farthest = 0
            // The résumés: an update told joins the one before if a few seconds of the race's, at ×1
            // the reader's, apart.
            var summaries = 0
            var lastTold: Int?
            for (index, (before, after)) in zip(updates, updates.dropFirst()).enumerated() {
                let (old, new) = blocks ? (before.blocks, after.blocks) : (before.order, after.order)
                guard old != new else { continue }
                changes += 1
                let second = (index + 1) * span
                // The race order's moves tell how much changed; the board's lines are what slide.
                let order = LabFavoriMove(from: before.order, to: after.order)
                let move = LabFavoriMove(from: old, to: new)
                for trigger in LabSummaryTrigger.allCases where trigger.fires(order) { told[trigger, default: 0] += 1 }
                if let trigger = screen.trigger, trigger.fires(order) {
                    if lastTold.map({ Double(second - $0) >= LabSummaryBurst.joins }) ?? true { summaries += 1 }
                    lastTold = second
                }
                // `combinaison-e` as it was slides every update every second, and takes a silent
                // feed's at once as a seek; the others slide those they don't tell.
                let slides: Bool
                if let trigger = screen.trigger {
                    slides = !trigger.fires(order)
                } else {
                    slides = span == 1
                }
                guard slides else { continue }
                let travelling = move.places.values.filter { abs($0) > LabSummaryTrigger.window }
                far += travelling.count
                if !travelling.isEmpty { farUpdates += 1 }
                farthest = max(farthest, move.farthest)
            }
            let mine = screen.trigger.map { told[$0] ?? 0 }
            let words =
                mine.map { "\($0) told in words, \(summaries) résumés" }
                ?? (span == 1 ? "all slid" : "\(changes) taken at once, unmarked")
            return screen.name.padding(toLength: 15, withPad: " ", startingAt: 0)
                + " off screen \(offScreen) s (shooting \(offShooting) s, sunk \(sunk) s), no trace \(traceless) s"
                + " | \(changes) updates, \(words)"
                + " (by count \(told[.count] ?? 0), by travel \(told[.travel] ?? 0))"
                + " | slid over 5 places: \(far) rows in \(farUpdates) updates, farthest slid \(farthest)"
        }

        static func run() {
            let report = report()
            print(report)
            let url = URL.documentsDirectory.appending(path: "favori-measure.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }
    }
#endif
