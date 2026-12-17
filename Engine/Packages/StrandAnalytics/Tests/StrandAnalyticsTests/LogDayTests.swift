import XCTest
@testable import StrandAnalytics

/// Stress in the hours after something was logged, the evening reminder, and period dates from Apple Health.
final class LogStressTests: XCTestCase {
    private func day(_ base: Double, from: Int = 14, to: Int = 46, bump: (Int, Double)? = nil) -> [Double?] {
        (0..<48).map { (i: Int) -> Double? in
            guard i >= from, i < to else { return nil }
            var v = base + 0.05 * Double(i % 3)
            if let (s, b) = bump, i >= s, i < s + 8 { v += b }
            return v
        }
    }

    func testWindowNeedsFourScoredHalfHoursAndEndsAtMidnight() {
        var d = day(1)
        XCTAssertEqual(LogStress.window(d, from: 20)!, 1.05, accuracy: 0.03)
        for i in 22..<27 { d[i] = nil }                      // asleep or moving: 3 of 8 left
        XCTAssertNil(LogStress.window(d, from: 20))
        XCTAssertNil(LogStress.window(day(1, to: 48), from: 45), "only three half hours before midnight")
        XCTAssertNotNil(LogStress.window(day(1, to: 48), from: 44))
    }

    func testHigherAfterAgainstTheSameHoursOnOtherDaysInTheSameGroup() {
        var days: [String: [Double?]] = [:], at: [String: Int] = [:], without = Set<String>(), group: [String: String] = [:]
        for i in 0..<8 { let k = "w\(i)"; days[k] = day(1, bump: (30, 0.8)); at[k] = 30; group[k] = "d1" }
        // Without it: the same kind of day is calm in the afternoon, a busy kind of day isn't.
        for i in 0..<6 { let k = "o\(i)"; days[k] = day(1); without.insert(k); group[k] = "d1" }
        for i in 0..<6 { let k = "b\(i)"; days[k] = day(1, bump: (30, 1.5)); without.insert(k); group[k] = "w2" }
        let c = LogStress.changes(tag: "Coffee", at: at, days: days, without: without, group: group)!
        XCTAssertEqual(c.values.count, 8); XCTAssertTrue(c.matched); XCTAssertEqual(c.nWithout, 6, "only the same kind of day")
        XCTAssertEqual(c.values.reduce(0, +) / 8, 0.8, accuracy: 0.01)
        let r = LogEffects.run([], changes: [c]).first!
        XCTAssertTrue(r.shown); XCTAssertEqual(r.outcome, "Stress"); XCTAssertEqual(r.nWithout, 6)
    }

    func testWithoutGroupsItsAllDaysAndNotMatched() {
        var days: [String: [Double?]] = [:], at: [String: Int] = [:], without = Set<String>()
        for i in 0..<6 { days["w\(i)"] = day(1); at["w\(i)"] = 28 }
        for i in 0..<4 { days["o\(i)"] = day(1); without.insert("o\(i)") }
        let c = LogStress.changes(tag: "Tea", at: at, days: days, without: without, group: [:])!
        XCTAssertFalse(c.matched); XCTAssertEqual(c.nWithout, 4)
        XCTAssertFalse(LogEffects.run([], changes: [c]).first!.shown, "no difference, nothing shown")
    }

    func testTooFewDaysOrNoScoreAfterIsNothing() {
        var days: [String: [Double?]] = [:], at: [String: Int] = [:], without = Set<String>()
        for i in 0..<4 { days["w\(i)"] = day(1); at["w\(i)"] = 28 }
        days["late"] = day(1); at["late"] = 47                  // logged at bedtime: no window
        for i in 0..<4 { days["o\(i)"] = day(1); without.insert("o\(i)") }
        XCTAssertNil(LogStress.changes(tag: "Tea", at: at, days: days, without: without, group: [:]))
    }

