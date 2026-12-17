import XCTest
@testable import WhoopProtocol

/// Noop: alarm messages wait for a quiet link, but never past the alarm.
final class AlarmSendGateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    // MARK: When

    func testSendsAtOnceOnAQuietLink() {
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: true, waitingSince: nil, due: at(1)), .send)
    }

    func testWaitsForASyncWhenTheAlarmIsFarOff() {
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: nil, due: at(8 * 60)), .wait(until: at(5)))
    }

    func testTheAlarmWinsWhenItIsSoon() {
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: nil, due: at(14)), .send)
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: nil, due: at(0.25)), .send)   // "Buzz in 15 seconds"
    }

    func testWaitEndsBeforeTheAlarmIsSoon() {
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: nil, due: at(18)), .wait(until: at(3)))
    }

    func testALongSyncCannotHoldTheAlarmBackForever() {
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: at(-4), due: nil), .wait(until: at(1)))
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: at(-5), due: nil), .send)
    }

    func testAPastTimeIsNoReasonToHurry() {
        XCTAssertEqual(AlarmSendGate.decide(now: now, quiet: false, waitingSince: nil, due: at(-1)), .wait(until: at(5)))
    }

    // MARK: What

    private var t: Int { Int(now.timeIntervalSince1970) }

    func testAReconnectRewritesNothingTheStrapConfirmed() {
        let want: [UInt8: Int] = [1: t + 3600, 2: t + 7200]
        XCTAssertEqual(AlarmSendGate.changes(want: want, known: want, now: t, untouched: false), [:])
    }

    func testUnknownSlotsAreWritten() {
        let want: [UInt8: Int] = [1: 0, 2: t + 7200]
        XCTAssertEqual(AlarmSendGate.changes(want: want, known: [:], now: t, untouched: false), want)
    }

    func testAStaleAlarmIsCleared() {
        // Switched off, or skipped: the strap still holds a time ahead.
        XCTAssertEqual(AlarmSendGate.changes(want: [2: 0], known: [2: t + 600], now: t, untouched: false), [2: 0])
        // Already empty, or in the past: nothing to clear.
        XCTAssertEqual(AlarmSendGate.changes(want: [2: 0], known: [2: t - 600], now: t, untouched: false), [:])
    }

    func testNothingToClearWhereNothingWasEverSet() {
        XCTAssertEqual(AlarmSendGate.changes(want: [1: 0, 2: 0], known: [:], now: t, untouched: true), [:])
    }

    func testTheSmartTimeMovesOnlyByAMinuteOrMore() {
        XCTAssertEqual(AlarmSendGate.changes(want: [1: t + 1030], known: [1: t + 1000], now: t, untouched: false), [:])
        XCTAssertEqual(AlarmSendGate.changes(want: [1: t + 1060], known: [1: t + 1000], now: t, untouched: false), [1: t + 1060])
        XCTAssertEqual(AlarmSendGate.changes(want: [2: t + 1001], known: [2: t + 1000], now: t, untouched: false), [2: t + 1001])
    }

    func testDueIsTheEarlierOfTheNewTimeAndTheOneHeld() {
        // Skipping today: the new time is tomorrow, but today's is still on the strap and decides the hurry.
        XCTAssertEqual(AlarmSendGate.due(changes: [2: t + 86_400], held: [2: t + 600], now: t), at(10))
        XCTAssertEqual(AlarmSendGate.due(changes: [2: 0], held: [2: t - 60], now: t), nil)
    }
}
