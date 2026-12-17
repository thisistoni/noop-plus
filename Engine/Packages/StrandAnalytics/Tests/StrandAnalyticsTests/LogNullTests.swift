import XCTest
@testable import StrandAnalytics

/// A thing with no effect at all must show at most about as often as the level says (q ≤ 0.10, tested alone), and a
/// real one of a believable size must still show with enough days. Made-up days from a fixed seed, so it's the same
/// every run.
final class LogNullTests: XCTestCase {
    private struct Mix: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func normal() -> Double {
            let u = Double.random(in: Double.ulpOfOne..<1, using: &self), v = Double.random(in: 0..<1, using: &self)
            return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
        }
    }
    private struct Setup { let days: Int, share: Double, groups: Bool }
    private let setups = [Setup(days: 60, share: 0.8, groups: true), Setup(days: 60, share: 0.8, groups: false),
                          Setup(days: 40, share: 0.75, groups: true), Setup(days: 120, share: 0.85, groups: true),
                          Setup(days: 60, share: 0.5, groups: true), Setup(days: 120, share: 0.5, groups: false),
                          Setup(days: 21, share: 0.67, groups: false), Setup(days: 14, share: 0.5, groups: true),
                          Setup(days: 60, share: 0.2, groups: true)]

    /// Kinds of day: weekend or not, and the strain third, each a little different.
    private func kind(_ g: inout Mix) -> (String, Double) {
        let w = Double.random(in: 0..<1, using: &g) < 2.0 / 7, s = Int.random(in: 0..<3, using: &g)
        return ("\(w ? "w" : "d")\(s)", (w ? -0.15 : 0) + 0.15 * Double(s - 1))
    }

    /// Stress days as the reviewer had them: 0.3 between days, 0.3 between half hours, and a rhythm over the day.
    /// With it, logged between 8:00 and 12:00, and `effect` added to the four hours after.
    private func stress(_ s: Setup, effect: Double, _ g: inout Mix) -> LogEffects.Result? {
        var days: [String: [Double?]] = [:], at: [String: Int] = [:], without = Set<String>(), group: [String: String] = [:]
        for k in 0..<s.days {
            let key = "d\(k)", (gk, ge) = kind(&g), base = 1 + ge + 0.3 * g.normal(), with = Double.random(in: 0..<1, using: &g) < s.share
            let slot = Int.random(in: 16...24, using: &g)
            days[key] = (0..<48).map { i -> Double? in
                guard i >= 14, i < 46 else { return nil }
                return base + 0.3 * sin(2 * .pi * Double(i - 14) / 32) + 0.3 * g.normal() + (with && i >= slot && i < slot + 8 ? effect : 0)
            }
            if with { at[key] = slot } else { without.insert(key) }
            if s.groups { group[key] = gk }
        }
        return LogStress.changes(tag: "x", at: at, days: days, without: without, group: group).flatMap { LogEffects.run([], changes: [$0]).first }
    }

    /// Mornings: a reading with 10 between days, a little different by kind of day.
    private func morning(_ s: Setup, effect: Double, _ g: inout Mix) -> LogEffects.Result? {
        var with = Set<String>(), without = Set<String>(), values: [String: Double] = [:], group: [String: String] = [:]
        for k in 0..<s.days {
            let key = "d\(k)", (gk, ge) = kind(&g), w = Double.random(in: 0..<1, using: &g) < s.share
            values[key] = 60 + 20 * ge + 10 * g.normal() + (w ? effect : 0)
            if w { with.insert(key) } else { without.insert(key) }
            if s.groups { group[key] = gk }
        }
        return LogEffects.run([.init(tag: "x", outcome: "Recovery", with: with, without: without, values: values, group: group)]).first
    }

    /// Heart rate in the hour after against the 20 minutes before: 6 bpm between times.
    private func heart(_ n: Int, effect: Double, _ g: inout Mix) -> LogEffects.Result? {
        LogEffects.run([], changes: [.init(tag: "x", outcome: "Heart rate", values: (0..<n).map { _ in effect + 6 * g.normal() }, worth: 3)]).first
    }

    private func rate(_ seed: UInt64, runs: Int = 1000, _ one: (inout Mix) -> LogEffects.Result?) -> (shown: Double, q: Double) {
        var g = Mix(s: seed), shown = 0, q = 0
        for _ in 0..<runs { if let r = one(&g) { if r.shown { shown += 1 }; if r.q <= LogEffects.fdr { q += 1 } } }
        return (Double(shown) / Double(runs), Double(q) / Double(runs))
    }
    private func row(_ name: String, _ s: Setup, _ r: (shown: Double, q: Double)) -> String {
        "\(name) \(s.days) days, \(Int(s.share * 100)) %, \(s.groups ? "groups" : "none"): shown \(String(format: "%.1f", r.shown * 100)) %, q ≤ 0.10 \(String(format: "%.1f", r.q * 100)) %"
    }

    func testStressWithNoEffectShowsNoMoreThanTheLevelSays() {
        for (i, s) in setups.enumerated() {
            let r = rate(UInt64(100 + i)) { stress(s, effect: 0, &$0) }
            print(row("NULL stress", s, r))
            XCTAssertLessThanOrEqual(r.shown, 0.12, row("stress", s, r)); XCTAssertLessThanOrEqual(r.q, 0.13, row("stress", s, r))
        }
    }

    func testMorningsWithNoEffectShowNoMoreThanTheLevelSays() {
        for (i, s) in setups.enumerated() {
            let r = rate(UInt64(200 + i)) { morning(s, effect: 0, &$0) }
            print(row("NULL mornings", s, r))
            XCTAssertLessThanOrEqual(r.shown, 0.12, row("mornings", s, r)); XCTAssertLessThanOrEqual(r.q, 0.13, row("mornings", s, r))
        }
    }

    func testHeartRateWithNoEffectShowsNoMoreThanTheLevelSays() {
        for (i, n) in [3, 5, 10, 30].enumerated() {
            let r = rate(UInt64(300 + i)) { heart(n, effect: 0, &$0) }
            print("NULL heart rate \(n) times: shown \(String(format: "%.1f", r.shown * 100)) %, q ≤ 0.10 \(String(format: "%.1f", r.q * 100)) %")
            XCTAssertLessThanOrEqual(r.shown, 0.12); XCTAssertLessThanOrEqual(r.q, 0.13)
        }
    }

    func testARealEffectIsStillFound() {
        // 0.3 on the 0-to-3 scale for four hours, about one day-to-day spread. With 12 days without it there are too few
        // to be sure (about 70 % of the time); with 18 or 30 there are enough.
        for s in [Setup(days: 60, share: 0.5, groups: true), Setup(days: 120, share: 0.85, groups: true)] {
            let r = rate(400, runs: 300) { stress(s, effect: 0.3, &$0) }
            print(row("REAL stress +0.3", s, r))
            XCTAssertGreaterThanOrEqual(r.shown, 0.8, row("stress", s, r))
        }
        let m = rate(401, runs: 300) { morning(Setup(days: 90, share: 0.5, groups: true), effect: 7, &$0) }
        print("REAL mornings +7 (0.7 spread), 90 days, 50 %: shown \(m.shown * 100) %")
        XCTAssertGreaterThanOrEqual(m.shown, 0.8)
        let h = rate(402, runs: 300) { heart(20, effect: 6, &$0) }
        print("REAL heart rate +6, 20 times: shown \(h.shown * 100) %")
        XCTAssertGreaterThanOrEqual(h.shown, 0.8)
    }
}
