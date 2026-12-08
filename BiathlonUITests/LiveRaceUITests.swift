import XCTest

/// A race being run, shot by shot: who is on the range, then the standings at the timing point picked.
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

    /// A screenshot the CI keeps among the run's artifacts, to see the screen without a Mac.
    @MainActor private func keepScreenshot(of app: XCUIApplication, named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
