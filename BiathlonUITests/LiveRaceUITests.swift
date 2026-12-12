import XCTest

/// A race being run, shot by shot: where everyone is on the track, then the standings at the timing
/// point held, or head to head the race order, each athlete's row showing their shooting while they are
/// on the range.
final class LiveRaceUITests: XCTestCase {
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
        let split = try app.splitInMenu(0)
        let first = split.label
        split.tap()
        XCTAssertTrue(app.heldPoint(first).waitForExistence(timeout: 5))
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
        let third = try app.splitInMenu(2)
        let held = third.label
        third.tap()
        XCTAssertTrue(app.heldPoint(held).waitForExistence(timeout: 5))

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
        try auditClearOfTheBar(app)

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

    /// The audit, as strict as elsewhere, where the bar of the point held lets it read the screen. The
    /// bar floats over the standings, and through its glass the audit can read the words of a row right
    /// at its edge as text no element says, naming no element; a few points further it reads nothing
    /// there. Should that be all it finds, the list moves a little and the audit runs again, the track
    /// and its legend still in view. A workaround for issue #234: once it is fixed, the audit runs once.
    @MainActor private func auditClearOfTheBar(_ app: XCUIApplication) throws {
        var underTheBar = false
        try app.performAccessibilityAudit(for: Self.auditTypes) { issue in
            guard issue.auditType == .elementDetection, issue.element == nil else { return false }
            underTheBar = true
            return true
        }
        guard underTheBar else { return }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        start.press(
            forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -30)), withVelocity: 40,
            thenHoldForDuration: 0.5)
        try app.performAccessibilityAudit(for: Self.auditTypes)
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
        let third = try app.splitInMenu(2)
        let held = third.label
        third.tap()
        XCTAssertTrue(app.heldPoint(held).waitForExistence(timeout: 5))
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

    /// A tap on a row of a mass start's race order opens that athlete's sheet over the race, and no
    /// other's, whose button leads to their profile: one step back is the race. The board is one row of
    /// the list, which would follow every link in it on a tap.
    @MainActor func testARowOfTheRaceOrderOpensItsAthletesSheetThenProfile() throws {
        // A hundred times slower (`--sample-speed`): the rows stay where they are while one is tapped.
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "0.01",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        try checkARowOpensItsAthletesSheetThenProfile(
            app.descendants(matching: .any).matching(identifier: "race-order"), in: app, format: "mass start")
    }

    /// As in an interval start's standings at the point held.
    @MainActor func testARowOfTheStandingsOpensItsAthletesSheetThenProfile() throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "0.01"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        // Everyone has passed the first split, halfway round the first lap.
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        let split = try app.splitInMenu(0)
        let first = split.label
        split.tap()
        XCTAssertTrue(app.heldPoint(first).waitForExistence(timeout: 5))
        try checkARowOpensItsAthletesSheetThenProfile(
            app.descendants(matching: .any).matching(identifier: "standing"), in: app, format: "sprint")
    }

    /// Taps the second of `rows` on screen: the athlete's sheet opens over the race, headed with their
    /// name, with the points they passed; VoiceOver's actions on the row name it. Its button closes it
    /// for their profile, titled with their name, and one step back the board shows again.
    @MainActor private func checkARowOpensItsAthletesSheetThenProfile(
        _ rows: XCUIElementQuery, in app: XCUIApplication, format: String
    ) throws {
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: XCUIApplication.dataTimeout))
        let window = app.windows.firstMatch.frame
        let shown = rows.allElementsBoundByIndex.filter { window.contains($0.frame) }.sorted {
            $0.frame.minY < $1.frame.minY
        }
        XCTAssertGreaterThan(shown.count, 2, "\(shown.map(\.label))")
        let row = shown[1]
        // "FERRATI" of "FERRATI M.", which the athlete's screen's title has: "FERRATI Marco".
        let family = try XCTUnwrap(LiveBoard.name(in: row.label).components(separatedBy: " ").first, row.label)
        row.tap()

        let sheet = try openedSheet(in: app)
        XCTAssertTrue(sheet.label.contains(family), "Not \(family)'s sheet: \(sheet.label)")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "athlete-passing").firstMatch.exists)
        keepScreenshot(of: app, named: "Live race, an athlete's sheet (\(format))")
        sheet.swipeUp()
        keepScreenshot(of: app, named: "Live race, an athlete's sheet at its full height (\(format))")
        // At its full height: at its medium one, the audit reads the race shown behind the sheet as text
        // no element says, naming none, though VoiceOver rightly leaves the screen under a sheet alone.
        try app.performAccessibilityAudit(for: Self.auditTypes)
        app.buttons["athlete-profile"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "The sheet stayed over the profile")

        let title = app.navigationBars.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", family))
            .firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Not \(family)'s screen")
        app.navigationBars.buttons["BackButton"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Still \(family)'s screen")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "Not back to the race")
        XCTAssertFalse(app.navigationBars.buttons["BackButton"].exists, "Another screen above the race")
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable, "Not back to the race")

        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// The head of the athlete's sheet just opened over the race, once it shows.
    @MainActor private func openedSheet(in app: XCUIApplication) throws -> XCUIElement {
        let header = app.descendants(matching: .any).matching(identifier: "athlete-race-header").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "No athlete's sheet")
        XCTAssertTrue(app.buttons["athlete-race-close"].exists)
        return header
    }

    /// A tap on the row of whoever shoots opens their sheet, which tells their shootings: the one under
    /// way, its lane and its targets as they fall. VoiceOver reads the row as one element, with the
    /// shooting under way, whose actions open the sheet or the profile.
    @MainActor func testTheRowOfWhoShootsOpensTheirSheet() throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "0.5"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        let shooting = rows.matching(NSPredicate(format: "label CONTAINS %@", "at shooting")).firstMatch
        XCTAssertTrue(shooting.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(shooting.label.contains(", lane "), shooting.label)
        if !shooting.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: 300) }
        shooting.tap()

        let sheet = try openedSheet(in: app)
        XCTAssertTrue(sheet.label.contains("Shooting"), sheet.label)
        // At its full height, its shootings under the points passed.
        sheet.swipeUp()
        let shootings = app.descendants(matching: .any).matching(identifier: "athlete-shooting")
        XCTAssertTrue(shootings.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(shootings.firstMatch.label.contains("Lane"), shootings.firstMatch.label)
        XCTAssertTrue(app.staticTexts["Shootings"].exists)
        keepScreenshot(of: app, named: "Live race, the sheet of an athlete on the range")
        try app.performAccessibilityAudit(for: Self.auditTypes)
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "Not back to the race")
    }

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
        let split = try app.splitInMenu(0)
        let held = split.label
        split.tap()
        XCTAssertTrue(app.heldPoint(held).waitForExistence(timeout: 5))
        let list = app.collectionViews.containing(.any, identifier: "held-point").firstMatch
        try checkNoShift(in: list, rows: "standing", anchor: "held-point", leaving: true)
    }

    /// Head to head as well, in a mass start's race order: its field comes onto the range together and
    /// shoots, each row keeping its frame, and the list its place. Leaving the range times the athlete
    /// at the shooting, which may move their row as any time does: the rows keep their height then.
    @MainActor func testAShootingOnItsRowShiftsNothingInTheRaceOrder() throws {
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "10",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        try checkNoShift(in: list, rows: "race-order", anchor: "Race order", leaving: false)
    }

    /// Reads `list` from one snapshot at a time, once it stands still and whole, as
    /// `testStandingsRowsKeepTheirPlaceAsTheOrderChangesElsewhere` reads it, and compares each screen with
    /// the one that stood still before it. Whatever changed, each row keeps the height it first had. With
    /// the same rows in the same order, out of the race alike, every row keeps its frame and `anchor`, the
    /// header that tells where the list is scrolled, its own: so does a row whose athlete came onto the
    /// range, fired or, if `leaving`, left it. Until athletes have done each, and one followed throughout,
    /// whose frames before, during and after its shooting the run keeps.
    @MainActor private func checkNoShift(in list: XCUIElement, rows: String, anchor: String, leaving: Bool) throws {
        var last: ShootingScreen?
        var still: ShootingScreen?
        var heights: [String: CGFloat] = [:]
        var entered = false
        var fired = false
        var left = false
        var compared = 0
        /// The athlete followed, and their row's frames: before the range, then on it, then after.
        var followed: String?
        var frames: [(String, CGRect)] = []
        var done: Bool { entered && fired && (left || !leaving) && frames.last?.0 == "after" }
        let end = Date.now + 150
        while Date.now < end, !done {
            let screen = try ShootingScreen(list.snapshot(), rows: rows, anchor: anchor)
            defer { last = screen }
            guard screen == last, screen.isWhole else { continue }
            defer { still = screen }
            for row in screen.rows where !row.isOut {
                let height = heights[row.name, default: row.frame.height]
                heights[row.name] = height
                XCTAssertEqual(row.frame.height, height, "\(row.name)'s row changed height: \(row.label)")
            }
            guard let before = still, screen.order == before.order else {
                // A time moved the rows: the athlete followed is after the range, whose row may have moved.
                if let followed, let row = screen.row(followed), frames.last?.0 == "during", !row.isShooting {
                    frames.append(("after", row.frame))
                }
                continue
            }
            compared += 1
            XCTAssertEqual(screen.anchor, before.anchor, "The list moved")
            for (row, was) in zip(screen.rows, before.rows) {
                XCTAssertEqual(row.frame, was.frame, "\(row.name) moved: \(was.label) → \(row.label)")
                if row.isShooting, !was.isShooting { entered = true }
                if row.isShooting, was.isShooting, row.label != was.label { fired = true }
                if !row.isShooting, was.isShooting { left = true }
            }
            let entering = zip(screen.rows, before.rows).first { $0.isShooting && !$1.isShooting }
            if followed == nil, let (row, was) = entering {
                followed = row.name
                frames = [("before", was.frame), ("during", row.frame)]
            } else if let followed, let row = screen.row(followed), frames.last?.0 == "during" {
                frames.append((row.isShooting ? "during" : "after", row.frame))
            }
        }
        XCTAssertTrue(entered, "No athlete came onto the range on screen")
        XCTAssertTrue(fired, "No shot fired on screen")
        if leaving { XCTAssertTrue(left, "No athlete left the range on screen") }
        XCTAssertGreaterThan(compared, 0, "No two screens to compare")
        let followedFrames = frames.map { "\($0.0) \($0.1)" }.joined(separator: "\n")
        XCTAssertEqual(frames.last?.0, "after", "Not followed to the end of the shooting: \(followedFrames)")
        let record = XCTAttachment(
            string: "\(followed ?? "nobody"), \(compared) screens compared\n\(followedFrames)\nheights \(heights)")
        record.name = "No shift (\(rows))"
        record.lifetime = .keepAlways
        add(record)
    }

    /// Head to head, the best placed favourite's row off screen leaves a bar in its place at the edge it
    /// left by, a glass of its own, one element for VoiceOver: a tap brings the row back into view, and
    /// the bar goes.
    @MainActor func testTheBestPlacedFavoriteStaysInViewAtTheEdgeTheirRowLeftBy() throws {
        // A mass start (`--sample-format`): every row in race order, three lines each, more than the
        // screen holds.
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-format", "mass-start"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let bar = app.buttons["favorite-bar"]
        XCTAssertFalse(bar.exists, "A bar without a favorite")
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch

        // The last, followed: from the list's top, their row is below the screen, and the bar under it.
        let last = try follow(rowOf: rows, at: .bottom, in: app)
        list.swipeDown(velocity: .fast)
        list.swipeDown(velocity: .fast)
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "No bar once the favorite's row left the screen")
        XCTAssertGreaterThan(bar.frame.midY, app.frame.midY, "The bar isn't at the foot")
        XCTAssertEqual(bar.elementType, .button)
        XCTAssertTrue(bar.label.contains(last), bar.label)
        XCTAssertTrue(bar.label.contains("Favorite"), bar.label)
        XCTAssertFalse(app.buttons["timing-point"].exists)
        keepScreenshot(of: app, named: "Live race, the favorite's bar at the foot")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // A tap on the line opens the favourite's sheet over the race.
        bar.tap()
        let sheet = try openedSheet(in: app)
        XCTAssertTrue(sheet.label.contains(last.components(separatedBy: " ")[0]), sheet.label)
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        // A tap on its arrow brings the row over where the bar stood, and the bar goes.
        let foot = bar.frame.maxY
        app.buttons["favorite-bring"].tap()
        let first = try brought(in: app, rows: "race-order")
        XCTAssertTrue(first.label.contains(last), first.label)
        XCTAssertLessThanOrEqual(first.row.maxY, foot, "The row is still under the bar")

        // The leader, followed too, is the best placed: their row on screen, no bar.
        let leader = try follow(rowOf: rows, at: .top, in: app)
        XCTAssertNotEqual(leader, last)
        XCTAssertFalse(bar.exists, "A bar while the best placed favorite's row shows")

        // Scrolled to the list's foot, the leader's row leaves the screen by its top: the bar stands there.
        list.swipeUp(velocity: .fast)
        list.swipeUp(velocity: .fast)
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "No bar once the favorite's row left the screen")
        XCTAssertLessThan(bar.frame.midY, app.frame.midY, "The bar isn't at the top")
        XCTAssertTrue(bar.label.contains(leader), bar.label)
        keepScreenshot(of: app, named: "Live race, the favorite's bar at the top")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // A tap on its arrow brings the row back into view, below where the bar stood, and the bar goes.
        let top = bar.frame.minY
        app.buttons["favorite-bring"].tap()
        let best = try brought(in: app, rows: "race-order")
        XCTAssertTrue(best.label.contains(leader), best.label)
        XCTAssertGreaterThanOrEqual(best.row.minY, top, "The row is still under the navigation bar")
        XCTAssertLessThan(best.row.maxY, app.frame.maxY * 0.75, "The row is still low on screen")
    }

    /// With an interval start, the favourite's row below the screen puts their line over the point held,
    /// in the same glass as the bar under the list: one bar there, never two. A tap brings the row, and
    /// the line leaves the bar.
    @MainActor func testOnAnIntervalStartTheFavoriteJoinsTheBarOfThePointHeld() throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        // At the first split, halfway round the first lap, which everyone has passed: the standings there
        // hold still.
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        let split = try app.splitInMenu(0)
        let first = split.label
        split.tap()
        XCTAssertTrue(app.heldPoint(first).waitForExistence(timeout: 5))
        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))

        // The last at the first split, followed: from the list's top, their row is below the screen.
        let name = try follow(rowOf: rows, at: .bottom, in: app)
        let list = app.collectionViews.containing(.any, identifier: "standing").firstMatch
        list.swipeDown(velocity: .fast)
        list.swipeDown(velocity: .fast)
        let bar = app.buttons["favorite-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "No bar once the favorite's row left the screen")
        XCTAssertEqual(bar.elementType, .button)
        XCTAssertTrue(bar.label.contains(name), bar.label)
        XCTAssertTrue(bar.label.contains("Favorite"), bar.label)
        // Right over the point held, in the same glass: a divider between them, no gap.
        let held = app.heldPoint(first)
        XCTAssertTrue(held.exists)
        XCTAssertLessThanOrEqual(bar.frame.maxY, held.frame.minY + 1, "The favorite's line isn't over the point")
        XCTAssertLessThan(held.frame.minY - bar.frame.maxY, 8, "The favorite's line floats apart from the point")
        keepScreenshot(of: app, named: "Live race, the favorite's line over the point held")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // A tap on its arrow brings the row into view, over the bar, which gives the line back.
        app.buttons["favorite-bring"].tap()
        let shown = try brought(in: app, rows: "standing")
        XCTAssertTrue(shown.label.contains(name), shown.label)
        let menu = try XCTUnwrap(shown.held, "No point held under the list")
        XCTAssertGreaterThan(shown.row.minY, app.frame.maxY * 0.25, "The row is still high on screen")
        XCTAssertLessThanOrEqual(shown.row.maxY, menu.minY, "The row is still under the bar")
    }

    /// The favourite's row, of those identified as `rows`, and the menu of the point held, as the first
    /// snapshot of the app with no bar standing in for the row shows them, once a tap brought it: the
    /// race goes on, and an update may move the row off the screen again a moment later, the bar back.
    @MainActor private func brought(in app: XCUIApplication, rows: String) throws -> Brought {
        let deadline = Date.now.addingTimeInterval(5)
        var shown: [any XCUIElementSnapshot]?
        while shown == nil, Date.now < deadline {
            let elements = Self.elements(of: try app.snapshot())
            if !elements.contains(where: { $0.identifier == "favorite-bar" }) { shown = elements }
        }
        let elements = try XCTUnwrap(shown, "The bar stayed once the row was brought")
        let row = try XCTUnwrap(
            elements.first { $0.identifier == rows && $0.label.contains("Favorite") }, "No favorite's row")
        let held = elements.first { $0.identifier == "timing-point" }
        return Brought(row: row.frame, label: row.label, held: held?.frame)
    }

    /// The favourite's row and the menu of the point held, as `brought(in:rows:)` found them.
    private struct Brought {
        let row: CGRect
        let label: String
        let held: CGRect?
    }

    /// Every element of `snapshot`, in the order VoiceOver reads them.
    @MainActor private static func elements(of snapshot: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        [snapshot] + snapshot.children.flatMap(elements(of:))
    }

    /// Follows the athlete of the row at `edge` of `rows`, the list scrolled to that end: on their screen,
    /// the star, then back to the race. Returns their name, as their row names them.
    @MainActor private func follow(
        rowOf rows: XCUIElementQuery, at edge: ListEnd, in app: XCUIApplication
    ) throws -> String {
        let list = app.collectionViews.containing(.any, identifier: rows.firstMatch.identifier).firstMatch
        if edge == .bottom {
            list.swipeUp(velocity: .fast)
            list.swipeUp(velocity: .fast)
        } else {
            list.swipeDown(velocity: .fast)
            list.swipeDown(velocity: .fast)
        }
        let all = rows.allElementsBoundByIndex.filter { $0.isHittable }.sorted { $0.frame.minY < $1.frame.minY }
        let row = try XCTUnwrap(edge == .top ? all.first : all.last)
        // "FERRATI M.": their screen's title begins with the family name.
        let name = LiveBoard.name(in: row.label)
        let theirs = app.navigationBars.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "\(name.split(separator: " ")[0]) "))
        row.tap()
        // Their sheet, then their screen from it.
        let profile = app.buttons["athlete-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5), "No athlete's sheet")
        profile.tap()
        // Back to the race, starring their screen on the way.
        let add = app.navigationBars.buttons["Add to favorites"]
        let remove = app.navigationBars.buttons["Remove from favorites"]
        let star = app.navigationBars.buttons.matching(
            NSPredicate(format: "label IN %@", ["Add to favorites", "Remove from favorites"]))
        var starred = false
        for _ in 0..<12 {
            XCTAssertTrue(star.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
            if !starred, theirs.firstMatch.exists {
                add.tap()
                XCTAssertTrue(remove.waitForExistence(timeout: 5))
                starred = true
            }
            app.navigationBars.buttons.matching(identifier: "BackButton").firstMatch.tap()
            if rows.firstMatch.waitForExistence(timeout: 2) { break }
        }
        XCTAssertTrue(starred, "\(name) wasn't followed")
        XCTAssertTrue(rows.firstMatch.exists, "Not back to the race")
        return name
    }

    // MARK: Locked on an athlete

    /// From an athlete's sheet, « Follow live » locks the screen on them and closes the sheet: their row
    /// says « Followed », and the standings hold the point they last passed, then, as they leave the
    /// range, the shooting they were at: the point held follows them.
    @MainActor func testLockingOnAnAthleteHoldsThePointTheyPass() throws {
        // Twice as fast (`--sample-speed`): someone on the range as the app starts, who leaves it within
        // a minute (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "2"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        let shooting = rows.matching(NSPredicate(format: "label CONTAINS %@", "at shooting")).firstMatch
        XCTAssertTrue(shooting.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let label = shooting.label
        let name = LiveBoard.name(in: label)
        let number = try XCTUnwrap(
            label.firstMatch(of: /at shooting (\d+)/).map { String($0.1) }, "No shooting in \(label)")
        if !shooting.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: 300) }
        shooting.tap()

        let sheet = try openedSheet(in: app)
        XCTAssertTrue(sheet.label.contains(name.components(separatedBy: " ")[0]), sheet.label)
        let follow = app.buttons["athlete-race-follow"]
        XCTAssertTrue(follow.exists, "No button to follow the athlete live")
        XCTAssertEqual(follow.label, "Follow live")
        keepScreenshot(of: app, named: "Live race, an athlete's sheet with its button to follow them live")
        follow.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "The sheet stayed open")

        // Their row says it follows them.
        let followed = rows.matching(NSPredicate(format: "label CONTAINS %@", "Followed")).firstMatch
        XCTAssertTrue(followed.waitForExistence(timeout: 5), "No row marked as followed")
        XCTAssertEqual(LiveBoard.name(in: followed.label), name)
        let shot = "Shooting \(number)"
        let before = try XCTUnwrap(app.buttons["timing-point"].value as? String)
        XCTAssertNotEqual(before, shot, "Timed at the shooting before the test could see the point move")
        keepScreenshot(of: app, named: "Live race, locked on an athlete")

        // Off the range, timed at the shooting: the standings hold it.
        XCTAssertTrue(app.heldPoint(shot).waitForExistence(timeout: 120), "The point held stayed at \(before)")
        XCTAssertTrue(app.staticTexts["Standings · \(shot)"].waitForExistence(timeout: 5))
        XCTAssertTrue(followed.waitForExistence(timeout: 5))
        XCTAssertEqual(LiveBoard.name(in: followed.label), name)
        keepScreenshot(of: app, named: "Live race, the point held follows the athlete locked on")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // Their sheet now lets them go.
        if !followed.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: 300) }
        followed.tap()
        _ = try openedSheet(in: app)
        let unfollow = app.buttons["athlete-race-unfollow"]
        XCTAssertTrue(unfollow.exists)
        XCTAssertEqual(unfollow.label, "Stop following")
        unfollow.tap()
        XCTAssertTrue(followed.waitForNonExistence(timeout: 5), "A row still marked as followed")
    }

    /// Head to head, locking on an athlete leaves the race order as it is, their row marked in its
    /// place, as tall as before: nothing moves. Their row off screen, their line stands in for it in a
    /// bar, which says it follows them, and whose button lets them go: the bar goes with them.
    @MainActor func testTheBarLetsGoOfTheAthleteLockedOn() throws {
        // A hundred times slower (`--sample-speed`): the rows stay where they are.
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "0.01",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: XCUIApplication.dataTimeout))
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        let shownBefore = try stillOrder(list)
        // The leader, whose row leaves the screen by its top once the list is scrolled to its foot.
        let window = app.windows.firstMatch.frame
        let row = try XCTUnwrap(
            rows.allElementsBoundByIndex.filter { window.contains($0.frame) }.min { $0.frame.minY < $1.frame.minY })
        let name = LiveBoard.name(in: row.label)
        row.tap()
        _ = try openedSheet(in: app)
        app.buttons["athlete-race-follow"].tap()

        let followed = rows.matching(NSPredicate(format: "label CONTAINS %@", "Followed")).firstMatch
        XCTAssertTrue(followed.waitForExistence(timeout: 5), "No row marked as followed")
        XCTAssertEqual(LiveBoard.name(in: followed.label), name)
        let shownAfter = try stillOrder(list)
        XCTAssertEqual(shownAfter.main.map(\.name), shownBefore.main.map(\.name), "The race order changed")
        XCTAssertEqual(
            shownAfter.main.indices.map(shownAfter.frame(of:)), shownBefore.main.indices.map(shownBefore.frame(of:)),
            "A row moved")
        XCTAssertFalse(app.buttons["favorite-bar"].exists, "A bar while the row shows")
        keepScreenshot(of: app, named: "Live race, a mass start locked on an athlete")

        // Off screen by the top: the bar there says who it follows.
        list.swipeUp(velocity: .fast)
        list.swipeUp(velocity: .fast)
        let bar = app.buttons["favorite-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "No bar once the row left the screen")
        XCTAssertLessThan(bar.frame.midY, app.frame.midY, "The bar isn't at the top")
        XCTAssertTrue(bar.label.hasPrefix("Followed"), bar.label)
        XCTAssertTrue(bar.label.contains(name), bar.label)
        XCTAssertFalse(bar.label.contains("Favorite"), bar.label)
        let release = app.buttons["lock-release"]
        XCTAssertTrue(release.exists, "No button to let the athlete go")
        XCTAssertEqual(release.label, "Stop following")
        keepScreenshot(of: app, named: "Live race, the bar of the athlete locked on")
        try app.performAccessibilityAudit(for: Self.auditTypes)

        // Let go, and followed by no one: no bar, no row marked.
        release.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "The bar stayed once the athlete was let go")
        list.swipeDown(velocity: .fast)
        list.swipeDown(velocity: .fast)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(followed.exists, "A row still marked as followed")
    }

    /// The race order of `list` once two snapshots in a row agree, as a sheet closing leaves it.
    @MainActor private func stillOrder(_ list: XCUIElement) throws -> RaceOrderScreen {
        var last: RaceOrderScreen?
        let end = Date.now + 5
        while Date.now < end {
            let screen = RaceOrderScreen(try list.snapshot())
            if screen == last, screen.isWhole { return screen }
            last = screen
        }
        return try XCTUnwrap(last)
    }

    /// In a mass start, the row of the athlete locked on keeps its height and the others their places
    /// as athletes come onto the range, shoot and leave it, as `testAShootingOnItsRowShiftsNothingInTheRaceOrder`
    /// checks without a lock.
    @MainActor func testTheRowLockedOnShiftsNothingInTheRaceOrder() throws {
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "10",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: XCUIApplication.dataTimeout))
        rows.element(boundBy: 2).tap()
        _ = try openedSheet(in: app)
        app.buttons["athlete-race-follow"].tap()
        let followed = rows.matching(NSPredicate(format: "label CONTAINS %@", "Followed")).firstMatch
        XCTAssertTrue(followed.waitForExistence(timeout: 5), "No row marked as followed")
        let list = app.collectionViews.containing(.any, identifier: "race-order").firstMatch
        try checkNoShift(in: list, rows: "race-order", anchor: "Race order", leaving: false)
        XCTAssertTrue(followed.exists, "The row followed lost its mark")
    }

    /// Replayed, the lock follows the player: the standings hold the athlete's latest point, then the
    /// next one as the replay takes them through it.
    @MainActor func testAReplayLockedOnAnAthleteHoldsThePointTheyPass() throws {
        let app = XCUIApplication.launchInEnglish()
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        replay.tap()
        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        app.buttons["replay-speed"].tap()
        app.buttons["10 times faster"].tapOnceStill()
        let chapters = app.buttons.matching(identifier: "replay-chapter")
        chapters["Shooting 1"].tap()
        XCTAssertTrue(chapters["Shooting 1"].isSelected)

        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        rows.firstMatch.tap()
        _ = try openedSheet(in: app)
        app.buttons["athlete-race-follow"].tap()
        let followed = rows.matching(NSPredicate(format: "label CONTAINS %@", "Followed")).firstMatch
        XCTAssertTrue(followed.waitForExistence(timeout: 5), "No row marked as followed")
        let name = LiveBoard.name(in: followed.label)
        // The point they last passed, once the standings hold it.
        let held = app.buttons["timing-point"]
        var first = ""
        let settled = Date.now + 5
        while Date.now < settled {
            let value = held.value as? String ?? ""
            if !value.isEmpty, app.staticTexts["Standings · \(value)"].exists {
                first = value
                break
            }
        }
        XCTAssertFalse(first.isEmpty, "No point held")
        keepScreenshot(of: app, named: "Replay, locked on an athlete")

        // Their next point, as the replay plays on.
        let next = app.buttons.matching(identifier: "timing-point").matching(NSPredicate(format: "value != %@", first))
            .firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 90), "The point held stayed at \(first)")
        XCTAssertTrue(followed.waitForExistence(timeout: 5))
        XCTAssertEqual(LiveBoard.name(in: followed.label), name)
        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    // MARK: Highlights in the bar

    /// Head to head, a followed athlete's shooting, once fired, shows in the bar under the list, in a
    /// glass of its own: their name and what they shot. Another's coming meanwhile waits its turn, a
    /// badge saying how many wait. A tap on the line opens the athlete's sheet.
    @MainActor func testAFavoritesShootingShowsInTheBarAndTheOthersWait() throws {
        // Ten times faster (`--sample-speed`): the pack reaches the range within the minute, and shoots
        // together.
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "10",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        // The leader followed, and the one behind locked on: two of the front of the pack.
        _ = try follow(rowOf: rows, at: .top, in: app)
        let window = app.windows.firstMatch.frame
        let second = try XCTUnwrap(
            rows.allElementsBoundByIndex.filter { window.contains($0.frame) && $0.isHittable }
                .sorted { $0.frame.minY < $1.frame.minY }.dropFirst().first)
        second.tap()
        _ = try openedSheet(in: app)
        app.buttons["athlete-race-follow"].tap()

        // Two of the front of the pack shoot within seconds of each other: one's highlight shows, the
        // other's waits, the badge saying so, which VoiceOver reads as the line's value: "1 more waiting".
        let waiting = NSPredicate(format: "value MATCHES %@", "[0-9]+ more waiting")
        let badged = app.buttons.matching(identifier: "highlight-bar").matching(waiting).firstMatch
        XCTAssertTrue(badged.waitForExistence(timeout: 180), "No highlight with others waiting")
        keepScreenshot(of: app, named: "Live race, a favourite's highlight in the bar, others waiting")
        // The line as it is now: the one badged, or the next, each showing 4.5 s.
        let bar = app.buttons["highlight-bar"]
        let label = bar.label
        XCTAssertNotNil(
            label.range(
                of: #"(Clean|[0-9]+ penalt(y|ies)) at shooting [0-9]|at the finish"#, options: .regularExpression),
            label)
        XCTAssertGreaterThan(bar.frame.midY, app.frame.midY, "The highlight isn't at the foot")

        // A tap opens the athlete's sheet.
        let name = try XCTUnwrap(label.components(separatedBy: ":").first, label)
        bar.tap()
        let sheet = try openedSheet(in: app)
        XCTAssertTrue(sheet.label.contains(name.components(separatedBy: " ")[0]), "\(name): \(sheet.label)")
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// With an interval start, a followed athlete's highlight takes the first line of the bar, over the
    /// point held, in the same glass.
    @MainActor func testOnAnIntervalStartAHighlightTakesTheFirstLineOfTheBar() throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "10"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        _ = try follow(rowOf: rows, at: .top, in: app)
        let bar = app.buttons["highlight-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 150), "No highlight after a shooting or the finish")
        // The point held of the bar, under the list's own.
        let held = try XCTUnwrap(
            app.buttons.matching(identifier: "timing-point").allElementsBoundByIndex.max {
                $0.frame.maxY < $1.frame.maxY
            })
        XCTAssertLessThanOrEqual(bar.frame.maxY, held.frame.minY + 1, "The highlight isn't over the point held")
        XCTAssertLessThan(held.frame.minY - bar.frame.maxY, 8, "The highlight floats apart from the point held")
        keepScreenshot(of: app, named: "Live race, a favourite's highlight over the point held")
        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// Replayed, the athlete locked on's highlight shows as live; a jump through the replay empties the
    /// queue at once, the highlight gone well before its time.
    @MainActor func testAReplayJumpClearsTheHighlights() throws {
        let app = XCUIApplication.launchInEnglish()
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        replay.tap()
        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        app.buttons["replay-speed"].tap()
        app.buttons["10 times faster"].tapOnceStill()
        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        rows.firstMatch.tap()
        _ = try openedSheet(in: app)
        app.buttons["athlete-race-follow"].tap()

        let bar = app.buttons["highlight-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 120), "No highlight of the athlete locked on")
        let shown = Date.now
        keepScreenshot(of: app, named: "Replay, the highlight of the athlete locked on")
        app.buttons.matching(identifier: "replay-chapter")["Start"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 2), "The highlight stayed after the jump")
        XCTAssertLessThan(Date.now.timeIntervalSince(shown), 4.5, "Gone only as its time was over")
        XCTAssertFalse(bar.waitForExistence(timeout: 3), "A highlight from before the jump came back")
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

    /// Replayed, an athlete's sheet follows the player's date, as the screen behind it does: opened at
    /// the first shooting, it takes the points the athlete passes as the replay plays on.
    @MainActor func testAReplayedAthletesSheetFollowsThePlayer() throws {
        let app = XCUIApplication.launchInEnglish()
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        replay.tap()
        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        app.buttons["replay-speed"].tap()
        app.buttons["10 times faster"].tapOnceStill()
        let chapters = app.buttons.matching(identifier: "replay-chapter")
        chapters["Shooting 1"].tap()
        XCTAssertTrue(chapters["Shooting 1"].isSelected)
        XCTAssertEqual(play.label, "Pause", "The replay doesn't play")

        let rows = app.descendants(matching: .any).matching(identifier: "standing")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        rows.firstMatch.tap()
        // At its full height, room for every point.
        try openedSheet(in: app).swipeUp()
        let passings = app.descendants(matching: .any).matching(identifier: "athlete-passing")
        XCTAssertTrue(passings.firstMatch.waitForExistence(timeout: 5))
        let opened = passings.count
        keepScreenshot(of: app, named: "Replay, an athlete's sheet")
        let deadline = Date.now + 90
        while passings.count <= opened, Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertGreaterThan(passings.count, opened, "The sheet stayed where it opened")
        try app.performAccessibilityAudit(for: Self.auditTypes)
        app.buttons["athlete-race-close"].tap()
    }

    /// An athlete's sheet says where they are on the track, under their head, as the track places them
    /// on the venue's relief: "Lap 1 · 2.3 km · estimated, within 20 m". The leader at the first split
    /// is on the course past it: the line shows once they ski on from a timing point.
    @MainActor func testAnAthletesSheetSaysWhereTheyAreOnTheTrack() throws {
        try checkTheSheetSaysWhereOnTheTrack(arguments: [], named: "Live race, an athlete's sheet and the track")
    }

    /// The same at the largest text size, the line whole under the rank.
    @MainActor func testAnAthletesSheetSaysWhereTheyAreOnTheTrackAtTheLargestTextSize() throws {
        try checkTheSheetSaysWhereOnTheTrack(
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
            named: "Live race, an athlete's sheet and the track at the largest text size")
    }

    @MainActor private func checkTheSheetSaysWhereOnTheTrack(arguments: [String], named name: String) throws {
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live"] + arguments)
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "track").firstMatch
                .waitForExistence(timeout: XCUIApplication.dataTimeout))
        let point = app.buttons["timing-point"]
        XCTAssertTrue(point.waitForExistence(timeout: XCUIApplication.dataTimeout))
        point.tap()
        let split = try app.splitInMenu(0)
        let first = split.label
        split.tap()
        XCTAssertTrue(app.heldPoint(first).waitForExistence(timeout: 5))
        try firstRow(above: point, in: app).tap()

        let sheet = try openedSheet(in: app)
        let label = try waitForLabel(of: sheet, matching: #"Lap \d · \d+\.\d km · estimated, within \d+ m"#)
        XCTAssertFalse(label.contains("between timing points"), label)
        keepScreenshot(of: app, named: name)
        // At its full height, where the largest sizes show the line.
        sheet.swipeUp()
        keepScreenshot(of: app, named: "\(name), at its full height")
        try app.performAccessibilityAudit(for: Self.auditTypes)
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    /// Replayed, the sheet's line says the place is drawn between two timing points, never estimated.
    @MainActor func testAReplayedAthletesSheetSaysTheyAreBetweenTimingPoints() throws {
        try checkTheReplayedSheetSaysWhereOnTheTrack(arguments: [], named: "Replay, an athlete's sheet and the track")
    }

    /// The same at the largest text size.
    @MainActor func testAReplayedAthletesSheetSaysTheyAreBetweenTimingPointsAtTheLargestTextSize() throws {
        try checkTheReplayedSheetSaysWhereOnTheTrack(
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
            named: "Replay, an athlete's sheet and the track at the largest text size")
    }

    /// The sprint replayed ten times faster from its first shooting: the first row's sheet tells their
    /// place between two timing points once they ski on from the range.
    @MainActor private func checkTheReplayedSheetSaysWhereOnTheTrack(arguments: [String], named name: String) throws {
        let app = XCUIApplication.launchInEnglish(arguments: arguments)
        try openFinishedRace("Men's Sprint", of: "Nordvik", ofSeasonsBack: 1, in: app)
        let replay = app.buttons["replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: XCUIApplication.dataTimeout))
        replay.tap()
        let play = app.buttons["replay-play"]
        XCTAssertTrue(play.waitForExistence(timeout: XCUIApplication.dataTimeout))
        app.buttons["replay-speed"].tap()
        app.buttons["10 times faster"].tapOnceStill()
        let chapters = app.buttons.matching(identifier: "replay-chapter")
        chapters["Shooting 1"].tap()
        XCTAssertTrue(chapters["Shooting 1"].isSelected)

        let held = app.buttons["timing-point"]
        XCTAssertTrue(held.waitForExistence(timeout: 5))
        try firstRow(above: held, in: app).tap()
        let sheet = try openedSheet(in: app)
        let label = try waitForLabel(
            of: sheet, matching: #"Lap \d · \d+\.\d km · between timing points, within \d+ m"#)
        XCTAssertFalse(label.contains("estimated"), label)
        keepScreenshot(of: app, named: name)
        // At its full height, where the largest sizes show the line.
        sheet.swipeUp()
        keepScreenshot(of: app, named: "\(name), at its full height")
        try app.performAccessibilityAudit(for: Self.auditTypes)
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    /// The first row of the standings, clear of the bar whose top is `glass`'s: at the largest sizes
    /// the cards above push it off screen, and the list moves up a little at a time until it shows.
    @MainActor private func firstRow(above glass: XCUIElement, in app: XCUIApplication) throws -> XCUIElement {
        let row = app.descendants(matching: .any).matching(identifier: "standing").firstMatch
        let end = Date.now + XCUIApplication.dataTimeout
        while !row.exists, Date.now < end {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(
                forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)), withVelocity: 300,
                thenHoldForDuration: 0.5)
        }
        XCTAssertTrue(row.exists, "No row of the standings")
        try bring(row, above: glass, in: app)
        return row
    }

    /// `element`'s label once it matches `pattern`, read twice a second for a minute and a half at most:
    /// the track's line in a sheet reads the track once a second.
    @MainActor private func waitForLabel(of element: XCUIElement, matching pattern: String) throws -> String {
        let deadline = Date.now + 90
        var label = element.label
        while label.range(of: pattern, options: .regularExpression) == nil, Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            label = element.label
        }
        XCTAssertNotNil(label.range(of: pattern, options: .regularExpression), label)
        return label
    }

    /// Replayed, the track knows the race: a dot between two timing points is placed from the times at
    /// both, never estimated. Paused at the first shooting, a dot tapped tells where it is "between
    /// timing points · within 10 m", where live it says "estimated" (`assertTrackTellsTheMarginOfADotTapped`);
    /// the legend unfolded calls the pale dot not timed.
    @MainActor func testAReplayedTrackSaysTheDotsAreBetweenTimingPointsNeverEstimated() throws {
        try checkReplayedTrackWords(arguments: [], named: "Replay, the track's words")
    }

    /// The same at the largest text size, its words whole.
    @MainActor func testAReplayedTrackSaysTheDotsAreBetweenTimingPointsAtTheLargestTextSize() throws {
        try checkReplayedTrackWords(
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
            named: "Replay, the track's words at the largest text size")
    }

    /// The sprint replayed, paused at its first shooting: a dot tapped, then the track unfolded, its
    /// words read. The line tapped along is 30 points over the line beneath the track, as live.
    @MainActor private func checkReplayedTrackWords(arguments: [String], named name: String) throws {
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
        // size and a little further at the largest: a few heights are tried.
        let below = selection.frame.minY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var told: String?
        let end = Date.now + 60
        search: while Date.now < end {
            for rise in [30.0, 40, 50, 20, 60] {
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

    /// Moves the list up until `element` is clear of the glass over it, `glass` its top.
    @MainActor private func bring(_ element: XCUIElement, above glass: XCUIElement, in app: XCUIApplication) throws {
        let end = Date.now + 20
        while element.frame.maxY > glass.frame.minY - 8, Date.now < end {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let rise = min(250, element.frame.maxY - glass.frame.minY + 40)
            start.press(
                forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -rise)), withVelocity: 300,
                thenHoldForDuration: 0.5)
        }
        XCTAssertLessThanOrEqual(element.frame.maxY, glass.frame.minY - 8, "\(element) under the glass")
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

        // At the last shooting, the last, followed: from the list's top, their row is below the screen,
        // their line in the player's glass, right over the chapters. Not at the finish, where the
        // folded track, a pack of eight by the line, trips the audit's check of text: the track card's,
        // not the player's. Issue #240 tracks it: once it is fixed, the audit can run at the finish.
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

    /// Opens `race` of the event at `place` of the season `back` seasons before this one, from the
    /// calendar on the circuit it shows: over whatever today's date.
    @MainActor private func openFinishedRace(
        _ race: String, of place: String, ofSeasonsBack back: Int, in app: XCUIApplication
    ) throws {
        app.openTab("Calendar")
        let picker = app.seasonPicker
        XCTAssertTrue(picker.waitForExistence(timeout: XCUIApplication.dataTimeout))
        // The label ends with the season shown, "2026-27": its first year, `back` years before.
        let start = try XCTUnwrap(Int(picker.label.suffix(7).prefix(4)), picker.label)
        let season = "\(start - back)-\(String(start - back + 1).suffix(2))"
        picker.tap()
        app.buttons.matching(NSPredicate(format: "label == %@", season)).firstMatch.tapOnceStill()
        let event = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", place)).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: XCUIApplication.dataTimeout))
        event.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", race)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: XCUIApplication.dataTimeout))
        row.tap()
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

    /// As `AccessibilityUITests` audits: the text sizes, clipping and contrast are the system's.
    private static let auditTypes = XCUIAccessibilityAuditType.all.subtracting([
        .dynamicType, .textClipped, .contrast,
    ])

    /// A screenshot the CI keeps among the run's artifacts, to see the screen without a Mac.
    @MainActor private func keepScreenshot(of app: XCUIApplication, named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// An end of the list.
    private enum ListEnd {
        case top
        case bottom
    }
}

extension XCUIApplication {
    /// The bar's menu of the point held, once it holds `point`, as the menu names it.
    @MainActor func heldPoint(_ point: String) -> XCUIElement {
        buttons.matching(identifier: "timing-point").matching(NSPredicate(format: "value == %@", point)).firstMatch
    }

    /// The split `index` along the leg, from 0, in the menu of points, open: a split reads as its
    /// distance, "8.3 km", "8,3 km", which the race's format tells, and the menu, opening upwards from
    /// the bar, lists the points from the finish.
    @MainActor func splitInMenu(_ index: Int) throws -> XCUIElement {
        func km(_ split: XCUIElement) -> Double {
            Double(split.label.prefix { $0.isNumber || $0 == "." || $0 == "," }.replacing(",", with: ".")) ?? .infinity
        }
        let query = buttons.matching(NSPredicate(format: "label MATCHES %@", #"[0-9]+([.,][0-9]+)?.km"#))
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 5))
        let splits = query.allElementsBoundByIndex.sorted { km($0) < km($1) }
        return try XCTUnwrap(splits.indices.contains(index) ? splits[index] : nil, "\(splits.map(\.label))")
    }

    /// The navigation bar's subtitle, once it begins with `words`.
    @MainActor func liveSubtitle(beginning words: String) -> XCUIElement {
        navigationBars.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    /// The bar's button that holds a later point, once one has times.
    @MainActor var offeredPoint: XCUIElement {
        buttons.matching(identifier: "next-point")
            .matching(NSPredicate(format: "isEnabled == true AND label BEGINSWITH %@", "Show the standings: "))
            .firstMatch
    }
}

extension String {
    /// Whether a label tells a shooting's shots as VoiceOver says them, "3 hits, 1 miss, 1 to shoot",
    /// or its targets when the source tells only them, "2 of 5 targets hit".
    var holdsShots: Bool { range(of: NSPredicate.shotsPattern, options: .regularExpression) != nil }
}

extension NSPredicate {
    fileprivate static let shotsPattern = #"\b[0-9]+ (hits?|miss(es)?|to shoot|of 5 targets hit)\b"#

    /// An element whose label tells a shooting's shots (`String.holdsShots`).
    static var holdsShots: NSPredicate {
        NSPredicate(format: "label MATCHES %@", "(?s).*" + shotsPattern + ".*")
    }
}

/// The live race's list as one snapshot shows it: the standings' header and the point it names, their
/// rows and how many of them are on the range.
private struct LiveBoard: Equatable {
    struct Row: Equatable {
        /// The athlete, as the row's label names them after the flag.
        let name: String
        let frame: CGRect
    }

    let header: CGRect
    /// "Standings · Shooting 2".
    let point: String
    /// From the top: the accessibility tree keeps the order rows came in.
    let rows: [Row]
    let range: Int

    @MainActor init(_ list: any XCUIElementSnapshot) throws {
        var header: CGRect?
        var point = ""
        var rows: [Row] = []
        var range = 0
        func walk(_ element: any XCUIElementSnapshot) {
            if element.identifier == "held-point" {
                header = element.frame
                point = element.label
            } else if element.identifier == "standing" {
                rows.append(Row(name: Self.name(in: element.label), frame: element.frame))
                if element.label.contains("at shooting") { range += 1 }
            }
            element.children.forEach(walk)
        }
        walk(list)
        self.header = try XCTUnwrap(header)
        self.point = point
        self.rows = rows.sorted { $0.frame.minY < $1.frame.minY }
        self.range = range
    }

    /// The point the bar's button offers: "Shooting 2" in "Show the standings: Shooting 2, 3 timed".
    static func point(offeredBy label: String) -> String? {
        guard let colon = label.range(of: ": "), let comma = label.range(of: ", ", options: .backwards) else {
            return nil
        }
        return String(label[colon.upperBound..<comma.lowerBound])
    }

    /// Whether each row starts where the one above it ends.
    var isWhole: Bool {
        zip(rows, rows.dropFirst()).allSatisfy { abs($1.frame.minY - $0.frame.maxY) < 0.5 }
    }

    /// Where the row at `place` lies under the standings' header, to a hundredth of a point.
    func offset(of place: Int) -> CGRect {
        let frame = rows[place].frame.offsetBy(dx: -header.minX, dy: -header.minY)
        func rounded(_ value: CGFloat) -> CGFloat { (value * 100).rounded() / 100 }
        return CGRect(
            x: rounded(frame.minX), y: rounded(frame.minY), width: rounded(frame.width), height: rounded(frame.height))
    }

    /// "1, 🇳🇴, VANGEN A., 0+1, 30:40.0": the part after the flag.
    static func name(in label: String) -> String {
        let parts = label.components(separatedBy: ", ")
        let flag = parts.firstIndex { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) }
        }
        guard let flag, flag + 1 < parts.count else { return label }
        return parts[flag + 1]
    }
}

/// The race order as one snapshot of the list shows it: its rows. The "Out of the race" card below it
/// shows only once scrolled to: the list lays out its rows on screen.
private struct RaceOrderScreen: Equatable {
    struct Row: Equatable {
        let label: String
        let frame: CGRect

        /// The athlete, as the row's label names them after the flag.
        var name: String { LiveBoard.name(in: label) }
        var gaveUp: Bool { label.contains("Did not finish") }
        var isLapped: Bool { label.contains("Lapped") }
        /// Whether the row tells the athlete out of the race.
        var isOut: Bool {
            ["Did not finish", "Lapped", "Disqualified", "Did not start"].contains { label.contains($0) }
        }
    }

    /// From the top.
    let main: [Row]

    @MainActor init(_ list: any XCUIElementSnapshot) {
        var main: [Row] = []
        func walk(_ element: any XCUIElementSnapshot) {
            if element.identifier == "race-order" {
                main.append(Row(label: element.label, frame: element.frame))
            } else {
                element.children.forEach(walk)
            }
        }
        walk(list)
        self.main = main.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Whether each row starts where the one above it ends.
    var isWhole: Bool {
        zip(main, main.dropFirst()).allSatisfy { abs($1.frame.minY - $0.frame.maxY) < 0.5 }
    }

    /// The frame of the row at `place` on screen, to a hundredth of a point.
    func frame(of place: Int) -> CGRect {
        let frame = main[place].frame
        func rounded(_ value: CGFloat) -> CGFloat { (value * 100).rounded() / 100 }
        return CGRect(
            x: rounded(frame.minX), y: rounded(frame.minY), width: rounded(frame.width), height: rounded(frame.height))
    }
}

/// The live race's list as one snapshot shows it, for the shootings on the rows: the rows, from the top,
/// and the frame of the header that tells where the list is scrolled.
private struct ShootingScreen: Equatable {
    struct Row: Equatable {
        let label: String
        let frame: CGRect

        /// The athlete, as the row's label names them after the flag.
        var name: String { LiveBoard.name(in: label) }
        /// Whether the row tells its athlete on the range: "at shooting 2, lane 4, 3 hits".
        var isShooting: Bool { label.contains("at shooting") }
        /// Whether the row tells the athlete out of the race, which folds it.
        var isOut: Bool {
            ["Did not finish", "Lapped", "Disqualified", "Did not start"].contains { label.contains($0) }
        }
    }

    let rows: [Row]
    let anchor: CGRect?

    /// `rows`: the identifier of the rows; `anchor`: the identifier or the label of the header.
    @MainActor init(_ list: any XCUIElementSnapshot, rows identifier: String, anchor: String) throws {
        var rows: [Row] = []
        var header: CGRect?
        func walk(_ element: any XCUIElementSnapshot) {
            if element.identifier == identifier {
                rows.append(Row(label: element.label, frame: Self.rounded(element.frame)))
                return
            }
            if element.identifier == anchor || (element.elementType == .staticText && element.label == anchor) {
                header = Self.rounded(element.frame)
            }
            element.children.forEach(walk)
        }
        walk(list)
        self.rows = rows.sorted { $0.frame.minY < $1.frame.minY }
        self.anchor = header
    }

    /// The rows' athletes in their order, and whether each is out of the race.
    var order: [String] { rows.map { "\($0.name)\($0.isOut ? " (out)" : "")" } }

    func row(_ name: String) -> Row? { rows.first { $0.name == name } }

    /// Whether each row starts where the one above it ends.
    var isWhole: Bool {
        zip(rows, rows.dropFirst()).allSatisfy { abs($1.frame.minY - $0.frame.maxY) < 0.5 }
    }

    /// To a hundredth of a point.
    private static func rounded(_ frame: CGRect) -> CGRect {
        func rounded(_ value: CGFloat) -> CGFloat { (value * 100).rounded() / 100 }
        return CGRect(
            x: rounded(frame.minX), y: rounded(frame.minY), width: rounded(frame.width), height: rounded(frame.height))
    }
}
