import XCTest
@testable import StrandAnalytics

final class BatteryEveningWarningTests: XCTestCase {
    private let mg = BatteryEstimator.ratedLifeHoursWhoop5
    private let now = 1_780_000_000, h = 3600

    func testAFreshStrapGoesByItsRatedLife() {
        // No readings yet: 20% of 12 days, of which the part above the 10% cutoff.
        XCTAssertEqual(BatteryEstimator.usableHours(soc: 20, estimate: nil, ratedHours: mg), 28.8, accuracy: 0.01)
        let rated = BatteryEstimator.Estimate(remainingHours: 57.6, source: .rated, currentSoc: 20)
        XCTAssertEqual(BatteryEstimator.usableHours(soc: 20, estimate: rated, ratedHours: mg), 28.8, accuracy: 0.01)
        // Once measured, the measured use wins.
        let measured = BatteryEstimator.Estimate(remainingHours: 20, source: .measured, currentSoc: 20)
        XCTAssertEqual(BatteryEstimator.usableHours(soc: 20, estimate: measured, ratedHours: mg), 10, accuracy: 0.01)
        // A charge newer than the estimate's last reading goes at the measured rate.
        let older = BatteryEstimator.Estimate(remainingHours: 40, source: .measured, currentSoc: 40)
        XCTAssertEqual(BatteryEstimator.usableHours(soc: 20, estimate: older, ratedHours: mg), 10, accuracy: 0.01)
    }

    func testWarnsInTimeForTheEvening() {
        // 10:00, the evening from 18:00, the night ends at 7:00 tomorrow: 21 hours and the reserve.
        let eve = now + 8 * h, end = now + 21 * h
        func at(_ soc: Double, _ e: BatteryEstimator.Estimate? = nil, charging: Bool? = false) -> Int? {
            BatteryEstimator.eveningWarning(now: now, evening: eve, nightEnd: end, soc: soc,
                                            usableHours: BatteryEstimator.usableHours(soc: soc, estimate: e, ratedHours: mg), charging: charging)
        }
        XCTAssertEqual(at(17), eve)                      // 20 hours left above the cutoff: said at 18:00
        XCTAssertNil(at(20))                             // 28.8 hours: lasts
        XCTAssertNil(at(17, charging: true))
        XCTAssertEqual(at(17, charging: nil), eve)       // unknown still warns
        // In the evening it's said right away.
        XCTAssertEqual(BatteryEstimator.eveningWarning(now: eve + h, evening: eve, nightEnd: end, soc: 15, usableHours: 14, charging: false), eve + h)
        // A fast fit from a few readings at a comfortable level stays quiet.
        let fast = BatteryEstimator.Estimate(remainingHours: 12, source: .measured, currentSoc: 55)
        XCTAssertNil(at(55, fast))
        XCTAssertNotNil(at(45, BatteryEstimator.Estimate(remainingHours: 12, source: .measured, currentSoc: 45)))
        // A night already over isn't judged.
        XCTAssertNil(BatteryEstimator.eveningWarning(now: end + 1, evening: eve, nightEnd: end, soc: 11, usableHours: 1, charging: false))
    }

    func testPlannedAgainUntilItCameAndOnceADay() {
        let day = "2026-12-17", eve = now + 8 * h
        // 10:00, short: planned for 18:00. Nothing has come yet.
        var plan: ChargeNotice.Plan?, noticed: String?
        XCTAssertEqual(ChargeNotice.evening(day: day, at: eve, noticed: noticed), .plan(.init(day: day, at: eve)))
        plan = .init(day: day, at: eve)
        // 12:00, twenty minutes on the battery pack: taken away, but not done.
        (noticed, plan) = ChargeNotice.settle(noticed: noticed, plan: plan, now: now + 2 * h)
        XCTAssertEqual(ChargeNotice.evening(day: day, at: nil, noticed: noticed), .drop); plan = nil
        // 13:00, short again: planned again.
        (noticed, plan) = ChargeNotice.settle(noticed: noticed, plan: plan, now: now + 3 * h)
        XCTAssertEqual(ChargeNotice.evening(day: day, at: eve, noticed: noticed), .plan(.init(day: day, at: eve)))
        plan = .init(day: day, at: eve)
        // While it's planned for today, the engine's own stays quiet; for tomorrow it may come.
        XCTAssertFalse(ChargeNotice.free(day: day, noticed: noticed, plan: plan, now: now + 4 * h))
        XCTAssertTrue(ChargeNotice.free(day: "2026-12-18", noticed: noticed, plan: plan, now: now + 4 * h))
        // 18:01: it came. Nothing more about charging today, from either.
        (noticed, plan) = ChargeNotice.settle(noticed: noticed, plan: plan, now: eve + 60)
        XCTAssertEqual(noticed, day); XCTAssertNil(plan)
        XCTAssertEqual(ChargeNotice.evening(day: day, at: eve + 120, noticed: noticed), .drop)
        XCTAssertFalse(ChargeNotice.free(day: day, noticed: noticed, plan: plan, now: eve + 120))
    }

    func testAfterTheEnginesOwnNoEveningOne() {
        XCTAssertEqual(ChargeNotice.evening(day: "2026-12-17", at: now, noticed: "2026-12-17"), .drop)
        XCTAssertEqual(ChargeNotice.evening(day: "2026-12-18", at: now, noticed: "2026-12-17"), .plan(.init(day: "2026-12-18", at: now)))
    }
}
