import Foundation

/// Noop+: how much sleep one night should bring. The usual need, plus sleep still owed from the two weeks before,
/// minus naps since the last night. The debt itself comes from `SleepDebt`.
public struct SleepNeed: Equatable, Sendable {
    public let baseMin: Double, debtMin: Double, napMin: Double
    /// What to aim for, kept between `lowest` and `highest`.
    public let totalMin: Double

    /// A long nap shortens the night, but six hours is kept as the least. Adults need seven or more on a regular
    /// basis and six or fewer isn't enough (AASM and SRS consensus, 2015), so a nap may shorten a night, not replace it.
    public static let lowest = 360.0
    public static let highest = AnalyticsEngine.Rest.maxNeedHours * 60

    /// One day: the night that ended on it, and any other sleep before or after that night.
    /// `awake`: there was no night, but the strap was worn through it. Then it counts as the naps alone, or almost
    /// nothing, instead of as a night without data, which the debt would skip.
    public struct Sleep: Sendable {
        public let nightMin: Double?, before: Double, after: Double, awake: Bool
        public init(nightMin: Double?, before: Double = 0, after: Double = 0, awake: Bool = false) { self.nightMin = nightMin; self.before = before; self.after = after; self.awake = awake }
    }

    /// - Parameters:
    ///   - past: one entry for every calendar day, newest first. The last one is the day right before the night in question.
    ///   - before: other sleep on the night's own day that came before it.
    public init(past: ArraySlice<Sleep>, before: Double = 0, baseHours: Double = AnalyticsEngine.Rest.defaultNeedHours) {
        let d = Array(past.prefix(SleepDebt.defaultWindowNights + 1))
        // A nap counts toward the night that follows it, so each night is credited with the nap of the day before.
        let series = d.indices.prefix(SleepDebt.defaultWindowNights).reversed().map { i in
            let nap = d[i].before + (i + 1 < d.count ? d[i + 1].after : 0)
            // The ledger skips nights at zero as missing, so a sleepless one is a tenth of a minute.
            return (day: "", totalSleepMin: d[i].awake && d[i].nightMin == nil ? max(0.1, nap) : SleepDebt.creditedSleepMin(mainSleepMin: d[i].nightMin, napSleepMin: nap))
        }
        baseMin = baseHours * 60
        debtMin = SleepDebt.ledger(series: series, needHours: baseHours).magnitudeMin
        napMin = max(0, (d.first?.after ?? 0) + before)
        totalMin = min(Self.highest, max(min(Self.lowest, baseMin), baseMin + debtMin - napMin))
    }
}
