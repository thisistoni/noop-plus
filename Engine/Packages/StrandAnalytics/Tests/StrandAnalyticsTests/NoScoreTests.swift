import XCTest
@testable import StrandAnalytics

final class NoScoreTests: XCTestCase {
    private func f(_ set: (inout NoScore.Facts) -> Void) -> NoScore.Facts { var x = NoScore.Facts(); set(&x); return x }

    func testNoNight() {
        XCTAssertEqual(NoScore.why(.recovery, f { $0.current = false }), .syncing)
        XCTAssertEqual(NoScore.why(.recovery, f { $0.nightWornMin = 0; $0.nightRise = 40 }), .charging)
        XCTAssertEqual(NoScore.why(.sleep, f { $0.nightWornMin = 0; $0.lastSoc = 10 }), .battery)
        XCTAssertEqual(NoScore.why(.recovery, f { $0.nightWornMin = 5; $0.lastSoc = 60 }), .off)
        XCTAssertEqual(NoScore.why(.recovery, f { $0.nightWornMin = 500; $0.awake = true }), .awake)
        // Worn but no night found, or nothing read yet: no claim.
        XCTAssertEqual(NoScore.why(.recovery, f { $0.nightWornMin = 300 }), .unknown)
        XCTAssertEqual(NoScore.why(.recovery, f { _ in }), .unknown)
    }

    func testANightWithoutAScore() {
        let night: (inout NoScore.Facts) -> Void = { $0.night = true; $0.asleepMin = 420; $0.spanMin = 480; $0.nightWornMin = 480 }
        XCTAssertEqual(NoScore.why(.recovery, f { night(&$0); $0.asleepMin = 95 }), .short)
        XCTAssertEqual(NoScore.why(.recovery, f { night(&$0); $0.unrecordedMin = 150 }), .holes)
        XCTAssertEqual(NoScore.why(.recovery, f { night(&$0) }), .noHRV)
        XCTAssertEqual(NoScore.why(.recovery, f { night(&$0); $0.hrv = true; $0.learned = 2 }), .learning(2))
        XCTAssertEqual(NoScore.why(.recovery, f { night(&$0); $0.hrv = true }), .unknown)
        XCTAssertEqual(NoScore.why(.recovery, f { night(&$0); $0.current = false }), .syncing)
        XCTAssertEqual(NoScore.why(.sleep, f { night(&$0); $0.unrecordedMin = 300 }), .holes)
        XCTAssertEqual(NoScore.why(.sleep, f { night(&$0) }), .unknown)
    }

    func testNothingIsSaidWhileHistoryIsComingIn() {
        // A past day too: the strap was away for days and is handing them over now.
        let end = 1_780_000_000.0
        XCTAssertFalse(NoScore.allIn(until: end, syncedAt: end + 3600, backfilling: true))
        XCTAssertFalse(NoScore.allIn(until: end, syncedAt: end - 60, backfilling: false), "not synced since that night")
        XCTAssertFalse(NoScore.allIn(until: end, syncedAt: nil, backfilling: false))
        XCTAssertTrue(NoScore.allIn(until: end, syncedAt: end + 1, backfilling: false))
        XCTAssertEqual(NoScore.why(.recovery, f { $0.current = false; $0.nightWornMin = 0; $0.lastSoc = 60 }), .syncing)
        XCTAssertEqual(NoScore.why(.sleep, f { $0.current = false; $0.nightWornMin = 500; $0.awake = true }), .syncing)
    }

    func testStrainIsntOffWhileTheDayGoesOn() {
        XCTAssertEqual(NoScore.why(.strain, f { $0.dayOver = false; $0.dayWornMin = 0 }), .unknown)
    }

    func testStrain() {
        XCTAssertEqual(NoScore.why(.strain, f { $0.dayWornMin = 0 }), .off)
        XCTAssertEqual(NoScore.why(.strain, f { $0.dayWornMin = 600 }), .unknown)
        XCTAssertEqual(NoScore.why(.strain, f { $0.current = false }), .syncing)
    }
}
