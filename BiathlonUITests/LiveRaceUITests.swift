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
    private static func name(in label: String) -> String {
        let parts = label.components(separatedBy: ", ")
        let flag = parts.firstIndex { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) }
        }
        guard let flag, flag + 1 < parts.count else { return label }
        return parts[flag + 1]
    }
}
