import XCTest
@testable import StrandAnalytics

/// The map of squares on the Training page: which day lands where, the month names, and how bright a day is.
final class DaySquaresTests: XCTestCase {
    func testLastColumnIsTheWeekOfTheLastDay() {
        let c = DaySquares.columns(last: "2026-12-18", weeks: 26)          // a Friday
        XCTAssertEqual(c.count, 26)
        XCTAssertTrue(c.allSatisfy { $0.count == 7 })
        XCTAssertEqual(c[25][0], "2026-12-14")                             // Monday on top
        XCTAssertEqual(c[25][4], "2026-12-18")
        XCTAssertNil(c[25][5]); XCTAssertNil(c[25][6])                     // still ahead: no square
        XCTAssertEqual(c[24][6], "2026-12-13")                             // Sunday at the bottom
        XCTAssertEqual(c[0][0], "2026-06-22")
        XCTAssertEqual(c.flatMap { $0 }.compactMap { $0 }.count, 25 * 7 + 5)
    }

    func testSundayFillsTheWholeLastColumnAndYearsRollOver() {
        XCTAssertEqual(DaySquares.columns(last: "2026-12-20", weeks: 1), [["2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19", "2026-12-20"]])
        let c = DaySquares.columns(last: "2027-01-01", weeks: 2)
        XCTAssertEqual(c[1], ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", nil, nil])
        XCTAssertEqual(DaySquares.months(c).map(\.month), [1])
        XCTAssertTrue(DaySquares.columns(last: "nonsense", weeks: 26).isEmpty)
    }

    func testMonthNamesSitOverTheColumnWithTheFirst() {
        let m = DaySquares.months(DaySquares.columns(last: "2026-12-18", weeks: 26))
        XCTAssertEqual(m.map(\.column), [1, 5, 10, 14, 18, 23])
        XCTAssertEqual(m.map(\.month), [7, 8, 9, 10, 11, 12])
    }

    func testANameTooCloseToTheNextIsLeftOut() {
        let c: [[String?]] = [["2026-06-01"], ["2026-06-20"], ["2026-07-01"], ["2026-07-10"], ["2026-07-20"], ["2026-08-01"]]
        XCTAssertEqual(DaySquares.months(c, room: 2).map(\.column), [0, 2, 5])
        XCTAssertEqual(DaySquares.months(c, room: 3).map(\.column), [2, 5], "June needs three columns, July comes after two")
        XCTAssertEqual(DaySquares.months(c, room: 9).map(\.column), [5], "the last one always stays")
    }

    func testMinutesToLevel() {
        XCTAssertEqual([0, 1, 29.9, 30, 59, 60, 89.5, 90, 300].map(DaySquares.level), [0, 1, 1, 2, 2, 3, 3, 4, 4])
    }

    func testPointToSquare() {
        XCTAssertEqual(DaySquares.cell(x: 0, y: 0, pitch: 13, weeks: 26)?.column, 0)
        let a = DaySquares.cell(x: 13 * 25 + 5, y: 13 * 4 + 12.9, pitch: 13, weeks: 26)!
        XCTAssertEqual(a.column, 25); XCTAssertEqual(a.row, 4)
        let b = DaySquares.cell(x: -20, y: 400, pitch: 13, weeks: 26)!   // off the edges: the nearest square
        XCTAssertEqual(b.column, 0); XCTAssertEqual(b.row, 6)
        XCTAssertEqual(DaySquares.cell(x: 9999, y: -5, pitch: 13, weeks: 26)?.column, 25)
        XCTAssertNil(DaySquares.cell(x: 1, y: 1, pitch: 0, weeks: 26))
    }
}
