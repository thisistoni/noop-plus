import Foundation
import WhoopStore

/// Noop+: stretches of days someone marks with one tap and ends with another: being ill, working nights, and any
/// lasting thing of their own ("On holiday", stored by name). Only Ill and Night shift change how the app works out a day.
///
/// **Ill.** While someone is ill the training advice pauses, and the nights it covers stay out of the normal
/// recovery is measured against (`dropIll`), so a week with a fever doesn't become the new normal. The night
/// that ends on the day it was ended still counts as ill: an illness doesn't end at the tap.
///
/// **Night shift.** The coming main sleep is expected after the shift, in the day, so bedtime and the wake-up
/// move (`shiftWake`).
public struct Spell: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double?
    public init(start: Double, end: Double? = nil) { self.start = start; self.end = end }
    public var open: Bool { end == nil }
}

public enum Spells {
    public enum Kind: String, CaseIterable, Sendable { case ill, shift }

    private static func key(_ k: Kind) -> String { "spells.\(k.rawValue).v1" }

    public static func load(_ k: Kind, _ d: UserDefaults = .standard) -> [Spell] {
        d.data(forKey: key(k)).flatMap { try? JSONDecoder().decode([Spell].self, from: $0) } ?? []
    }
    public static func save(_ s: [Spell], _ k: Kind, _ d: UserDefaults = .standard) {
        if let x = try? JSONEncoder().encode(s.suffix(200)) { d.set(x, forKey: key(k)) }
    }
    /// The open one, if there is.
    public static func current(_ k: Kind, _ d: UserDefaults = .standard) -> Spell? { load(k, d).last(where: \.open) }

    /// The days (`yyyy-MM-dd`, local) a set of spells covers, each from the day it started to the day it ended,
    /// or to `now` while it's open.
    public static func days(_ s: [Spell], now: Date = Date(), calendar: Calendar = .current) -> Set<String> {
        var out = Set<String>()
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        for x in s {
            var day = calendar.startOfDay(for: Date(timeIntervalSince1970: x.start))
            let last = calendar.startOfDay(for: x.end.map { Date(timeIntervalSince1970: $0) } ?? now)
            var guardDays = 0
            while day <= last, guardDays < 400 {
                out.insert(f.string(from: day))
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next; guardDays += 1
            }
        }
        return out
    }

    /// Takes one day out of a set of spells, as `days` counts days: one inside it goes, one across it is cut short
    /// at either end or split in two, and an open one that began on it begins on the next day and stays on.
    public static func cut(_ s: [Spell], day: Date, now: Date = Date(), calendar: Calendar = .current) -> [Spell] {
        let a = calendar.startOfDay(for: day), k0 = a.timeIntervalSince1970
        guard let k1 = calendar.date(byAdding: .day, value: 1, to: a)?.timeIntervalSince1970 else { return s }
        return s.flatMap { x -> [Spell] in
            let to = x.end ?? now.timeIntervalSince1970
            guard x.start < k1, to >= k0 else { return [x] }                   // doesn't cover it
            return (x.start < k0 ? [Spell(start: x.start, end: max(x.start, k0 - 1))] : [])
                + (to >= k1 ? [Spell(start: k1, end: x.end)] : [])
        }
    }
    /// Puts one day into a set of spells: a spell over that whole day, joined with the ones on the day before, on it or
    /// after, so `days` gains that day and nothing else.
    public static func add(_ s: [Spell], day: Date, now: Date = Date(), calendar: Calendar = .current) -> [Spell] {
        let a = calendar.startOfDay(for: day)
        guard let b = calendar.date(byAdding: .day, value: 1, to: a), let before = calendar.date(byAdding: .day, value: -1, to: a),
              let after = calendar.date(byAdding: .day, value: 2, to: a) else { return s }
        let new = Spell(start: a.timeIntervalSince1970, end: b.timeIntervalSince1970 - 1)
        // Touches it: covers the day before, the day itself or the day after.
        let touch = s.filter { $0.start < after.timeIntervalSince1970 && ($0.end ?? now.timeIntervalSince1970) >= before.timeIntervalSince1970 }
        let all = touch + [new], open = all.contains(where: \.open)
        let joined = Spell(start: all.map(\.start).min()!, end: open ? nil : all.compactMap(\.end).max())
        return (s.filter { !touch.contains($0) } + [joined]).sorted { $0.start < $1.start }
    }

