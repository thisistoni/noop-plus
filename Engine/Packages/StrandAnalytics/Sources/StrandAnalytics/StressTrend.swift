import Foundation

/// Noop+: stress over a week or a month.
///
/// - **A day.** The average of its half hours awake with a level (`LogStress` keeps them from midnight, 0 to 3), from
///   three hours of them on. Less than that is one meeting or one quiet morning, and no day.
/// - **Two stretches.** Averages of the days in each, by the same rule as the scores (`ScoreTrend`).
/// - **Steady.** Below 0.2 either way. A day's average moves by about 0.4 from one to the next, so a week's average is
///   good to about 0.15 and a month's to 0.07, and a smaller step would name what's only chance.
/// - **Measured.** Half hours with a level out of the half hours awake and not in a workout. Moving about leaves none.
public struct StressTrend: Equatable, Sendable {
    public static let leastSlots = 6, steady = 0.2

    /// One day: its half hours from midnight, and how many of them it was awake and not in a workout.
    public struct Day: Equatable, Sendable {
        public let average: Double?, read: Int, awake: Int
        public init(levels: [Double?], awake: Int) {
            let v = levels.compactMap { $0 }
            average = v.count >= StressTrend.leastSlots ? v.reduce(0, +) / Double(v.count) : nil
            read = v.count; self.awake = max(awake, v.count)
        }
    }

    public let average: Double, before: Double?
    /// 0 to 1, over the days of this stretch that were worn or not.
    public let measured: Double

    /// Both newest first; nil stands for a day nothing is known about.
    public init?(now: [Day?], before: [Day?]) {
        guard let t = ScoreTrend(now: now.map { $0?.average }, before: before.map { $0?.average }) else { return nil }
        average = t.average; self.before = t.before
        let d = now.compactMap { $0 }, awake = d.reduce(0) { $0 + $1.awake }
        measured = awake > 0 ? Double(d.reduce(0) { $0 + $1.read }) / Double(awake) : 0
    }

    /// The step between the two as they're shown, to one decimal, so what's on screen adds up. Nil without one before.
    public var change: Double? { before.map { ((average * 10).rounded() - ($0 * 10).rounded()) / 10 } }
    public var isSteady: Bool? { change.map { abs($0) < Self.steady - 0.001 } }
}
