import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Made-up people, night by night, through `SleepBook`.
final class SleepBookTests: XCTestCase {
    private let base = 1_780_000_000 - 1_780_000_000 % 86_400        // a UTC midnight
    /// Small night-to-night wobble, so medians and spreads are real.
    private let wobble: [Double] = [-15, 5, 10, -5, 0, 12, -7, 3, -10, 8]

    /// A night of `min` minutes that ends at `wake` (minutes after midnight) on day `i`.
    private func day(_ i: Int, _ min: Double?, wake: Int = 420, woke: SleepBook.Wake = .own, hrv: Double? = nil,
                     awake: Bool = false, napAfter: Double = 0) -> SleepBook.Day {
        let end = base + i * 86_400 + wake * 60
        let m = min.map { DailyMetric(day: key(i), totalSleepMin: $0, efficiency: 0.92, deepMin: $0 * 0.2, remMin: $0 * 0.22, lightMin: $0 * 0.58,
                                      disturbances: 3, restingHr: 52, avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil) }
        return SleepBook.Day(day: key(i), metric: m, start: min.map { end - Int($0 * 1.08 * 60) }, end: min.map { _ in end },
                             napAfter: napAfter, awake: awake, woke: woke)
    }
    private func key(_ i: Int) -> String { String(format: "2026-%02d-%02d", 1 + i / 28, 1 + i % 28) }   // only order matters
    private func book(_ d: [SleepBook.Day], own: Double? = nil) -> SleepBook.Result { SleepBook.build(d, settings: .init(age: 35, own: own)) }

    // MARK: The people

    func testASteadyRestedSevenHourSleeperEndsNearSeven() {
        let r = book((0..<84).map { day($0, 420 + wobble[$0 % 10]) })
        let t = r.tonight
        XCTAssertEqual(t.need.minutes, 420, accuracy: 6)
        XCTAssertLessThan(t.aim, 440, "advice near 7 h, not 9:13")
        XCTAssertLessThan(t.debt, 30)
        XCTAssertEqual(t.need.source, .learned)
        XCTAssertGreaterThanOrEqual(t.need.nights, 21)
        // And it moved slowly: after two weeks it's still well above.
        XCTAssertGreaterThan(r.entries[14].need.minutes, 455)
    }

    func testASteadyLongSleeperLearnsEightAndAHalf() {
        let r = book((0..<84).map { day($0, 510 + wobble[$0 % 10]) })
        XCTAssertEqual(r.tonight.need.minutes, 510, accuracy: 6)
        XCTAssertEqual(r.tonight.aim, r.tonight.need.minutes, accuracy: 10)
        XCTAssertEqual(r.tonight.debt, 0)
    }

    /// 5:30 on workdays, 9 h at weekends, no Noop+ alarm: their weekends say they carry a debt.
    func testChronicShortWorkdaysDontBecomeTheNeed() {
        let r = book((0..<84).map { i in day(i, i % 7 >= 5 ? 540 : 330) })
        for e in r.entries { XCTAssertGreaterThanOrEqual(e.need.minutes, 480 - 0.01) }
        XCTAssertGreaterThanOrEqual(r.tonight.need.minutes, 480)
        XCTAssertTrue(r.tonight.need.rebound)
        XCTAssertGreaterThan(r.entries.last!.debtAfter, 60, "the debt stays visible")
    }

    /// The same, with no weekend catch-up but HRV that drops after short nights.
    func testTheBodyHoldsTheNeedWhenShortNightsCostIt() {
        let r = book((0..<84).map { i in
            let short = i % 3 != 0
            return day(i, short ? 420 : 480, hrv: short ? 60 + Double(i % 5) : 80 + Double(i % 4))
        })
        XCTAssertFalse(r.tonight.need.rebound)
        XCTAssertEqual(r.tonight.need.body?.costs, true)
        XCTAssertGreaterThanOrEqual(r.tonight.need.minutes, 470)
    }

    /// Two weeks of day shifts, two of nights with the main sleep from 08:30 to 14:30, and so on.
    func testShiftWeeksGiveSaneAdvice() {
        let d = (0..<84).map { i in (i / 14) % 2 == 0 ? day(i, 450 + wobble[i % 10], wake: 390) : day(i, 360 + wobble[i % 10], wake: 870) }
        let r = book(d)
        for e in r.entries {
            XCTAssertTrue((420...540).contains(e.need.minutes), "need \(e.need.minutes)")
            XCTAssertTrue((360...570).contains(e.aim), "aim \(e.aim)")
        }
        // The last fortnight was nights: wake-ups are spread, so the newest one is used.
        let wakes = d.reversed().compactMap { $0.end.map { ($0 - base) / 60 % 1440 } }
        let w = SleepBook.usualWake(wakes)
        XCTAssertEqual(w?.minutes, 870)
        // Mixed weeks: the spread is wide, so not "usual".
        let mixed = [390, 870, 395, 865, 400, 875, 390]
        XCTAssertEqual(SleepBook.usualWake(mixed)?.steady, false)
    }

