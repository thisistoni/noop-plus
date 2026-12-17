import Foundation

/// Noop+: sleep the person removed ("I wasn't asleep"). The stretch is kept, so the same sleep isn't found
/// again and doesn't count for the day's scores.
public enum NotAsleep {
    /// Whether found sleep is the one that was removed: at least half of it lies in a removed stretch.
    /// Found again, a sleep starts and ends a little differently each time, so the times can't be compared exactly.
    /// Half, not any overlap: a real night that only touches a removed evening (the strap joined the two)
    /// stays, and its start can be set by hand.
    public static func covers(start: Int, end: Int, _ removed: [(start: Int, end: Int)]) -> Bool {
        guard end > start else { return false }
        return removed.contains { 2 * (min(end, $0.end) - max(start, $0.start)) >= end - start }
    }
}
