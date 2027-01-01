import XCTest
@testable import StrandAnalytics

final class BedPlanTests: XCTestCase {
    private let bed = 23 * 60 + 5, wake = 6 * 60 + 20

    func testNothingBeforeTheBedtimeOrAtIt() {
        XCTAssertNil(BedPlan.left(now: 20 * 60, bed: bed, wake: wake, slept: false))
        XCTAssertNil(BedPlan.left(now: bed, bed: bed, wake: wake, slept: false))
    }
    func testCountsDownOnBothSidesOfMidnight() {
        XCTAssertEqual(BedPlan.left(now: 23 * 60 + 43, bed: bed, wake: wake, slept: false), 6 * 60 + 37)
        XCTAssertEqual(BedPlan.left(now: 5 * 60 + 40, bed: bed, wake: wake, slept: false), 40)
        XCTAssertEqual(BedPlan.left(now: 60, bed: bed, wake: wake, slept: false), 5 * 60 + 20)
    }
    func testBedtimeAfterMidnight() {
        XCTAssertNil(BedPlan.left(now: 23 * 60, bed: 30, wake: 8 * 60, slept: false))
        XCTAssertEqual(BedPlan.left(now: 60, bed: 30, wake: 8 * 60, slept: false), 7 * 60)
    }
    func testNothingInTheMorningOrAfterANight() {
        XCTAssertNil(BedPlan.left(now: 9 * 60, bed: bed, wake: wake, slept: false))
        XCTAssertNil(BedPlan.left(now: wake, bed: bed, wake: wake, slept: false))
        XCTAssertNil(BedPlan.left(now: 5 * 60, bed: bed, wake: wake, slept: true))             // up early, the night is done
    }
}
