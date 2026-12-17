import XCTest
@testable import StrandAnalytics

final class SleepNeedAwakeTests: XCTestCase {
    /// A night spent awake with the strap on raises tomorrow's need; a night with no data doesn't.
    func testAwakeNightAddsDebt() {
        let usual = Array(repeating: SleepNeed.Sleep(nightMin: 480), count: 14)
        let missing = SleepNeed(past: ([SleepNeed.Sleep(nightMin: nil)] + usual)[...])
        let awake = SleepNeed(past: ([SleepNeed.Sleep(nightMin: nil, awake: true)] + usual)[...])
        XCTAssertGreaterThan(awake.debtMin, missing.debtMin + 200)
        XCTAssertGreaterThan(awake.totalMin, missing.totalMin)
    }
}
