import XCTest
@testable import StrandAnalytics

final class SleepNeedTests: XCTestCase {
    private func need(_ d: [SleepNeed.Sleep], before: Double = 0) -> SleepNeed { SleepNeed(past: d[...], before: before) }

    func testNothingKnownIsTheUsualNeed() { XCTAssertEqual(need([]).totalMin, 480) }
    func testAShortNightIsPartlyOwed() {
        let n = need([.init(nightMin: 360)])
        XCTAssertEqual(n.debtMin, 66, accuracy: 0.01); XCTAssertEqual(n.totalMin, 546, accuracy: 0.01)
    }
    func testANapIsTakenOff() { XCTAssertEqual(need([.init(nightMin: 480, after: 45)]).totalMin, 435) }
    func testALongNapLeavesSixHours() {
        let n = need([.init(nightMin: 474, after: 221)])
        XCTAssertEqual(n.napMin, 221); XCTAssertEqual(n.totalMin, 360)
    }
    func testAVeryShortWeekIsCapped() { XCTAssertEqual(need(Array(repeating: .init(nightMin: 180), count: 10)).totalMin, 570) }
    /// The shorter night after a nap leaves no debt behind: the nap already paid for it.
    func testANapPaysForTheNightAfterItOnce() {
        XCTAssertEqual(need([.init(nightMin: 400), .init(nightMin: 480, after: 80)]).debtMin, 0)
        XCTAssertGreaterThan(need([.init(nightMin: 400), .init(nightMin: 480)]).debtMin, 0)
    }
    func testADayWithoutDataOwesNothing() { XCTAssertEqual(need([.init(nightMin: nil), .init(nightMin: 480)]).debtMin, 0) }
    func testSleepBeforeTheNightCountsForIt() { XCTAssertEqual(need([.init(nightMin: 480)], before: 60).totalMin, 420) }
}
