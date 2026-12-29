import XCTest
@testable import StrandAnalytics

final class DayNoteTests: XCTestCase {
    private func head(_ f: DayNote.Facts) -> String { DayNote.head(f) { "\(Int($0)) min" } }

    func testDoneForTheDayComesFirst() {
        XCTAssertEqual(head(.init(recovery: 50, strain: 60, target: 41...51, debtMin: 300)), "Past your target. Rest now.")
        XCTAssertEqual(head(.init(recovery: 50, strain: 41, target: 41...51)), "Target reached. Wind down.")
        XCTAssertEqual(head(.init(recovery: 20, strain: 29, target: 10...28)), "That’s enough for today.")
        XCTAssertNil(DayNote.action(.init(recovery: 50, strain: 41, target: 41...51)))
        XCTAssertNil(DayNote.action(.init(recovery: 20, strain: 29, target: 10...28)))
    }
    func testASteadyDaySaysWhatIsSpecialAboutIt() {
        XCTAssertEqual(head(.init(recovery: 50, asleepMin: 300, needMin: 480)), "Short night. Keep it moderate.")
        XCTAssertEqual(head(.init(recovery: 50, strains: [70, 80])), "Two big days. Go lighter now.")
        XCTAssertEqual(head(.init(recovery: 50, before: [64])), "Down 14 since yesterday.")
        XCTAssertEqual(head(.init(recovery: 50, before: [52], debtMin: 150)), "You owe 150 min of sleep.")
        XCTAssertEqual(head(.init(recovery: 50, before: [30])), "Back up 20 since yesterday.")
        XCTAssertEqual(head(.init(recovery: 50, before: [52], strains: [10, 20, 29])), "Three easy days. Room to train.")
        XCTAssertEqual(head(.init(recovery: 50, before: [52], target: 41...51)), DayNote.plain)
        XCTAssertEqual(head(.init(recovery: 50)), DayNote.plain)
    }
    func testBestMorningNeedsDaysToBeat() {
        XCTAssertEqual(head(.init(recovery: 80, before: [60, 70, 79, nil, 50, 55, 66, 81])), "Your best morning in 7 days.")
        XCTAssertEqual(head(.init(recovery: 80, before: Array(repeating: nil, count: 20))), "Recovered. Go hard today.")
        XCTAssertEqual(head(.init(recovery: 80, before: [70, 90])), "Recovered. Go hard today.")
        XCTAssertEqual(head(.init(recovery: 80, before: [60, 90])), "Up 20 since yesterday. Go hard.")
        XCTAssertEqual(head(.init(recovery: 70, before: [72], strains: [10, 5, 0])), "Rested. Time for a hard day.")
    }
    /// A day without strain isn't an easy day, and a morning without recovery isn't a fall.
    func testMissingDaysProveNothing() {
        XCTAssertEqual(head(.init(recovery: 50, before: [nil, 80], strains: [nil, 10, 10])), DayNote.plain)
        XCTAssertEqual(head(.init(recovery: 50, strains: [70, nil])), DayNote.plain)
    }
    func testRunDownNeverAsksForMore() {
        XCTAssertEqual(head(.init(recovery: 20, asleepMin: 240, needMin: 480)), "Too little sleep. Take it easy.")
        XCTAssertEqual(head(.init(recovery: 20, strains: [78])), "Yesterday’s 78 is still in you.")
        XCTAssertEqual(head(.init(recovery: 20, before: [5], strains: [1, 1, 1])), "Run down. Take it easy.")
        XCTAssertEqual(DayNote.action(.init(recovery: 20, target: 10...28)), "Stay under a strain of 28.")
    }
}
