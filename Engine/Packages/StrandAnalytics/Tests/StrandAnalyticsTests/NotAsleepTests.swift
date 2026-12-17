import XCTest
@testable import StrandAnalytics

/// Noop+: which found sleep is the one the person removed.
final class NotAsleepTests: XCTestCase {
    private let evening = [(start: 72_000, end: 80_000)]            // a removed stretch, 2 h 13 min

    func testTheSameSleepFoundAgainALittleDifferently() {
        XCTAssertTrue(NotAsleep.covers(start: 72_000, end: 80_000, evening))
        XCTAssertTrue(NotAsleep.covers(start: 72_090, end: 79_700, evening))
        XCTAssertTrue(NotAsleep.covers(start: 71_400, end: 80_600, evening))
    }

    func testANightThatOnlyTouchesItStays() {
        // The strap joined the removed evening and the night after it into one.
        XCTAssertFalse(NotAsleep.covers(start: 72_000, end: 110_000, evening))
        XCTAssertFalse(NotAsleep.covers(start: 79_000, end: 108_000, evening))
        XCTAssertFalse(NotAsleep.covers(start: 84_000, end: 110_000, evening))
    }

    func testHalfIsEnoughAndNothingRemovedChangesNothing() {
        XCTAssertTrue(NotAsleep.covers(start: 76_000, end: 84_000, evening))
        XCTAssertFalse(NotAsleep.covers(start: 76_100, end: 84_100, evening))
        XCTAssertFalse(NotAsleep.covers(start: 72_000, end: 80_000, []))
        XCTAssertFalse(NotAsleep.covers(start: 80_000, end: 80_000, evening))
    }
}
