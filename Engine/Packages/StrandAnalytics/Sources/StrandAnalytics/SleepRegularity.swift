import Foundation

// SleepRegularity.swift — Noop+: how regular the hours of sleep are, from bed and wake times.
//
// The Sleep Regularity Index (Phillips et al. 2017): the chance of being in the same state, asleep or
// awake, at any two moments 24 hours apart, scaled so 100 is the same hours every day and 0 is chance.
// Worked out here from each night's bedtime and wake-up alone: a night is asleep from going to sleep to
// waking up, the rest of the day awake. Because it compares clock positions a day apart in absolute time,
// a night that starts after midnight or in the morning counts like any other, and a night across
// midnight needs no special case. It replaces 1 minus the variation in night length, which called a
// 7-hour night at 22:00 and one at 04:00 perfectly regular. Regularity is a habit over nights, so it is
// part of the sleep score but not of recovery, which reads how restorative last night was.
//
// Pure and side-effect-free.
public enum SleepRegularity {

    /// Nights it looks at, the newest included: a week, as in most uses of the index.
    public static let windowNights = 7
    /// Pairs of nights a day apart it needs before it says anything.
    public static let minPairs = 3

    /// The index, −100...100, from main nights as unix seconds (any order); nil under `minPairs` pairs.
    /// Only the newest `windowNights` count. Two nights are a pair when they started 16 to 32 hours apart,
    /// so a missing night leaves a gap rather than comparing two days that aren't next to each other.
    public static func index(_ nights: [(start: Int, end: Int)]) -> Double? {
        let n = nights.filter { $0.end > $0.start }.sorted { $0.start < $1.start }.suffix(windowNights)
        var agree: [Double] = []
        for (a, b) in zip(n, n.dropFirst()) {
            let gap = b.start - a.start
            guard gap >= 16 * 3600, gap <= 32 * 3600 else { continue }
            // The second night moved back a day: the time asleep in only one of the two is time the two
            // days disagree.
            let bs = b.start - 86_400, be = b.end - 86_400
            let overlap = max(0, min(a.end, be) - max(a.start, bs))
            let differ = (a.end - a.start) + (be - bs) - 2 * overlap
            agree.append(1 - min(1, Double(differ) / 86_400))
        }
        guard agree.count >= minPairs else { return nil }
        return 200 * agree.reduce(0, +) / Double(agree.count) - 100
    }

    /// The index as the sleep score's 0...1 regularity part: index ÷ 100, nothing below 0.
    public static func consistency(_ nights: [(start: Int, end: Int)]) -> Double? {
        index(nights).map { max(0, $0) / 100 }
    }
}
