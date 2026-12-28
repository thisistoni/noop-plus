import XCTest
@testable import StrandAnalytics

final class ChargeSpeedTests: XCTestCase {
    /// A reading every two minutes from `soc`, at `perHour`.
    private func run(_ minutes: Int, from soc: Double, perHour: Double, start: Int = 0) -> [(ts: Int, soc: Double)] {
        stride(from: 0, through: minutes, by: 2).map { (ts: start + $0 * 60, soc: soc + perHour * Double($0) / 60) }
    }
    private func slow(_ s: [(ts: Int, soc: Double)], packSince: Int? = nil, pack: Double? = nil, after: Int = 0) -> ChargeSpeed.Slow? {
        ChargeSpeed.slow(s, packSince: packSince, pack: pack, now: s.last!.ts + after)
    }

    func testSlowIsSaid() {
        guard case .slow(let r)? = slow(run(20, from: 30, perHour: 14)) else { return XCTFail() }
        XCTAssertEqual(r, 14, accuracy: 0.1)
    }
    func testNotTooEarly() { XCTAssertNil(slow(run(18, from: 30, perHour: 14))) }
    func testGoodChargeIsQuiet() { XCTAssertNil(slow(run(40, from: 20, perHour: 27))) }
    func testSlowTowardsFullIsNormal() { XCTAssertNil(slow(run(30, from: 72, perHour: 10))) }
    func testWhatWasUsedBeforeIsLeftOut() {
        let before = run(30, from: 25, perHour: -4)
        XCTAssertNil(slow(before + run(14, from: 23, perHour: 60, start: 32 * 60)))
        XCTAssertNil(slow(before))
    }
    func testAGapIsNotSlow() {
        XCTAssertNil(slow(run(10, from: 20, perHour: 40) + run(4, from: 27, perHour: 40, start: 40 * 60)))
    }
    func testOldReadingsSayNothing() {
        XCTAssertNil(slow(run(30, from: 30, perHour: 14), after: 3600))
        XCTAssertFalse(ChargeSpeed.gaining(run(30, from: 30, perHour: 14), now: 30 * 60 + 3600))
    }
    func testPackOnAndNothingArrives() {
        let s = run(40, from: 30, perHour: -1)
        XCTAssertEqual(slow(s, packSince: 10 * 60, pack: 60), .nothing)
        XCTAssertNil(slow(s, packSince: 30 * 60, pack: 60))         // only just put on
        XCTAssertNil(slow(s, packSince: 10 * 60, pack: 2))          // empty
        XCTAssertNil(slow(s))                                       // no pack
    }
    func testGaining() {
        XCTAssertTrue(ChargeSpeed.gaining(run(10, from: 30, perHour: 14), now: 600))
        XCTAssertFalse(ChargeSpeed.gaining(run(30, from: 30, perHour: -1), now: 1800))
        XCTAssertFalse(ChargeSpeed.gaining([], now: 0))
    }
}
