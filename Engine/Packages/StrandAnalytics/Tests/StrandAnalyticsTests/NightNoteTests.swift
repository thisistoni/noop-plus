import XCTest
@testable import StrandAnalytics

final class NightNoteTests: XCTestCase {
    private func say(_ f: NightNote.Facts) -> String? { NightNote.line(f) { "\(Int($0.rounded())) min" } }

    func testANormalNightSaysSo() {
        XCTAssertEqual(say(.init(asleepMin: 440, aimMin: 470, startMin: 660, usualStartMin: 650, awakeMin: 25)), "A normal night for you.")
    }
    func testAGoodNight() {
        XCTAssertEqual(say(.init(asleepMin: 480, aimMin: 470, awakeMin: 10)), "Long enough and hardly broken.")
    }
    func testLateAndShortTogether() {
        XCTAssertEqual(say(.init(asleepMin: 360, aimMin: 480, startMin: 780, usualStartMin: 660)), "Asleep 120 min later than usual, and 120 min short of the night’s aim.")
    }
    func testAtMostTwoThingsAndTheEvening() {
        let s = say(.init(asleepMin: 360, aimMin: 480, startMin: 780, usualStartMin: 660, awakeMin: 60, settleMin: 100, usualSettleMin: 40, evening: ["Alcohol at 21:30"]))
        XCTAssertEqual(s, "Asleep 120 min later than usual, and heart rate took 100 min to settle, usually 40 min. Logged that evening: Alcohol at 21:30.")
    }
    func testOnlyALogIsJustTheLog() {
        XCTAssertEqual(say(.init(asleepMin: 440, aimMin: 470, awakeMin: 30, evening: ["Coffee at 18:10"])), "Logged that evening: Coffee at 18:10.")
    }
    func testSettle() {
        let b: [(ts: Int, bpm: Double)] = (0..<48).map { i in
            let v: Double = i < 10 ? 70 - Double(i) : 55
            return (ts: 1000 + i * 300, bpm: v)
        }
        XCTAssertEqual(NightNote.settle(b, onset: 1000), 50)
        XCTAssertNil(NightNote.settle(Array(b.prefix(5)), onset: 1000))
    }
}
