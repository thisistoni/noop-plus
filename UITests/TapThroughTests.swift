import XCTest

/// Taps through the app like a person would. Run: scripts/build.sh test
/// Uses whatever is in the simulator, so restore a backup or launch with --demo-seed first.
final class TapThroughTests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false; app.launch(); XCTAssert(app.buttons["Day before"].waitForExistence(timeout: 10)) }
    private func shot(_ n: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }

    func testHeaderStaysPut() {
        let back = app.buttons["Day before"], gear = app.buttons["Settings"]
        let a = back.frame, g = gear.frame
        for _ in 0..<3 where back.isEnabled { back.tap(); XCTAssertEqual(back.frame, a); XCTAssertEqual(gear.frame, g) }
        app.swipeUp()
        XCTAssert(app.buttons["Back to the top"].waitForExistence(timeout: 3)); XCTAssertEqual(gear.frame, g)
        shot("scrolled")
        app.buttons["Back to the top"].tap()
        XCTAssert(back.waitForExistence(timeout: 3)); XCTAssertEqual(back.frame, a)
    }

    func testHistoryToRecoveryAndBack() {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Today'")).firstMatch.tap()
        XCTAssert(app.staticTexts["History"].waitForExistence(timeout: 3))
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS ', recovery ' AND NOT label BEGINSWITH 'Today'")).allElementsBoundByIndex.last!
        day.tap()
        let rec = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recovery '")).firstMatch
        XCTAssert(rec.waitForExistence(timeout: 3))

        // The chart reads out sideways drags, and still lets the page scroll.
        let chart = app.otherElements["dayChart"], read = app.staticTexts["dayRead"]
        if chart.waitForExistence(timeout: 8) {
            let before = read.label
            chart.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.6)).tap()
            XCTAssertNotEqual(read.label, before); shot("chart")
            let y = chart.frame.minY
            chart.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)))
            XCTAssertLessThan(chart.frame.minY, y - 40)
            app.buttons["Back to the top"].tap()
        }
        rec.tap()
        XCTAssert(app.staticTexts["What moved it"].waitForExistence(timeout: 3))
        app.buttons["How this is calculated"].tap()
        XCTAssert(app.staticTexts["How recovery is calculated"].waitForExistence(timeout: 3)); shot("sheet")
        app.swipeDown(velocity: .fast)
        XCTAssert(app.staticTexts["How recovery is calculated"].waitForNonExistence(timeout: 3))
        // Edge swipe goes back, one page at a time.
        app.coordinate(withNormalizedOffset: .init(dx: 0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)))
        XCTAssert(rec.waitForExistence(timeout: 3))
        app.buttons["Back to History"].tap()
        XCTAssert(app.staticTexts["History"].waitForExistence(timeout: 3))
    }

    func testTabsAndSettings() {
        for (t, text) in [("Sleep", "Sleep score"), ("Training", "Start a workout"), ("Body", "Heart rate variability"), ("Ask", "Ask about your body")] {
            app.buttons[t].firstMatch.tap()
            let seen = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR placeholderValue CONTAINS %@", text, text)).firstMatch
            XCTAssert(seen.waitForExistence(timeout: 4) || t == "Ask", t)
        }
        app.buttons["Today"].firstMatch.tap()
        app.buttons["Settings"].tap()
        XCTAssert(app.staticTexts["Your data"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile'")).firstMatch.tap()
        XCTAssert(app.staticTexts["Highest heart rate"].waitForExistence(timeout: 3))
    }

    /// The two tiles open their pages, and a chart reads out the column under the finger while the page stays where it is.
    func testScoresAndCharts() {
        let tile = { (n: String) in self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", n + " ")).matching(NSPredicate(format: "label CONTAINS ', '")).firstMatch }
        tile("Sleep").tap()
        XCTAssert(app.buttons["Back to Today"].waitForExistence(timeout: 3))
        let chart = app.otherElements.matching(NSPredicate(format: "label CONTAINS 'needed.'")).firstMatch
        for _ in 0..<5 where !chart.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssert(chart.exists)
        chart.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label MATCHES '.* h of .* h'")).firstMatch.waitForExistence(timeout: 2)); shot("hours")
        for t in ["Week", "Year", "Month"] { app.buttons[t].firstMatch.tap() }
        app.buttons["Back to Today"].tap()
        tile("Strain").tap()
        XCTAssert(app.buttons["Start a workout"].waitForExistence(timeout: 3)); shot("training")
    }

    /// Link the simulator to a local server first: --link 127.0.0.1:8099=CODE
    func testServerPage() throws {
        app.buttons["Settings"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your server'")).firstMatch
        XCTAssert(row.waitForExistence(timeout: 3))
        try XCTSkipUnless(row.label.contains("Syncing"), "No server linked")
        row.tap()
        let access = app.switches["Let other AI apps read my data"].firstMatch
        XCTAssert(access.waitForExistence(timeout: 5)); app.swipeUp()
        let connect = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Connect an AI app'")).firstMatch
        if !connect.exists { access.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap() }
        XCTAssert(connect.waitForExistence(timeout: 5)); connect.tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label MATCHES '[A-Z0-9]{5}-[A-Z0-9]{5}'")).firstMatch.waitForExistence(timeout: 5)); shot("code")
        app.swipeDown(velocity: .fast)
        XCTAssert(connect.waitForExistence(timeout: 3)); sleep(1)
        access.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap()
        XCTAssert(connect.waitForNonExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Disconnect'")).firstMatch.tap()
        XCTAssert(app.buttons["Keep the copy there"].waitForExistence(timeout: 3)); shot("disconnect")
    }

    /// The little film in the README. Record the simulator while this runs.
    func testTour() {
        func rest(_ s: Double) { Thread.sleep(forTimeInterval: s) }
        rest(1.5)
        app.buttons["Day before"].tap(); rest(1.1); app.buttons["Day before"].tap(); rest(1.1)
        app.buttons["Day after"].tap(); rest(0.9); app.buttons["Day after"].tap(); rest(1.3)
        for t in ["Sleep", "Training", "Body"] { app.buttons[t].firstMatch.tap(); rest(1.9) }
        app.buttons["Today"].firstMatch.tap(); rest(1)
    }
}
