import Foundation
import WhoopProtocol

// StepsThroughDay.swift: steps as they add up through a day, and the usual day to hold them against.
//
// A day's curve is the running count of locomotion ticks at every quarter hour of the local clock from midnight,
// with the same kernel as `StepsCounter.stepsInWindow` over the same samples, so the curve's end is exactly the
// day's total. The usual day is the middle of the earlier days' curves at each quarter hour.

public enum StepsThroughDay {
    /// Quarter hours in a day. A curve has one more point: midnight at the start and at the end.
    public static let slots = 96

    /// One day's running count, in raw ticks (before `stepTicksPerStep`).
    public struct Curve: Codable, Equatable, Sendable {
        /// The count at each quarter hour reached, from midnight on. `ticks[0]` is 0.
        public var ticks: [Int]
        /// The count through the last sample read: the day's total for a finished day, the count so far for today.
        public var total: Int
        public init(ticks: [Int], total: Int) { self.ticks = ticks; self.total = total }
    }

    /// The instants of the day's 97 quarter hours on the local clock, from its midnight to the next.
    /// A quarter hour the clock skips (spring forward) takes the moment the clock jumps; one it repeats (fall back)
    /// takes its first time, so the hour that repeats counts at the quarter hour after it. Never falls.
    public static func marks(day: Date, calendar: Calendar) -> [Int] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start).map { calendar.startOfDay(for: $0) } ?? start.addingTimeInterval(86_400)
        var out = [Int(start.timeIntervalSince1970)]
        for k in 1..<slots {
            let t = calendar.date(bySettingHour: k / 4, minute: k % 4 * 15, second: 0, of: start,
                                  matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
            out.append(max(out[k - 1], min(Int(end.timeIntervalSince1970), t.map { Int($0.timeIntervalSince1970) } ?? out[k - 1] + 900)))
        }
        out.append(Int(end.timeIntervalSince1970))
        return out
    }

    /// The running count at each quarter hour in `marks` up to `until`, from the samples of that day (from its
    /// midnight, before the next one, and not after `until`). Each increment counts at the time of the sample that
    /// ends it, as in `StepsCounter`, so hours without the strap stay flat and what came across a gap counts where
    /// the strap is back. Nil when there's no sample at all in that window.
    public static func curve(_ samples: [StepSample], marks: [Int], until: Int? = nil) -> Curve? {
        guard let first = marks.first, let last = marks.last else { return nil }
        let stop = min(last - 1, until ?? Int.max)
        let day = samples.filter { $0.ts >= first && $0.ts <= stop }.sorted { $0.ts < $1.ts }
        guard !day.isEmpty else { return nil }
        let classed = StepsCounter.hasActivityClasses(day)
        // A whole day reaches the next midnight too.
        let reached = stop >= last - 1 ? marks.count : marks.filter { $0 <= stop }.count
        var ticks = [Int](repeating: 0, count: max(1, reached)), total = 0, k = 1
        for i in 1..<max(1, day.count) {
            let s = day[i]
            // Every quarter hour before this sample holds what was counted so far.
            while k < reached, marks[k] < s.ts { ticks[k] = total; k += 1 }
            let delta = (s.counter - day[i - 1].counter) & 0xFFFF
            if StepsCounter.shouldCountDelta(activityClass: s.activityClass, hasActivityClasses: classed),
               StepsCounter.isPlausibleDelta(previousTs: day[i - 1].ts, currentTs: s.ts, delta: delta) {
                total += delta
            }
        }
        while k < reached { ticks[k] = total; k += 1 }
        return Curve(ticks: ticks, total: total)
    }

    /// The usual day: the middle of the curves at each quarter hour. Only whole days with steps count, and nothing
    /// comes from fewer than `least` of them. It never falls, since the middle of rising curves rises too.
    public static func usual(_ curves: [Curve], least: Int = 7) -> [Double]? {
        let full = curves.filter { $0.ticks.count == slots + 1 && $0.total > 0 }
        guard full.count >= max(1, least) else { return nil }
        return (0...slots).map { i in
            let v = full.map { Double($0.ticks[i]) }.sorted(), n = v.count
            return n % 2 == 1 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2
        }
    }

    /// A curve's value at `fraction` of the day on the clock (0 at midnight, 1 at the next), straight between quarter hours.
    public static func value(_ curve: [Double], at fraction: Double) -> Double {
        guard let last = curve.last else { return 0 }
        let x = min(1, max(0, fraction)) * Double(curve.count - 1), i = Int(x)
        return i + 1 < curve.count ? curve[i] + (curve[i + 1] - curve[i]) * (x - Double(i)) : last
    }

    /// Where `ts` falls in its local day on the clock, from 0 at midnight to 1 at the next.
    public static func fraction(_ ts: Int, calendar: Calendar) -> Double {
        let c = calendar.dateComponents([.hour, .minute, .second], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        let h: Int = c.hour ?? 0, m: Int = c.minute ?? 0, s: Int = c.second ?? 0
        return Double(h * 3600 + m * 60 + s) / 86_400
    }

    /// Ticks as steps, as the app and the engine show them.
    public static func steps(_ ticks: Int, ticksPerStep: Double) -> Int {
        Int((Double(ticks) / max(ticksPerStep, 0.5)).rounded())
    }
}
