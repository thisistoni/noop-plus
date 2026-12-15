import XCTest

/// Taps through the app like a person would. Run: ./build.sh test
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
        for t in ["Sleep", "Training", "Body", "Ask"] { app.buttons[t].firstMatch.tap(); XCTAssert(app.staticTexts["Not here yet."].firstMatch.waitForExistence(timeout: 3)) }
        app.buttons["Today"].firstMatch.tap()
        app.buttons["Settings"].tap()
        XCTAssert(app.staticTexts["Your data"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile'")).firstMatch.tap()
        XCTAssert(app.staticTexts["Highest heart rate"].waitForExistence(timeout: 3))
    }
}
