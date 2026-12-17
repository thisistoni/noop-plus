/// Noop addition: when to wake someone who wants to get up once they've slept enough.
/// Uses the strap's own second-by-second state: 0 awake, 1 lying still, 2 asleep, 3 getting up.
public enum SmartWake {
    /// The sleep someone is in, or has just come out of.
    public struct Sleep: Equatable, Sendable {
        public let seconds: Int, last: Int, asleep: Bool
        public init(seconds: Int, last: Int, asleep: Bool) { self.seconds = seconds; self.last = last; self.asleep = asleep }
    }
    /// More than an hour awake starts a new sleep, so an evening nap doesn't count as part of the night.
    /// A hole in the readings counts for a minute at most. Better woken a little late than too early.
    public static func sleep(_ s: [(ts: Int, state: Int)], awakeBreak: Int = 3600, hole: Int = 3 * 3600) -> Sleep? {
        guard let end = s.last else { return nil }
        var asleep = 0, awake = 0, before: Int?
        for x in s {
            let gap = before.map { x.ts - $0 } ?? 1, d = min(max(gap, 0), 60)
            if gap > hole { asleep = 0; awake = 0 }
            if x.state == 2 {
                if awake > awakeBreak { asleep = 0 }
                asleep += d; awake = 0
            } else { awake += d }
            before = x.ts
        }
        return asleep == 0 || awake > awakeBreak ? nil : Sleep(seconds: asleep, last: end.ts, asleep: end.state == 2)
    }
    /// The moment the goal is reached if the rest of the night goes on like this, or nil if that's only at the latest time or after it.
    /// Never before `earliest`. Someone lying awake now still needs all that's missing from now on,
    /// and isn't woken once nothing is missing.
    public static func early(_ s: Sleep?, goal: Int, now: Int, earliest: Int, latest: Int, apart: Int = 300) -> Int? {
        guard let s, goal > 0, s.asleep || s.seconds < goal else { return nil }
        let t = max(earliest, (s.asleep ? s.last : max(now, s.last)) + max(0, goal - s.seconds))
        return t <= latest - apart ? t : nil
    }
}
