import Foundation

// CycleDays.swift: every logged cycle as days, for drawing: how long it was, which days were the period
// (from a logged end, or the usual length while none is logged), and the day the nights turned warmer.

public struct CycleDays: Equatable, Sendable {
    /// Its first day, as a day number.
    public let start: Int
    /// Days until the next start. nil for the one going on now.
    public let length: Int?
    /// Days of bleeding, and whether that's from a logged end or the usual length.
    public let period: Int, known: Bool
    /// Cycle day the nights turned warmer, once they clearly did.
    public let rise: Int?
    /// The gap to the next start is too long for one cycle, so a start is likely missing.
    public var gap: Bool { length.map { !CycleForecast.possible.contains($0) } ?? false }

    public static let usualPeriod = 5, longestPeriod = 14

    /// The end logged for the period that began on `start`: within two weeks, and before the next start.
    public static func end(of start: Int, next: Int?, ends: [Int]) -> Int? {
        ends.filter { $0 >= start && $0 - start < longestPeriod && $0 < (next ?? .max) }.max()
    }
    /// How many days a period usually lasts, from the ends logged. Five while none are.
    public static func usualPeriod(starts: [Int], ends: [Int]) -> Int {
        let s = Array(Set(starts)).sorted()
        let d = s.indices.compactMap { i in end(of: s[i], next: i + 1 < s.count ? s[i + 1] : nil, ends: ends).map { Double($0 - s[i] + 1) } }
        return Usual.range(d, least: 1).map { Int($0.mid.rounded()) } ?? usualPeriod
    }

    /// Every cycle up to `today`, newest first.
    public static func history(starts: [Int], ends: [Int], today: Int, temperature: [Int: Double] = [:]) -> [CycleDays] {
        let s = Array(Set(starts.filter { $0 <= today })).sorted(), usual = usualPeriod(starts: s, ends: ends)
        return s.indices.reversed().map { i in
            let next = i + 1 < s.count ? s[i + 1] : nil, e = end(of: s[i], next: next, ends: ends), last = (next ?? today + 1) - 1
            let rise = (next.map { CycleForecast.possible.contains($0 - s[i]) } ?? true) ? CycleForecast.rise(temperature, from: s[i], to: last).map { $0 - s[i] + 1 } : nil
            return CycleDays(start: s[i], length: next.map { $0 - s[i] }, period: e.map { $0 - s[i] + 1 } ?? min(usual, last - s[i] + 1), known: e != nil, rise: rise)
        }
    }

    /// What part of the cycle a day is in, as far as it's known: "Period", "First half", "Second half", or nil.
    /// The first half is only named once there are nights enough that a rise would have shown.
    public func stage(_ day: Int, nights: Int) -> String? {
        if day <= period { return "Period" }
        if let r = rise, day >= r { return "Second half" }
        return nights >= 5 ? "First half" : nil
    }

    /// "Regular" by the usual rule: the cycles counted differ by seven days or less. Needs three.
    public static func regular(_ lengths: [Int]) -> Bool {
        let l = lengths.filter { CycleForecast.possible.contains($0) }.suffix(6)
        return l.count >= 3 && l.max()! - l.min()! <= 7
    }
}
