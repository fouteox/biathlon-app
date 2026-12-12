import XCTest

extension XCUIApplication {
    /// The app loads its data asynchronously, on a CI machine that can be busy.
    nonisolated static let dataTimeout: TimeInterval = 30

    /// The app in English, whatever the simulator's language, so tests find elements by label. With
    /// `--sample-data` (`AppDelegate.asksForSampleData`), it runs on fictional data rather than the network,
    /// and starts with no favorites, whatever an earlier test added. `arguments` are passed on: a
    /// `-key value` pair seeds the app's `UserDefaults`, as the system reads such arguments.
    @MainActor static func launchInEnglish(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--sample-data"] + arguments
        app.launch()
        return app
    }

    /// Tab bar items are buttons, whatever the tab bar shows as on this iOS version.
    @MainActor func openTab(_ title: String) {
        let tab = buttons[title].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: Self.dataTimeout))
        tab.tap()
    }

    /// The season picker in the toolbar, which reads the season shown, such as "2026-27".
    @MainActor var seasonPicker: XCUIElement {
        navigationBars.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*20[0-9]{2}-[0-9]{2}")).firstMatch
    }

    /// Picks the season before the one shown, which is over whatever today's date: all its races
    /// are in. Returns the season picked, such as "2025-26".
    @discardableResult
    @MainActor func pickPreviousSeason() -> String {
        let picker = seasonPicker
        let start = Int(picker.label.suffix(7).prefix(4)) ?? 0
        let previous = "\(start - 1)-\(String(start).suffix(2))"
        picker.tap()
        buttons.matching(NSPredicate(format: "label == %@", previous)).firstMatch.tapOnceStill()
        return previous
    }

    /// The tabs between a screen's own content and its press, not the circuit tabs of the screen it
    /// was pushed from, which can linger while it slides away.
    @MainActor var pressTabs: XCUIElement {
        segmentedControls.containing(.button, identifier: "News").firstMatch
    }

    /// The tabs between the World Cup and the IBU Cup, of the calendar or the standings.
    @MainActor var circuitTabs: XCUIElement {
        segmentedControls.containing(.button, identifier: "IBU Cup").firstMatch
    }

    /// A pop-up button of the toolbar, found by its identifier once it shows `value`.
    @MainActor func toolbarPicker(_ identifier: String, shows value: String) -> XCUIElement {
        navigationBars.buttons.matching(identifier: identifier)
            .matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }
}

extension XCUIElement {
    /// The frame to a hundredth of a point: read again after a scroll, a frame that hasn't moved can
    /// differ by a rounding error (40.66666666666664 for 40.66666666666667).
    var roundedFrame: CGRect {
        let frame = frame
        func rounded(_ value: CGFloat) -> CGFloat { (value * 100).rounded() / 100 }
        return CGRect(
            x: rounded(frame.minX), y: rounded(frame.minY), width: rounded(frame.width), height: rounded(frame.height))
    }

    /// Taps an item of a menu just opened once it shows and two reads of its frame in a row agree. A tap
    /// while the menu opens can land on another item, another season picked, or on none, the menu left
    /// open over the screen.
    @MainActor func tapOnceStill() {
        XCTAssertTrue(waitForExistence(timeout: 5), "\(self) never showed")
        var last: CGRect?
        let end = Date.now + 10
        while Date.now < end {
            let frame = roundedFrame
            if frame == last {
                tap()
                return
            }
            last = frame
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("\(self) never stood still")
    }
}
