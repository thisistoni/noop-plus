import XCTest
@testable import StrandAnalytics

final class SilentStrapTests: XCTestCase {
    private var c: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Vienna")!; return c }()
    private func t(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { c.date(from: DateComponents(year: 2026, month: 3, day: day, hour: h, minute: m))! }
    private func due(_ heard: Date, bed: Int? = 23 * 60, wake: Int? = 7 * 60) -> Date { SilentStrap.due(heard: heard, bedtime: bed, wake: wake, calendar: c) }

    func testSixHoursInTheDay() { XCTAssertEqual(due(t(10, 9)), t(10, 15)) }
    func testBeforeBedWhenThatComesFirst() {
        XCTAssertEqual(due(t(10, 17)), t(10, 22, 15))
        XCTAssertEqual(due(t(10, 19, 15)), t(10, 22, 15))          // exactly three hours
    }
    func testNobodyIsWoken() {
        XCTAssertEqual(due(t(10, 20)), t(11, 8))                   // too short before bed, so in the morning
        XCTAssertEqual(due(t(11, 1)), t(11, 8))                    // six hours end at 7:00, just as they get up
        XCTAssertEqual(due(t(11, 3)), t(11, 9))
    }
    func testBedtimeAfterMidnight() {
        XCTAssertEqual(due(t(10, 19), bed: 30, wake: 9 * 60), t(10, 23, 45))
        XCTAssertEqual(due(t(10, 23), bed: 30, wake: 9 * 60), t(11, 10))
    }
    func testBedtimeCountedFromTheDayBefore() {
        XCTAssertEqual(due(t(10, 17), bed: -60), due(t(10, 17), bed: 23 * 60))
        XCTAssertEqual(due(t(10, 19), bed: 1470, wake: 9 * 60), due(t(10, 19), bed: 30, wake: 9 * 60))
    }
    func testSleepsInTheDay() {
        XCTAssertEqual(due(t(10, 3), bed: 8 * 60, wake: 15 * 60), t(10, 7, 15))
        XCTAssertEqual(due(t(10, 7), bed: 8 * 60, wake: 15 * 60), t(10, 16))
        XCTAssertEqual(due(t(10, 18), bed: 8 * 60, wake: 15 * 60), t(11, 0))
    }
    func testUnknownTimes() {
        XCTAssertEqual(due(t(10, 18), bed: nil, wake: nil), t(10, 22, 15))
        XCTAssertEqual(due(t(10, 21), bed: nil, wake: nil), t(11, 9))
    }
    func testClocksGoForward() { XCTAssertEqual(due(t(28, 21)), t(29, 8)) }
    /// Never sooner than three hours, never later than a night away, whatever the times.
    func testAlwaysInBounds() {
        for h in 0..<48 { for bed in stride(from: 0, to: 1440, by: 90) { for len in [300, 480, 660] {
            let heard = t(10, 0).addingTimeInterval(Double(h) * 1800), d = due(heard, bed: bed, wake: bed + len).timeIntervalSince(heard)
            XCTAssertGreaterThanOrEqual(d, 3 * 3600); XCTAssertLessThanOrEqual(d, 18 * 3600)
        } } }
    }
}
