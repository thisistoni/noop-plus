import Foundation

/// Noop+: at most one notice a day about charging the strap. The evening one (`BatteryEstimator.eveningWarning`) is
/// planned ahead, so it's planned again with every new reading until its time has come; only then has it come. The
/// engine's own ("Charge it tonight", the low one) comes only on a day without it.
public enum ChargeNotice {
    /// The day the last notice came, and the evening one that's planned, in `UserDefaults`, already settled.
    public static let noticedKey = "battery.notice.day", planKey = "battery.notice.plan"
    public static func load(_ d: UserDefaults = .standard, now: Int) -> (noticed: String?, plan: Plan?) {
        let x = d.dictionary(forKey: planKey), p = (x?["day"] as? String).flatMap { day in (x?["at"] as? Int).map { Plan(day: day, at: $0) } }
        let s = settle(noticed: d.string(forKey: noticedKey), plan: p, now: now)
        save(d, noticed: s.noticed, plan: s.plan); return s
    }
    public static func save(_ d: UserDefaults = .standard, noticed: String?, plan: Plan?) {
        d.set(noticed, forKey: noticedKey); d.set(plan.map { ["day": $0.day, "at": $0.at] as [String: Any] }, forKey: planKey)
    }

    public struct Plan: Equatable, Sendable {
        public let day: String, at: Int
        public init(day: String, at: Int) { self.day = day; self.at = at }
    }
    public enum Step: Equatable, Sendable { case drop, plan(Plan) }

    /// A planned one whose time has come was delivered: the day it was for has had its notice.
    public static func settle(noticed: String?, plan: Plan?, now: Int) -> (noticed: String?, plan: Plan?) {
        guard let p = plan, p.at <= now else { return (noticed, plan) }
        return (max(noticed ?? "", p.day), nil)
    }

    /// What to do with the evening one for `day`, planned for `at` (nil when it isn't needed now). Settle first.
    public static func evening(day: String, at: Int?, noticed: String?) -> Step {
        guard noticed != day, let at else { return .drop }
        return .plan(Plan(day: day, at: at))
    }

    /// Whether one of the engine's may come on `day`: none came that day, and no evening one is planned for it.
    public static func free(day: String, noticed: String?, plan: Plan?, now: Int) -> Bool {
        let s = settle(noticed: noticed, plan: plan, now: now)
        return s.noticed != day && s.plan?.day != day
    }
}
