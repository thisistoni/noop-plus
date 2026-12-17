import Foundation

/// Noop+: period dates from Apple Health's menstrual flow, merged with the ones entered in Noop+, which always win.
///
/// - **Periods.** Flow days in a row make one period; up to two days without flow in between still do. A day marked as
///   the start of a cycle begins a new one, and so does a day two weeks after the first. A single light or unmarked day
///   on its own is spotting, not a period, and so are light days just before a marked start. A period gets its end
///   once it's over (no flow today or yesterday), and only from two days of flow or more: someone who marks just the
///   first day hasn't said when it ended.
/// - **Merging.** A start within five days of one that's there is the same period. Every start and end that was looked at
///   is remembered, so one taken out in Noop+ doesn't come back on the next read.
public enum PeriodImport {
    public static let gap = 3, near = 5

    public struct Flow: Equatable, Sendable {
        public let day: Int
        /// Medium or heavy.
        public let heavy: Bool
        /// Marked as the first day of a cycle.
        public let start: Bool
        public init(day: Int, heavy: Bool = false, start: Bool = false) { self.day = day; self.heavy = heavy; self.start = start }
    }
    public struct Period: Equatable, Sendable {
        public let start: Int, end: Int?
        public init(start: Int, end: Int?) { self.start = start; self.end = end }
    }

    /// Flow days as periods, oldest first.
    public static func periods(_ flow: [Flow], today: Int) -> [Period] {
        var days: [Int: Flow] = [:]
        for f in flow where f.day <= today {
            let o = days[f.day]; days[f.day] = Flow(day: f.day, heavy: f.heavy || o?.heavy == true, start: f.start || o?.start == true)
        }
        var runs: [[Flow]] = []
        for f in days.values.sorted(by: { $0.day < $1.day }) {
            if let r = runs.last, let l = r.last, f.day - l.day <= gap {
                if !f.start, f.day - r[0].day < CycleDays.longestPeriod { runs[runs.count - 1].append(f); continue }
                // Light days just before a marked start were spotting before it.
                if f.start, !r.contains(where: { $0.heavy || $0.start }) { runs[runs.count - 1] = [f]; continue }
            }
            runs.append([f])
        }
        return runs.filter { r in r.count >= 2 || r[0].heavy || r[0].start }.map { r in
            Period(start: r[0].day, end: r.count >= 2 && r.last!.day < today - 1 ? r.last!.day : nil)
        }
    }

    public struct Merge: Equatable, Sendable {
        public var starts: [Int] = [], ends: [Int] = []
        public var seenStarts: Set<Int>, seenEnds: Set<Int>
    }

    /// What to add from `found` to the `starts` and `ends` that are there. `seen`: what earlier reads looked at already.
    public static func merge(_ found: [Period], starts: [Int], ends: [Int], seenStarts: Set<Int>, seenEnds: Set<Int>) -> Merge {
        var m = Merge(seenStarts: seenStarts, seenEnds: seenEnds)
        for p in found.sorted(by: { $0.start < $1.start }) {
            let all = (starts + m.starts).sorted()
            if !seenStarts.contains(where: { abs($0 - p.start) <= near }) {
                if !all.contains(where: { abs($0 - p.start) <= near }) { m.starts.append(p.start) }
                m.seenStarts.insert(p.start)
            }
            guard let e = p.end, !seenEnds.contains(e) else { continue }
            m.seenEnds.insert(e)
            // Only for a period that's there, whose end isn't: entered ends win too.
            let now = (starts + m.starts).sorted()
            guard let s = now.last(where: { abs($0 - p.start) <= near }), e >= s, e - s < CycleDays.longestPeriod else { continue }
            if CycleDays.end(of: s, next: now.first { $0 > s }, ends: ends + m.ends) == nil { m.ends.append(e) }
        }
        return m
    }
}
