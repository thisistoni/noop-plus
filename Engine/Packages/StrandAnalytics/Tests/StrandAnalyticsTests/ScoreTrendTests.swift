import XCTest
@testable import StrandAnalytics

final class ScoreTrendTests: XCTestCase {
    func testAverageSkipsDaysWithoutAScore() {
        XCTAssertEqual(ScoreTrend(now: [60, nil, 80], before: [])?.average, 70)
        XCTAssertNil(ScoreTrend(now: [nil, nil], before: [50, 60, 70]))
        XCTAssertNil(ScoreTrend(now: [], before: []))
    }
    func testChangeNeedsEnoughDaysOnBothSides() {
        let week: [Double?] = [60, 62, 64, nil, nil, nil, nil]
        XCTAssertEqual(ScoreTrend(now: week, before: [50, 52, 54, nil, nil, nil, nil])?.change, 10)
        XCTAssertNil(ScoreTrend(now: week, before: [50, 52, nil, nil, nil, nil, nil])?.change)
        XCTAssertNil(ScoreTrend(now: [60, 62] + Array(repeating: nil, count: 5), before: Array(repeating: 50, count: 7))?.change)
        // A month asks for twelve days, not three.
        let few = Array<Double?>(repeating: 50, count: 11) + Array(repeating: nil, count: 19)
        XCTAssertNil(ScoreTrend(now: Array(repeating: 60, count: 30), before: few)?.change)
        // And history that stops short isn't a whole stretch before.
        XCTAssertNil(ScoreTrend(now: Array(repeating: 60, count: 30), before: Array(repeating: 50, count: 11))?.change)
        XCTAssertEqual(ScoreTrend(now: Array(repeating: 60, count: 30), before: Array(repeating: 50, count: 12))?.change, 10)
    }
    func testChangeIsBetweenTheNumbersShown() {
        // 60.4 shows as 60 and 58.6 as 59, so the step is 1, not 2.
        let t = ScoreTrend(now: [60.4, 60.4, 60.4], before: [58.6, 58.6, 58.6])
        XCTAssertEqual(t?.change, 1)
    }
}
