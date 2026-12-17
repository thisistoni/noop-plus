import Foundation

/// Noop+: what a logged thing does to stress in the hours after it, for the log page.
///
/// - **The window.** The four hours from the first time it was logged that day, in half hours from midnight. Only half
///   hours awake and with a stress level count: sleep, naps and workouts have none. At least four of the eight are needed.
/// - **Against.** The same clock hours on days without it since it was first logged, in the same group (weekday or
///   weekend, and the strain third of the day before, `LogEffects.groups`), once there are two such days; otherwise all
///   days without it. Each day with it gives one change: its window minus the middle of the others' (the mean).
/// - **Chance.** Days with it against days without, like two groups: the error of the average without counts as much as
///   the error of the changes (`against`), with Student's t for the few days there may be on either side.
/// - **Worth.** A fifth of how much the window differs from day to day on days without it (0.2 × spread), as for mornings.
/// The changes go into `LogEffects.run` with everything else, so they're tested together.
public enum LogStress {
    public static let hours = 4, least = 4

    /// The mean level of the half hours from `slot` with one, or nil with fewer than `least`. A window ends at midnight.
    public static func window(_ day: [Double?], from slot: Int) -> Double? {
        guard slot >= 0, slot < day.count else { return nil }
        let v = day[slot..<min(day.count, slot + hours * 2)].compactMap { $0 }
        return v.count >= least ? v.reduce(0, +) / Double(v.count) : nil
    }

    /// The half hour of the day `t` falls in, from midnight.
    public static func slot(_ t: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: t)
        return (c.hour ?? 0) * 2 + (c.minute ?? 0) / 30
    }

    /// One change per day with the thing. `at`: those days, each with the half hour it was first logged. `days`: the
    /// stress levels of every day that can be used, 48 half hours each. Nothing below `LogEffects.minDays` changes.
    public static func changes(tag: String, at: [String: Int], days: [String: [Double?]], without: Set<String>, group: [String: String]) -> LogEffects.Changes? {
        var values: [Double] = [], used = Set<String>(), spread: [Double] = [], matched = 0, kinds = Set<String>()
        // How much each day without it weighs in the average of the days without, and how much those differ.
        var weight: [String: Double] = [:], ss = 0.0, df = 0
        let free = without.sorted()
        for (d, s) in at.sorted(by: { $0.key < $1.key }) {
            guard let mine = days[d].flatMap({ window($0, from: s) }) else { continue }
            let others = free.compactMap { o in days[o].flatMap { window($0, from: s) }.map { (o, $0) } }
            let same = others.filter { group[$0.0] != nil && group[$0.0] == group[d] }
            let pick = same.count >= 2 ? same : others
            guard pick.count >= 2 else { continue }
            if same.count >= 2 { matched += 1 }
            let m = pick.map(\.1).reduce(0, +) / Double(pick.count)
            values.append(mine - m)
            for (o, _) in pick { weight[o, default: 0] += 1 / Double(pick.count) }
            ss += pick.map { ($0.1 - m) * ($0.1 - m) }.reduce(0, +) / Double(pick.count - 1); df += 1
            kinds.insert(same.count >= 2 ? group[d] ?? "" : "")
            used.formUnion(pick.map(\.0)); spread += pick.map(\.1)
        }
        guard values.count >= LogEffects.minDays else { return nil }
        let m = spread.reduce(0, +) / Double(spread.count)
        let sd = spread.count > 1 ? (spread.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(spread.count - 1)).squareRoot() : 0
        // The days without are a sample too: their average has its own error. Days used for several days with it count
        // as fully alike there, which can only make it larger.
        let n = Double(values.count), share = weight.values.map { ($0 / n) * ($0 / n) }.reduce(0, +)
        return .init(tag: tag, outcome: "Stress", values: values, worth: LogEffects.worthSpreads * sd, nWithout: used.count,
                     matched: Double(matched) >= LogEffects.matchShare * Double(values.count),
                     against: (ss / Double(max(1, df))) * share, againstDf: Double(max(1, used.count - kinds.count)))
    }

    // MARK: Kept

    /// A day's levels as 48 characters, so many days fit in a small place: "." for none, otherwise tenths from "0" (0.0) to "U" (3.0).
    public static func encode(_ day: [Double?]) -> String {
        String(day.map { v in v.map { digits[min(30, max(0, Int(($0 * 10).rounded())))] } ?? "." })
    }
    public static func decode(_ s: String) -> [Double?] {
        s.map { c in digits.firstIndex(of: c).map { Double($0) / 10 } }
    }
    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTU")
}
