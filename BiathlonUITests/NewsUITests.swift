import XCTest

/// The press, on the sample's fictional headlines: the home screen's lead to the press page, and the
/// articles about an athlete, their team and an event, each a link to the article.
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

    /// An athlete's screen has their headlines, then a link to their team's, which names its other
    /// athletes too.
    @MainActor func testAthleteLeadsToTheirTeamsPress() throws {
        let app = XCUIApplication.launchInEnglish()
        app.openTab("Standings")
        let leader = app.cells.containing(.button, identifier: nil).firstMatch
        XCTAssertTrue(leader.waitForExistence(timeout: Self.timeout))
        leader.tap()
        XCTAssertTrue(Self.headline("Aksel Vangen", in: app).waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(Self.headline("Sindre Holte", in: app).exists)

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

    /// An event's schedule ends with its press, about its place.
    @MainActor func testEventEndsWithItsPress() throws {
        let app = XCUIApplication.launchInEnglish()
        let event = app.cells.containing(.button, identifier: nil).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: Self.timeout))
        event.tap()
        let headline = Self.headline("The World Cup comes to ", in: app)
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: Self.timeout))
        for _ in 0..<3 where !headline.exists { list.swipeUp() }
        XCTAssertTrue(headline.waitForExistence(timeout: Self.timeout))
        // The screen's title: the flag, then the place.
        let place = try XCTUnwrap(app.navigationBars.firstMatch.identifier.split(separator: " ", maxSplits: 1).last)
        XCTAssertTrue(headline.label.hasPrefix("The World Cup comes to \(place),"), headline.label)
    }

    /// A headline's link, by the start of its title.
    @MainActor private static func headline(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.links.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
}