    func testStressIsTestedTogetherWithTheRest() {
        // Twenty noisy nothings and one stress change: the adjustment covers all of them.
        let c = LogEffects.Changes(tag: "x", outcome: "Stress", values: [0.3, 0.1, 0.25, 0.05, 0.2], worth: 0.05, nWithout: 9)
        let rest = (0..<20).map { i in LogEffects.Changes(tag: "t\(i)", outcome: "Heart rate", values: [1, -1, 2, -2, 0.5], worth: 3) }
        let alone = LogEffects.run([], changes: [c]).first!, together = LogEffects.run([], changes: rest + [c]).first { $0.outcome == "Stress" }!
        XCTAssertGreaterThan(together.q, alone.q)
    }

    func testKeptLevelsRoundTripToTenths() {
        let d: [Double?] = [nil, 0, 0.44, 1.26, 2.95, 3.4, nil]
        XCTAssertEqual(LogStress.encode(d), ".04DUU.")
        XCTAssertEqual(LogStress.decode(LogStress.encode(d)), [nil, 0, 0.4, 1.3, 3.0, 3.0, nil])
    }

    func testSlotIsTheHalfHourFromMidnight() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(LogStress.slot(Date(timeIntervalSince1970: 15 * 3600 + 45 * 60), calendar: c), 31)
    }
}

final class LogReminderTests: XCTestCase {
    private let week = ["d1", "d2", "d3", "d4", "d5", "d6", "d7", "d8"]

    func testFiveOfTheLastSevenFullDaysAndNotToday() {
        let logged: [String: Set<String>] = [
            "Coffee": ["d1", "d2", "d3", "d4", "d6"],        // 5 of 7
            "Alcohol": ["d1", "d2", "d3", "d4", "d8"],       // 4 of 7: d8 is too long ago
            "Sauna": ["d1", "d2", "d3", "d4", "d5", "today"], // already today
            "Tea": ["d2", "d3", "d4", "d5", "d6", "d7"],
        ]
        XCTAssertEqual(LogReminder.missing(logged, today: "today", before: week, order: ["Tea", "Sauna", "Alcohol", "Coffee"]), ["Tea", "Coffee"])
        XCTAssertEqual(LogReminder.missing(logged, today: "today", before: Array(week.prefix(4)), order: ["Coffee"]), [], "fewer than five days known")
    }

    func testTimeIsAnHourBeforeBedInTheEvening() {
        XCTAssertEqual(LogReminder.time(bedtime: nil), 21 * 60)
        XCTAssertEqual(LogReminder.time(bedtime: 22 * 60 + 30), 21 * 60 + 30)
        XCTAssertEqual(LogReminder.time(bedtime: 18 * 60 + 30), 18 * 60, "never before 18:00")
        XCTAssertEqual(LogReminder.time(bedtime: 24 * 60 + 30), 23 * 60 + 30, "a bedtime after midnight")
        XCTAssertEqual(LogReminder.time(bedtime: 30), 23 * 60 + 30)
        XCTAssertEqual(LogReminder.time(bedtime: -30), 22 * 60 + 30, "23:30 written as before midnight")
    }

    func testUsualTimeIsTheMiddleOneToFiveMinutes() {
        XCTAssertEqual(LogReminder.usual([480, 540, 492]), 490)
        XCTAssertEqual(LogReminder.usual([480, 500]), 490)
        XCTAssertNil(LogReminder.usual([]))
    }

    func testTitleNamesTheThings() {
        XCTAssertEqual(LogReminder.title(["Coffee"]), "Coffee today?")
        XCTAssertEqual(LogReminder.title(["Coffee", "Alcohol"]), "Coffee and alcohol today?")
        XCTAssertEqual(LogReminder.title(["Coffee", "Sauna", "Alcohol"]), "Coffee, sauna and alcohol today?")
        XCTAssertEqual(LogReminder.title(["Coffee", "HIIT", "Big meal"]), "Coffee, HIIT and big meal today?", "as they were typed")
    }
}

final class PeriodImportTests: XCTestCase {
    private func f(_ d: Int, heavy: Bool = false, start: Bool = false) -> PeriodImport.Flow { .init(day: d, heavy: heavy, start: start) }

    func testFlowDaysBecomePeriodsWithAGapBetween() {
        let flow = [f(100, heavy: true), f(101, heavy: true), f(102), f(104), f(128), f(129), f(130)]
        XCTAssertEqual(PeriodImport.periods(flow, today: 200), [.init(start: 100, end: 104), .init(start: 128, end: 130)])
    }

