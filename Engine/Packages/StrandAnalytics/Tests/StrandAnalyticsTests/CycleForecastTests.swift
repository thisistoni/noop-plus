import XCTest
@testable import StrandAnalytics

final class CycleForecastTests: XCTestCase {
    private func temps(_ from: Int, _ days: Int, rise: Int?) -> [Int: Double] {
        Dictionary(uniqueKeysWithValues: (0..<days).map { (from + $0, ($0 + 1 >= rise ?? 999 ? 0.35 : 0) + [0.04, -0.05, 0.02, -0.03][$0 % 4]) })
    }
    func testNothingLogged() { XCTAssertNil(CycleForecast(starts: [], today: 100)); XCTAssertNil(CycleForecast(starts: [120], today: 100)) }
    func testFirstCycleUsesTheAverageOfEveryone() {
        let c = CycleForecast(starts: [100], today: 100)!
        XCTAssertEqual(c.day, 1); XCTAssertEqual(c.learned, 0); XCTAssertEqual(c.next, 124...132); XCTAssertFalse(c.late)
    }
    func testOwnLength() {
        let c = CycleForecast(starts: [0, 30, 61, 91], today: 100)!
        XCTAssertEqual(c.length, 30); XCTAssertEqual(c.spread, 2); XCTAssertEqual(c.day, 10); XCTAssertEqual(c.next, 119...123)
    }
    func testAMissingStartIsLeftOut() {
        XCTAssertEqual(CycleForecast.lengths([0, 28, 84, 113]), [28, 29])           // 56 days are two cycles
        XCTAssertEqual(CycleForecast(starts: [0, 28, 84, 113], today: 114)!.learned, 2)
    }
    func testOnlyTheLastSixCount() { XCTAssertEqual(CycleForecast(starts: [0, 45, 73, 101, 129, 157, 185, 213], today: 213)!.length, 28) }
    func testRise() {
        let c = CycleForecast(starts: [100], today: 120, temperature: temps(100, 21, rise: 16))!
        XCTAssertEqual(c.rise, 16); XCTAssertTrue(c.secondHalf); XCTAssertEqual(c.next, 124...130)
    }
    func testAFewWarmNightsDontMoveTheWindow() {
        let c = CycleForecast(starts: [100], today: 119, temperature: temps(100, 20, rise: 16))!
        XCTAssertEqual(c.rise, 16); XCTAssertEqual(c.next, 124...132)
        XCTAssertNil(CycleForecast(starts: [100], today: 111, temperature: temps(100, 12, rise: 8))!.rise)
    }
    func testNoRiseInAFlatLine() { XCTAssertNil(CycleForecast(starts: [100], today: 127, temperature: temps(100, 28, rise: nil))!.rise) }
    func testOneWarmNightIsNoRise() {
        var t = temps(100, 25, rise: nil); t[114] = 1.2
        XCTAssertNil(CycleForecast(starts: [100], today: 124, temperature: t)!.rise)
    }
    func testGapsInTheNights() {
        var t = temps(100, 22, rise: 15); t[103] = nil; t[110] = nil; t[118] = nil
        XCTAssertEqual(CycleForecast(starts: [100], today: 121, temperature: t)!.rise, 15)
    }
    func testALateRiseMovesTheWindow() {
        let s = [0, 28, 56, 84], c = CycleForecast(starts: s, today: 110, temperature: temps(84, 27, rise: 22))!
        XCTAssertEqual(c.rise, 22); XCTAssertEqual(c.next, 114...120)
        XCTAssertEqual(CycleForecast(starts: s, today: 110, temperature: temps(84, 27, rise: 16))!.next, 110...114)   // fits: own history counts
    }
    func testLateAndStale() {
        XCTAssertTrue(CycleForecast(starts: [100], today: 133)!.late); XCTAssertFalse(CycleForecast(starts: [100], today: 133)!.stale)
        XCTAssertTrue(CycleForecast(starts: [100], today: 160)!.stale)
    }
}
