import XCTest

/// The sheet of an athlete of a finished race replayed, which follows the player. Apart from
/// `LiveAthleteUITests`, which is long enough for a job of its own on CI (`ci.yml`).
final class ReplayedAthleteUITests: LiveRaceTestCase {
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
        try raiseSheet(in: app)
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
        try raiseSheet(in: app)
        keepScreenshot(of: app, named: "\(name), at its full height")
        try app.performAccessibilityAudit(for: Self.auditTypes)
        app.buttons["athlete-race-close"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }
}
