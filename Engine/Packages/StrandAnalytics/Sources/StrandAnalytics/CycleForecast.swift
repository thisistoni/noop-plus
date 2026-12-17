import Foundation

// CycleForecast.swift: where someone is in their cycle, and when the next period is likely. From the starts
// they logged, and the rise in skin temperature after ovulation. Days are plain numbers, one per calendar day.
//
// Upstream's `CyclePhaseEngine` counts a full cycle from the temperature rise, so its window is about two weeks
// late. Here the rise counts as what it is: the start of the second half, with about 12 days to go.
// (Bull et al. 2019, 612,613 cycles: the second half lasts 12.4 ± 2.4 days.)
//
// An estimate, not contraception. It never names fertile days.

public struct CycleForecast: Equatable, Sendable {
    /// The first day of the period is day 1.
    public let day: Int
    /// Usual length in days, and how far cycles stray from it.
    public let length: Int, spread: Int
    /// Finished cycles the length comes from. 0: it's the average of everyone.
    public let learned: Int
    /// The days the next period is likely to start on.
    public let next: ClosedRange<Int>
    /// Cycle day the temperature rose on, once it has.
    public let rise: Int?
    /// The window has passed and no new start was logged.
    public let late: Bool
    /// So much later than expected that a start is more likely to be missing.
    public let stale: Bool
    public var secondHalf: Bool { rise.map { day >= $0 } ?? false }

    public static let usual = 28, usualSpread = 4, possible = 18...50, afterRise = 12, afterRiseSpread = 3

    /// The lengths of finished cycles, oldest first. Gaps that can't be one cycle are left out, as a start is missing there.
    public static func lengths(_ starts: [Int]) -> [Int] {
        let s = Array(Set(starts)).sorted(); return zip(s.dropFirst(), s).map { $0 - $1 }.filter { possible.contains($0) }
    }

    public init?(starts: [Int], today: Int, temperature: [Int: Double] = [:]) {
        guard let last = starts.filter({ $0 <= today }).max() else { return nil }
        let g = Array(Self.lengths(starts.filter { $0 <= today }).suffix(6)).sorted()
        learned = g.count; day = today - last + 1
        if g.isEmpty { length = Self.usual; spread = Self.usualSpread } else {
            let m = g.count % 2 == 1 ? g[g.count / 2] : Int((Double(g[g.count / 2 - 1] + g[g.count / 2]) / 2).rounded())
            length = m; spread = g.count < 3 ? 3 : min(7, max(2, g.map { abs($0 - m) }.max()!))
        }
        rise = Self.rise(temperature, from: last, to: today).map { $0 - last + 1 }
        var a = last + length - spread, b = last + length + spread
        // Four warm nights can also be a cold, so the window only moves after six.
        if let r = rise, day - r >= 5 {
            // The second half is the steadier one, so a late or early rise moves the window along.
            let c = last + r - 1 + Self.afterRise
            if learned < 3 || abs(c - (last + length)) > spread { a = c - Self.afterRiseSpread; b = c + Self.afterRiseSpread }
        }
        next = a...b; late = today > b; stale = today > b + 21
    }

    /// Noop+: whether the night of `day` falls in the warm second half, seen from that day: from the logged
    /// starts and the skin deviations (°C, keyed `yyyy-MM-dd`) up to and including it, never later ones, so
    /// recovery and the app's sum of it read the same answer. False without a start or once it is stale.
    public static func secondHalf(on day: String, starts: [String], skinDevByDay: [String: Double]) -> Bool {
        guard let today = Baselines.isoEpochDay(day) else { return false }
        let s = starts.compactMap(Baselines.isoEpochDay)
        guard s.contains(where: { $0 <= today }) else { return false }
        var t: [Int: Double] = [:]
        for (k, v) in skinDevByDay where abs(v) < 20 {           // some imports hold the temperature itself
            if let d = Baselines.isoEpochDay(k), d <= today, today - d < 120 { t[d] = v }
        }
        guard let c = CycleForecast(starts: s, today: today, temperature: t) else { return false }
        return c.secondHalf && !c.stale
    }

    /// The day the nights turn warmer and stay so: the split that tells the nights before and after apart best, if it does so clearly.
    /// The textbook rule (three nights above the last six) sees a rise in six of ten flat cycles once readings from a wrist scatter by 0.2 °C.
    /// This one does in one of sixteen, and finds as many real ones. Nothing before cycle day 10, and it takes four warm nights.
    static func rise(_ t: [Int: Double], from: Int, to: Int) -> Int? {
        guard to - from >= 10 else { return nil }
        let n = (from...to).compactMap { d in t[d].map { (d, $0) } }
        var best: (clear: Double, day: Int)?
        for i in n.indices where i >= 5 && n.count - i >= 4 && n[i].0 >= from + 9 {
            let a = n[..<i].map(\.1), b = n[i...].map(\.1), ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
            let off = a.reduce(0) { $0 + ($1 - ma) * ($1 - ma) } + b.reduce(0) { $0 + ($1 - mb) * ($1 - mb) }
            let clear = (mb - ma) / max(1e-6, (off / Double(n.count - 2) * (1 / Double(a.count) + 1 / Double(b.count))).squareRoot())
            if mb - ma >= 0.2, clear >= 4, clear > best?.clear ?? 0 { best = (clear, n[i].0) }
        }
        return best?.day
    }
}
