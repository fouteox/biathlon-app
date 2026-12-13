import XCTest

/// What the tests of a race being run or replayed share (`LiveRaceUITests`, `LiveAthleteUITests`,
/// `ReplayedAthleteUITests`). It has no test of its own: each would run in all of them.
class LiveRaceTestCase: XCTestCase {
    /// The head of the athlete's sheet just opened over the race, once it shows.
    @MainActor func openedSheet(in app: XCUIApplication) throws -> XCUIElement {
        let header = app.descendants(matching: .any).matching(identifier: "athlete-race-header").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "No athlete's sheet")
        XCTAssertTrue(app.buttons["athlete-race-close"].exists)
        return header
    }

    /// Brings the athlete's sheet just opened to its full height, and checks that it got there: an audit
    /// at its medium one reads the race going on behind its glass as text no element says. On a busy
    /// machine the sheet can miss a swipe, which a second one makes up for.
    @MainActor func raiseSheet(in app: XCUIApplication) throws {
        let header = try openedSheet(in: app)
        let top = app.frame.height * 0.35
        XCTAssertGreaterThan(header.frame.minY, top, "The sheet opened at its full height")
        for _ in 0..<3 {
            header.swipeUp()
            let end = Date.now + 4
            while Date.now < end {
                if header.frame.minY < top { return }
            }
        }
        XCTFail("The sheet never took its full height")
    }

    /// The first row of the standings, clear of the bar whose top is `glass`'s: at the largest sizes
    /// the cards above push it off screen, and the list moves up a little at a time until it shows.
    @MainActor func firstRow(above glass: XCUIElement, in app: XCUIApplication) throws -> XCUIElement {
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
    @MainActor func waitForLabel(of element: XCUIElement, matching pattern: String) throws -> String {
        let deadline = Date.now + 90
        var label = element.label
        while label.range(of: pattern, options: .regularExpression) == nil, Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            label = element.label
        }
        XCTAssertNotNil(label.range(of: pattern, options: .regularExpression), label)
        return label
    }

    /// The labels of the rows `identifier` on screen, from the top, from one snapshot: read one by one, as
    /// the race goes on, a row can leave the list before its turn, and the read of it fails.
    @MainActor func shownLabels(ofRows identifier: String, in app: XCUIApplication) throws -> [String] {
        let snapshot = try app.snapshot()
        return Self.elements(of: snapshot)
            .filter {
                $0.identifier == identifier && snapshot.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
            }
            .sorted { $0.frame.minY < $1.frame.minY }
            .map(\.label)
    }

    /// The row of `rows` that names the athlete `name`, "FERRATI M.", wherever the race has taken it.
    @MainActor func row(of name: String, in rows: XCUIElementQuery) -> XCUIElement {
        rows.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    /// Reads `list` from one snapshot at a time, once it stands still and whole: its layout, as a pack
    /// shooting changes the labels several times a second, faster than a slow runner reads two snapshots.
    /// Compares each screen with the one that stood still before it. Whatever changed, each row keeps the
    /// height it first had. With the same rows in the same order, out of the race alike, every row keeps
    /// its frame and `anchor`, the header that tells where the list is scrolled, its own: so does a row
    /// whose athlete came onto the range, fired or, if `leaving`, left it. Until athletes have done each,
    /// and one followed throughout, whose frames before, during and after its shooting the run keeps.
    @MainActor func checkNoShift(in list: XCUIElement, rows: String, anchor: String, leaving: Bool) throws {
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
            guard let last, screen.stands(as: last), screen.isWhole else { continue }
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

    /// Every element of `snapshot`, in the order VoiceOver reads them.
    @MainActor static func elements(of snapshot: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        [snapshot] + snapshot.children.flatMap(elements(of:))
    }

    /// Follows the athlete of the row at `edge` of `rows`, the list scrolled to that end: on their screen,
    /// the star, then back to the race. Returns their name, as their row names them.
    @MainActor func follow(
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
        // "FERRATI M.": their screen's title begins with the family name.
        let shown = try shownLabels(ofRows: rows.firstMatch.identifier, in: app).map(LiveBoard.name(in:))
        let name = try XCTUnwrap(
            (edge == .top ? shown : shown.reversed()).first { row(of: $0, in: rows).isHittable }, "No row to tap")
        let theirs = app.navigationBars.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "\(name.split(separator: " ")[0]) "))
        row(of: name, in: rows).tap()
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

    /// Moves the list up until `element` is clear of the glass over it, `glass` its top.
    @MainActor func bring(_ element: XCUIElement, above glass: XCUIElement, in app: XCUIApplication) throws {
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

    /// Opens `race` of the event at `place` of the season `back` seasons before this one, from the
    /// calendar on the circuit it shows: over whatever today's date.
    @MainActor func openFinishedRace(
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

    /// As `AccessibilityUITests` audits: the text sizes, clipping and contrast are the system's.
    static let auditTypes = XCUIAccessibilityAuditType.all.subtracting([
        .dynamicType, .textClipped, .contrast,
    ])

    /// A screenshot the CI keeps among the run's artifacts, to see the screen without a Mac.
    @MainActor func keepScreenshot(of app: XCUIApplication, named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// An end of the list.
    enum ListEnd {
        case top
        case bottom
    }
}

extension XCUIApplication {
    /// The bar's menu of the point held, once it holds `point`, as the menu names it.
    @MainActor func heldPoint(_ point: String) -> XCUIElement {
        buttons.matching(identifier: "timing-point").matching(NSPredicate(format: "value == %@", point)).firstMatch
    }

    /// Picks the split `index` along the leg, from 0, in the menu of points just opened, once the menu
    /// holds still, waits until the bar holds it, and returns its name. A split reads as its distance,
    /// "8.3 km", "8,3 km", which the race's format tells, and the menu, opening upwards from the bar,
    /// lists the points from the finish.
    @discardableResult @MainActor func pickSplitInMenu(_ index: Int) throws -> String {
        func km(_ split: XCUIElement) -> Double {
            Double(split.label.prefix { $0.isNumber || $0 == "." || $0 == "," }.replacing(",", with: ".")) ?? .infinity
        }
        let query = buttons.matching(NSPredicate(format: "label MATCHES %@", #"[0-9]+([.,][0-9]+)?.km"#))
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 5))
        let splits = query.allElementsBoundByIndex.sorted { km($0) < km($1) }
        let split = try XCTUnwrap(splits.indices.contains(index) ? splits[index] : nil, "\(splits.map(\.label))")
        let name = split.label
        split.tapOnceStill()
        XCTAssertTrue(heldPoint(name).waitForExistence(timeout: 5), "The bar never held \(name)")
        return name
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
struct LiveBoard: Equatable {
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
struct RaceOrderScreen: Equatable {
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
struct ShootingScreen: Equatable {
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

    /// Whether the same rows stand in the same order at the same frames as in `other`, whatever their
    /// shootings tell: a list on its way somewhere doesn't.
    func stands(as other: ShootingScreen) -> Bool {
        order == other.order && rows.map(\.frame) == other.rows.map(\.frame) && anchor == other.anchor
    }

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
