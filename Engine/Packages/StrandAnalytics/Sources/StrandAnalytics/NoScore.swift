import Foundation

/// Noop+: why a day has no recovery, sleep or strain score, said only as far as the readings show it. Anything
/// else is `.unknown`, and the app says no more than that there's no score.
public enum NoScore {
    public enum Why: Equatable, Sendable {
        /// What the strap holds for it may not all be in yet: history is coming in, or the strap hasn't synced since.
        case syncing
        /// The charge rose through the night: on the charger.
        case charging
        /// No heart rate, and the last battery reading was at the point the strap stops.
        case battery
        /// No heart rate through the night (or the day, for strain).
        case off
        /// No sleep, but heart rate all night.
        case awake
        /// A night, but no heart rate variability from it, and under `shortMin` asleep.
        case short
        /// A night, but no heart rate variability, and the strap recorded nothing for a quarter of it or more.
        case holes
        /// A night with nothing else wrong, but no heart rate variability from it.
        case noHRV
        /// Nights with heart rate variability so far, while there are fewer than four.
        case learning(Int)
        case unknown
    }
    public enum Score: Sendable { case recovery, sleep, strain }

    public static let shortMin = 180.0, holeShare = 0.25, wornMin = 30.0, chargeRise = 3.0, emptySoc = 12.0

    /// What's known about a day. Heart rate and battery are read for the night (22:00 to 8:00) and the whole day.
    public struct Facts: Equatable, Sendable {
        /// The readings for it are all in (`allIn`): for the night, or for the whole day with strain.
        public var current = true
        /// The day is over, so a day without heart rate can be said for strain.
        public var dayOver = true
        public var night = false, asleepMin = 0.0, spanMin = 0.0, unrecordedMin = 0.0
        public var hrv = false, sleepScored = false
        /// Nights with heart rate variability over the three weeks up to it.
        public var learned = 4
        public var awake = false
        /// Minutes with heart rate in the night and in the day; nil until read.
        public var nightWornMin: Double?, dayWornMin: Double?
        /// The rise of the charge through the night, and the last reading up to its end.
        public var nightRise = 0.0, lastSoc: Double?
        public init() {}
    }

    /// Whether what the strap recorded up to `end` is all in: no history coming in, and a full sync since `end`.
    public static func allIn(until end: Double, syncedAt: Double?, backfilling: Bool) -> Bool {
        !backfilling && (syncedAt ?? 0) >= end
    }

    public static func why(_ s: Score, _ f: Facts) -> Why {
        switch s {
        case .strain:
            guard f.current else { return .syncing }
            if f.dayOver, let w = f.dayWornMin, w < wornMin { return .off }
            return .unknown
        case .recovery, .sleep:
            if !f.current { return .syncing }
            if !f.night { return f.awake ? .awake : noNight(f) }
            if s == .sleep { return !f.sleepScored && f.spanMin > 0 && f.unrecordedMin >= holeShare * f.spanMin ? .holes : .unknown }
            if !f.hrv {
                if f.asleepMin < shortMin { return .short }
                return f.spanMin > 0 && f.unrecordedMin >= holeShare * f.spanMin ? .holes : .noHRV
            }
            return f.learned < 4 ? .learning(f.learned) : .unknown
        }
    }

    private static func noNight(_ f: Facts) -> Why {
        if f.nightRise >= chargeRise { return .charging }
        guard let w = f.nightWornMin, w < wornMin else { return .unknown }
        if let s = f.lastSoc, s <= emptySoc { return .battery }
        return .off
    }
}
