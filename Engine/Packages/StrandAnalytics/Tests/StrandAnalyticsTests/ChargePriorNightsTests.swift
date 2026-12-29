import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Noop+: recovery is scored against the nights before a day only, with an ln(ms) HRV normal that takes a
/// lasting change on within about two weeks.
final class ChargePriorNightsTests: XCTestCase {

    private func night(_ day: String, hrv: Double?, rhr: Int? = 55, resp: Double? = 15, skin: Double? = 34.0) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil,
                    respRateBpm: resp, skinTempC: skin)
    }
    private func day(_ i: Int) -> String { ChargeBaselines.dayKey("2026-06-01", minus: -i)! }
    /// A steady, deterministic scatter of about 0.1 in ln.
    private let wobble: [Double] = [0.08, -0.12, 0.03, 0.11, -0.05, -0.09, 0.14, -0.02, 0.06, -0.13, 0.01, 0.09, -0.07]
    private func before(_ rows: [DailyMetric], _ d: String) -> ChargeBaselines.Resolved {
        ChargeBaselines.before(day: d, imported: [], own: rows, hrvEpoch: 0, recoveryEpoch: 0)!
    }

    func testDayKeyCountsBackAcrossMonthsYearsAndLeapDays() {
        XCTAssertEqual(ChargeBaselines.dayKey("2026-03-01", minus: 1), "2026-02-28")
        XCTAssertEqual(ChargeBaselines.dayKey("2024-03-01", minus: 1), "2024-02-29")
        XCTAssertEqual(ChargeBaselines.dayKey("2027-01-01", minus: 1), "2026-12-31")
        XCTAssertEqual(ChargeBaselines.dayKey("2026-12-17", minus: 21), "2026-11-26")
        XCTAssertNil(ChargeBaselines.dayKey("not a day", minus: 1))
    }

    func testADayIsScoredAgainstEarlierNightsOnly() {
        let rows = (0..<12).map { night(day($0), hrv: 70 * exp(wobble[$0])) }
        let d = day(10)
        let plain = before(rows, d)
        // Its own night and any later one change nothing.
        var changed = rows
        changed[10] = night(d, hrv: 20, rhr: 80, resp: 22, skin: 36)
        changed[11] = night(day(11), hrv: 200)
        let more = changed + [night(day(12), hrv: 150)]
        XCTAssertEqual(before(more, d), plain)
        XCTAssertEqual(plain.hrvHistory.dayKeys.last, day(9))
        // An earlier night does.
        changed[9] = night(day(9), hrv: 30)
        XCTAssertNotEqual(before(changed, d).hrvLn, plain.hrvLn)
    }

    func testNoScoreUntilFourEarlierNights() {
        let rows = (0..<6).map { night(day($0), hrv: 70 * exp(wobble[$0])) }
        XCTAssertFalse(before(rows, day(3)).hrvLn.usable)     // three nights before it
        XCTAssertTrue(before(rows, day(4)).hrvLn.usable)      // four
    }

    func testBeforeEachMatchesBeforeDayByDay() {
        let rows = (0..<40).map { night(day($0), hrv: 70 * exp(wobble[$0 % wobble.count]), skin: 34 + wobble[$0 % 13]) }
        let days = (0..<42).map(day)
        let each = ChargeBaselines.beforeEach(days: days, imported: [], own: rows, hrvEpoch: 0, recoveryEpoch: 0)
        for d in days { XCTAssertEqual(each[d], before(rows, d), d) }
    }

    func testTheLnNormalIsTheGeometricMiddle() {
        let rows = (0..<21).map { night(day($0), hrv: 70 * exp(wobble[$0 % wobble.count])) }
        let b = before(rows, day(21))
        XCTAssertEqual(exp(b.hrvLn.baseline), 70, accuracy: 5)
        XCTAssertTrue(b.skinTemp.usable)
    }

    /// A lasting rise from 60 ms: the ln normal has taken most of it on two weeks later. On calm nights the
    /// old raw-ms fold set every night of a rise to 100 ms aside as an outlier and still read it at full
    /// size; the ln normal takes it on all the same.
    func testALastingChangeBecomesTheNewNormalWithinTwoWeeks() {
        for (scatter, to) in [(1.0, 85.0), (0.3, 100.0)] {
            let rows = (0..<35).map { i in night(day(i), hrv: (i < 21 ? 60 : to) * exp(wobble[i % wobble.count] * scatter)) }
            func z(_ i: Int) -> Double {
                let b = before(rows, day(i)).hrvLn
                return (log(rows[i].avgHrv!) - b.baseline) / Baselines.sigma(b)
            }
            let first = z(21), twoWeeks = z(34)
            XCTAssertGreaterThan(first, 2.5)
            XCTAssertLessThan(twoWeeks, first * 0.35)
            if scatter < 1 {
                let raw = Baselines.foldHistory(rows[13..<34].map(\.avgHrv), cfg: Baselines.hrvCfg)
                let rawZ = (rows[34].avgHrv! - raw.baseline) / Baselines.sigma(raw)
                XCTAssertGreaterThan(rawZ, 3)
                XCTAssertGreaterThan(rawZ, 2 * twoWeeks)
            }
        }
    }

    /// A bad night that isn't rare for most people (HRV a fifth below normal) reads low, not as zero, in the first
    /// weeks too. It was under 5 when the spread started at its smallest.
    func testABadNightInTheFirstWeeksIsLowNotZero() {
        for n in [4, 10, 20] {
            let b = before((0..<n).map { night(day($0), hrv: 70 * exp(wobble[$0 % wobble.count])) }, day(n))
            func score(_ hrv: Double) -> Double {
                RecoveryScorer.recovery(hrv: log(hrv), rhr: 57, resp: nil, hrvBaseline: .init(mean: b.hrvLn.baseline, spread: b.hrvLn.spread),
                                        rhrBaseline: .init(mean: b.restingHR.baseline, spread: b.restingHR.spread), respBaseline: nil, sleepPerf: 0.8)!
            }
            XCTAssertGreaterThan(score(56), 10, "\(n) nights"); XCTAssertLessThan(score(56), 34, "\(n) nights")
            XCTAssertLessThan(score(38), 10, "half of it is still very low")
            XCTAssertGreaterThan(score(90), 67)
        }
    }

    /// The start is a guess that gives way: a very steady person's own spread is smaller, a restless one's bigger.
    func testTheSpreadMovesToThePersonsOwn() {
        func sigma(_ k: Double) -> Double { Baselines.sigma(before((0..<21).map { night(day($0), hrv: 70 * exp(wobble[$0 % wobble.count] * k)) }, day(21)).hrvLn) }
        XCTAssertLessThan(sigma(0.2), 0.125)
        XCTAssertGreaterThan(sigma(3), 0.2)
        XCTAssertGreaterThanOrEqual(sigma(0), 1.253 * 0.07 - 1e-9)
    }

    func testOneOddNightHardlyMovesTheNormal() {
        var rows = (0..<22).map { night(day($0), hrv: 70 * exp(wobble[$0 % wobble.count])) }
        let calm = before(rows, day(21)).hrvLn
        rows[20] = night(day(20), hrv: 35)
        let odd = before(rows, day(21)).hrvLn
        XCTAssertLessThan(abs(odd.baseline - calm.baseline) / Baselines.sigma(calm), 0.6)
    }

    func testSecondHalfWarmthUpToTheExpectedRiseIsNotCounted() {
        XCTAssertEqual(RecoveryScorer.skinTempDevForScore(0.25, secondHalf: true), 0)
        XCTAssertEqual(RecoveryScorer.skinTempDevForScore(0.5, secondHalf: true), 0.2, accuracy: 1e-12)
        XCTAssertEqual(RecoveryScorer.skinTempDevForScore(-0.2, secondHalf: true), -0.2)
        XCTAssertEqual(RecoveryScorer.skinTempDevForScore(0.25, secondHalf: false), 0.25)
    }

    func testSecondHalfIsSeenFromTheStartsAndTheWarmNights() {
        var t: [String: Double] = [:]
        for i in 0..<22 { t[day(i)] = (i < 14 ? 0.0 : 0.4) + wobble[i % wobble.count] * 0.3 }
        XCTAssertTrue(CycleForecast.secondHalf(on: day(21), starts: [day(0)], skinDevByDay: t))
        XCTAssertFalse(CycleForecast.secondHalf(on: day(10), starts: [day(0)], skinDevByDay: t))
        XCTAssertFalse(CycleForecast.secondHalf(on: day(21), starts: [], skinDevByDay: t))
        // Only what was known that day: the warm nights after day 15 can't count for it.
        XCTAssertFalse(CycleForecast.secondHalf(on: day(15), starts: [day(0)], skinDevByDay: t))
    }
}
