import Foundation

/// Noop+: when to say that nothing has come from the strap for a while. The notice is planned with each contact and moves
/// along with the next one, so it comes at its time even when iOS doesn't let the app run.
///
/// Six hours of silence is more than a strap left at home for lunch. Bedtime comes first though: silent for three hours
/// or more by then, it's said while the strap can still be charged. Nobody is woken for it: what falls into the night
/// waits for an hour after getting up.
public enum SilentStrap {
    static let after = 6 * 3600.0, least = 3 * 3600.0, beforeBed = 45 * 60.0, afterUp = 3600.0

    /// `bedtime` and `wake` in minutes after midnight, any day's (-30 and 1410 are the same); 23:00 and 8:00 when unknown.
    public static func due(heard: Date, bedtime: Int?, wake: Int?, calendar c: Calendar = .current) -> Date {
        let base = heard.addingTimeInterval(after)
        func at(_ m: Int, _ day: Int) -> Date? {
            let m = (m % 1440 + 1440) % 1440
            return c.date(byAdding: .day, value: day, to: c.startOfDay(for: heard)).flatMap { c.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: $0) }
        }
        for day in -1...1 {
            guard let bed = at(bedtime ?? 23 * 60, day), let up = (day...day + 1).compactMap({ at(wake ?? 8 * 60, $0) }).first(where: { $0 > bed }) else { continue }
            let last = bed.addingTimeInterval(-beforeBed), morning = up.addingTimeInterval(afterUp)
            guard base >= last, base < morning else { continue }
            return last.timeIntervalSince(heard) >= least ? last : morning
        }
        return base
    }
}