    func testFewNightsStayAtTheStartingValue() {
        let r = book((0..<5).map { day($0, 400) })
        XCTAssertEqual(r.tonight.need.minutes, 480)
        XCTAssertEqual(r.tonight.need.source, .start)
        XCTAssertNil(r.tonight.need.margin)
    }

    func testGapsDontCountAsDebtAndLearningGoesOn() {
        let r = book((0..<84).map { i in day(i, i % 3 == 1 ? nil : 420 + wobble[i % 10]) })
        XCTAssertEqual(r.tonight.need.minutes, 420, accuracy: 10)
        XCTAssertLessThan(r.tonight.debt, 30)
        // A long gap only lets the debt fade.
        let g = book((0..<30).map { i in day(i, i < 10 ? 300 : nil) })
        XCTAssertEqual(g.tonight.debt, 0)
    }

    func testNightsWokenByTheAlarmTeachNothing() {
        let r = book((0..<84).map { day($0, 390, woke: .alarm) })
        XCTAssertEqual(r.tonight.need.minutes, 480)
        XCTAssertEqual(r.tonight.need.nights, 0)
        let u = book((0..<84).map { day($0, 390, woke: .unknown) })
        XCTAssertEqual(u.tonight.need.nights, 0)
    }

    // MARK: Debt

    func testSleepingTheNeedOwesNothing() {
        XCTAssertEqual(book((0..<20).map { day($0, 480) }).tonight.debt, 0)
    }

    func testOneBadNightFadesWithinAWeek() {
        let r = book((0..<20).map { i in day(i, i == 5 ? 240 : 480) })
        XCTAssertEqual(r.entries[5].debtAfter, 240, accuracy: 0.01)
        XCTAssertLessThan(r.entries[12].debtAfter, 50)
        XCTAssertEqual(r.entries[19].debtAfter, 0)
        // The next evening asks for the need plus an hour at most.
        XCTAssertEqual(r.entries[6].aim, 540, accuracy: 0.01)
    }

    func testExtraSleepPaysBack() {
        let r = book((0..<8).map { i in day(i, i == 5 ? 300 : i == 6 ? 600 : 480) })
        XCTAssertEqual(r.entries[5].debtAfter, 180, accuracy: 0.01)
        XCTAssertEqual(r.entries[6].debtAfter, 180 * SleepBook.keep - 120, accuracy: 0.01)
    }

    func testAnAwakeNightCountsAsNoSleep() {
        var d = (0..<10).map { day($0, 480) }
        d.append(day(10, nil, awake: true))
        XCTAssertEqual(book(d).tonight.debt, 480, accuracy: 0.01)
        d[10] = day(10, nil)
        XCTAssertEqual(book(d).tonight.debt, 0)
    }

    func testSteadyShortSleepSettlesInsteadOfGrowing() {
        let r = book((0..<60).map { day($0, 420, woke: .alarm) })
        XCTAssertEqual(r.tonight.debt, 60 / (1 - SleepBook.keep), accuracy: 1)
        XCTAssertEqual(r.tonight.aim, 540, accuracy: 0.01)
    }

    func testANapShortensTonightButNotBelowSixHours() {
        XCTAssertEqual(book([day(0, 480, napAfter: 40)]).tonight.aim, 440, accuracy: 0.01)
        XCTAssertEqual(book([day(0, 480, napAfter: 200)]).tonight.aim, 360, accuracy: 0.01)
        // And the nap counts toward the next night's sleep.
        let r = book([day(0, 480, napAfter: 60), day(1, 420)])
        XCTAssertEqual(r.entries[1].slept, 480)
        XCTAssertEqual(r.entries[1].debtAfter, 0)
    }

