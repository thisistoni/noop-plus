import XCTest
@testable import StrandAnalytics

final class StressTrendTests: XCTestCase {
    private func day(_ v: Double, read: Int = 20, awake: Int = 30) -> StressTrend.Day {
        .init(levels: (0..<48).map { $0 >= 14 && $0 < 14 + read ? v : nil }, awake: awake)
    }

    func testADayNeedsThreeHours() {
        XCTAssertNil(day(2, read: 5).average)
        XCTAssertEqual(day(2, read: 6).average ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(StressTrend.Day(levels: [nil, 1, 1, 1, 2, 2, 2], awake: 8).average ?? 0, 1.5, accuracy: 1e-9)
    }

    func testAwakeIsNeverLessThanWhatWasRead() {
        XCTAssertEqual(day(1, read: 20, awake: 3).awake, 20)
    }

    func testAverageStepAndMeasured() throws {
        let t = try XCTUnwrap(StressTrend(now: Array(repeating: day(1.1), count: 7), before: Array(repeating: day(1.4), count: 7)))
        XCTAssertEqual(t.average, 1.1, accuracy: 1e-9)
        XCTAssertEqual(t.before ?? 0, 1.4, accuracy: 1e-9)
        XCTAssertEqual(t.change ?? 0, -0.3, accuracy: 1e-9)
        XCTAssertEqual(t.isSteady, false)
        XCTAssertEqual(t.measured, 2.0 / 3, accuracy: 1e-9)
    }

    func testSmallStepsAreSteadyAndTwoTenthsAreNot() {
        let of = { (a: Double, b: Double) in StressTrend(now: Array(repeating: self.day(a), count: 7), before: Array(repeating: self.day(b), count: 7))?.isSteady }
        XCTAssertEqual(of(1.1, 1.0), true)
        XCTAssertEqual(of(1.2, 1.0), false)
        XCTAssertEqual(of(1.0, 1.2), false)
    }

    /// A day with too little to have an average still counts as time that wasn't measured.
    func testADayHardlyWornLowersWhatWasMeasured() throws {
        let t = try XCTUnwrap(StressTrend(now: [day(1, read: 30), day(1, read: 30), day(1, read: 0)], before: []))
        XCTAssertEqual(t.measured, 2.0 / 3, accuracy: 1e-9)
        XCTAssertNil(t.before); XCTAssertNil(t.change); XCTAssertNil(t.isSteady)
    }

    func testNothingToSay() {
        XCTAssertNil(StressTrend(now: [nil, nil], before: [day(1)]))
        XCTAssertNil(StressTrend(now: [day(1, read: 2)], before: []))
    }

    // MARK: Where a logged thing stands (`LogEffects.standing`)

    private func result(_ d: Double, with: Int, without: Int, q: Double, worth: Double = 1) -> LogEffects.Result {
        .init(tag: "Coffee", outcome: "Sleep score", delta: d, nWith: with, nWithout: without, matched: true, p: q, q: q, worth: worth)
    }
    func testStanding() {
        XCTAssertEqual(LogEffects.standing(nil, with: 2), .needs(3))
        XCTAssertEqual(LogEffects.standing(nil, with: 0), .needs(5))
        XCTAssertEqual(LogEffects.standing(nil, with: 9), .unread)
        XCTAssertEqual(LogEffects.standing(result(-4, with: 4, without: 20, q: 0.01), with: 6), .needs(1))
        XCTAssertEqual(LogEffects.standing(result(-4, with: 9, without: 3, q: 0.01), with: 9), .needsWithout(2))
        XCTAssertEqual(LogEffects.standing(result(-4, with: 9, without: 20, q: 0.01), with: 9), .clear(-4))
        XCTAssertEqual(LogEffects.standing(result(-4, with: 9, without: 20, q: 0.4), with: 9), .unclear)
        XCTAssertEqual(LogEffects.standing(result(-0.4, with: 9, without: 20, q: 0.01), with: 9), .unclear)
    }
}
