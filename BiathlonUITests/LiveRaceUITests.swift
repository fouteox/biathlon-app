import XCTest

/// A race being run, shot by shot: where everyone is on the track, then the standings at the timing
/// point held, or head to head the race order, each athlete's row showing their shooting while they are
/// on the range; then the same race replayed. The athletes one by one, their sheet, the lock and the
/// highlights, are `LiveAthleteUITests`': each class is a job of its own on CI, about as long as the other.
final class LiveRaceUITests: LiveRaceTestCase {
    @MainActor func testRaceShowsWhoShootsOnTheirRowAndTheStandingsAtThePointPicked() throws {
        // The sample's race being run (`--sample-live`), with someone on its range as the app starts
        // and within seconds afterwards (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()

        // Whoever is shooting, on their own row, read as one element with the shooting, the lane and the
        // targets; no range apart, nor a button to open one.
        let shooting = app.descendants(matching: .any).matching(identifier: "standing")
            .matching(NSPredicate(format: "label CONTAINS %@", "at shooting")).matching(.holdsShots).firstMatch
        XCTAssertTrue(shooting.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(shooting.label.contains(", lane "), shooting.label)
        XCTAssertFalse(app.buttons["range-toggle"].exists, "A range apart")
        keepScreenshot(of: app, named: "Live race, shooting on its row")

        // The standings hold a point, in the bar under the list, until the reader picks another:
        // everyone has passed the first, halfway round the first lap, whose distance the race's format
        // tells.
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        let first = try app.pickSplitInMenu(0)
        XCTAssertTrue(app.staticTexts["Standings · \(first)"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, named: "Live race, standings at the first split")

        // A later point has times: the bar offers it, and a tap holds it.
        let next = app.offeredPoint
        XCTAssertTrue(next.waitForExistence(timeout: 5), app.buttons["next-point"].label)
        let offered = try XCTUnwrap(LiveBoard.point(offeredBy: next.label), next.label)
        XCTAssertNotEqual(offered, first)
        next.tap()
        XCTAssertTrue(app.heldPoint(offered).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Standings · \(offered)"].waitForExistence(timeout: 5))

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// The standings at the point held slide a row to its new place without moving the others, and a
    /// row newly timed far below its place comes in at it without travelling: a row that keeps its place
    /// keeps its frame as the order changes elsewhere and as athletes leave the range above, and the list
    /// holds still. Read from one snapshot of the list at a time, once it stands still: its frames are
    /// those on screen, a row's on its way while it slides. The race never moves the point held: a later
    /// point with times is offered in the bar.
    @MainActor func testStandingsRowsKeepTheirPlaceAsTheOrderChangesElsewhere() throws {
        // Five times faster (`--sample-speed`): athletes leave the range until about 50 s after the launch,
        // well after the list is first read, some 25 s after it on the CI's runner; the third split,
        // halfway round the last lap, has its first times at about 70 s, then takes the others as they
        // come, bib 9, the fastest, from eight rows down at about 97 s; the finish has times at about
        // 128 s (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "5"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        let held = try app.pickSplitInMenu(2)

        let list = app.collectionViews.containing(.any, identifier: "held-point").firstMatch
        var last: LiveBoard?
        var still: LiveBoard?
        var reordered = false
        var arrived = false
        var left = false
        let end = Date.now + 120
        while Date.now < end, !(reordered && arrived && left) {
            let board = try LiveBoard(list.snapshot())
            defer { last = board }
            // Read again until it stands still, and whole: a row brought in at its place reads once
            // its words show.
            guard board == last, board.isWhole else { continue }
            defer { still = board }
            XCTAssertEqual(board.point, "Standings · \(held)", "The point held changed")
            guard let before = still, board != before else { continue }
            if board.range < before.range { left = true }
            XCTAssertEqual(board.header, before.header, "The list moved")
            let order = board.rows.map(\.name)
            let was = before.rows.map(\.name)
            if Set(order) == Set(was), order != was { reordered = true }
            for (place, name) in order.enumerated() {
                if let from = was.firstIndex(of: name), from - place > 5 { arrived = true }
            }
            for (place, row) in board.rows.enumerated() where was.indices.contains(place) && was[place] == row.name {
                XCTAssertEqual(
                    board.offset(of: place), before.offset(of: place), "\(row.name) moved from its place")
            }
        }
        XCTAssertTrue(left, "No athlete left the range")
        XCTAssertTrue(reordered, "The standings never changed order")
        XCTAssertTrue(arrived, "No row came from more than five places down")
        keepScreenshot(of: app, named: "Live race, standings at the point held")

        // A later point gets times: offered, the point held stays.
        let later = app.buttons.matching(identifier: "next-point")
            .matching(NSPredicate(format: "isEnabled == true AND NOT (label CONTAINS %@)", ": \(held),")).firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 40), app.buttons["next-point"].label)
        XCTAssertTrue(app.heldPoint(held).exists)
        XCTAssertTrue(app.staticTexts["Standings · \(held)"].exists)

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// Head to head, the race shows in race order, with no point to pick: each row ranked by its place
    /// among those still ranked, the ranks without gaps, and an athlete out of the race at their place,
    /// unranked, with their status.
    @MainActor func testHeadToHeadRaceShowsTheRaceOrder() throws {
        // A mass start (`--sample-format`) twenty times faster: within half a minute bib 7 gives up,
        // told DNF (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "20",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()

        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        // The header may come a moment after the first row, on a loaded machine.
        XCTAssertTrue(app.staticTexts["Race order"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["timing-point"].exists, "A point to pick, head to head")

        let out = rows.matching(NSPredicate(format: "label CONTAINS %@", "Did not finish")).firstMatch
        XCTAssertTrue(out.waitForExistence(timeout: 90), "No athlete told out of the race")
        keepScreenshot(of: app, named: "Live race, race order")

        // From one snapshot: the ranks, from the top, those out of the race without one.
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        var found: [(label: String, top: CGFloat)] = []
        func walk(_ element: any XCUIElementSnapshot) {
            if element.identifier == "race-order" {
                found.append((element.label, element.frame.minY))
            } else {
                element.children.forEach(walk)
            }
        }
        walk(try list.snapshot())
        let labels = found.sorted { $0.top < $1.top }.map(\.label)
        XCTAssertEqual(labels.count, 10, "\(labels)")
        let ranks = labels.compactMap { Int($0.components(separatedBy: ", ")[0]) }
        XCTAssertEqual(ranks.first, 1, "\(labels)")
        for (rank, next) in zip(ranks, ranks.dropFirst()) {
            XCTAssertTrue(next == rank || next == rank + 1, "A gap from \(rank) to \(next): \(labels)")
        }
        let outLabels = labels.filter { $0.contains("Did not finish") }
        XCTAssertEqual(outLabels.count, 1, "\(labels)")
        XCTAssertEqual(ranks.count, labels.count - outLabels.count, "\(labels)")

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// In a mass start, the athlete who gives up folds in place into a single line, then leaves the race
    /// order for the "Out of the race" card below it, the rows above keeping their frames.
    @MainActor func testInAMassStartWhoGivesUpFoldsThenMovesAside() throws {
        try checkOutOfTheRace(format: "mass-start", lapped: false)
    }

    /// In a pursuit as well, while the lapped athlete keeps their place in the race order.
    @MainActor func testInAPursuitWhoGivesUpMovesAsideAndTheLappedKeepTheirPlace() throws {
        try checkOutOfTheRace(format: "pursuit", lapped: true)
    }

    /// Head to head (`--sample-format`) ten times faster: within a minute bib 7 is told DNF, and in a
    /// pursuit bib 10 LAP (`SampleLiveRace`). Read from one snapshot of the list at a time, once it
    /// stands still, as `testStandingsRowsKeepTheirPlaceAsTheOrderChangesElsewhere` reads it.
    @MainActor private func checkOutOfTheRace(format: String, lapped: Bool) throws {
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", format, "--sample-speed", "10",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))

        // At the list's foot, where the athlete out of the race folds and leaves.
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        list.swipeUp(velocity: .fast)
        list.swipeUp(velocity: .fast)
        var last: RaceOrderScreen?
        var still: RaceOrderScreen?
        var folded = false
        var left = false
        var compared = 0
        var lappedSince: Date?
        func done() -> Bool {
            left && (!lapped || lappedSince.map { Date.now.timeIntervalSince($0) > 15 } == true)
        }
        let end = Date.now + 150
        while Date.now < end, !done() {
            let screen = RaceOrderScreen(try list.snapshot())
            defer { last = screen }
            guard screen == last, screen.isWhole else { continue }
            defer { still = screen }
            let height = screen.main.filter { !$0.isOut }.map(\.frame.height).min() ?? 0
            if let out = screen.main.first(where: \.gaveUp) {
                XCTAssertLessThan(out.frame.height, height * 0.75, "Not folded: \(out.label)")
                folded = true
            }
            if let row = screen.main.first(where: \.isLapped) {
                XCTAssertGreaterThanOrEqual(row.frame.height, height - 0.5, "The lapped athlete folded: \(row.label)")
                lappedSince = lappedSince ?? .now
            } else {
                XCTAssertNil(lappedSince, "The lapped athlete left the race order")
            }
            // The athlete out of the race leaves the race order: the rows above keep their frames, the list
            // still.
            guard let before = still, let place = before.main.firstIndex(where: \.gaveUp),
                !screen.main.contains(where: \.gaveUp)
            else { continue }
            left = true
            for above in 0..<place where screen.main.indices.contains(above) {
                guard screen.main[above].name == before.main[above].name else { continue }
                XCTAssertEqual(
                    screen.frame(of: above), before.frame(of: above),
                    "\(screen.main[above].name) moved as the athlete out of the race left")
                compared += 1
            }
        }
        XCTAssertTrue(folded, "No athlete folded out of the race")
        XCTAssertTrue(left, "No athlete left the race order")
        XCTAssertGreaterThan(compared, 0, "No row above the athlete who left to compare")
        if lapped { XCTAssertNotNil(lappedSince, "No athlete lapped") }

        // Below the race order, the athlete who gave up, the lapped athlete still in it.
        list.swipeUp(velocity: .fast)
        list.swipeUp(velocity: .fast)
        let card = app.descendants(matching: .any).matching(identifier: "out-of-race")
        let gaveUp = card.matching(NSPredicate(format: "label CONTAINS %@", "Did not finish")).firstMatch
        XCTAssertTrue(gaveUp.waitForExistence(timeout: 10), "Not in the Out of the race card")
        XCTAssertTrue(app.staticTexts["Out of the race"].exists)
        XCTAssertFalse(card.matching(NSPredicate(format: "label CONTAINS %@", "Lapped")).firstMatch.exists)
        keepScreenshot(of: app, named: "Live race, out of the race (\(format))")

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// Above the standings, the track: a dot for each athlete on one line, and a tap on a dot telling
    /// who it is and, while estimated, how sure the place is, in words. One at a time.
    @MainActor func testSprintTrackTellsTheMarginOfTheDotTapped() throws {
        try assertTrackTellsTheMarginOfADotTapped(arguments: ["--sample-live"])
    }

    /// The same head to head: a mass start, its packs in numbered pills, a tap on one naming an athlete
    /// in it.
    @MainActor func testMassStartTrackTellsTheMarginOfTheDotTapped() throws {
        try assertTrackTellsTheMarginOfADotTapped(arguments: ["--sample-live", "--sample-format", "mass-start"])
    }

    /// Taps along the track's line until a dot estimated between two points tells its margin, "estimated
    /// · within 20 m": a dot just timed, on the range or tapped twice tells none. The line is found from
    /// the line beneath the track, 30 points below it: while the track is the card's only element, it
    /// takes the whole card's frame. The race runs at the speed it is run, every athlete on the course
    /// as long as the taps take: ten times faster, the sprint is over a minute and a half after the
    /// launch, before a slow runner's taps reach a dot (`SampleLiveRace`).
    @MainActor private func assertTrackTellsTheMarginOfADotTapped(arguments: [String]) throws {
        let app = XCUIApplication.launchInEnglish(arguments: arguments)
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()

        let track = app.descendants(matching: .any).matching(identifier: "track").firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(app.staticTexts["On the track"].exists)
        XCTAssertTrue(track.label.hasPrefix("Track"), track.label)
        XCTAssertTrue((track.value as? String)?.contains("racing") == true, "\(track.value ?? "")")

        let selection = app.descendants(matching: .any).matching(identifier: "track-selection").firstMatch
        XCTAssertTrue(selection.exists)
        let line = selection.frame.minY - 30
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var told: String?
        let end = Date.now + 60
        search: while Date.now < end {
            for step in 1..<20 {
                let x = track.frame.minX + track.frame.width * Double(step) / 20
                origin.withOffset(CGVector(dx: x, dy: line)).tap()
                // Read once: the line tells the athlete anew at each estimate, twice a second.
                let read = selection.label
                if read.contains("estimated · within ") {
                    told = read
                    break search
                }
            }
        }
        let label = try XCTUnwrap(told, "No dot tapped told its margin")
        XCTAssertNotNil(label.range(of: #"within \d+ m"#, options: .regularExpression), label)
        keepScreenshot(of: app, named: "Live race, the track and the athlete tapped")

        try app.performAccessibilityAudit(for: Self.auditTypes)

        // The button beside the athlete named opens their sheet over the race, which leaves them named.
        let open = app.buttons["track-open"]
        XCTAssertTrue(open.label.hasPrefix("Open "), open.label)
        open.tap()
        let sheet = try openedSheet(in: app)
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        // The button beside lets them go, named for them, there only while someone is tapped: never
        // a second "Close" beside the sheet's.
        let closes = app.buttons.matching(identifier: "Close")
        let deselect = app.buttons["track-deselect"]
        XCTAssertTrue(deselect.label.hasPrefix("Deselect "), deselect.label)
        XCTAssertEqual(closes.count, 1)
        deselect.tap()
        XCTAssertTrue(deselect.waitForNonExistence(timeout: 5))
        XCTAssertEqual(closes.count, 1)
    }

    /// The track unfolds on demand from its header to a line for each lap, each athlete on theirs, with
    /// what its marks mean beneath and, the sample's venues having a relief (`CourseRelief.sample`), its
    /// sources; then folds back to one line. One at a time: a sprint's three laps.
    @MainActor func testTheTrackUnfoldsToEveryLapWithItsLegend() throws {
        try checkTrackUnfolds(arguments: [], laps: 3)
    }

    /// Head to head as well: a mass start's five laps.
    @MainActor func testHeadToHeadTheTrackUnfoldsToEveryLap() throws {
        try checkTrackUnfolds(arguments: ["--sample-format", "mass-start"], laps: 5)
    }

    /// The button in the track's header says what it does and what the card shows. Unfolded, VoiceOver
    /// hears every lap, how many on each, as the lines show them; the legend shows, the relief's sources
    /// with it; a tap on a dot on a lap's line tells who it is. The header holds still where the reader
    /// tapped, the card growing beneath it, and the card is back as it was once folded. The track's
    /// element starts where the drawing does; folded, as the card's only element, it takes the card's
    /// whole frame. The race runs at the speed it is run, as `assertTrackTellsTheMarginOfADotTapped`
    /// has it.
    @MainActor private func checkTrackUnfolds(arguments: [String], laps: Int) throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live"] + arguments)
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()

        let track = app.descendants(matching: .any).matching(identifier: "track").firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let toggle = app.buttons["track-toggle"]
        XCTAssertTrue(toggle.exists)
        XCTAssertEqual(toggle.label, "Unfold the track")
        XCTAssertEqual(toggle.value as? String, "One line")
        let legend = app.descendants(matching: .any).matching(identifier: "track-legend").firstMatch
        let relief = app.descendants(matching: .any).matching(identifier: "track-relief").firstMatch
        XCTAssertFalse(legend.exists)
        XCTAssertFalse(relief.exists)
        let header = try still(toggle)
        let folded = try still(track)

        toggle.tap()
        XCTAssertTrue(legend.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Fold the track")
        XCTAssertEqual(toggle.value as? String, "Every lap")
        XCTAssertTrue(legend.label.hasPrefix("Solid dot: place timed. Pale dot: place estimated"), legend.label)
        XCTAssertTrue(relief.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(relief.label.contains("Fictional relief, for the sample data"), relief.label)
        let unfolded = try still(track)
        XCTAssertEqual(try still(toggle), header, "The header moved as the track unfolded")
        XCTAssertGreaterThan(unfolded.maxY, folded.maxY)
        let value = try XCTUnwrap(track.value as? String)
        for lap in 1...laps {
            XCTAssertNotNil(value.range(of: #"\b\d+ on lap \#(lap)\b"#, options: .regularExpression), value)
        }
        XCTAssertFalse(value.contains(" on lap \(laps + 1)"), value)
        XCTAssertTrue(track.label.hasPrefix("Track"), track.label)
        keepScreenshot(of: app, named: "Live race, the track unfolded (\(laps) laps)")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // Along the line of each lap the track counts someone on, 54 points from the top of the track and
        // as far apart as its laps leave room for (`TrackLapsGeometry`), until a dot tapped tells who it is.
        let drawn = try still(track)
        let selection = app.descendants(matching: .any).matching(identifier: "track-selection").firstMatch
        let gap: Double = laps > 3 ? 40 : 52
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var told: String?
        let end = Date.now + 60
        search: while Date.now < end {
            for lap in Self.lapsRaced(in: track.value as? String ?? "") {
                for step in 2..<20 {
                    let x = drawn.minX + drawn.width * Double(step) / 20
                    origin.withOffset(CGVector(dx: x, dy: drawn.minY + 54 + gap * Double(lap - 1))).tap()
                    let read = selection.label
                    if read.contains(" · ") {
                        told = read
                        break search
                    }
                }
            }
        }
        let tapped = try XCTUnwrap(told, "No dot tapped on the laps' lines told who it is")
        let deselect = app.buttons["track-deselect"]
        XCTAssertTrue(deselect.waitForExistence(timeout: 5), tapped)
        deselect.tap()
        XCTAssertTrue(deselect.waitForNonExistence(timeout: 5))

        // Wherever the list now stands, the header holds still, and the track is back under it as it was.
        let above = try still(toggle)
        toggle.tap()
        XCTAssertTrue(legend.waitForNonExistence(timeout: 5))
        XCTAssertFalse(relief.exists)
        XCTAssertEqual(toggle.label, "Unfold the track")
        XCTAssertEqual(toggle.value as? String, "One line")
        XCTAssertEqual(try still(toggle), above, "The header moved as the track folded")
        XCTAssertEqual(
            try still(track).offsetBy(dx: 0, dy: header.minY - above.minY), folded,
            "The track isn't back as it was once folded")
        XCTAssertFalse((track.value as? String)?.contains(" on lap ") ?? true)
    }

    /// The laps the unfolded track's `value` counts someone on: 2 of "0 on lap 1, 10 on lap 2, 0 on lap 3".
    private static func lapsRaced(in value: String) -> [Int] {
        value.matches(of: /(\d+) on lap (\d+)/).compactMap { count in
            count.output.1 == "0" ? nil : Int(count.output.2)
        }
    }

    /// The frame of `element` once two reads in a row agree, to a hundredth of a point: the card done
    /// growing or shrinking.
    @MainActor private func still(_ element: XCUIElement) throws -> CGRect {
        var last: CGRect?
        let end = Date.now + 10
        while Date.now < end {
            let frame = element.roundedFrame
            if frame == last { return frame }
            last = frame
            Thread.sleep(forTimeInterval: 0.2)
        }
        return try XCTUnwrap(nil as CGRect?, "\(element) never stood still")
    }

    /// The navigation bar's subtitle says when the race last changed, and for a minute what an update
    /// the standings fade into rather than slide through did, whole at the default text size.
    @MainActor func testTheSubtitleTellsAnUpdateTheStandingsFadeInto() throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "10"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        XCTAssertTrue(app.liveSubtitle(beginning: "Updated at ").waitForExistence(timeout: XCUIApplication.dataTimeout))

        let (words, split) = try toldHoldingTheThirdSplit(in: app)
        let leads = "^.+ leads · \(NSRegularExpression.escapedPattern(for: split)) \\+\\d+$"
        XCTAssertNotNil(words.range(of: leads, options: .regularExpression), words)
        keepScreenshot(of: app, named: "Live race, an update told in the subtitle")

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// In French and in German, the update told fits the subtitle as well.
    @MainActor func testTheSubtitleTellsAnUpdateInFrenchAndGerman() throws {
        for (language, region, leads) in [("fr", "fr_FR", "en tête"), ("de", "de_DE", "führt")] {
            let app = XCUIApplication()
            app.launchArguments += [
                "-AppleLanguages", "(\(language))", "-AppleLocale", region, "--sample-data", "--sample-live",
                "--sample-speed", "10",
            ]
            app.launch()
            let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
            XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
            accessory.tap()

            let (words, split) = try toldHoldingTheThirdSplit(in: app)
            XCTAssertTrue(words.contains(" \(leads) · \(split) +"), words)
            keepScreenshot(of: app, named: "Live race, an update told in the subtitle (\(language))")
            app.terminate()
        }
    }

    /// Holds the third split until the subtitle tells an update, whole, and returns its words and the
    /// split's name as the menu gives it, both with plain spaces.
    @MainActor private func toldHoldingTheThirdSplit(in app: XCUIApplication) throws -> (words: String, split: String) {
        // Ten times faster (`--sample-speed`): the fastest athlete comes first at the third split at about
        // 48 s from eight rows down, after the feed said nothing 43 s: too far to slide, the standings
        // fade (`SampleLiveRace`).
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        let held = try app.pickSplitInMenu(2)
        // The split's name, any space in it as the subtitle may space it.
        let name = NSRegularExpression.escapedPattern(for: Self.plain(held)).replacing(" ", with: ".")
        let told = app.navigationBars.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", ".+ · \(name) \\+.*")
        ).firstMatch
        XCTAssertTrue(told.waitForExistence(timeout: 90), "Never told in the subtitle")
        let words = Self.plain(told.label)

        // Whole: the system's subtitle, cut, takes all the room between the bar's buttons but 16 points
        // each side.
        let buttons = app.navigationBars.firstMatch.buttons.allElementsBoundByIndex.map(\.frame)
            .sorted { $0.minX < $1.minX }
        let first = try XCTUnwrap(buttons.first)
        let last = try XCTUnwrap(buttons.last)
        let room = last.minX - first.maxX - 32
        XCTAssertLessThan(told.frame.width, room, "\(words) is cut")
        return (words, Self.plain(held))
    }

    /// `text` without the subtitle's zero-width space, its no-break spaces plain.
    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: zeroWidthSpace, with: "").replacing(/[\u{00A0}\u{202F}]/, with: " ")
    }

    /// At the largest text size, the subtitle keeps its size from one text to the next as long, "Updated
    /// at 1:42 PM" a minute after "Updated at 1:41 PM", and the title stays in the bar: under iOS 27.2
    /// the system's subtitle grows past the bar unless the two differ in length (`SubtitleText`).
    @MainActor func testTheSubtitleKeepsItsSizeAtTheLargestTextSize() throws {
        // Ten times faster: the race's minute changes every six seconds.
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-speed", "10",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let subtitle = app.liveSubtitle(beginning: "Updated at ")
        XCTAssertTrue(subtitle.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let bar = app.navigationBars.firstMatch
        let title = bar.staticTexts.matching(NSPredicate(format: "NOT (label BEGINSWITH %@)", "Updated at ")).firstMatch

        func read() -> (words: String, subtitle: CGRect, title: CGRect) {
            let words = subtitle.label.replacingOccurrences(of: Self.zeroWidthSpace, with: "")
            return (words, subtitle.roundedFrame, title.roundedFrame)
        }
        var before = read()
        keepScreenshot(of: app, named: "Largest text, before")
        var after = before
        let end = Date.now + 40
        while Date.now < end {
            after = read()
            if after.words != before.words {
                if after.words.utf16.count == before.words.utf16.count { break }
                before = after
            }
            usleep(200_000)
        }
        XCTAssertNotEqual(after.words, before.words, "The subtitle never changed")
        XCTAssertEqual(after.words.utf16.count, before.words.utf16.count, "\(before.words), then \(after.words)")
        keepScreenshot(of: app, named: "Largest text, after")

        // The bar's 16 points, not the caption's 43 at this size, and the title where it was, in the bar.
        XCTAssertLessThan(after.subtitle.height, 25, after.words)
        XCTAssertEqual(after.subtitle.height, before.subtitle.height, after.words)
        XCTAssertEqual(after.title, before.title)
        XCTAssertGreaterThanOrEqual(after.title.minY, bar.frame.minY)
        XCTAssertLessThanOrEqual(after.subtitle.maxY, bar.frame.maxY)
    }

    /// U+200B, which the subtitle may end with: see `SubtitleText`.
    private static let zeroWidthSpace = "\u{200B}"

    /// An athlete's shooting shows on their own row of the standings at the point held, the shots as they
    /// fall, then the result a moment once they leave the range, in the room of the line under the name:
    /// nothing moves. Held at the first split, which everyone has passed, the order never changes: each
    /// row keeps its frame to the point, and the list its place, as athletes come onto the range, shoot
    /// and leave it.
    @MainActor func testAShootingOnItsRowShiftsNothingInTheStandings() throws {
        // Five times faster (`--sample-speed`): someone on the range as the app starts, then athletes
        // coming and going every few seconds, for the first minute (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "5"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        try app.pickSplitInMenu(0)
        let list = app.collectionViews.containing(.any, identifier: "held-point").firstMatch
        try checkNoShift(in: list, rows: "standing", anchor: "held-point", leaving: true)
    }

    /// Head to head as well, in a mass start's race order: its field comes onto the range together and
    /// shoots, each row keeping its frame, and the list its place. Leaving the range times the athlete
    /// at the shooting, which may move their row as any time does: the rows keep their height then.
    @MainActor func testAShootingOnItsRowShiftsNothingInTheRaceOrder() throws {
        // Five times faster (`--sample-speed`): each athlete is on the range for some eight seconds, a
        // dozen snapshots on the CI's runner, from 40 s after the launch, then from over two minutes
        // (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "5",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        try checkNoShift(in: list, rows: "race-order", anchor: "Race order", leaving: false)
    }

    // MARK: Replay

    /// A finished sprint the server kept replays from its screen, from the first start: the live
    /// screen's sections at the player's date, and under the list, in one glass, the point held over
    /// the player. A chapter is a button that goes to it, the previous goes back, the standings follow
    /// the race there and back, and the audit passes.
    @MainActor func testAFinishedSprintReplaysWithItsPlayer() throws {
        let app = XCUIApplication.launchInEnglish()
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertEqual(replay.label, "Replay the race")
        replay.tap()

        // Playing from the first start, at the speed it was run.
        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertEqual(play.label, "Pause")
        let speed = app.buttons["replay-speed"]
        XCTAssertEqual(speed.label, "Playback speed")
        XCTAssertEqual(speed.value as? String, "Normal speed")
        let position = app.descendants(matching: .any).matching(identifier: "replay-position").firstMatch
        XCTAssertEqual(position.label, "Position in the race")
        XCTAssertNotNil(
            (position.value as? String)?.range(
                of: #"^\d+ seconds? of \d+ minutes, Start$"#, options: .regularExpression),
            "\(position.value ?? "")")
        XCTAssertTrue(app.liveSubtitle(beginning: "Replay").exists)
        let tabBar = app.tabBars.firstMatch
        XCTAssertFalse(tabBar.exists && tabBar.isHittable, "The tab bar under the player")

        // The chapters, a button each: the start, the two shootings, the finish.
        let chapters = app.buttons.matching(identifier: "replay-chapter")
        XCTAssertEqual(chapters.allElementsBoundByIndex.map(\.label), ["Start", "Shooting 1", "Shooting 2", "Finish"])
        XCTAssertTrue(chapters["Start"].isSelected)
        XCTAssertTrue((chapters["Start"].value as? String)?.hasPrefix("Playing, ") == true)
        XCTAssertEqual(app.buttons["replay-next"].label, "Go to Shooting 1")

        // The point the standings hold is the player's first line, in the same glass.
        let held = app.buttons["timing-point"]
        XCTAssertTrue(held.waitForExistence(timeout: 5))
        XCTAssertLessThan(held.frame.maxY, chapters["Start"].frame.minY)
        XCTAssertLessThan(chapters["Start"].frame.minY - held.frame.maxY, 30, "The point held floats apart")
        keepScreenshot(of: app, named: "Replay, a sprint from its start")

        // Ten times faster; paused, the button says so.
        speed.tap()
        app.buttons["10 times faster"].tapOnceStill()
        XCTAssertEqual(speed.value as? String, "10 times faster")
        play.tap()
        XCTAssertEqual(play.label, "Play")

        // To the finish: whoever the race timed there, the first ranked.
        chapters["Finish"].tap()
        XCTAssertTrue(chapters["Finish"].isSelected)
        XCTAssertTrue((position.value as? String)?.hasSuffix(", Finish") == true, "\(position.value ?? "")")
        XCTAssertEqual(app.buttons["replay-previous"].label, "Back to Shooting 2")
        XCTAssertFalse(app.buttons["replay-next"].isEnabled)
        let atFinish = try replayedStandings(in: app)
        // A jump, not an update: nothing told in words.
        XCTAssertTrue(app.liveSubtitle(beginning: "Replay").exists, "A jump told as the race going on")
        keepScreenshot(of: app, named: "Replay, a sprint at its finish")

        // Back to the first shooting: the standings follow the race back.
        chapters["Shooting 1"].tap()
        XCTAssertTrue(chapters["Shooting 1"].isSelected)
        XCTAssertEqual(chapters["Finish"].value as? String, "Upcoming")
        XCTAssertEqual(chapters["Start"].value as? String, "Played")
        let atRange = try replayedStandings(in: app)
        XCTAssertNotEqual(atRange, atFinish, "The standings stayed at the finish")
        keepScreenshot(of: app, named: "Replay, a sprint back at its first shooting")

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// Replayed, the track knows the race: a dot between two timing points is placed from the times at
    /// both, never estimated. Paused at the first shooting, a dot tapped tells where it is "between
    /// timing points · within 10 m", where live it says "estimated" (`assertTrackTellsTheMarginOfADotTapped`);
    /// the legend unfolded calls the pale dot not timed.
    @MainActor func testAReplayedTrackSaysTheDotsAreBetweenTimingPointsNeverEstimated() throws {
        try checkReplayedTrackWords(arguments: [], rises: [30, 40, 50, 20, 60], named: "Replay, the track's words")
    }

    /// The same at the largest text size, its words whole.
    @MainActor func testAReplayedTrackSaysTheDotsAreBetweenTimingPointsAtTheLargestTextSize() throws {
        try checkReplayedTrackWords(
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
            rises: [60, 50, 40, 30, 20], named: "Replay, the track's words at the largest text size")
    }

    /// The sprint replayed, paused at its first shooting: a dot tapped, then the track unfolded, its
    /// words read. The line tapped along is one of `rises` points over the line beneath the track, the
    /// likeliest first: each is forty taps, a minute on the CI's runner.
    @MainActor private func checkReplayedTrackWords(
        arguments: [String], rises: [CGFloat], named name: String
    ) throws {
        let app = XCUIApplication.launchInEnglish(arguments: arguments)
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        replay.tap()
        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        play.tap()
        XCTAssertEqual(play.label, "Play")
        let chapters = app.buttons.matching(identifier: "replay-chapter")
        chapters["Shooting 1"].tap()
        XCTAssertTrue(chapters["Shooting 1"].isSelected)

        let track = app.descendants(matching: .any).matching(identifier: "track").firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let selection = app.descendants(matching: .any).matching(identifier: "track-selection").firstMatch
        XCTAssertTrue(selection.exists)
        let held = app.buttons["timing-point"]
        XCTAssertTrue(held.waitForExistence(timeout: 5))
        // At the largest sizes the card above pushes the track under the player's glass.
        try bring(selection, above: held, in: app)
        // The line beneath reserves its room, so the track's line is 30 points over it at the default
        // size, as live, and 60 at the largest: a few heights are tried.
        let below = selection.frame.minY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var told: String?
        let end = Date.now + 60
        search: while Date.now < end {
            for rise in rises {
                for step in 1..<40 {
                    let x = track.frame.minX + track.frame.width * Double(step) / 40
                    origin.withOffset(CGVector(dx: x, dy: below - rise)).tap()
                    let read = selection.label
                    XCTAssertFalse(read.localizedCaseInsensitiveContains("estimated"), read)
                    if read.contains("between timing points · within ") {
                        told = read
                        break search
                    }
                }
            }
        }
        let label = try XCTUnwrap(told, "No dot tapped told it was between two timing points")
        XCTAssertNotNil(label.range(of: #"within \d+ m"#, options: .regularExpression), label)
        let value = try XCTUnwrap(track.value as? String)
        XCTAssertTrue(value.contains("between timing points"), value)
        XCTAssertFalse(value.localizedCaseInsensitiveContains("estimated"), value)

        // Unfolded, the athlete still tapped, the legend says what every pale dot of a replay shares,
        // and VoiceOver both cases: drawn between two passings, or estimated past the last of one who
        // gave up.
        app.buttons["track-toggle"].tap()
        let legend = app.descendants(matching: .any).matching(identifier: "track-legend").firstMatch
        XCTAssertTrue(legend.waitForExistence(timeout: 5))
        let pale =
            "Solid dot: place timed. Pale dot: place not timed, drawn between two timing points from their "
            + "times, or estimated after an athlete's last one."
        XCTAssertTrue(legend.label.hasPrefix(pale), legend.label)
        XCTAssertFalse((track.value as? String)?.localizedCaseInsensitiveContains("estimated") ?? true)
        try bring(legend, above: held, in: app)
        keepScreenshot(of: app, named: name)
    }

    /// Head to head, a mass start replays in race order, no point to hold; the favourite's line comes
    /// into the player's glass while their row is off screen, one bar under the list, never two.
    @MainActor func testAFinishedMassStartReplaysInRaceOrder() throws {
        let app = XCUIApplication.launchInEnglish()
        app.openTab("Calendar")
        let tabs = app.circuitTabs
        XCTAssertTrue(tabs.waitForExistence(timeout: XCUIApplication.dataTimeout))
        tabs.buttons["IBU Cup"].tap()
        try openFinishedRace("Men's Mass Start 60", of: "Skogheim", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        replay.tap()

        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        play.tap()
        let chapters = app.buttons.matching(identifier: "replay-chapter")
        XCTAssertEqual(
            chapters.allElementsBoundByIndex.map(\.label),
            ["Start", "Shooting 1", "Shooting 2", "Shooting 3", "Shooting 4", "Finish"])
        XCTAssertFalse(app.buttons["timing-point"].exists, "A point to pick, head to head")

        chapters["Finish"].tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let atFinish = try Self.elements(of: app.snapshot()).filter { $0.identifier == "race-order" }.map(\.label)
        // A jump, not an update: nothing told in words, no row marked with the places it gained.
        XCTAssertTrue(app.liveSubtitle(beginning: "Replay").exists, "A jump told as the race going on")
        XCTAssertFalse(atFinish.contains { $0.contains(" places") }, "\(atFinish)")
        keepScreenshot(of: app, named: "Replay, a mass start at its finish")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // At the second shooting the ten are within a few metres, one pill on the folded track however
        // wide the card: by the finish, spread out, they make one or not to a point of its width, which
        // the system's margins set (`ReplayTests.packsTheSamplesMassStart`). The track tells VoiceOver
        // the pill it draws, though the player, paused after the jump, never draws the card again.
        chapters["Shooting 2"].tap()
        XCTAssertTrue(chapters["Shooting 2"].isSelected)
        let track = app.descendants(matching: .any).matching(identifier: "track")
            .matching(NSPredicate(format: "value ENDSWITH %@", ", 10 in a pack")).firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: 5), "The track doesn't tell the pill of ten it draws")
        keepScreenshot(of: app, named: "Replay, a mass start's pack on the track")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // At the last shooting, the last, followed: from the list's top, their row is below the screen,
        // their line in the player's glass, right over the chapters.
        chapters["Shooting 4"].tap()
        XCTAssertTrue(chapters["Shooting 4"].isSelected)
        let last = try follow(rowOf: rows, at: .bottom, in: app)
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        list.swipeDown(velocity: .fast)
        list.swipeDown(velocity: .fast)
        let bar = app.buttons["favorite-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "No line once the favorite's row left the screen")
        XCTAssertEqual(app.buttons.matching(identifier: "favorite-bar").count, 1)
        XCTAssertTrue(bar.label.contains(last), bar.label)
        let start = chapters["Start"]
        XCTAssertLessThanOrEqual(bar.frame.maxY, start.frame.minY, "The favorite's line isn't over the player")
        XCTAssertLessThan(start.frame.minY - bar.frame.maxY, 40, "The favorite's line floats apart")
        keepScreenshot(of: app, named: "Replay, the favorite's line in the player")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // Back to the first shooting: the race order follows the race back.
        chapters["Shooting 1"].tap()
        XCTAssertTrue(chapters["Shooting 1"].isSelected)
        func order() throws -> [String] {
            try Self.elements(of: app.snapshot()).filter { $0.identifier == "race-order" }.map(\.label)
        }
        let deadline = Date.now + 5
        while try order() == atFinish, Date.now < deadline {}
        XCTAssertNotEqual(try order(), atFinish, "The race order stayed at the finish")
    }

    /// A race of a season the server didn't keep has no replay: its screen stays as it was.
    @MainActor func testARaceNeverKeptOffersNoReplay() throws {
        let app = XCUIApplication.launchInEnglish()
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 2, in: app)
        XCTAssertTrue(app.buttons["share"].waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertFalse(app.buttons["replay"].waitForExistence(timeout: 3))
    }

    /// An interval start's standings replayed, by label from the top, once they hold still.
    @MainActor private func replayedStandings(in app: XCUIApplication) throws -> [String] {
        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        var last: [String]?
        let end = Date.now + 5
        while Date.now < end {
            let read = rows.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }.map(\.label)
            if read == last { return read }
            last = read
        }
        return try XCTUnwrap(last)
    }
}
