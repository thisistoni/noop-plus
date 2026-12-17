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

    // MARK: A strap that answers with another time

    /// Runs the app's loop: every answer brings the next check, as `Alarm.answered` does. Returns the writes made.
    private func night(want: [UInt8: Int], known: inout [UInt8: Int], tries: inout AlarmSendGate.Tries, answers: (UInt8, Int) -> Int, rounds: Int = 50) -> Int {
        var writes = 0
        for _ in 0..<rounds {
            let send = tries.allowed(AlarmSendGate.changes(want: want, known: known, now: t, untouched: false)).send
            if send.isEmpty { break }
            for (id, at) in send { tries.sent(id, at); writes += 1; known[id] = answers(id, at); tries.answered(id, known[id]!) }
        }
        return writes
    }

    func testAStrapThatAlwaysAnswersAnotherTimeIsWrittenAFewTimesOnly() {
        var known: [UInt8: Int] = [:], tries = AlarmSendGate.Tries()
        let writes = night(want: [2: t + 7200], known: &known, tries: &tries, answers: { _, at in at + 600 })
        XCTAssertEqual(writes, AlarmSendGate.Tries.most)
        XCTAssertEqual(tries.allowed([2: t + 7200]).refused, [2])
    }

    func testAStrapThatKeepsTheOldTimeAfterAClearIsWrittenAFewTimesOnly() {
        var known: [UInt8: Int] = [2: t + 600], tries = AlarmSendGate.Tries()
        XCTAssertEqual(night(want: [2: 0], known: &known, tries: &tries, answers: { _, _ in self.t + 600 }), AlarmSendGate.Tries.most)
    }

    func testAStrapThatTakesTheTimeIsWrittenOnce() {
        var known: [UInt8: Int] = [:], tries = AlarmSendGate.Tries()
        XCTAssertEqual(night(want: [1: t + 3600, 2: t + 7200], known: &known, tries: &tries, answers: { _, at in at }), 2)
    }

    func testAnotherWantedTimeOrANewLinkStartsAgain() {
        var known: [UInt8: Int] = [:], tries = AlarmSendGate.Tries()
        let refuse: (UInt8, Int) -> Int = { _, _ in 0 }
        XCTAssertEqual(night(want: [2: t + 7200], known: &known, tries: &tries, answers: refuse), 3)
        XCTAssertEqual(night(want: [2: t + 9000], known: &known, tries: &tries, answers: refuse), 3)   // a new time
        tries = AlarmSendGate.Tries()                                                                    // a new link
        XCTAssertEqual(night(want: [2: t + 9000], known: &known, tries: &tries, answers: refuse), 3)
        // After a reconnect the alarm still reaches a strap that takes it.
        tries = AlarmSendGate.Tries(); known = [:]
        XCTAssertEqual(night(want: [2: t + 9000], known: &known, tries: &tries, answers: { _, at in at }), 1)
    }

    func testTheSmartTimeFollowingTheClockIsStillTheSameWish() {
        var tries = AlarmSendGate.Tries()
        for i in 0..<3 { tries.sent(1, t + 20 + i * 30) }
        XCTAssertEqual(tries.allowed([1: t + 200]).send, [:])
        XCTAssertEqual(tries.allowed([1: t + 1200]).send, [1: t + 1200])
        XCTAssertEqual(tries.allowed([2: t + 200]).send, [2: t + 200])                                  // other slots keep their own count
    }

    func testASmartTimeThatMovesOftenAndIsTakenIsNeverHeldBack() {
        var known: [UInt8: Int] = [:], tries = AlarmSendGate.Tries()
        for i in 0..<8 { XCTAssertEqual(night(want: [1: t + 3600 + i * 60], known: &known, tries: &tries, answers: { _, at in at }), 1) }
        XCTAssertEqual(known[1], t + 3600 + 7 * 60)
    }

    // MARK: The sync waits for alarm messages, but not for ever

    func testASyncWaitsForAnAlarmMessageToSettle() {
        XCTAssertEqual(AlarmSendGate.syncWait(now: now, lastAlarm: at(-1.0 / 60), settle: 4, heldSince: nil)!, 3, accuracy: 0.001)
        XCTAssertNil(AlarmSendGate.syncWait(now: now, lastAlarm: at(-5.0 / 60), settle: 4, heldSince: nil))
        XCTAssertNil(AlarmSendGate.syncWait(now: now, lastAlarm: nil, settle: 4, heldSince: nil))
    }

    func testAStreamOfAlarmMessagesHoldsTheSyncBack30SecondsAtMost() {
        // A message every second: the sync is asked again after each wait and goes once 30 s are up.
        var clock = now, held: Date?
        while let wait = AlarmSendGate.syncWait(now: clock, lastAlarm: clock.addingTimeInterval(-0.5), settle: 4, heldSince: held) {
            if held == nil { held = clock }
            clock = clock.addingTimeInterval(wait + 0.05)
            XCTAssertLessThan(clock.timeIntervalSince(now), 40)
        }
        XCTAssertEqual(clock.timeIntervalSince(now), 30, accuracy: 1)
    }
}
