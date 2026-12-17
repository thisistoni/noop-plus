import XCTest
@testable import StrandAnalytics

final class UsualTests: XCTestCase {
    func testRangeIsTheMiddleHalf() {
        let r = Usual.range([70, 80, 90, 100, 110])!
        XCTAssertEqual(r.low, 80); XCTAssertEqual(r.mid, 90); XCTAssertEqual(r.high, 100)
        XCTAssertNil(Usual.range([1, 2, 3, 4]))
        XCTAssertEqual(Usual.range([1, 2, 3, 4], least: 4)!.mid, 2.5)
    }
    func testAgainstNeedsThreeEarlierOnes() {
        XCTAssertNil(Usual.against(150, [140, 145]))
        XCTAssertEqual(Usual.against(150, [140, 146, 144]), 6)
    }
    func testCrowdingGroupsWhatsClose() {
        XCTAssertEqual(Usual.crowd([10, 2, 2.5, 30, 11], gap: 2), [[1, 2], [0, 4], [3]])
        XCTAssertEqual(Usual.crowd([], gap: 2), [])
        // A chain of near ones stays one group, as each is close to the one before.
        XCTAssertEqual(Usual.crowd([0, 1.5, 3, 4.5], gap: 2), [[0, 1, 2, 3]])
    }
    func testBandsCountHalfHours() {
        let d = String(repeating: "s", count: 13) + "LLLMMH" + "w" + String(repeating: ".", count: 28)
        XCTAssertEqual(Usual.bands(d), [90, 60, 30])
        XCTAssertEqual(Usual.bands(d, upTo: 15), [60, 0, 0])
        XCTAssertEqual(Usual.code(0.4), "L"); XCTAssertEqual(Usual.code(1.5), "M"); XCTAssertEqual(Usual.code(2), "H"); XCTAssertEqual(Usual.code(nil), ".")
    }
    func testStressAgainstTheSameWeekdayOnceThereAreThree() {
        let low = String(repeating: "L", count: 20), mid = String(repeating: "M", count: 20)
        var days: [(weekday: Int, day: String)] = [(2, low), (2, low), (3, mid), (4, mid), (5, mid)]
        let a = Usual.stress(days, weekday: 2, upTo: 48)!
        XCTAssertFalse(a.same); XCTAssertEqual(a.bands, [0, 600, 0])          // two Mondays are too few: all days count
        days.append((2, low))
        let b = Usual.stress(days, weekday: 2, upTo: 48)!
        XCTAssertTrue(b.same); XCTAssertEqual(b.bands, [600, 0, 0])
        XCTAssertEqual(Usual.stress(days, weekday: 2, upTo: 4)!.bands, [120, 0, 0])   // a young day is held against the same hours
        XCTAssertNil(Usual.stress([(2, low), (3, "....")], weekday: 2, upTo: 48))
    }
}

final class CycleDaysTests: XCTestCase {
    func testEndsGiveRealPeriodDays() {
        let h = CycleDays.history(starts: [0, 28, 57], ends: [4, 33], today: 70)
        XCTAssertEqual(h.map(\.start), [57, 28, 0])
        XCTAssertEqual(h.map(\.length), [nil, 29, 28])
        XCTAssertEqual(h[2].period, 5); XCTAssertTrue(h[2].known)
        XCTAssertEqual(h[1].period, 6); XCTAssertTrue(h[1].known)
        XCTAssertEqual(h[0].period, 6); XCTAssertFalse(h[0].known)          // none logged yet: the usual of the two
    }
    func testAnEndAfterTheNextStartOrFarOffDoesntCount() {
        XCTAssertNil(CycleDays.end(of: 0, next: 20, ends: [22]))
        XCTAssertNil(CycleDays.end(of: 0, next: nil, ends: [15]))
        XCTAssertEqual(CycleDays.end(of: 0, next: nil, ends: [3, 5]), 5)
    }
    func testOldStartsWithoutEndsKeepWorking() {
        let h = CycleDays.history(starts: [0, 28], ends: [], today: 30)
        XCTAssertEqual(h.map(\.period), [3, 5])                             // the newest is only three days old
        XCTAssertEqual(CycleDays.usualPeriod(starts: [0, 28], ends: []), 5)
    }
    func testAMissingStartShowsAsAGap() {
        let h = CycleDays.history(starts: [0, 80], ends: [], today: 90)
        XCTAssertTrue(h[1].gap); XCTAssertFalse(h[0].gap)
    }
    func testTheStageIsOnlyNamedWhenKnown() {
        let wobble: [Double] = [0.04, -0.05, 0.02, -0.03]
        var warm: [Int: Double] = [:]
        for i in 0..<20 { warm[100 + i] = (i + 1 >= 14 ? 0.35 : 0) + wobble[i % 4] }
        let c = CycleDays.history(starts: [100], ends: [104], today: 119, temperature: warm)[0]
        XCTAssertEqual(c.rise, 14)
        XCTAssertEqual(c.stage(3, nights: 3), "Period")
        XCTAssertNil(c.stage(7, nights: 3))
        XCTAssertEqual(c.stage(9, nights: 9), "First half")
        XCTAssertEqual(c.stage(18, nights: 18), "Second half")
    }
    func testRegular() {
        XCTAssertTrue(CycleDays.regular([28, 27, 30, 26]))
        XCTAssertFalse(CycleDays.regular([28, 27]))
        XCTAssertFalse(CycleDays.regular([24, 33, 28]))
    }
}