    // MARK: By name

    /// Ill and Night shift by the names they have on the list; any other name is one of their own.
    public static func kind(_ name: String) -> Kind? {
        switch name.lowercased() { case "ill": .ill; case "night shift": .shift; default: nil }
    }
    /// Lasting things of one's own ("On holiday"), by name in small letters, each with its stretches.
    static let ownKey = "spells.own.v1"
    public static func loadOwn(_ d: UserDefaults = .standard) -> [String: [Spell]] {
        d.data(forKey: ownKey).flatMap { try? JSONDecoder().decode([String: [Spell]].self, from: $0) } ?? [:]
    }
    public static func load(named n: String, _ d: UserDefaults = .standard) -> [Spell] {
        if let k = kind(n) { return load(k, d) }
        return loadOwn(d)[n.lowercased()] ?? []
    }
    public static func save(_ s: [Spell], named n: String, _ d: UserDefaults = .standard) {
        if let k = kind(n) { save(s, k, d); return }
        var all = loadOwn(d); all[n.lowercased()] = s.isEmpty ? nil : Array(s.suffix(200))
        if let x = try? JSONEncoder().encode(all) { d.set(x, forKey: ownKey) }
    }
    public static func current(named n: String, _ d: UserDefaults = .standard) -> Spell? { load(named: n, d).last(where: \.open) }

    /// Starts one now, or ends the one that's on. Returns when the change reaches back to: the start of the one ended, or now.
    @discardableResult public static func toggle(named n: String, at now: Date = Date(), _ d: UserDefaults = .standard) -> Date {
        var all = load(named: n, d), from = now
        if let i = all.lastIndex(where: \.open) { from = Date(timeIntervalSince1970: all[i].start); all[i].end = max(all[i].start, now.timeIntervalSince1970) }
        else { all.append(Spell(start: now.timeIntervalSince1970)) }
        save(all, named: n, d)
        return from
    }
    /// Ends the one that's on, if one is. True when one was.
    @discardableResult public static func end(named n: String, at now: Date = Date(), _ d: UserDefaults = .standard) -> Bool {
        guard current(named: n, d) != nil else { return false }
        toggle(named: n, at: now, d); return true
    }

    /// The days someone was ill, from what's saved.
    public static func illDays(_ d: UserDefaults = .standard, now: Date = Date()) -> Set<String> { days(load(.ill, d), now: now) }

    /// Rows without the days someone was ill, for working out a normal.
    public static func dropIll(_ rows: [DailyMetric], ill: Set<String>) -> [DailyMetric] {
        ill.isEmpty ? rows : rows.filter { !ill.contains($0.day) }
    }

    /// When the coming sleep ends while working nights, in minutes after midnight: the newest wake-up of a sleep
    /// that ended inside an earlier night-shift stretch, or 15:00 when there's none yet (seven hours after a
    /// shift that ends around 07:00, the usual end of a night shift, plus the way home).
    public static let shiftWakeDefault = 15 * 60
    public static func shiftWake(sleepEnds: [Int], spells: [Spell], calendar: Calendar = .current) -> Int {
        let inShift = sleepEnds.filter { e in spells.contains { Double(e) >= $0.start && Double(e) <= ($0.end ?? .infinity) } }
        guard let last = inShift.max() else { return shiftWakeDefault }
        let c = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(last)))
        return ((c.hour ?? 15) * 60 + (c.minute ?? 0)) / 5 * 5
    }
}