    /// 3 h short, then a 2 h nap the same afternoon: 1 h is owed now, and the rest of the book stays as it was.
    func testANapComesOffWhatIsOwedNow() {
        var d = (0..<10).map { day($0, 480) }
        d.append(day(10, 300, napAfter: 120))
        let r = book(d)
        XCTAssertEqual(r.tonight.debt, 180, accuracy: 0.01, "the book's own figure for today")
        XCTAssertEqual(r.tonight.owed, 60, accuracy: 0.01)
        // Tonight's aim takes the nap off once: 8 h + 1 h catch-up − 2 h.
        XCTAssertEqual(r.tonight.aim, 420, accuracy: 0.01)
        // Tomorrow counts the nap with that night, as before.
        d.append(day(11, 420))
        let next = book(d)
        XCTAssertEqual(next.entries[11].slept, 540)
        XCTAssertEqual(next.entries[11].debtAfter, 180 * SleepBook.keep - 60, accuracy: 0.01)
        XCTAssertEqual(next.entries[10].debtAfter, 180, accuracy: 0.01)
    }

    func testOwedNowNeverGoesBelowNothing() {
        XCTAssertEqual(SleepBook.owed(debt: 90, napsSince: 120), 0)
        XCTAssertEqual(SleepBook.owed(debt: 90, napsSince: 85), 0, "5 minutes left counts as none")
        XCTAssertEqual(SleepBook.owed(debt: 90, napsSince: 30), 60)
        XCTAssertEqual(SleepBook.owed(debt: 90, napsSince: 0), 90)
        XCTAssertEqual(book((0..<5).map { day($0, 480) }).tonight.owed, 0)
    }

    // MARK: Own need, score, saved

    func testAnOwnNeedWins() {
        let r = book((0..<40).map { day($0, 420) }, own: 390)
        XCTAssertEqual(r.tonight.need.minutes, 390)
        XCTAssertEqual(r.tonight.need.source, .own)
        XCTAssertTrue(r.tonight.need.isLow)
        XCTAssertEqual(r.tonight.debt, 0)
    }

    func testTheScoreUsesTheNeedKnownThen() {
        let r = book((0..<84).map { day($0, 420 + wobble[$0 % 10]) })
        let e = r.entries[83], m = day(83, 420 + wobble[83 % 10]).metric!
        XCTAssertEqual(e.score!, AnalyticsEngine.Rest.composite(daily: m, needHours: e.need.minutes / 60, consistency: e.regularity)!, accuracy: 0.001)
        XCTAssertGreaterThan(e.score!, r.entries[10].score!, "the same night scores higher once the need is learned")
    }

    func testSavedNeedForADayNotSeenYet() {
        let s = SleepBook.Saved(need: ["2026-01-01": 470, "2026-01-03": 460], regularity: [:], tonight: 455)
        XCTAssertEqual(s.need(on: "2026-01-03"), 460)
        XCTAssertEqual(s.need(on: "2026-01-02"), 470)
        XCTAssertEqual(s.need(on: "2026-01-04"), 455)
        XCTAssertEqual(s.need(on: "2025-12-01"), 455)
        XCTAssertEqual(SleepBook.Saved().need(on: "2026-01-01"), 480)
    }

    func testUsualWakeAcrossMidnight() {
        XCTAssertEqual(SleepBook.usualWake([1430, 10, 1435, 5, 1440 - 5])?.minutes, 1435)
        XCTAssertEqual(SleepBook.usualWake([420, 425, 410, 430, 600])?.minutes, 425)
        XCTAssertNil(SleepBook.usualWake([420, 425]))
    }

    // MARK: Read once, build once: the same answers

    func testASavedBookBuiltWholeAnswersLikeOneBuiltDayByDay() {
        var oneByOne = SleepBook.Saved(tonight: 470), need: [String: Double] = [:], reg: [String: Double] = [:]
        for i in stride(from: 0, to: 120, by: 3) {
            let v = 420 + wobble[i % 10]; oneByOne.need[key(i)] = v; need[key(i)] = v
            if i % 2 == 0 { oneByOne.regularity[key(i)] = 0.8; reg[key(i)] = 0.8 }
        }
        let whole = SleepBook.Saved(need: need, regularity: reg, tonight: 470)
        XCTAssertEqual(whole, oneByOne)
        for i in 0..<125 { XCTAssertEqual(whole.used(key(i)), oneByOne.used(key(i))) }
        XCTAssertEqual(whole.need(on: "2025-12-31"), oneByOne.need(on: "2025-12-31"))
        XCTAssertEqual(whole.need(on: "2027-01-01"), 470)
    }