    func testSpottingAloneIsNoStart() {
        XCTAssertEqual(PeriodImport.periods([f(50), f(80, heavy: true)], today: 200), [.init(start: 80, end: nil)])
        XCTAssertEqual(PeriodImport.periods([f(50, start: true)], today: 200), [.init(start: 50, end: nil)], "marked as a start, it is one")
        XCTAssertEqual(PeriodImport.periods([f(49), f(50), f(51, start: true), f(52, heavy: true)], today: 200), [.init(start: 51, end: 52)], "light days before a marked start")
    }

    func testAMarkedStartBeginsANewPeriodAndLongRunsSplit() {
        XCTAssertEqual(PeriodImport.periods([f(10, heavy: true), f(11), f(13, start: true), f(14)], today: 200).map(\.start), [10, 13])
        let long = (0..<20).map { f(300 + $0, heavy: true) }
        XCTAssertEqual(PeriodImport.periods(long, today: 400).map(\.start), [300, 314])
    }

    func testOnlyStartDaysGiveNoOneDayPeriods() {
        // Someone who marks only the first day: starts, and no ends to write.
        let p = PeriodImport.periods([f(100, heavy: true, start: true), f(128, heavy: true, start: true)], today: 200)
        XCTAssertEqual(p, [.init(start: 100, end: nil), .init(start: 128, end: nil)])
        XCTAssertEqual(PeriodImport.merge(p, starts: [], ends: [], seenStarts: [], seenEnds: []).ends, [])
    }

    func testAPeriodGoingOnHasNoEndYet() {
        XCTAssertEqual(PeriodImport.periods([f(98, heavy: true), f(99)], today: 100), [.init(start: 98, end: nil)])
        XCTAssertEqual(PeriodImport.periods([f(97, heavy: true), f(98)], today: 100), [.init(start: 97, end: 98)])
        XCTAssertEqual(PeriodImport.periods([f(101, heavy: true)], today: 100), [], "nothing after today")
    }

    func testEnteredDatesWinAndNoDoubles() {
        let found: [PeriodImport.Period] = [.init(start: 100, end: 104), .init(start: 128, end: 132), .init(start: 157, end: 161)]
        let m = PeriodImport.merge(found, starts: [130], ends: [134], seenStarts: [], seenEnds: [])
        XCTAssertEqual(m.starts, [100, 157], "128 is the one entered on 130")
        XCTAssertEqual(m.ends, [104, 161], "130 has its own end")
        XCTAssertEqual(m.seenStarts, [100, 128, 157]); XCTAssertEqual(m.seenEnds, [104, 132, 161])
    }

    func testAnEnteredStartWithoutEndGetsHealthsEnd() {
        let m = PeriodImport.merge([.init(start: 100, end: 104)], starts: [101], ends: [], seenStarts: [], seenEnds: [])
        XCTAssertEqual(m.starts, []); XCTAssertEqual(m.ends, [104])
    }

    func testOneTakenOutDoesntComeBack() {
        let found: [PeriodImport.Period] = [.init(start: 100, end: 104)]
        let first = PeriodImport.merge(found, starts: [], ends: [], seenStarts: [], seenEnds: [])
        XCTAssertEqual(first.starts, [100])
        // Taken out in Noop+, then read again, also with the start moved a day in Health.
        let again = PeriodImport.merge([.init(start: 101, end: 104)], starts: [], ends: [], seenStarts: first.seenStarts, seenEnds: first.seenEnds)
        XCTAssertEqual(again.starts, []); XCTAssertEqual(again.ends, [])
    }

    func testTheEndComesOnALaterRead() {
        let first = PeriodImport.merge([.init(start: 100, end: nil)], starts: [], ends: [], seenStarts: [], seenEnds: [])
        XCTAssertEqual(first.starts, [100]); XCTAssertEqual(first.ends, [])
        let later = PeriodImport.merge([.init(start: 100, end: 105)], starts: [100], ends: [], seenStarts: first.seenStarts, seenEnds: first.seenEnds)
        XCTAssertEqual(later.starts, []); XCTAssertEqual(later.ends, [105])
    }
}
