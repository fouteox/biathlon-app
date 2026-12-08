import XCTest

/// The press, on the sample's fictional headlines: the home screen's lead to the press page, and the
/// articles about an athlete, their team and an event, in a tab of their screen, each a link to the
/// article.
final class NewsUITests: XCTestCase {
    private static let timeout = XCUIApplication.dataTimeout
    private static let auditTypes = XCUIAccessibilityAuditType.all.subtracting([
        .dynamicType, .textClipped, .contrast,
    ])

    /// Below the races, the latest headlines, then the press page with all of them, newest first.
    @MainActor func testHomeLeadsToThePressPage() throws {
        let app = XCUIApplication.launchInEnglish()
        let all = app.buttons["All articles"]
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: Self.timeout))
        for _ in 0..<3 where !all.exists { list.swipeUp() }
        XCTAssertTrue(all.waitForExistence(timeout: Self.timeout))
        // The newest: the sample dates its headlines an hour apart, men's leader first.
        XCTAssertTrue(Self.headline("Aksel Vangen", in: app).exists)

        all.tap()
        XCTAssertTrue(app.navigationBars["News"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(Self.headline("Aksel Vangen", in: app).waitForExistence(timeout: Self.timeout))
        // A headline reads as one link: its title, then its outlet and age.
        let label = Self.headline("Aksel Vangen", in: app).label
        XCTAssertTrue(label.contains("Sample News"), label)
        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// An athlete's screen opens on their results, the press a tab away: the athlete's headlines,
    /// under a link to their team's, which names its other athletes too.
    @MainActor func testAthleteLeadsToTheirTeamsPress() throws {
        let app = XCUIApplication.launchInEnglish()
        Self.openFirstAthlete(in: app)
        let tabs = app.segmentedControls.firstMatch
        XCTAssertTrue(tabs.buttons["Results"].isSelected)
        XCTAssertFalse(Self.headline("Aksel Vangen", in: app).exists)
        // The season picks the results: the press tab goes without it.
        let season = app.seasonPicker
        XCTAssertTrue(season.exists)

        tabs.buttons["News"].tap()
        XCTAssertTrue(Self.headline("Aksel Vangen", in: app).waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(Self.headline("Sindre Holte", in: app).exists)
        XCTAssertFalse(season.exists)
        try app.performAccessibilityAudit(for: Self.auditTypes)

        let team = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Team news")).firstMatch
        XCTAssertTrue(team.exists)
        team.tap()
        XCTAssertTrue(
            app.navigationBars.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Norway")).firstMatch
                .waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(Self.headline("Sindre Holte", in: app).waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(Self.headline("Aksel Vangen", in: app).exists)
        try app.performAccessibilityAudit(for: Self.auditTypes)
    }

    /// An event's screen opens on its schedule, its press about its place a tab away.
    @MainActor func testEventHasItsPressInATab() throws {
        let app = XCUIApplication.launchInEnglish()
        let event = app.cells.containing(.button, identifier: nil).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: Self.timeout))
        event.tap()
        let tabs = app.segmentedControls.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(tabs.buttons["Schedule"].isSelected)

        tabs.buttons["News"].tap()
        let headline = Self.headline("The World Cup comes to ", in: app)
        XCTAssertTrue(headline.waitForExistence(timeout: Self.timeout))
        // The screen's title: the flag, then the place.
        let place = try XCTUnwrap(app.navigationBars.firstMatch.identifier.split(separator: " ", maxSplits: 1).last)
        XCTAssertTrue(headline.label.hasPrefix("The World Cup comes to \(place),"), headline.label)
    }

    /// The tabs and the title stay put while the results scroll under them: a navigation bar that
    /// minimized as the list scrolled shrank the safe area the tabs sit in, and they flickered.
    @MainActor func testTabsStayPutWhileTheResultsScroll() {
        let app = XCUIApplication.launchInEnglish()
        Self.openFirstAthlete(in: app)
        // A whole season of results, longer than the screen.
        let season = app.pickPreviousSeason()
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(app.staticTexts["Season \(season)"].waitForExistence(timeout: Self.timeout))
        let bars = [
            app.navigationBars.firstMatch, app.navigationBars.staticTexts.firstMatch, app.segmentedControls.firstMatch,
        ]
        let atRest = bars.map(\.roundedFrame)
        let profile = list.cells.firstMatch.frame

        list.swipeUp()
        // The list did scroll under them.
        XCTAssertNotEqual(list.cells.firstMatch.frame, profile)
        XCTAssertEqual(bars.map(\.roundedFrame), atRest, "Scrolled down")
        list.swipeDown()
        list.swipeDown()
        XCTAssertEqual(bars.map(\.roundedFrame), atRest, "Back at the top")
    }

    /// The leader of the men's standings, whose screen waits for their results.
    @MainActor private static func openFirstAthlete(in app: XCUIApplication) {
        app.openTab("Standings")
        let leader = app.cells.containing(.button, identifier: nil).firstMatch
        XCTAssertTrue(leader.waitForExistence(timeout: timeout))
        leader.tap()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Overall"))
                .firstMatch.waitForExistence(timeout: timeout))
    }

    /// A headline's link, by the start of its title.
    @MainActor private static func headline(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.links.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
}
