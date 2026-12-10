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
            let report = [report(), LabSubtitleMeasure.report(), LabArrivalMeasure.report()].joined(separator: "\n\n")
            print(report)
            let url = URL.documentsDirectory.appending(path: "favori-measure.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - The subtitle against the screen

    /// The navigation bar's subtitle against the rows and the pin, head to head: whole races told every
    /// second, then every 30 s. Each résumé names a row, the favourite's if their place changed, else
    /// who gained most, and its rank then; for each hold, the seconds the subtitle shows a résumé, and
    /// those when the rows and the pin show that row at another rank: the subtitle contradicting the
    /// screen, had it kept the rank. Updated live, the rank would agree, and the arrow beside it would
    /// say a move it didn't make for as many seconds.
    enum LabSubtitleMeasure {
        /// A résumé, at a second of the race, and the row it names with its rank then.
        private struct Told {
            let second: Int
            let bib: String?
            let rank: Int?
            let favorite: Bool
        }

        static let holds = [8, 20, 60]

        static func report() -> String {
            var lines = [
                "== subtitle: résumés; for a hold of 8, 20, 60 s, seconds shown, and seconds the rank named"
                    + " differs from the rows' and the pin's (the favourite's)"
            ]
            for format in [SampleRaceRun.Format.pursuit, .massStart, .relay] {
                for span in [1, 30] { lines.append(line(format: format, span: span)) }
            }
            return lines.joined(separator: "\n")
        }

        private static func line(format: SampleRaceRun.Format, span: Int) -> String {
            let start = Date(timeIntervalSinceReferenceDate: 0)
            let run = SampleRaceRun(start: start, format: format)
            let course = LabCourse(run: run)
            let ledger = LabOutLedger()
            let favorite = run.race(at: start).athletes.first { $0.athleteID == "BTFRASM02" }.map(course.team(of:))
            let length = Int(run.end.timeIntervalSince(start).rounded(.up)) + 1
            var main: [String] = []
            var ranks: [String: Int] = [:]
            // The ranks the rows and the pin show each second: the last update's.
            var screen: [[String: Int]] = []
            var burst: (start: [String], at: Int)?
            var told: [Told] = []
            for second in 0...length {
                if second % span == 0 {
                    let now = start + TimeInterval(second)
                    let race = run.race(at: now)
                    let order = LabOutOrder(race: race, course: course)
                    _ = ledger.note(order.out, at: now)
                    let layout = LabOutLayout(
                        order: order, told: ledger.told, now: now, grace: LabOutLayout.grace(rate: 1), rule: .fold)
                    let racing = { (id: String) in order.out[id] == nil }
                    ranks = LabFinalRanks.ranks(
                        of: layout.main, last: LabFinalRanks.lastPassings(of: race, course: course), out: order.out,
                        relay: course.isRelay)
                    let move = LabFavoriMove(from: main.filter(racing), to: layout.main.filter(racing))
                    if !main.isEmpty, main != layout.main, LabSummaryTrigger.travel.fires(move) {
                        var whole = move
                        if let current = burst, Double(second - current.at) < LabSummaryBurst.joins {
                            whole = LabFavoriMove(from: current.start, to: layout.main.filter(racing))
                            burst?.at = second
                        } else {
                            burst = (main.filter(racing), second)
                        }
                        let mine = favorite.flatMap { bib in whole.shifts[bib].map { (bib: bib, places: $0) } }
                        let star =
                            mine
                            ?? whole.moved.compactMap { bib in whole.places[bib].map { (bib: bib, places: $0) } }
                            .max { $0.places < $1.places }
                        let named = star.flatMap { $0.places != 0 ? $0.bib : nil }
                        told.append(
                            Told(second: second, bib: named, rank: named.flatMap { ranks[$0] }, favorite: mine != nil))
                    }
                    main = layout.main
                }
                screen.append(ranks)
            }
            var parts: [String] = []
            for hold in holds {
                var shown = 0
                var differs = 0
                var differsFavorite = 0
                for (index, summary) in told.enumerated() {
                    let next = index + 1 < told.count ? told[index + 1].second : .max
                    let end = min(summary.second + hold, next, screen.count)
                    shown += end - summary.second
                    guard let bib = summary.bib, summary.rank != nil, summary.second + 1 < end else { continue }
                    let seconds = (summary.second + 1..<end).count { screen[$0][bib] != summary.rank }
                    differs += seconds
                    if summary.favorite { differsFavorite += seconds }
                }
                parts.append("\(hold) s: shown \(shown) s, differs \(differs) s (\(differsFavorite))")
            }
            let favorites = told.count(where: \.favorite)
            return "\(format.rawValue) every \(span) s: \(told.count) résumés, \(favorites) name the favourite | "
                + parts.joined(separator: " | ")
        }
    }

    // MARK: - Times arriving at the point held

    /// With an interval start, the standings at the point held, whole races a second at a time: the
    /// reader following the race, who takes each later point as soon as it has a time, and the reader
    /// holding each point from its first time to the end. How many updates move rows, how many of them
    /// take a newly timed row farther than the rows on screen, and how far; then for each way of showing
    /// such an arrival, how many rows still slide that far, and how many résumés a race tells.
    enum LabArrivalMeasure {
        private struct Count {
            var updates = 0
            var far = 0
            var farRows = 0
            var farthest = 0
            /// Sliding all: the updates that slide a row farther than the rows on screen.
            var farSlid = 0
            /// Told in words, a run of them a few seconds apart one résumé.
            var summaries = 0
            var lastTold: Int?
            /// Arrivals fading into their place: the farthest a row still slides.
            var slidWithArrivals = 0
            var farSlidWithArrivals = 0
            /// The first seconds of the race an arrival travels 15 places or more, and how far: for a
            /// recording.
            var seconds: [String] = []

            mutating func add(_ move: LabFavoriMove, timed: Set<String>, at second: Int) {
                updates += 1
                if move.farthest > LabSummaryTrigger.window { farSlid += 1 }
                let arriving = move.places.filter { abs($0.value) > LabSummaryTrigger.window && timed.contains($0.key) }
                let slid = move.places.filter { arriving[$0.key] == nil }.values.map(abs).max() ?? 0
                slidWithArrivals = max(slidWithArrivals, slid)
                if slid > LabSummaryTrigger.window { farSlidWithArrivals += 1 }
                guard !arriving.isEmpty else { return }
                far += 1
                farRows += arriving.count
                farthest = max(farthest, move.farthest)
                if move.farthest >= 15, seconds.count < 12 { seconds.append("\(second):\(move.farthest)") }
                if lastTold.map({ Double(second - $0) >= LabSummaryBurst.joins }) ?? true { summaries += 1 }
                lastTold = second
            }

            var line: String {
                "\(updates) slides, \(far) carry a row newly timed more than \(LabSummaryTrigger.window) places"
                    + " (\(farRows) rows, farthest \(farthest)) | slid: \(farSlid) updates over"
                    + " \(LabSummaryTrigger.window) | faded in place: \(farSlidWithArrivals) over"
                    + " \(LabSummaryTrigger.window), farthest slid \(slidWithArrivals), 0 résumés | told: \(summaries) résumés"
            }
        }

        static func report() -> String {
            var lines = ["== arrivals at the point held, every second at ×1"]
            for format in [SampleRaceRun.Format.sprint, .individual] {
                let (following, holding) = counts(of: format)
                lines.append("\(format.rawValue) following: " + following.line)
                lines.append("   far, second:places: " + following.seconds.joined(separator: " "))
                lines.append("\(format.rawValue) holding each point: " + holding.line)
            }
            return lines.joined(separator: "\n")
        }

        /// The point's standings as the screen holds them: those timed there by rank, then the others
        /// in start order; those out of the race and not timed there aside.
        private static func standings(_ race: LiveRace, at point: LiveRace.Point) -> [String] {
            let timed = race.athletes.compactMap { athlete in athlete.passing(at: point).map { (athlete.bib, $0) } }
                .sorted { ($0.1.rank, $0.1.time) < ($1.1.rank, $1.1.time) }.map(\.0)
            return timed + race.athletes.filter { $0.passing(at: point) == nil && $0.irm == nil }.map(\.bib)
        }

        private static func counts(of format: SampleRaceRun.Format) -> (following: Count, holding: Count) {
            let start = Date(timeIntervalSinceReferenceDate: 0)
            let run = SampleRaceRun(start: start, format: format)
            let length = Int(run.end.timeIntervalSince(start).rounded(.up)) + 1
            let points = run.race(at: run.end).points
            var following = Count()
            var holding = Count()
            var followed: (point: LiveRace.Point.ID, rows: [String])?
            var held: [LiveRace.Point.ID: [String]] = [:]
            for second in 0...length {
                let race = run.race(at: start + TimeInterval(second))
                for point in points where race.athletes.contains(where: { $0.passing(at: point) != nil }) {
                    let rows = standings(race, at: point)
                    let timed = Set(race.athletes.filter { $0.passing(at: point) != nil }.map(\.bib))
                    if let before = held[point.id], before != rows {
                        holding.add(LabFavoriMove(from: before, to: rows), timed: timed, at: second)
                    }
                    held[point.id] = rows
                    guard point.id == race.latestPoint?.id else { continue }
                    if let before = followed, before.point == point.id, before.rows != rows {
                        following.add(LabFavoriMove(from: before.rows, to: rows), timed: timed, at: second)
                    }
                    followed = (point.id, rows)
                }
            }
            return (following, holding)
        }
    }
#endif
