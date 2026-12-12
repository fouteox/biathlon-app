import XCTest

/// The athletes of a race being run, or replayed, one by one: the sheet a row opens, with where they
/// are on the track, the favourite's line while their row is off screen, the lock that follows an
/// athlete, and the highlights in the bar. The race itself is `LiveRaceUITests`'.
final class LiveAthleteUITests: LiveRaceTestCase {
    // MARK: The athlete's sheet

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

    // MARK: Locked on an athlete

    /// From an athlete's sheet, « Follow live » locks the screen on them and closes the sheet: their row
    /// says « Followed », and the standings hold the point they last passed, then, as they leave the
    /// range, the shooting they were at: the point held follows them.
    @MainActor func testLockingOnAnAthleteHoldsThePointTheyPass() throws {
        // Twice as slow (`--sample-speed`): whoever comes onto the range as the app starts leaves it a
        // minute later (`SampleLiveRace`), where the CI's runner takes over 20 seconds to lock on them.
        let app = XCUIApplication.launchInEnglish(arguments: ["--sample-live", "--sample-speed", "0.5"])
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
        // Five times faster, as without a lock.
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "5",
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
        // Six times faster (`--sample-speed`): the pack shoots together 40 s after the launch, then two
        // minutes after it, by when the CI's runner follows both athletes, and finishes after three
        // (`SampleLiveRace`). Each highlight shows 30 s (`--sample-dwell`), not 4.5: the one read is
        // still the one showing when the tap lands, seconds later on the runner.
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-format", "mass-start", "--sample-speed", "6", "--sample-dwell", "30",
        ])
        let accessory = app.descendants(matching: .any).matching(identifier: "live-accessory").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: XCUIApplication.dataTimeout))
        accessory.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "race-order")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        // The leader followed, and the one behind locked on: two of the front of the pack.
        _ = try follow(rowOf: rows, at: .top, in: app)
        let second = try XCTUnwrap(
            shownLabels(ofRows: "race-order", in: app).first { !$0.contains("Favorite") }, "No row but the leader's")
        row(of: LiveBoard.name(in: second), in: rows).tap()
        _ = try openedSheet(in: app)
        app.buttons["athlete-race-follow"].tap()

        // Two of the front of the pack shoot within seconds of each other: one's highlight shows, the
        // other's waits, the badge saying so, which VoiceOver reads as the line's value: "1 more waiting".
        let waiting = NSPredicate(format: "value MATCHES %@", "[0-9]+ more waiting")
        let badged = app.buttons.matching(identifier: "highlight-bar").matching(waiting).firstMatch
        XCTAssertTrue(badged.waitForExistence(timeout: 180), "No highlight with others waiting")
        keepScreenshot(of: app, named: "Live race, a favourite's highlight in the bar, others waiting")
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
        try waitForTheRangeToEmpty(in: app.collectionViews.containing(.any, identifier: "race-order").firstMatch)
        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// Waits until no one is on the range and the rows of `list` have held still for three seconds. The
    /// audit reads the screen's words, then its elements, a moment apart: a row that fades into its new
    /// place as its athlete leaves the range reads as words no element says.
    @MainActor private func waitForTheRangeToEmpty(in list: XCUIElement) throws {
        var last: ShootingScreen?
        var since = Date.now
        let end = Date.now + 60
        while Date.now < end {
            let screen = try ShootingScreen(list.snapshot(), rows: "race-order", anchor: "Race order")
            if screen != last || screen.rows.contains(where: \.isShooting) { since = .now }
            if Date.now.timeIntervalSince(since) >= 3 { return }
            last = screen
        }
        XCTFail("The pack never left the range")
    }

    /// With an interval start, a followed athlete's highlight takes the first line of the bar, over the
    /// point held, in the same glass.
    @MainActor func testOnAnIntervalStartAHighlightTakesTheFirstLineOfTheBar() throws {
        let app = XCUIApplication.launchInEnglish(arguments: [
            "--sample-live", "--sample-speed", "10", "--sample-dwell", "30",
        ])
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

    // MARK: The sheet and the track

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
}