    func testSavedValuesReadAgainFollowWhatIsStored() {
        let d = UserDefaults(suiteName: "SleepBookTests.saved")!
        d.removePersistentDomain(forName: "SleepBookTests.saved")
        XCTAssertNil(SleepBook.Saved.load(d))
        XCTAssertEqual(SleepBook.Saved.loadUsed(d), [:])
        let a = SleepBook.Saved(need: [key(1): 450], tonight: 460)
        a.save(d)
        XCTAssertEqual(SleepBook.Saved.load(d), a)
        XCTAssertEqual(SleepBook.Saved.load(d), a)                       // the second read from the kept copy
        let b = SleepBook.Saved(need: [key(1): 455], tonight: 460)
        b.save(d)
        XCTAssertEqual(SleepBook.Saved.load(d), b)                       // changed bytes, read again
        SleepBook.Saved.noteUsed([key(1): [450, -1]], d)
        XCTAssertEqual(SleepBook.Saved.loadUsed(d), [key(1): [450, -1]])
        SleepBook.Saved.noteUsed([key(2): [455, 0.7]], d)
        XCTAssertEqual(SleepBook.Saved.loadUsed(d), [key(1): [450, -1], key(2): [455, 0.7]])
        d.removePersistentDomain(forName: "SleepBookTests.saved")
    }

    func testMorningsReadOnceJudgeLikeBefore() {
        let t = base + 10 * 86_400
        let m = SleepBook.Mornings(first: [key(10): t + 420 * 60], since: key(5), used: true)
        XCTAssertEqual(m.woke(key(10), end: t + 400 * 60), .own)          // up 20 minutes before it
        XCTAssertEqual(m.woke(key(10), end: t + 401 * 60), .alarm)
        XCTAssertEqual(m.woke(key(8), end: t), .own)                      // kept since, no alarm that morning
        XCTAssertEqual(m.woke(key(2), end: t), .unknown)                  // before it was kept, and the alarm was in use
        XCTAssertEqual(SleepBook.Mornings(first: [:], since: nil, used: false).woke(key(2), end: t), .own)
    }

    func testMorningsCountTheEarlyTimeOnlyOnceTheStrapHeldIt() {
        let day0 = base + 10 * 86_400, latest = day0 + 420 * 60, k = key(10)
        let day: (Int) -> String = { _ in k }
        func woke(_ m: [String: Int], _ end: Int) -> SleepBook.Wake { SleepBook.Mornings(first: m, since: key(5), used: true).woke(k, end: end) }
        // Evening: only the latest time is known, and stays once it has passed.
        var m = SleepBook.Mornings.note([:], latest: latest, held: [], now: day0 - 3600, day: day)
        XCTAssertEqual(m[k], latest)
        // The early time moves several times; ones replaced before they came never count.
        m = SleepBook.Mornings.note(m, latest: latest, held: [latest, day0 + 330 * 60], now: day0 + 60 * 60, day: day)
        XCTAssertEqual(m[k], latest)
        m = SleepBook.Mornings.note(m, latest: latest, held: [latest, day0 + 360 * 60], now: day0 + 300 * 60, day: day)
        XCTAssertEqual(m[k], latest)
        XCTAssertEqual(woke(m, day0 + 330 * 60), .own)                    // up at 5:30, before 6:00 was ever reached
        // 6:00 came while the strap held it: it may have buzzed, even if it's cleared later.
        m = SleepBook.Mornings.note(m, latest: latest, held: [latest, day0 + 360 * 60], now: day0 + 361 * 60, day: day)
        XCTAssertEqual(m[k], day0 + 360 * 60)
        m = SleepBook.Mornings.note(m, latest: nil, held: [0, 0], now: day0 + 500 * 60, day: day)
        XCTAssertEqual(m[k], day0 + 360 * 60)
        XCTAssertEqual(woke(m, day0 + 339 * 60), .own)                    // 21 minutes before it
        XCTAssertEqual(woke(m, day0 + 362 * 60), .alarm)
        // No early time on the strap that night: only the latest time, and the iPhone's three minutes after don't matter.
        let fixed = SleepBook.Mornings.note([:], latest: latest, held: [latest], now: latest + 200, day: day)
        XCTAssertEqual(woke(fixed, day0 + 380 * 60), .own)
        XCTAssertEqual(woke(fixed, latest + 180), .alarm)
        // Turned off or skipped before it came: nothing left for that morning, so the night teaches.
        let off = SleepBook.Mornings.note(m.filter { $0.key != k }.merging([k: latest]) { $1 }, latest: nil, held: [], now: latest - 3600, day: day)
        XCTAssertNil(off[k])
        // A stale time the strap kept from long ago doesn't mark an old morning.
        XCTAssertTrue(SleepBook.Mornings.note([:], latest: nil, held: [day0 - 5 * 86_400], now: day0, day: { _ in "old" }).isEmpty)
        // An old record from the start of the three hours stays careful.
        XCTAssertEqual(SleepBook.Mornings.note([k: latest - 3 * 3600], latest: nil, held: [], now: latest + 60, day: day)[k], latest - 3 * 3600)
    }
}
