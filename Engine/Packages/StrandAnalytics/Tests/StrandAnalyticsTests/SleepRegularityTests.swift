import XCTest
@testable import StrandAnalytics

/// Noop+: the Sleep Regularity Index from bed and wake times.
final class SleepRegularityTests: XCTestCase {
    private let day0 = 1_765_000_000 - 1_765_000_000 % 86_400     // a UTC midnight
    /// Night `i` from `bed` to `wake`, as hours after that day's midnight (may pass 24).
    private func night(_ i: Int, _ bed: Double, _ wake: Double) -> (start: Int, end: Int) {
        (day0 + i * 86_400 + Int(bed * 3600), day0 + i * 86_400 + Int(wake * 3600))
    }

    func testTheSameHoursEveryDayIs100() {
        let n = (0..<7).map { night($0, 23, 31) }
        XCTAssertEqual(SleepRegularity.index(n)!, 100, accuracy: 1e-9)
        XCTAssertEqual(SleepRegularity.consistency(n)!, 1, accuracy: 1e-9)
    }

    func testTwoHoursOffEveryOtherNight() {
        // 8 hours each, alternating 23:00 and 01:00: 4 of 24 hours differ between neighbours.
        let n = (0..<7).map { $0 % 2 == 0 ? night($0, 23, 31) : night($0, 25, 33) }
        XCTAssertEqual(SleepRegularity.index(n)!, 200 * (1 - 4.0 / 24) - 100, accuracy: 1e-6)
    }

    func testMorningNightsAndNightsAcrossMidnightAreLikeAnyOther() {
        let late = (0..<7).map { night($0, 28, 35) }          // 04:00 to 11:00 every day
        XCTAssertEqual(SleepRegularity.index(late)!, 100, accuracy: 1e-9)
        // Same length every night, so 1 minus the variation in length would call this perfectly regular.
        let swinging = (0..<7).map { $0 % 2 == 0 ? night($0, 22, 29) : night($0, 28, 35) }
        XCTAssertLessThan(SleepRegularity.index(swinging)!, 60)
        XCTAssertEqual(VitalityEngine.sleepConsistency(nightlyHours: Array(repeating: 7, count: 7))!, 1, accuracy: 1e-9)
    }

    func testAMissingNightIsAGapNotAPair() {
        var n = (0..<7).map { night($0, 23, 31) }
        n.remove(at: 3)
        XCTAssertEqual(SleepRegularity.index(n)!, 100, accuracy: 1e-9)    // 4 pairs left, all the same
        XCTAssertNil(SleepRegularity.index(Array(n.prefix(3))))           // 2 pairs: too few
    }

    func testOnlyTheNewestWeekCounts() {
        let old = (0..<7).map { $0 % 2 == 0 ? night($0, 20, 26) : night($0, 26, 32) }
        let recent = (7..<14).map { night($0, 23, 31) }
        XCTAssertEqual(SleepRegularity.index(old + recent)!, 100, accuracy: 1e-9)
    }
}
