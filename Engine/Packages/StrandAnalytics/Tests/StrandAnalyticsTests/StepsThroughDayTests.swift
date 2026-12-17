import XCTest
@testable import StrandAnalytics
import WhoopProtocol

final class StepsThroughDayTests: XCTestCase {
    private func cal(_ tz: String = "UTC") -> Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: tz)!; return c
    }
    private func day(_ s: String, _ c: Calendar) -> Date {
        let f = DateFormatter(); f.calendar = c; f.timeZone = c.timeZone; f.dateFormat = "yyyy-MM-dd"; return f.date(from: s)!
    }
    private func walk(from a: Int, to b: Int, every: Int = 60, per: Int = 80, start: Int = 0, cls: Int? = 1) -> [StepSample] {
        stride(from: a, to: b, by: every).enumerated().map { i, t in StepSample(ts: t, counter: (start + i * per) & 0xFFFF, activityClass: cls) }
    }
    /// A made-up day: still, walking, still again, at 1 a minute, with the counter running on across the day.
    private func realDay(_ m: Int, seed: Int) -> [StepSample] {
        var out: [StepSample] = [], c = seed * 977 % 65_536, g = UInt64(seed + 1)
        for t in stride(from: m, to: m + 86_400, by: 60) {
            g = g &* 6364136223846793005 &+ 1442695040888963407
            let h = (t - m) / 3600, moving = h >= 7 && h < 22 && (g >> 33) % 3 == 0
            if moving { c = (c + Int((g >> 40) % 120)) & 0xFFFF } else if (g >> 50) % 4 == 0 { c = (c + 3) & 0xFFFF }
            out.append(StepSample(ts: t, counter: c, activityClass: moving ? 1 : 0))
        }
        return out
    }
    private func rising(_ v: [Int]) -> Bool { zip(v, v.dropFirst()).allSatisfy { $0 <= $1 } }

    func testWholeDayEndsAtTheDaysTotal() throws {
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c)
        let s = realDay(m[0], seed: 3), k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        XCTAssertEqual(m.count, 97); XCTAssertEqual(k.ticks.count, 97)
        XCTAssertEqual(k.ticks[0], 0)
        XCTAssertEqual(k.total, StepsCounter.stepsInWindow(s))
        XCTAssertEqual(k.ticks[96], k.total)
        XCTAssertTrue(rising(k.ticks))
        XCTAssertEqual(k.ticks[28], StepsCounter.stepsInWindow(s.filter { $0.ts <= m[28] }) ?? 0)   // 07:00
        XCTAssertEqual(k.ticks[60], StepsCounter.stepsInWindow(s.filter { $0.ts <= m[60] }) ?? 0)   // 15:00
    }

    func testCounterWrapCountsTheSmallStep() throws {
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c), a = m[40]
        let s = [StepSample(ts: a, counter: 65_500, activityClass: 1), StepSample(ts: a + 60, counter: 20, activityClass: 1), StepSample(ts: a + 120, counter: 80, activityClass: 1)]
        let k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        XCTAssertEqual(k.total, 116); XCTAssertEqual(k.ticks[40], 0); XCTAssertEqual(k.ticks[41], 116)
    }

    func testRestartIsNotAJump() throws {
        // The strap restarts at 12:00 and its counter starts again at 0: that drop is no step, and it goes on from there.
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c)
        let s = walk(from: m[40], to: m[48], per: 50, start: 30_000) + walk(from: m[48], to: m[52], per: 50, start: 0)
        let k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        XCTAssertEqual(k.total, StepsCounter.stepsInWindow(s))
        XCTAssertEqual(k.ticks[48], k.ticks[47] + 14 * 50)            // 11:45 to 12:00: the last 15 minutes, no more
        XCTAssertEqual(k.ticks[52] - k.ticks[48], 59 * 50)            // the counter's drop added nothing
        XCTAssertTrue(rising(k.ticks))
    }

    func testDayWithoutTheStrapHasNoCurve() {
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c)
        XCTAssertNil(StepsThroughDay.curve([], marks: m))
        XCTAssertNil(StepsThroughDay.curve(walk(from: m[0] - 3600, to: m[0]), marks: m))      // only the evening before
        XCTAssertNil(StepsThroughDay.usual([]))
    }

    func testHoursWithoutTheStrapStayFlat() throws {
        // On from 08:00 to 09:00, off until 13:00, on again. Nothing is spread over the gap, and nothing is drawn from 09:00.
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c)
        let s = walk(from: m[32], to: m[36] + 1, per: 40) + walk(from: m[52], to: m[56], per: 40, start: 4 * 15 * 40 + 300)
        let k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        for i in 37..<52 { XCTAssertEqual(k.ticks[i], k.ticks[36], "quarter hour \(i)") }
        XCTAssertEqual(k.ticks[52] - k.ticks[51], 300)                // what the counter moved while off counts when it's back
        XCTAssertEqual(k.total, StepsCounter.stepsInWindow(s))
    }

    func testSpringForward() throws {
        let c = cal("Europe/Berlin"), m = StepsThroughDay.marks(day: day("2026-03-29", c), calendar: c)
        XCTAssertEqual(m.count, 97); XCTAssertEqual(m[96] - m[0], 23 * 3600)
        XCTAssertTrue(rising(m))
        for i in 8..<12 { XCTAssertEqual(m[i], m[12], "02:\(i % 4 * 15) doesn't exist, it's 03:00") }
        XCTAssertEqual(m[8] - m[7], 900)                               // 01:45 to the jump
        let s = realDay(m[0], seed: 5).filter { $0.ts < m[96] }, k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        XCTAssertEqual(k.ticks.count, 97); XCTAssertEqual(k.total, StepsCounter.stepsInWindow(s)); XCTAssertTrue(rising(k.ticks))
        XCTAssertEqual(StepsThroughDay.fraction(m[12], calendar: c), 0.125)
    }

    func testFallBack() throws {
        let c = cal("Europe/Berlin"), m = StepsThroughDay.marks(day: day("2026-10-25", c), calendar: c)
        XCTAssertEqual(m.count, 97); XCTAssertEqual(m[96] - m[0], 25 * 3600)
        XCTAssertTrue(rising(m))
        XCTAssertEqual(m[12] - m[11], 900 + 3600)                     // the repeated hour counts at 03:00
        var s = realDay(m[0], seed: 8); s += walk(from: m[0] + 86_400, to: m[96], per: 30, start: s.last!.counter + 30)
        let k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        XCTAssertEqual(k.total, StepsCounter.stepsInWindow(s)); XCTAssertEqual(k.ticks[96], k.total)
    }

    func testNeverFalls() {
        let c = cal("America/New_York")
        for seed in 0..<12 {
            let m = StepsThroughDay.marks(day: day("2026-11-\(10 + seed)", c), calendar: c)
            var s = realDay(m[0], seed: seed)
            if seed % 3 == 0 { s = s.filter { ($0.ts - m[0]) / 3600 % 5 != 2 } }                       // hours off
            if seed % 4 == 1 { s = s.map { StepSample(ts: $0.ts, counter: ($0.counter + ($0.ts > m[50] ? 40_000 : 0)) & 0xFFFF, activityClass: $0.activityClass) } }
            guard let k = StepsThroughDay.curve(s, marks: m) else { return XCTFail("no curve") }
            XCTAssertTrue(rising(k.ticks), "seed \(seed)")
        }
    }

    func testMidnightBelongsToTheNewDay() throws {
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c), a = m[0]
        let s = [StepSample(ts: a - 1, counter: 100, activityClass: 1), StepSample(ts: a, counter: 150, activityClass: 1),
                 StepSample(ts: a + 60, counter: 170, activityClass: 1), StepSample(ts: m[96] - 1, counter: 200, activityClass: 1),
                 StepSample(ts: m[96], counter: 260, activityClass: 1)]
        let k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m))
        XCTAssertEqual(k.total, 20 + 30)                             // not the 50 across midnight before, not the 60 after
        XCTAssertEqual(k.ticks[0], 0); XCTAssertEqual(k.ticks[1], 20); XCTAssertEqual(k.ticks[96], 50)
    }

    func testActivityClasses() throws {
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c), a = m[40]
        let classed = [StepSample(ts: a, counter: 0, activityClass: 1), StepSample(ts: a + 60, counter: 50, activityClass: 0),
                       StepSample(ts: a + 120, counter: 90, activityClass: 2), StepSample(ts: a + 180, counter: 120, activityClass: nil),
                       StepSample(ts: a + 240, counter: 150, activityClass: 1)]
        XCTAssertEqual(StepsThroughDay.curve(classed, marks: m)?.total, 40 + 30)    // still and unknown are left out
        XCTAssertEqual(StepsThroughDay.curve(classed, marks: m)?.total, StepsCounter.stepsInWindow(classed))
        let legacy = classed.map { StepSample(ts: $0.ts, counter: $0.counter) }
        XCTAssertEqual(StepsThroughDay.curve(legacy, marks: m)?.total, 150)
    }

    func testTodayStopsAtNow() throws {
        let c = cal(), m = StepsThroughDay.marks(day: day("2026-12-10", c), calendar: c), now = m[0] + 14 * 3600 + 600   // 14:10
        let s = realDay(m[0], seed: 2), k = try XCTUnwrap(StepsThroughDay.curve(s, marks: m, until: now))
        XCTAssertEqual(k.ticks.count, 57)                              // 00:00 to 14:00
        XCTAssertEqual(k.total, StepsCounter.stepsInWindow(s.filter { $0.ts <= now }))
        XCTAssertLessThanOrEqual(k.ticks.last!, k.total)
        // Early in the day, before anything moved: a flat line at 0, not nothing.
        XCTAssertEqual(StepsThroughDay.curve(walk(from: m[0], to: m[0] + 1800, per: 0), marks: m, until: m[0] + 1800), .init(ticks: [0, 0, 0], total: 0))
    }

    func testUsualIsTheMiddleAtEachQuarterHour() throws {
        func flat(_ end: Int) -> StepsThroughDay.Curve { .init(ticks: (0...96).map { $0 * end / 96 }, total: end) }
        let six = [100, 200, 300, 400, 500, 600].map { flat($0 * 96) }
        XCTAssertNil(StepsThroughDay.usual(six))
        XCTAssertNil(StepsThroughDay.usual(six + [.init(ticks: [Int](repeating: 0, count: 97), total: 0)]))      // a day without steps doesn't count
        XCTAssertNil(StepsThroughDay.usual(six + [.init(ticks: [0, 10], total: 10)]))                          // nor one that isn't whole
        let u = try XCTUnwrap(StepsThroughDay.usual(six + [flat(9_600 * 7)]))
        XCTAssertEqual(u.count, 97); XCTAssertEqual(u[96], 400 * 96); XCTAssertEqual(u[48], 400 * 48)
        let even = try XCTUnwrap(StepsThroughDay.usual(six + [flat(700 * 96), flat(800 * 96)]))
        XCTAssertEqual(even[96], 450 * 96)
        XCTAssertTrue(zip(even, even.dropFirst()).allSatisfy { $0 <= $1 })
    }

    func testUsualOfRealDaysNeverFalls() throws {
        let c = cal()
        let curves = (0..<28).compactMap { i -> StepsThroughDay.Curve? in
            let m = StepsThroughDay.marks(day: day("2026-11-01", c).addingTimeInterval(Double(i) * 86_400), calendar: c)
            return StepsThroughDay.curve(realDay(m[0], seed: i), marks: m)
        }
        let u = try XCTUnwrap(StepsThroughDay.usual(curves))
        XCTAssertTrue(zip(u, u.dropFirst()).allSatisfy { $0 <= $1 })
    }

    func testValueAndSteps() {
        let u = (0...96).map { Double($0) * 10 }
        XCTAssertEqual(StepsThroughDay.value(u, at: 0.5), 480)
        XCTAssertEqual(StepsThroughDay.value(u, at: 0.5 + 1.0 / 192), 485, accuracy: 0.0001)
        XCTAssertEqual(StepsThroughDay.value(u, at: 2), 960)
        XCTAssertEqual(StepsThroughDay.steps(1001, ticksPerStep: 2), 501)
        XCTAssertEqual(StepsThroughDay.steps(100, ticksPerStep: 0.1), 200)        // the same floor of 0.5 as the engine
    }

    /// 28 days at the strap's one sample a second: what the app works out when nothing is cached yet.
    func testTwentyEightDaysAtOneASecondIsQuick() {
        let c = cal(), first = day("2026-11-01", c)
        let days = (0..<28).map { i -> ([Int], [StepSample]) in
            let m = StepsThroughDay.marks(day: first.addingTimeInterval(Double(i) * 86_400), calendar: c)
            var n = i * 31, g = UInt64(i + 7)
            return (m, (m[0]..<m[96]).map { t in
                g = g &* 6364136223846793005 &+ 1442695040888963407
                let on = (t - m[0]) / 3600 >= 7 && (g >> 33) % 2 == 0
                if on { n = (n + 2) & 0xFFFF }
                return StepSample(ts: t, counter: n, activityClass: on ? 1 : 0)
            })
        }
        let t0 = Date()
        let curves = days.compactMap { StepsThroughDay.curve($0.1, marks: $0.0) }
        let u = StepsThroughDay.usual(curves)
        let took = Date().timeIntervalSince(t0)
        print("StepsThroughDay: 28 days, \(days.map(\.1.count).reduce(0, +)) samples, \(Int(took * 1000)) ms")
        XCTAssertEqual(curves.count, 28); XCTAssertNotNil(u)
        XCTAssertLessThan(took, 10)
    }
}
