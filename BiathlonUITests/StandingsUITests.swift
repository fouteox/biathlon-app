import XCTest

/// The standings of each circuit in tabs under the title, as the calendar's, with their other filters
/// in the toolbar.
final class StandingsUITests: XCTestCase {
    /// A large title under the pinned tabs showed blurred at the top of the list and flickered on the
    /// way back up: the standings and the calendar keep the same inline title.
    @MainActor func testTitleMatchesTheCalendarsAndSettlesBackAtTheTop() {
        let app = XCUIApplication.launchInEnglish()
        app.openTab("Calendar")
        let calendarTitle = app.navigationBars.staticTexts["Calendar"]
        XCTAssertTrue(calendarTitle.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let calendarTitleHeight = calendarTitle.roundedFrame.height

        app.openTab("Standings")
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let title = app.navigationBars.staticTexts["Standings"]
        let atRest = title.roundedFrame
        XCTAssertEqual(atRest.height, calendarTitleHeight, "Same size as the Calendar title")

        list.swipeUp()
        list.swipeDown()
        list.swipeDown()
        XCTAssertEqual(title.roundedFrame, atRest, "Back at the top")
    }

    /// Each choice is a pop-up button in the toolbar, which shows the standings shown.
    @MainActor func testToolbarPickersChangeTheStandingsShown() {
        let app = XCUIApplication.launchInEnglish()
        app.openTab("Standings")
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(app.toolbarPicker("category", shows: "Men").exists)
        XCTAssertTrue(app.toolbarPicker("discipline", shows: "Overall").exists)

        app.navigationBars.buttons["category"].tap()
        app.buttons["Women"].tap()
        XCTAssertTrue(app.toolbarPicker("category", shows: "Women").waitForExistence(timeout: 5))

        app.navigationBars.buttons["discipline"].tap()
        app.buttons["Sprint"].tap()
        XCTAssertTrue(app.toolbarPicker("discipline", shows: "Sprint").waitForExistence(timeout: 5))
        XCTAssertTrue(app.toolbarPicker("category", shows: "Women").exists)
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
    }

    /// The reader's favorites head the standings with their rank, and keep their place below,
    /// starred; without any, the list opens on the standings themselves, named in their header.
    @MainActor func testFavoritesHeadTheStandingsOnceThereAreSome() {
        let app = XCUIApplication.launchInEnglish()
        app.openTab("Standings")
        let first = app.cells.containing(.button, identifier: nil).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(app.staticTexts["Men · Overall"].exists)
        XCTAssertFalse(app.staticTexts["My favorites"].exists)
        let leader = first.buttons.firstMatch.label

        first.tap()
        let star = app.navigationBars.buttons["Add to favorites"]
        XCTAssertTrue(star.waitForExistence(timeout: XCUIApplication.dataTimeout))
        star.tap()
        // Back to the standings: the tab's button pops its stack.
        app.openTab("Standings")

        XCTAssertTrue(app.staticTexts["My favorites"].waitForExistence(timeout: XCUIApplication.dataTimeout))
        // The same row, starred, now first.
        let mine = app.cells.containing(.button, identifier: nil).firstMatch.buttons.firstMatch.label
        XCTAssertTrue(mine.contains("Favorite"), mine)
        XCTAssertEqual(mine.replacingOccurrences(of: ", Favorite", with: ""), leader)
    }

    /// The IBU Cup's tab shows its own standings, whose athletes open on their IBU Cup results.
    @MainActor func testIBUCupTabShowsItsOwnStandings() {
        let app = XCUIApplication.launchInEnglish()
        openIBUCupLeader(in: app)
        let standing = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Overall"))
        XCTAssertTrue(standing.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        // Below the World Cup's results, when the athlete raced both circuits that season.
        let list = app.collectionViews.firstMatch
        for text in ["IBU Cup · ", "IBU Cup and European Championships races."] {
            let element = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
            for _ in 0..<4 where !element.exists { list.swipeUp() }
            XCTAssertTrue(element.exists, text)
        }
    }

    /// An athlete opened from the IBU Cup's standings opens their nation on the IBU Cup's, even when
    /// they raced the World Cup too, as the fictional athletes do.
    @MainActor func testIBUCupAthletesNationOpensOnTheIBUCup() {
        let app = XCUIApplication.launchInEnglish()
        openIBUCupLeader(in: app)
        let star = app.navigationBars.buttons["Add to favorites"]
        XCTAssertTrue(star.waitForExistence(timeout: XCUIApplication.dataTimeout))
        // The nation: the row under the profile, in the same section.
        let nation = app.cells.element(boundBy: 1)
        XCTAssertTrue(nation.waitForExistence(timeout: XCUIApplication.dataTimeout))
        nation.tap()
        let footer = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "The athletes who scored IBU Cup points")
        ).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: XCUIApplication.dataTimeout))
    }

    /// Opens the IBU Cup's tab, whose leader differs from the World Cup's, then the leader's profile.
    @MainActor private func openIBUCupLeader(in app: XCUIApplication) {
        app.openTab("Standings")
        let first = app.cells.containing(.button, identifier: nil).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: XCUIApplication.dataTimeout))
        let worldCupLeader = first.buttons.firstMatch.label

        app.circuitTabs.buttons["IBU Cup"].tap()
        // Another leader heads the list.
        let ibuCupLeader = app.cells.containing(.button, identifier: nil).firstMatch.buttons
            .matching(NSPredicate(format: "label != %@", worldCupLeader)).firstMatch
        XCTAssertTrue(ibuCupLeader.waitForExistence(timeout: XCUIApplication.dataTimeout))
        XCTAssertTrue(app.staticTexts["Men · Overall"].exists)
        ibuCupLeader.tap()
    }

    /// A past season keeps the category. How far back the seasons go is `SeasonID.since`'s, which
    /// BiathlonKit tests: a menu shows only the seasons it has room for, and a swipe closes it.
    @MainActor func testSeasonPickerShowsAPastSeason() {
        let app = XCUIApplication.launchInEnglish()
        app.openTab("Standings")
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
        app.navigationBars.buttons["category"].tap()
        app.buttons["Women"].tap()

        app.navigationBars.buttons["season"].tap()
        // Two seasons before the current one: always over, with its standings.
        let past = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[0-9]{4}-[0-9]{2}")).element(
            boundBy: 2)
        let name = past.label
        past.tap()
        XCTAssertTrue(app.toolbarPicker("season", shows: name).waitForExistence(timeout: 5))
        XCTAssertTrue(app.toolbarPicker("category", shows: "Women").exists)
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: XCUIApplication.dataTimeout))
    }
}
