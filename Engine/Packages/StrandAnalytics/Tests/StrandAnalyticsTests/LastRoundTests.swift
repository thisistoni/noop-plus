import XCTest
@testable import StrandAnalytics

final class AwakeRestingTests: XCTestCase {
    private func b(_ i: Int, _ bpm: Double, spread: Double = 4) -> AwakeResting.Bucket {
        .init(ts: i * 300, bpm: bpm, low: bpm - spread / 2, high: bpm + spread / 2)
    }

    func testQuietWakingFloorLeavesOutSleepWorkoutsAndUnsteadyStretches() {
        // 00:00-07:00 asleep at 50, then a day at 64 to 80, a workout at 150 with an hour after it, and walking (wide spread).
        var x: [AwakeResting.Bucket] = (0..<84).map { b($0, 50) }
        x += (84..<200).map { b($0, 64 + Double($0 % 17)) }
        x += (200..<212).map { b($0, 150) } + (212..<224).map { b($0, 58) }
        x += (224..<240).map { b($0, 55, spread: 30) }
        let v = AwakeResting.day(x, asleep: [(0, 84 * 300)], workouts: [(200 * 300, 212 * 300)])!
        XCTAssertEqual(v, 65, accuracy: 1, "the low end of the quiet waking day, not the night's 50 or the 58 after the workout")
    }

    func testTooLittleQuietIsNothing() {
        XCTAssertNil(AwakeResting.day((0..<11).map { b($0, 62) }, asleep: [], workouts: []))
    }

    func testMeasuredWinsThenOwnGapThenTypicalGap() {
        let m = AwakeResting.resolve(awake: [62, 64, nil, 63], asleep: [50, 51, 49, 52])!
        XCTAssertEqual(m.source, .measured); XCTAssertEqual(m.bpm, 63)
        let own = AwakeResting.resolve(awake: [nil, nil, nil, nil, nil, nil, nil, 61, 62, 60], asleep: [50, 51, 49, 50, 50, 50, 50, 50, 50, 50])!
        XCTAssertEqual(own.source, .ownGap); XCTAssertEqual(own.bpm, 61, accuracy: 0.01)
        let typical = AwakeResting.resolve(awake: [nil, nil, nil, nil], asleep: [48, 50, 49, 52])!
        XCTAssertEqual(typical.source, .typicalGap); XCTAssertEqual(typical.bpm, 49.5 + 8, accuracy: 0.01)
        XCTAssertNil(AwakeResting.resolve(awake: [nil, nil], asleep: [50, 50]))
    }

    func testFitnessAgeGetsOlderWithTheAwakeValue() {
        let asleep = FitnessAgeEngine.fitnessAge(age: 40, sex: "male", restingHR: 48, paIndex: 5)
        let awake = FitnessAgeEngine.fitnessAge(age: 40, sex: "male", restingHR: 56, paIndex: 5)
        XCTAssertEqual(awake - asleep, 8 * 0.155 / 0.296, accuracy: 0.01)
    }
}

final class StrainTargetTests: XCTestCase {
    func testFirstDaysUseTheSharedBand() {
        let t = StrainTarget.make(recovery: 80, recent: [40, 50, 45], ratio: nil)
        XCTAssertEqual(t.range, 67...86); XCTAssertEqual(t.weight, 0)
    }

    func testOwnDaysSetTheBand() {
        let easy = (0..<28).map { 30 + Double($0 % 10) }          // someone whose days run 30 to 39
        let t = StrainTarget.make(recovery: 80, recent: easy, ratio: 1.0)
        XCTAssertEqual(t.weight, 1)
        XCTAssertLessThanOrEqual(t.range.upperBound, 40, "not the shared 67 to 86")
        XCTAssertGreaterThanOrEqual(t.range.lowerBound, 33)
        let hard = (0..<28).map { 70 + Double($0 % 10) }
        XCTAssertGreaterThan(StrainTarget.make(recovery: 80, recent: hard, ratio: 1.0).range.lowerBound, 72)
    }

    func testRunDownIsTheEasyEndAndTheBrakeHoldsARecoveredDayBack() {
        let d = (0..<28).map { 40 + Double($0) }
        let down = StrainTarget.make(recovery: 20, recent: d, ratio: 1.0), up = StrainTarget.make(recovery: 80, recent: d, ratio: 1.0)
        XCTAssertLessThan(down.range.upperBound, up.range.lowerBound)
        let braked = StrainTarget.make(recovery: 80, recent: d, ratio: 1.5)
        XCTAssertTrue(braked.braked); XCTAssertEqual(braked.range, StrainTarget.make(recovery: 50, recent: d, ratio: 1.0).range)
    }

    func testBlendInTheFirstWeeksAndAtLeastSixWide() {
        let same = Array(repeating: 50.0, count: 14)
        let t = StrainTarget.make(recovery: 50, recent: same, ratio: nil)
        XCTAssertEqual(t.weight, 14.0 / 21, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(t.range.upperBound - t.range.lowerBound, 6)
    }
}

final class LogEffectsTests: XCTestCase {
    private func days(_ n: Int) -> [String] { (0..<n).map { String(format: "d%03d", $0) } }

