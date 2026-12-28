import Foundation

/// Noop+: whether the strap is charging, and whether that goes much slower than it should. It goes by the battery level
/// itself: the strap's own charging flag can stay off through a whole charge.
///
/// A good contact gives 25 to 75 % an hour below 70 %, and less towards full, so only that part is judged. The line at 20
/// leaves room for a slow stretch in a good charge. What makes it slow is mostly the pack not sitting flat, or metal near it.
public enum ChargeSpeed {
    public static let slowBelow = 20.0, judgedBelow = 70.0
    static let span = 20 * 60, longest = 35 * 60, gap = 10 * 60, fresh = 10 * 60

    public enum Slow: Equatable, Sendable {
        case slow(perHour: Double)
        /// A pack is on, and nothing arrives.
        case nothing
    }

    /// Rising now: at least half a percent above the lowest reading of the last 15 minutes.
    public static func gaining(_ s: [(ts: Int, soc: Double)], now: Int) -> Bool {
        guard let last = s.last, now - last.ts <= fresh, let low = s.reversed().prefix(while: { last.ts - $0.ts <= 900 }).map(\.soc).min() else { return false }
        return last.soc - low >= 0.5
    }

    /// Judged over 20 minutes without a gap. `packSince`: since when a battery pack is known to be on, `pack` how full it is.
    public static func slow(_ s: [(ts: Int, soc: Double)], packSince: Int?, pack: Double?, now: Int) -> Slow? {
        guard let last = s.last, last.soc < judgedBelow else { return nil }
        // Back from the newest reading as long as the level only rises, so what was used before the pack went on isn't in it.
        var run = [last]
        for x in s.dropLast().reversed() {
            guard let f = run.last, f.ts - x.ts <= gap, x.soc <= f.soc, last.ts - x.ts <= longest else { break }
            run.append(x)
            if last.ts - x.ts >= span { break }
        }
        if let first = run.last, now - last.ts <= fresh, last.ts - first.ts >= span, last.soc - first.soc >= 1 {
            let perHour = (last.soc - first.soc) / Double(last.ts - first.ts) * 3600
            return perHour < slowBelow ? .slow(perHour: perHour) : nil
        }
        // An empty pack has nothing to give, and says so itself.
        guard let since = packSince, let pack, pack >= 5, now - since >= span,
              let before = s.last(where: { $0.ts <= now - span }), last.soc - before.soc < 0.5 else { return nil }
        return .nothing
    }
}
