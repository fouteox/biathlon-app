#if DEBUG
    import BiathlonKit
    import Foundation
    import SwiftUI

    /// `--live-lab --lab-measure`: each way of placing a dot set against where the sample says the
    /// athletes really are, over every whole race of every format, printed as a table to the console,
    /// then the app quits. Read it with
    /// `xcrun simctl launch --console-pty <simulator> com.fouteox.biathlon --sample-data --live-lab --lab-measure`.
    /// `--lab-format <format>` measures one format, `--lab-only fluide-approche,juste-profil` some ways,
    /// `--lab-heights 200,3` on heights every 200 m off by 3 m (`LabSurvey`); `--lab-seeds 0,1,2` over
    /// three draws of the sample (`SampleRaceRun.seed`), each format's figures over all of them, then
    /// a line by draw; `--lab-why` adds whose dots jumped most onto the range and from one frame to
    /// the next, and the rule each way learned; `--lab-seek` places the dots at dates out of order
    /// instead (`seek()`).
    ///
    /// Each second of the race, as the lab's model reads it, each athlete is placed at the second,
    /// half a second later, and a frame of 60 before the next second, which the race then updates:
    /// - error, mean and 95th percentile: from the dot to the athlete half a second into each second,
    ///   while the athlete skis the course;
    /// - largest jump per frame: what the dot moves from the frame before a second to the second's,
    ///   when the race updates, or within a second, on the course both times;
    /// - jump onto the range, mean and largest: what the dot had left to the range when the race
    ///   puts the athlete on it;
    /// - held: the share of the dots on the course that move slower than 1 m/s while the athlete skis;
    /// - lag at a point: what the dot had left to a split, the exchange or the finish when the race
    ///   timed the athlete there, negative when past it;
    /// - band: the share of the time the athlete is inside the band where « Piste juste » says they
    ///   are eight times out of ten, and its mean width;
    /// - window: the share of the time the next point times the athlete inside the window where
    ///   « Piste juste » says it will eight times out of ten, and its mean width.
    enum LabMeasure {
        /// A way of placing the dots, as its mockup is named.
        enum Contender: String, CaseIterable {
            case allure = "fluide-allure"
            case peloton = "fluide-peloton"
            case approche = "fluide-approche"
            case replay = "fluide-replay"
            case justeArrivee = "juste-arrivee"
            case justeProfil = "juste-profil"
            case justeReplay = "juste-replay"
            case realisteLisse = "realiste-lisse"
            case realisteAppris = "realiste-appris"
            case realisteAthlete = "realiste-athlete"
            case realisteTir = "realiste-tir"
            case realisteReplay = "realiste-replay"
            case realistePhysique = "realiste-physique"
            case realisteChamp = "realiste-champ"
            case realisteMarge = "realiste-marge"
            case precisTir = "precis-tir"
            case precisReplay = "precis-replay"

            func placing(run: SampleRaceRun, course: LabCourse) -> any LabPlacing {
                switch self {
                case .allure: LabEstimator(method: .pace, course: course)
                case .peloton: LabEstimator(method: .field, course: course)
                case .approche: LabEstimator(method: .approach, course: course)
                case .replay: LabEstimator(method: .replay, course: course, finished: run.race(at: run.end))
                case .justeArrivee: LabTrueEstimator(options: .init(profile: false), run: run, course: course)
                case .justeProfil: LabTrueEstimator(options: .init(profile: true), run: run, course: course)
                case .justeReplay:
                    LabTrueEstimator(options: .init(profile: true, replay: true), run: run, course: course)
                case .realisteLisse:
                    LabTrueEstimator(options: .init(profile: true, realism: .lisse), run: run, course: course)
                case .realisteAppris:
                    LabTrueEstimator(options: .init(profile: true, realism: .appris), run: run, course: course)
                case .realisteAthlete:
                    LabTrueEstimator(options: .init(profile: true, realism: .athlete), run: run, course: course)
                case .realisteTir:
                    LabTrueEstimator(options: .init(profile: true, realism: .tir), run: run, course: course)
                case .realisteReplay:
                    LabTrueEstimator(
                        options: .init(profile: true, replay: true, realism: .appris), run: run, course: course)
                case .realistePhysique:
                    LabTrueEstimator(options: .init(profile: true, realism: .physique), run: run, course: course)
                case .realisteChamp:
                    LabTrueEstimator(options: .init(profile: true, realism: .champ), run: run, course: course)
                case .realisteMarge:
                    LabTrueEstimator(options: .init(profile: true, realism: .marge), run: run, course: course)
                case .precisTir:
                    LabTrueEstimator(
                        options: .init(profile: true, realism: .precis(for: run.format, replay: false)), run: run,
                        course: course)
                case .precisReplay:
                    LabTrueEstimator(
                        options: .init(profile: true, replay: true, realism: .precis(for: run.format, replay: true)),
                        run: run, course: course)
                }
            }
        }

        /// What one way gave on one race.
        struct Result {
            var errors: [Double] = []
            var jump = 0.0
            /// Whose dot made the largest jump, when and where: `--lab-why`.
            var jumpAt = ""
            var rangeJumps: [Double] = []
            /// The largest jumps onto the range, with whose and at which shooting: `--lab-why`.
            var worstRanges: [(jump: Double, bib: String, shooting: Int)] = []
            var held = 0
            var moving = 0
            var lags: [Double] = []
            var covered = 0
            var banded = 0
            var widths = 0.0
            var inWindow = 0
            var windowed = 0
            var windowWidths = 0.0

            /// This one's figures and `other`'s together, as over one longer race.
            mutating func merge(_ other: Result) {
                errors += other.errors
                if other.jump > jump {
                    jump = other.jump
                    jumpAt = other.jumpAt
                }
                rangeJumps += other.rangeJumps
                worstRanges = Array((worstRanges + other.worstRanges).sorted { $0.jump > $1.jump }.prefix(5))
                held += other.held
                moving += other.moving
                lags += other.lags
                covered += other.covered
                banded += other.banded
                widths += other.widths
                inWindow += other.inWindow
                windowed += other.windowed
                windowWidths += other.windowWidths
            }

            /// The mean error and the band's share, for a line by draw.
            var brief: String {
                let mean = errors.isEmpty ? 0 : errors.reduce(0, +) / Double(errors.count)
                let band = banded > 0 ? String(format: " %2.0f %%", 100 * Double(covered) / Double(banded)) : ""
                return String(format: "%5.1f", mean) + band
            }

            var row: [String] {
                let sorted = errors.sorted()
                func metres(_ value: Double) -> String { String(format: "%.1f", value) }
                func mean(_ values: [Double]) -> Double {
                    values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
                }
                let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(0.95 * Double(sorted.count)))]
                return [
                    metres(mean(errors)), metres(p95), String(format: "%.2f", jump),
                    "\(metres(mean(rangeJumps))) / \(metres(rangeJumps.max() ?? 0))",
                    String(format: "%.1f %%", moving > 0 ? 100 * Double(held) / Double(moving) : 0),
                    metres(mean(lags)),
                    banded > 0
                        ? String(
                            format: "%.0f %% / %.0f", 100 * Double(covered) / Double(banded), widths / Double(banded))
                        : "",
                    windowed > 0
                        ? String(
                            format: "%.0f %% / %.0f", 100 * Double(inWindow) / Double(windowed),
                            windowWidths / Double(windowed))
                        : "",
                ]
            }
        }

        static var requested: Bool { ProcessInfo.processInfo.arguments.contains("--lab-measure") }

        /// The formats, ways and draws of the sample the launch asks for: every format and way, the
        /// usual draw, by default.
        static func plan() -> (formats: [SampleRaceRun.Format], contenders: [Contender], seeds: [UInt64]) {
            let formats =
                labLaunchArgument(after: "--lab-format").flatMap(SampleRaceRun.Format.init(rawValue:))
                .map { [$0] } ?? SampleRaceRun.Format.allCases
            let contenders =
                labLaunchArgument(after: "--lab-only").map { list in
                    list.split(separator: ",").compactMap { Contender(rawValue: String($0)) }
                } ?? Contender.allCases
            let seeds = labLaunchArgument(after: "--lab-seeds").map { list in
                list.split(separator: ",").compactMap { UInt64($0) }
            }
            return (formats, contenders, seeds?.isEmpty == false ? seeds ?? [0] : [0])
        }

        /// Every way on the whole race of `format`, as the sample draws it under `seed`, run from a
        /// fixed date; with `--lab-why`, the rule each way learned by the race's end.
        static func measure(
            _ format: SampleRaceRun.Format, contenders: [Contender], seed: UInt64 = 0
        ) async -> [Contender: Result] {
            await SampleRaceRun.$seed.withValue(seed) { await measureDrawn(format, contenders: contenders) }
        }

        private static func measureDrawn(
            _ format: SampleRaceRun.Format, contenders: [Contender]
        ) async -> [Contender: Result] {
            let run = SampleRaceRun(start: Date(timeIntervalSince1970: 1_800_000_000), format: format)
            let course = LabCourse(run: run)
            let placings = contenders.map { $0.placing(run: run, course: course) }
            // When each athlete really reached the end of each stretch they skied.
            let finished = LabTrueTimeline(
                race: run.race(at: run.end), course: course,
                arrival: { run.rangeVisit(of: $0, shooting: $1)?.lowerBound })
            var results = Array(repeating: Result(), count: contenders.count)
            // Each athlete's dot a frame before the second, by way, and their passings then.
            var before: [[String: LabEstimate]] = Array(repeating: [:], count: contenders.count)
            var passings: [String: Int] = [:]
            let frame = 1.0 / 60
            var second = run.start
            while second <= run.end {
                let race = run.race(at: second)
                let middle = second + 0.5
                let truths = Dictionary(
                    uniqueKeysWithValues: race.athletes.map { ($0.bib, run.truth(of: $0.bib, at: middle)) })
                for (number, placing) in placings.enumerated() {
                    var result = results[number]
                    for athlete in race.athletes {
                        let now = placing.estimate(of: athlete, in: race, at: second)
                        if let previous = before[number][athlete.bib] {
                            switch (previous.position.state, now.position.state) {
                            case (.course, .course):
                                let jump = abs(now.position.km - previous.position.km) * 1_000
                                if jump > result.jump {
                                    result.jump = jump
                                    result.jumpAt = String(
                                        format: "dossard %@ à %.0f s, %.3f km, à la seconde", athlete.bib,
                                        second.timeIntervalSince(run.start), now.position.km)
                                }
                            case (.course, .range(let shooting)):
                                let jump = abs(course.rangeKm(shooting) - previous.position.km) * 1_000
                                result.rangeJumps.append(jump)
                                result.worstRanges.append((jump, athlete.bib, shooting))
                                result.worstRanges = Array(result.worstRanges.sorted { $0.jump > $1.jump }.prefix(5))
                            default: break
                            }
                            // Timed at a split, the exchange or the finish since the frame before.
                            if previous.position.state == .course, athlete.passings.count > passings[athlete.bib] ?? 0,
                                let passing = athlete.passings.last,
                                let point = race.points.first(where: { $0.id == passing.point }),
                                point.kind != .shooting
                            {
                                result.lags.append((course.km(of: point, in: race) - previous.position.km) * 1_000)
                            }
                        }
                        let placed = placing.estimate(of: athlete, in: race, at: middle)
                        let next = placing.estimate(of: athlete, in: race, at: second + 1 - frame)
                        before[number][athlete.bib] = next
                        if placed.position.state == .course, next.position.state == .course {
                            let jump = abs(next.position.km - placed.position.km) * 1_000 / ((0.5 - frame) * 60)
                            if jump > result.jump {
                                result.jump = jump
                                result.jumpAt = String(
                                    format: "dossard %@ à %.0f s, %.3f km, dans la seconde", athlete.bib,
                                    second.timeIntervalSince(run.start), placed.position.km)
                            }
                        }
                        guard let truth = truths[athlete.bib], truth.state == .course else { continue }
                        switch placed.position.state {
                        case .waiting, .out: continue
                        default: break
                        }
                        result.errors.append(abs(placed.position.km - truth.km) * 1_000)
                        if placed.position.state == .course, next.position.state == .course {
                            result.moving += 1
                            let speed = (next.position.km - placed.position.km) * 1_000 / (0.5 - frame)
                            if speed < 1 { result.held += 1 }
                        }
                        guard let estimator = placing as? LabTrueEstimator else { continue }
                        let placement = estimator.placement(of: athlete, in: race, at: middle)
                        if let band = placement.band {
                            result.banded += 1
                            result.widths += (band.upperBound - band.lowerBound) * 1_000
                            if band.lowerBound - 0.001 <= truth.km, truth.km <= band.upperBound + 0.001 {
                                result.covered += 1
                            }
                        }
                        if let next = placement.next, let index = finished.index[athlete.bib],
                            finished.runs[index].reached.indices.contains(next.stretch)
                        {
                            result.windowed += 1
                            result.windowWidths += next.window.upperBound.timeIntervalSince(next.window.lowerBound)
                            if next.window.contains(finished.runs[index].reached[next.stretch]) { result.inWindow += 1 }
                        }
                    }
                    results[number] = result
                }
                for athlete in race.athletes { passings[athlete.bib] = athlete.passings.count }
                second += 1
                if Int(second.timeIntervalSince(run.start)) % 300 == 0 { await Task.yield() }
            }
            if ProcessInfo.processInfo.arguments.contains("--lab-why") {
                for (contender, placing) in zip(contenders, placings) {
                    guard let rule = (placing as? LabTrueEstimator)?.learnedRule else { continue }
                    print(
                        String(
                            format: "%@ %@ : règle apprise %.1f / %.1f", contender.rawValue, format.rawValue,
                            rule.climb, rule.descent))
                    guard let power = (placing as? LabTrueEstimator)?.learnedPower else { continue }
                    print(
                        String(
                            format: "%@ %@ : neige %.4f, plat %.2f m/s", contender.rawValue, format.rawValue,
                            power.friction, power.flatSpeed))
                }
            }
            return Dictionary(uniqueKeysWithValues: zip(contenders, results))
        }

        /// The table, as Markdown, every format under every way.
        static func table() async -> String {
            let plan = plan()
            if let rule = LabTrueEstimator.ruleOverride ?? (plan.contenders.contains(.justeProfil) ? .served : nil) {
                print("Règle des hauteurs : \(rule.climb) m de plat par m de montée, \(rule.descent) par m de descente")
            }
            var lines = [
                "| Variante | Format | Moy. m | p95 m | Saut max m/image | Saut au tir moy. / max m | Tenu | Retard au pointage m | Bande 80 % : dedans / largeur m | Fenêtre 80 % : dedans / largeur s |",
                "|---|---|---|---|---|---|---|---|---|---|",
            ]
            var all: [SampleRaceRun.Format: [Contender: Result]] = [:]
            var bySeed: [SampleRaceRun.Format: [Contender: [Result]]] = [:]
            for format in plan.formats {
                let clock = ContinuousClock.now
                for seed in plan.seeds {
                    for (contender, result) in await measure(format, contenders: plan.contenders, seed: seed) {
                        all[format, default: [:]][contender, default: Result()].merge(result)
                        bySeed[format, default: [:]][contender, default: []].append(result)
                    }
                }
                print("\(format.rawValue) mesuré en \(ContinuousClock.now - clock)")
            }
            for contender in plan.contenders {
                for format in plan.formats {
                    guard let result = all[format]?[contender] else { continue }
                    lines.append(
                        "| \(contender.rawValue) | \(format.rawValue) | " + result.row.joined(separator: " | ") + " |")
                }
            }
            // Over several draws, each one's mean error and band's share, to tell a gain from luck.
            if plan.seeds.count > 1 {
                lines.append("")
                lines.append(
                    "| Variante | Format | "
                        + plan.seeds.map { "Tirage \($0) : moy. m, bande" }.joined(separator: " | ")
                        + " |")
                lines.append("|---|---|" + String(repeating: "---|", count: plan.seeds.count))
                for contender in plan.contenders {
                    for format in plan.formats {
                        guard let results = bySeed[format]?[contender] else { continue }
                        lines.append(
                            "| \(contender.rawValue) | \(format.rawValue) | "
                                + results.map(\.brief).joined(separator: " | ") + " |")
                    }
                }
            }
            // `--lab-why`: whose dots jumped most onto the range, by bib and shooting.
            if ProcessInfo.processInfo.arguments.contains("--lab-why") {
                for contender in plan.contenders {
                    for format in plan.formats {
                        guard let result = all[format]?[contender] else { continue }
                        let list = result.worstRanges.map {
                            String(format: "%.0f m dossard %@ tir %d", $0.jump, $0.bib, $0.shooting)
                        }
                        if !list.isEmpty {
                            lines.append("\(contender.rawValue) \(format.rawValue) : " + list.joined(separator: ", "))
                        }
                        lines.append(
                            String(format: "%@ %@ : saut de %.2f m, ", contender.rawValue, format.rawValue, result.jump)
                                + result.jumpAt)
                    }
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    extension LabMeasure {
        /// `--lab-measure --lab-seek`: each « Piste juste » and « Piste réaliste » way placing every
        /// athlete at seconds drawn out of order across the whole race, a little before its start
        /// and after its end too, as a replay's seeks have it, so that whatever an estimator keeps
        /// from one date to another is read back at any other: a line per format and way once
        /// through, the app trapping otherwise.
        static func seek() async -> String {
            let plan = plan()
            var lines: [String] = []
            for format in plan.formats {
                let run = SampleRaceRun(start: Date(timeIntervalSince1970: 1_800_000_000), format: format)
                let course = LabCourse(run: run)
                let span = run.end.timeIntervalSince(run.start) + 120
                for contender in plan.contenders {
                    guard let estimator = contender.placing(run: run, course: course) as? LabTrueEstimator else {
                        continue
                    }
                    // A linear congruential draw, the same on every run.
                    var state: UInt64 = 0x2545_F491_4F6C_DD1D
                    var placed = 0
                    for _ in 0..<60 {
                        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                        let second = (Double(state >> 11) / Double(UInt64(1) << 53) * span - 60).rounded(.down)
                        let date = run.start + second
                        let race = run.race(at: date)
                        for athlete in race.athletes {
                            for offset in [0, 0.99] {
                                _ = estimator.placement(of: athlete, in: race, at: date + offset)
                                placed += 1
                            }
                        }
                        await Task.yield()
                    }
                    lines.append("\(contender.rawValue) \(format.rawValue) : \(placed) placements sans piège")
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    /// What the app shows while it measures: then it prints the table and quits.
    struct LabMeasureView: View {
        var body: some View {
            ContentUnavailableView {
                Label {
                    Text(verbatim: "Mesure en cours")
                } icon: {
                    Image(systemName: "ruler")
                }
            } description: {
                Text(verbatim: "Le tableau s’affiche dans la console, puis l’app se ferme.")
            }
            .task {
                let table =
                    ProcessInfo.processInfo.arguments.contains("--lab-seek")
                    ? await LabMeasure.seek() : await LabMeasure.table()
                print(table)
                let file = URL.temporaryDirectory.appending(path: "lab-measure.md")
                try? table.write(to: file, atomically: true, encoding: .utf8)
                print("Écrit dans \(file.path)")
                fflush(stdout)
                exit(0)
            }
        }
    }
#endif
