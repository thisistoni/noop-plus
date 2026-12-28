import Foundation

/// Noop+: a score over a stretch of days, and against the stretch of the same length before it.
public struct ScoreTrend: Equatable, Sendable {
    /// Over the days that have a score.
    public let average: Double
    /// The average before, when enough of those days had a score as well.
    public let before: Double?

    /// How many of the days need a score before two stretches are compared: two in five. A week with two nights in it
    /// says little about the week.
    public static let share = 0.4

    /// Both newest first; nil stands for a day without a score.
    public init?(now: [Double?], before: [Double?]) {
        let a = now.compactMap { $0 }, b = before.compactMap { $0 }
        guard !a.isEmpty else { return nil }
        average = a.reduce(0, +) / Double(a.count)
        let enough = { (n: Int, all: Int) in n >= 3 && Double(n) >= Self.share * Double(all) }
        self.before = enough(a.count, now.count) && enough(b.count, now.count) ? b.reduce(0, +) / Double(b.count) : nil
    }

    /// The step between the two as they're shown, whole numbers, so what's on screen adds up.
    public var change: Int? { before.map { Int(average.rounded()) - Int($0.rounded()) } }
}
