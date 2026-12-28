import WhoopProtocol
import XCTest
@testable import StrandAnalytics

/// Noop+: what may count as the night when the day has little else. All times are made up, UTC.
final class NapOnlyDayTests: XCTestCase {
    private let day = 1_781_481_600                     // 2026-06-15, 00:00
    private func h(_ x: Double) -> Int { day + Int(x * 3600) }
    private func group(_ s: [(Double, Double)], habit: Double? = nil) -> [Int]? {
        SleepStageTotals.mainNightGroupIndices(s.map { .init(start: h($0.0), end: h($0.1)) }, offsetSec: 0,
                                               habitualMidsleepSec: habit.map { Int($0 * 3600) })
    }
    private func byStages(_ s: [(Double, Double)], habit: Double? = nil) -> [Int]? {
        SleepStageTotals.mainNightGroupIndicesByStages(
            s.map { (startTs: h($0.0), stagesJSON: "{\"awake\":0,\"light\":\(($0.1 - $0.0) * 60),\"deep\":0,\"rem\":0}") },
            onsetByStart: [:], offsetSec: 0, habitualMidsleepSec: habit.map { Int($0 * 3600) })
    }

    func testBothSelectorsAgree() {
        let cases: [(sleeps: [(Double, Double)], habit: Double?, night: [Int]?)] = [
            ([(20, 22.25)], nil, nil),                   // the cinema
            ([(20, 22.25)], 4, nil),
            ([(13, 13.5), (20, 22)], nil, nil),          // two naps and nothing else
            ([(1, 3)], nil, [0]),                        // a short night stays the night
            ([(5.5, 7)], nil, [0]),                      // and a very late one
            ([(-1.5, 0.2)], nil, [0]),                   // a night only just begun
            ([(10, 14)], nil, [0]),                      // four hours by day, after a night shift
            ([(11, 13)], 12, [0]),                       // two hours, for someone who always sleeps by day
            ([(2, 3), (20, 22.9)], nil, [0]),            // an hour at night comes before a longer evening
            ([(-1, 6), (20, 22.5)], nil, [0]),
            ([(20, 21.5), (22, 23.8)], nil, [0, 1]),     // together over three hours: a night begun early
        ]
        for c in cases {
            XCTAssertEqual(group(c.sleeps, habit: c.habit), c.night, "\(c.sleeps)")
            XCTAssertEqual(byStages(c.sleeps, habit: c.habit), c.night, "by stages \(c.sleeps)")
        }
    }

    func testThreeHoursAndFiveHoursAreTheEdges() {
        // The cold start's middle is 3:30, so five hours from it is 22:30 and 8:30.
        XCTAssertEqual(group([(12, 15)]), [0])
        XCTAssertNil(group([(12, 14.99)]))
        XCTAssertEqual(group([(21.6, 23.5)]), [0])
        XCTAssertNil(group([(21.4, 23.5)]))
    }

    func testAnEveningAloneGivesNoScoreButStaysANap() {
        let a = h(20), b = h(22.25)
        let hr = (a..<b).map { HRSample(ts: $0, bpm: 62) }
        let rr = stride(from: a, to: b, by: 2).map { RRInterval(ts: $0, rrMs: $0 % 4 == 0 ? 965 : 955) }
        let sleep = SleepSession(start: a, end: b, efficiency: 1, stages: [StageSegment(start: a, end: b, stage: "light")],
                                 restingHR: 60, avgHRV: 20)
        let base = AnalyticsEngine.ProfileBaselines(
            hrv: Baselines.foldHistory(Array(repeating: 40.0, count: 14), cfg: Baselines.hrvCfg),
            restingHR: Baselines.foldHistory(Array(repeating: 50.0, count: 14), cfg: Baselines.restingHRCfg))
        func run(_ s: [SleepSession]) -> AnalyticsEngine.DayResult {
            AnalyticsEngine.analyzeDay(day: "2026-06-15", hr: hr, rr: rr, gravity: [], profile: UserProfile(age: 30),
                                       baselines: base, providedSleep: s)
        }
        let r = run([sleep])
        XCTAssertEqual(r.sleepSessions.count, 1)
        XCTAssertEqual(r.cachedSleep.count, 1)
        XCTAssertNil(r.recovery); XCTAssertNil(r.daily.recovery)
        XCTAssertNil(r.daily.totalSleepMin); XCTAssertNil(r.daily.efficiency)
        XCTAssertNil(r.daily.avgHrv); XCTAssertNil(r.daily.restingHr); XCTAssertNil(r.daily.respRateBpm)

        // With a real night on the day, the night's numbers stand and the evening is beside it.
        let night = SleepSession(start: h(-1), end: h(6), efficiency: 1, stages: [StageSegment(start: h(-1), end: h(6), stage: "light")],
                                 restingHR: 50, avgHRV: 40)
        let both = run([sleep, night])
        XCTAssertEqual(both.sleepSessions.count, 2)
        XCTAssertEqual(both.daily.totalSleepMin ?? 0, 420, accuracy: 0.5)
        XCTAssertEqual(both.daily.restingHr, 50)
        XCTAssertNotNil(both.recovery)
    }
}
