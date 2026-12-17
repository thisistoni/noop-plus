import XCTest
@testable import StrandAnalytics

final class SmartWakeTests: XCTestCase {
    private let h = 3600
    private func run(_ parts: [(Int, Int)], from: Int = 0) -> [(ts: Int, state: Int)] {
        var t = from, out: [(ts: Int, state: Int)] = []
        for (state, sec) in parts { for _ in 0..<sec { t += 1; out.append((t, state)) } }
        return out
    }
    func testCountsOnlySleepAcrossShortWaking() {
        let s = SmartWake.sleep(run([(0, 600), (2, 3 * h), (0, 900), (2, 2 * h)]))
        XCTAssertEqual(s?.seconds, 5 * h); XCTAssertEqual(s?.asleep, true)
    }
    func testEveningNapIsNotPartOfTheNight() {
        XCTAssertEqual(SmartWake.sleep(run([(2, 4 * h), (0, 2 * h), (2, h)]))?.seconds, h)
        XCTAssertNil(SmartWake.sleep(run([(2, 4 * h), (0, 2 * h)])))
    }
    func testHoleCountsForAMinuteAndALongOneStartsOver() {
        let a = run([(2, h)])
        XCTAssertEqual(SmartWake.sleep(a + run([(2, h)], from: 2 * h))?.seconds, 2 * h - 1 + 60)
        XCTAssertEqual(SmartWake.sleep(a + run([(2, h)], from: 6 * h))?.seconds, h - 1 + 60)
    }
    func testEarly() {
        let s = SmartWake.Sleep(seconds: 6 * h, last: 100_000, asleep: true)
        func at(_ g: Int, _ s: SmartWake.Sleep?, now: Int = 100_600, earliest: Int = 0, latest: Int = 200_000) -> Int? { SmartWake.early(s, goal: g, now: now, earliest: earliest, latest: latest) }
        XCTAssertEqual(at(8 * h, s), 100_000 + 2 * h)
        XCTAssertEqual(at(8 * h, .init(seconds: 6 * h, last: 100_000, asleep: false)), 100_600 + 2 * h)
        XCTAssertEqual(at(5 * h, s), 100_000)                                   // already there: now
        XCTAssertEqual(at(5 * h, s, earliest: 150_000), 150_000)
        XCTAssertNil(at(8 * h, s, latest: 100_000 + 2 * h + 60))                // the latest time does it
        XCTAssertNil(at(8 * h, nil))
        XCTAssertNil(at(5 * h, .init(seconds: 6 * h, last: 100_000, asleep: false)))   // awake already
    }
}
