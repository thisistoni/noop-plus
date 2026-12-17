import Foundation

/// Noop+: the evening reminder for things logged most days. One notification when something logged on at least 5 of
/// the last 7 full days isn't logged yet today, about an hour before bed.
public enum LogReminder {
    public static let days = 7, least = 5

    /// What's missing today, in the order of `order`. `logged`: each thing with the days it was logged on.
    /// `before`: the full days before today that count, newest first; only the first `days` are used.
    public static func missing(_ logged: [String: Set<String>], today: String, before: [String], order: [String]) -> [String] {
        let week = before.prefix(days)
        return order.filter { t in let d = logged[t] ?? []; return !d.contains(today) && week.filter(d.contains).count >= least }
    }

    /// When it comes, in minutes after midnight: an hour before bed, between 18:00 and 23:30. 21:00 while bedtime isn't known.
    public static func time(bedtime: Int?) -> Int {
        guard let b = bedtime else { return 21 * 60 }
        let m = ((b - 60) % 1440 + 1440) % 1440
        return m < 12 * 60 ? 23 * 60 + 30 : min(23 * 60 + 30, max(18 * 60, m))     // bed after midnight: late in the evening
    }

    /// The usual time of a thing, from the minutes after midnight it was logged at: the middle one, to five minutes.
    public static func usual(_ minutes: [Int]) -> Int? {
        let s = minutes.sorted(); guard !s.isEmpty else { return nil }
        let m = s.count % 2 == 1 ? Double(s[s.count / 2]) : Double(s[s.count / 2 - 1] + s[s.count / 2]) / 2
        return Int((m / 5).rounded()) * 5
    }

    /// "Coffee today?", "Coffee and alcohol today?", "Coffee, sauna and alcohol today?" Only the first letter of the
    /// others is made small, and not in a name like "HIIT" or "iPad".
    public static func title(_ names: [String]) -> String {
        guard let f = names.first else { return "" }
        func small(_ n: String) -> String { n.dropFirst().first?.isUppercase == true ? n : n.prefix(1).lowercased() + n.dropFirst() }
        let all = [f] + names.dropFirst().map(small)
        return (all.count == 1 ? f : all.dropLast().joined(separator: ", ") + " and " + all.last!) + " today?"
    }
}
