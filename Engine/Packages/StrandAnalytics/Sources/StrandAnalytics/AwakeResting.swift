import Foundation

/// Noop+: resting heart rate while awake, for fitness age.
///
/// The fitness age formula (Nes et al. 2011, the HUNT fitness study) was fitted on resting heart rate measured
/// awake, sitting quietly. The strap's resting heart rate is the lowest five minutes asleep, which runs several
/// beats lower, and each beat makes the result about half a year younger (0.155 ÷ 0.296 for men), so the sleeping
/// value made people too young.
///
/// **Measured.** Each day, the five-minute stretches awake that are quiet: outside sleep and naps, not during a
/// workout or in the hour after it, with the heart rate steady (highest minus lowest within the five minutes at
/// most 12 bpm, which walking or getting up breaks). Their low end, the 10th percentile, is that day's awake
/// resting heart rate: like a seated reading, it's the calm floor of the waking day rather than its single
/// lowest moment. It needs an hour of such stretches (12) in a day. Fitness age uses the middle of the last
/// seven such days, and needs three.
///
/// **Too few quiet hours.** Then the lowest heart rate asleep plus the gap between the two: the person's own gap
/// (the middle of awake minus asleep over days that have both, from three such days), or else 8 bpm, a middle
/// value for the gap between the night's lowest heart rate and a resting heart rate taken awake.
public enum AwakeResting {
    public static let steadyBpm = 12.0
    public static let afterWorkoutSec = 3600
    public static let minWindows = 12
    public static let quantile = 0.1
    public static let week = 7, minDays = 3, minGapDays = 3
    public static let typicalGap = 8.0

    public struct Bucket: Sendable {
        public let ts: Int, bpm: Double, low: Double, high: Double
        public init(ts: Int, bpm: Double, low: Double, high: Double) { self.ts = ts; self.bpm = bpm; self.low = low; self.high = high }
    }

    /// One day's awake resting heart rate from its five-minute buckets, or nil with less than an hour of quiet.
    public static func day(_ buckets: [Bucket], asleep: [(Int, Int)], workouts: [(Int, Int)], bucketSec: Int = 300) -> Double? {
        let quiet = buckets.filter { b in
            let a = b.ts, e = b.ts + bucketSec
            if b.high - b.low > steadyBpm || b.bpm <= 0 { return false }
            if asleep.contains(where: { $0.0 < e && $0.1 > a }) { return false }
            if workouts.contains(where: { $0.0 < e && $0.1 + afterWorkoutSec > a }) { return false }
            return true
        }.map(\.bpm).sorted()
        guard quiet.count >= minWindows else { return nil }
        let p = quantile * Double(quiet.count - 1), lo = Int(p), hi = min(lo + 1, quiet.count - 1)
        return quiet[lo] + (p - Double(lo)) * (quiet[hi] - quiet[lo])
    }

    public enum Source: Equatable, Sendable { case measured, ownGap, typicalGap }

    public struct Result: Equatable, Sendable {
        public let bpm: Double
        public let source: Source
        /// Days it was measured on, in the last week.
        public let days: Int
        /// The lowest asleep, its middle over the week, and the gap added to it (for the two gap cases).
        public let asleep: Double?
        public let gap: Double?
    }

    /// - Parameters:
    ///   - awake: each day's awake value, newest first, the last week first and older ones after (for the gap).
    ///   - asleep: the same days' lowest heart rate asleep.
    public static func resolve(awake: [Double?], asleep: [Double?]) -> Result? {
        let n = min(awake.count, asleep.count)
        let lastWeek = (0..<min(week, n)).compactMap { awake[$0] }
        if lastWeek.count >= minDays { return Result(bpm: median(lastWeek), source: .measured, days: lastWeek.count, asleep: nil, gap: nil) }
        let sleeping = (0..<min(week, n)).compactMap { asleep[$0] }
        guard sleeping.count >= minDays else { return nil }
        let gaps = (0..<n).compactMap { i -> Double? in
            guard let a = awake[i], let s = asleep[i] else { return nil }
            return a - s
        }
        let s = median(sleeping)
        if gaps.count >= minGapDays {
            let g = max(0, median(gaps))
            return Result(bpm: s + g, source: .ownGap, days: lastWeek.count, asleep: s, gap: g)
        }
        return Result(bpm: s + typicalGap, source: .typicalGap, days: lastWeek.count, asleep: s, gap: typicalGap)
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}
