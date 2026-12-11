import XCTest

/// A race being run, shot by shot: who is on the range, then the standings at the timing point picked,
/// or head to head the race order.
final class LiveRaceUITests: XCTestCase {
    @MainActor func testRaceShowsTheRangeAndTheStandingsAtThePointPicked() {
        // The sample's race being run (`--sample-live`), with someone on its range as the app starts
        // and within seconds afterwards (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()

        // Whoever is shooting, read as one element with the shooting, the lane and the targets.
        let shooting = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "of 5 targets hit")).firstMatch
        XCTAssertTrue(shooting.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(shooting.label.contains("Lane"), shooting.label)
        XCTAssertTrue(app.staticTexts["Range"].exists)
        keepScreenshot(of: app, named: "Live race, range")

        // The standings follow the race until the reader picks a point: everyone has passed the first.
        let picker = app.buttons["timing-point"]
        XCTAssertTrue(picker.waitForExistence(timeout: XCUIApplication.dataTimeout))
        picker.tap()
        app.buttons["2 km"].tap()
        let picked = app.buttons.matching(identifier: "timing-point")
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "2 km", "2 km")).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout: 5))
        keepScreenshot(of: app, named: "Live race, standings at 2 km")
    }

    /// The standings slide a row to its new place without moving the others: a row that keeps its place
    /// keeps its frame as the order changes elsewhere and as athletes leave the range above, and the
    /// list holds still. Read from one snapshot of the list at a time, once it stands still: its frames
    /// are those on screen, a row's on its way while it slides.
    @MainActor func testStandingsRowsKeepTheirPlaceAsTheOrderChangesElsewhere() throws {
        // Ten times faster (`--sample-speed`): within a minute and a half the range empties, and the
        // standings, following the race to the finish, rank an athlete who started late five places
        // ahead of where they were (`SampleLiveRace`).
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "10"])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        XCTAssertTrue(app.buttons["timing-point"].waitForExistence(timeout: XCUIApplication.dataTimeout))

        let list = app.collectionViews.containing(.button, identifier: "timing-point").firstMatch
        var last: LiveBoard?
        var still: LiveBoard?
        var reordered = false
        var left = false
        let end = Date.now + 120
        while Date.now < end, !(reordered && left) {
            let board = try LiveBoard(list.snapshot())
            defer { last = board }
            // Read again until it stands still, and whole: a row brought in at its place reads once
            // its words show.
            guard board == last, board.isWhole else { continue }
            defer { still = board }
            guard let before = still, board != before else { continue }
            if board.range < before.range { left = true }
            if board.range == before.range {
                XCTAssertEqual(board.picker, before.picker, "The list moved")
            }
            let order = board.rows.map(\.name)
            let was = before.rows.map(\.name)
            // At the same point: another point shows its rows at once.
            if board.point == before.point, Set(order) == Set(was), order != was { reordered = true }
            for (place, row) in board.rows.enumerated() where was.indices.contains(place) && was[place] == row.name {
                XCTAssertEqual(
                    board.offset(of: place), before.offset(of: place), "\(row.name) moved from its place")
            }
        }
        XCTAssertTrue(left, "No athlete left the range")
        XCTAssertTrue(reordered, "The standings never changed order")
        keepScreenshot(of: app, named: "Live race, standings at the finish")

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
        XCTAssertTrue(app.staticTexts["Race order"].exists)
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
            // still. Its range above may change meanwhile: then the rows keep theirs on the card.
            guard let before = still, let place = before.main.firstIndex(where: \.gaveUp),
                !screen.main.contains(where: \.gaveUp)
            else { continue }
            left = true
            let onCard = screen.range != before.range
            for above in 0..<place where screen.main.indices.contains(above) {
                guard screen.main[above].name == before.main[above].name else { continue }
                XCTAssertEqual(
                    screen.frame(of: above, onCard: onCard), before.frame(of: above, onCard: onCard),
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
}

/// The live race's list as one snapshot shows it: the point's picker and the point it shows, the
/// standings' rows and how many athletes the range shows.
private struct LiveBoard: Equatable {
    struct Row: Equatable {
        /// The athlete, as the row's label names them after the flag.
        let name: String
        let frame: CGRect
    }

    let picker: CGRect
    let point: String
    /// From the top: the accessibility tree keeps the order rows came in.
    let rows: [Row]
    let range: Int

    @MainActor init(_ list: any XCUIElementSnapshot) throws {
        var picker: CGRect?
        var point = ""
        var rows: [Row] = []
        var range = 0
        func walk(_ element: any XCUIElementSnapshot) {
            if element.identifier == "timing-point" {
                picker = element.frame
                point = "\(element.label) \(element.value ?? "")"
            } else if element.identifier == "standing" {
                rows.append(Row(name: Self.name(in: element.label), frame: element.frame))
            } else if element.label.contains("of 5 targets hit") {
                range += 1
            }
            element.children.forEach(walk)
        }
        walk(list)
        self.picker = try XCTUnwrap(picker)
        self.point = point
        self.rows = rows.sorted { $0.frame.minY < $1.frame.minY }
        self.range = range
    }

    /// Whether each row starts where the one above it ends.
    var isWhole: Bool {
        zip(rows, rows.dropFirst()).allSatisfy { abs($1.frame.minY - $0.frame.maxY) < 0.5 }
    }

    /// Where the row at `place` lies under the picker, to a hundredth of a point.
    func offset(of place: Int) -> CGRect {
        let frame = rows[place].frame.offsetBy(dx: -picker.minX, dy: -picker.minY)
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

/// The race order as one snapshot of the list shows it: its rows, and how many athletes the range shows
/// above it. The "Out of the race" card below it shows only once scrolled to: the list lays out its
/// rows on screen.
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
    let range: Int

    @MainActor init(_ list: any XCUIElementSnapshot) {
        var main: [Row] = []
        var range = 0
        func walk(_ element: any XCUIElementSnapshot) {
            if element.identifier == "race-order" {
                main.append(Row(label: element.label, frame: element.frame))
            } else {
                if element.label.contains("of 5 targets hit") { range += 1 }
                element.children.forEach(walk)
            }
        }
        walk(list)
        self.main = main.sorted { $0.frame.minY < $1.frame.minY }
        self.range = range
    }

    /// Whether each row starts where the one above it ends.
    var isWhole: Bool {
        zip(main, main.dropFirst()).allSatisfy { abs($1.frame.minY - $0.frame.maxY) < 0.5 }
    }

    /// The frame of the row at `place` on screen, or `onCard`, from the first row's top, to a hundredth
    /// of a point.
    func frame(of place: Int, onCard: Bool) -> CGRect {
        let frame = main[place].frame.offsetBy(dx: 0, dy: onCard ? -main[0].frame.minY : 0)
        func rounded(_ value: CGFloat) -> CGFloat { (value * 100).rounded() / 100 }
        return CGRect(
            x: rounded(frame.minX), y: rounded(frame.minY), width: rounded(frame.width), height: rounded(frame.height))
    }
}