    func testManyTestsOfNoiseShowNothing() {
        // Deterministic noise: 20 things, none with any effect.
        var seed: UInt64 = 7
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        let d = days(120)
        let values = Dictionary(uniqueKeysWithValues: d.map { ($0, 60 + 15 * (next() - 0.5)) })
        let tests = (0..<20).map { k -> LogEffects.Test in
            let with = Set(d.filter { _ in next() < 0.25 })
            return .init(tag: "t\(k)", outcome: "Recovery", with: with, without: Set(d).subtracting(with), values: values)
        }
        let r = LogEffects.run(tests)
        XCTAssertEqual(r.count, 20)
        XCTAssertLessThanOrEqual(r.filter(\.shown).count, 1, "corrected for 20 tests, noise rarely shows")
        XCTAssertTrue(r.allSatisfy { $0.q >= $0.p - 1e-12 }, "\(r.map { ($0.p, $0.q) })")
    }

    func testARealEffectShowsWithItsDays() {
        let d = days(60)
        let with = Set(d.enumerated().filter { $0.offset % 3 == 0 }.map(\.element))
        let values = Dictionary(uniqueKeysWithValues: d.enumerated().map { i, k in (k, (with.contains(k) ? 50 : 62) + Double(i % 5)) })
        let r = LogEffects.run([.init(tag: "Alcohol", outcome: "Recovery", with: with, without: Set(d).subtracting(with), values: values)])[0]
        XCTAssertTrue(r.shown); XCTAssertEqual(r.delta, -12, accuracy: 1); XCTAssertEqual(r.nWith, 20)
    }

    func testLikeWithLikeRemovesAWeekendConfound() {
        // Recovery is 10 higher at weekends for everyone, and the thing is only logged at weekends: no effect of its own.
        let d = days(84)
        let weekend = Dictionary(uniqueKeysWithValues: d.enumerated().map { ($1, $0 % 7 >= 5) })
        let with = Set(d.enumerated().filter { $0.offset % 7 == 5 }.map(\.element))
        let values = Dictionary(uniqueKeysWithValues: d.enumerated().map { i, k in (k, (weekend[k]! ? 70.0 : 60.0) + Double((i * 7) % 5)) })
        let strain = Dictionary(uniqueKeysWithValues: d.enumerated().map { ($1, Double(($0 * 13) % 9)) })
        let g = LogEffects.groups(previousStrain: strain, weekend: weekend)
        let plain = LogEffects.run([.init(tag: "x", outcome: "Recovery", with: with, without: Set(d).subtracting(with), values: values)])[0]
        let matched = LogEffects.run([.init(tag: "x", outcome: "Recovery", with: with, without: Set(d).subtracting(with), values: values, group: g)])[0]
        XCTAssertGreaterThan(plain.delta, 7, "the plain difference is mostly the weekend")
        XCTAssertTrue(matched.matched); XCTAssertLessThan(abs(matched.delta), 3); XCTAssertFalse(matched.shown)
    }

    func testTDistribution() {
        XCTAssertEqual(LogEffects.twoSidedP(t: 2.0, df: 10), 0.0734, accuracy: 0.001)
        XCTAssertEqual(LogEffects.twoSidedP(t: 1.96, df: 10_000), 0.05, accuracy: 0.001)
    }
}

final class SpellsAndDebtTests: XCTestCase {
    func testIllDaysAreDroppedFromTheNormal() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Vienna")!
        let start = c.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!.timeIntervalSince1970
        let end = c.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 20))!.timeIntervalSince1970
        let ill = Spells.days([Spell(start: start, end: end)], calendar: c)
        XCTAssertEqual(ill, ["2026-12-10", "2026-12-11", "2026-12-12"])
        let rows = ["2026-12-09", "2026-12-11", "2026-12-13"].map { DailyMetricFixture.row($0) }
        XCTAssertEqual(Spells.dropIll(rows, ill: ill).map(\.day), ["2026-12-09", "2026-12-13"])
    }

    func testShiftWake() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let s = Spell(start: 1_000_000, end: nil)
        XCTAssertEqual(Spells.shiftWake(sleepEnds: [], spells: [s], calendar: c), 15 * 60)
        let end = 1_000_000 + 2 * 86_400 + 3600 * 3      // a sleep that ended during the shift stretch
        let comps = c.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(end)))
        XCTAssertEqual(Spells.shiftWake(sleepEnds: [end, 500], spells: [s], calendar: c), ((comps.hour! * 60 + comps.minute!) / 5) * 5)
    }

    func testDebtStopsAtOneNightsNeed() {
        var d = 0.0
        for _ in 0..<10 { d = SleepBook.debt(after: d, need: 480, slept: 0) }
        XCTAssertEqual(d, 480)
        XCTAssertEqual(SleepBook.debt(after: 480, need: 480, slept: 480), 480 * SleepBook.keep, accuracy: 0.01, "and it fades from there")
    }
}

import WhoopStore
enum DailyMetricFixture {
    static func row(_ day: String) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 420, efficiency: 0.9, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil,
                    restingHr: 50, avgHrv: 70, recovery: nil, strain: nil, exerciseCount: nil)
    }
}
