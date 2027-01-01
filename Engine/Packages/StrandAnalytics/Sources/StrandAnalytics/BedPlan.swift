/// What today's plan says about the bedtime once it has passed.
public enum BedPlan {
    /// Minutes left until the wake-up, when the bedtime has passed and the person isn't in bed yet. Nil before the bedtime,
    /// after the wake-up, and once they've slept (`slept`).
    /// All times are minutes after midnight, and a plan may run over midnight.
    public static func left(now: Int, bed: Int, wake: Int, slept: Bool) -> Int? {
        func after(_ a: Int, _ b: Int) -> Int { ((a - b) % 1440 + 1440) % 1440 }
        guard !slept, after(now, bed) > 0, after(now, bed) < after(wake, bed) else { return nil }
        return after(wake, now)
    }
}
