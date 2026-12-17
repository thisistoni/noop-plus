import Foundation

// Usual.swift: what's usual for someone, from their own earlier days, in the plain shapes the pages show:
// the middle half of earlier values, the difference to the middle one, things that crowd on a time line,
// and time spent at each stress level against the usual for that weekday.

public enum Usual {
    /// The middle half of the values (25th to 75th percentile) and the middle one. Nothing from fewer than `least`.
    public static func range(_ v: [Double], least: Int = 5) -> (low: Double, mid: Double, high: Double)? {
        let s = v.filter(\.isFinite).sorted(); guard s.count >= max(1, least) else { return nil }
        func q(_ p: Double) -> Double { let x = p * Double(s.count - 1), i = Int(x), f = x - Double(i); return i + 1 < s.count ? s[i] + (s[i + 1] - s[i]) * f : s[i] }
        return (q(0.25), q(0.5), q(0.75))
    }

    /// How far `v` is from the middle of the earlier ones. Nothing from fewer than `least` earlier ones.
    public static func against(_ v: Double, _ earlier: [Double], least: Int = 3) -> Double? {
        range(earlier, least: least).map { v - $0.mid }
    }

    /// Places on a time line, grouped where they are closer than `gap` to the one before. Indices into `at`, in time order.
    public static func crowd(_ at: [Double], gap: Double) -> [[Int]] {
        var out: [[Int]] = []
        for i in at.indices.sorted(by: { at[$0] < at[$1] }) {
            if let l = out.last?.last, at[i] - at[l] < gap { out[out.count - 1].append(i) } else { out.append([i]) }
        }
        return out
    }

    // MARK: Stress through the day

    /// One character for each half hour from midnight: "." nothing, "L" low, "M" medium, "H" high, "s" asleep, "w" moving.
    public static func code(_ level: Double?) -> Character { level.map { $0 < 1 ? "L" : $0 < 2 ? "M" : "H" } ?? "." }

    /// Minutes low, medium and high in a day's half hours, up to half hour `slot` (48 is the whole day).
    public static func bands(_ day: String, upTo slot: Int = 48) -> [Int] {
        var m = [0, 0, 0]
        for (i, c) in day.enumerated() where i < slot { if let k = ["L": 0, "M": 1, "H": 2][c] { m[k] += 30 } }
        return m
    }

    /// The usual minutes low, medium and high up to half hour `slot`: the middle of earlier days on the same weekday
    /// once there are three of them, otherwise of all earlier days once there are three. `same` says which it is.
    public static func stress(_ days: [(weekday: Int, day: String)], weekday: Int, upTo slot: Int) -> (bands: [Int], same: Bool)? {
        let seen = days.filter { $0.day.contains { "LMH".contains($0) } }
        let pick = seen.filter { $0.weekday == weekday }, same = pick.count >= 3, use = same ? pick : seen
        guard use.count >= 3 else { return nil }
        let b = use.map { bands($0.day, upTo: slot) }
        return ((0..<3).map { k in Int((range(b.map { Double($0[k]) }, least: 1)!.mid / 5).rounded()) * 5 }, same)
    }
}
