import Foundation

/// Noop+: the strain that suits a day, from what the person is used to and how recovered they are.
///
/// One band per recovery level for everyone (67 to 86 when recovered, more than a half marathon at the top) asked a beginner for their hardest day ever
/// and asked little of someone who trains daily. Instead, the person's own days of the last four weeks, from
/// easiest to hardest, set the band, and recovery says which part of it suits today:
/// - recovered (67 and up): from their middle day to their harder days, the 50th to the 85th percentile;
/// - steady (34 to 66): an ordinary day, the 25th to the 60th;
/// - run down (under 34): an easy day, the 10th to the 30th, and the plan says to stay under the top.
///
/// The last week against the last six (the acute to chronic load ratio, in strain points) is a brake, not a
/// promise: above 1.3 the body has had little time to adapt, so a recovered day gets the steady band. That cut-off
/// describes load rising faster than usual; whether it predicts injuries is disputed (Impellizzeri 2020), so it
/// only holds the target back.
///
/// **First weeks.** With fewer than 21 days the band is a blend of the person's own and the old shared one, by the
/// share of 21 days there are: from 7 days on the own days count, fully from 21. Before 7 days it's the shared one.
/// The band is at least 6 wide, so a very regular person still gets a range.
public enum StrainTarget {
    public static let windowDays = 28, startDays = 7, fullDays = 21
    public static let brake = 1.3
    public static let narrowest = 6.0

    public enum Level: Equatable, Sendable { case recovered, steady, runDown }
    public static func level(_ recovery: Int) -> Level { recovery >= 67 ? .recovered : recovery >= 34 ? .steady : .runDown }

    /// The shared bands, for the first days. On this scale 20 minutes in zone 2 are 42, half an hour in zone 3 is 51 and
    /// an hour of it 59, so a recovered day asks for what an active person's workout is and not for a race.
    public static func shared(_ l: Level) -> ClosedRange<Double> {
        switch l { case .recovered: 42...60; case .steady: 28...46; case .runDown: 10...28 }
    }
    public static func quantiles(_ l: Level) -> (Double, Double) {
        switch l { case .recovered: (0.50, 0.85); case .steady: (0.25, 0.60); case .runDown: (0.10, 0.30) }
    }

    public struct Target: Equatable, Sendable {
        public let range: ClosedRange<Int>
        /// The recovery level the band is for, after the brake.
        public let level: Level
        public let braked: Bool
        /// Days of the last four weeks with a strain.
        public let days: Int
        /// How much the own days count, 0 to 1.
        public let weight: Double
        /// The band from the own days alone, nil before 7 days.
        public let own: ClosedRange<Double>?
        public let ratio: Double?
    }

    /// - Parameters:
    ///   - recent: the strain of each finished day of the last four weeks (today left out).
    ///   - ratio: the last 7 days against the last 42, in strain points; nil when unknown.
    public static func make(recovery: Int, recent: [Double], ratio: Double?) -> Target {
        let asked = level(recovery)
        let braked = asked == .recovered && (ratio ?? 0) > brake
        let l = braked ? Level.steady : asked
        let days = Array(recent.prefix(windowDays))
        let w = days.count < startDays ? 0 : min(1, Double(days.count) / Double(fullDays))
        let own: ClosedRange<Double>? = days.count < startDays ? nil : {
            let (a, b) = quantiles(l)
            return quantile(days, a)...quantile(days, b)
        }()
        let s = shared(l)
        var lo = (1 - w) * s.lowerBound + w * (own?.lowerBound ?? s.lowerBound)
        var hi = (1 - w) * s.upperBound + w * (own?.upperBound ?? s.upperBound)
        if hi - lo < narrowest { let m = (lo + hi) / 2; lo = m - narrowest / 2; hi = m + narrowest / 2 }
        lo = max(0, lo); hi = min(100, max(hi, lo + 1))
        return Target(range: Int(lo.rounded())...Int(hi.rounded()), level: l, braked: braked, days: days.count, weight: w, own: own, ratio: ratio)
    }

    static func quantile(_ v: [Double], _ q: Double) -> Double {
        let s = v.sorted(), p = q * Double(s.count - 1), lo = Int(p), hi = min(lo + 1, s.count - 1)
        return s[lo] + (p - Double(lo)) * (s[hi] - s[lo])
    }
}
