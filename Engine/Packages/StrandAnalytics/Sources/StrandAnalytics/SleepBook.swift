import Foundation
import WhoopStore

/// Noop+: sleep need, sleep debt, what each night should bring and the sleep score, worked out in one place, so
/// every page, the alarm, the notifications, the server and the stored scores read the same numbers.
///
/// **Need.** Starts at the age's target (8 h for adults, 9 h under 18) and learns from nights that say something
/// about need: the person woke without the Noop+ alarm (none set, or up at least 20 minutes before the earliest
/// time it held that night: a smart alarm's early time only once one was on the strap) and the
/// night before wasn't short. Naps since the night before count with it. After 7 such nights within six weeks
/// it moves toward their median, fully at 21 nights, by at most 15 minutes a week, and stays within 7:00 to 9:30
/// (6:30 with 20 nights and no sign of sleep pressure). People who restrict sleep sleep long when they can,
/// and it takes days to pay back (Kitamura 2016), so two signs keep chronic short sleep from becoming "need":
/// - the longer nights are much longer than the usual ones (90th percentile 75 minutes or more above the median);
/// - with enough mornings, HRV after nights 30 minutes short of the need so far (at least the age's target) is
///   clearly lower than after nights that reach it: 0.4 of a spread, 8 mornings or more on each side.
/// With the first the need can rise but not fall; with the second it goes back up to that need. A need someone
/// sets themselves wins.
///
/// Left out from the design study, because a few dozen nights can't carry them: a fitted break-point between
/// sleep length and next-day HRV (needs far more nights at each length), how fast someone falls asleep (the
/// strap's onset isn't exact enough), and a "rested?" rating (people under chronic restriction misjudge it,
/// Van Dongen 2003).
///
/// **Debt.** Each night adds what it fell short of the need and takes off what it went over, and what is owed
/// halves every three nights on its own: debt = max(0, 0.794 × debt before + need − slept). A night without
/// data only lets it fade; a night awake with the strap on counts as no sleep. Under 10 minutes counts as none.
/// So someone who sleeps their need owes nothing, one bad night is mostly gone within a week, and steady short
/// sleep settles at about five nights' shortfall instead of growing. It never goes above one night's need
/// (`ceiling`). Naps after the newest night count with the next one, but come off what is owed now at once (`owed`).
///
/// **A night's aim.** need + min(half the debt, 1 h) − naps since the night before, kept between 6 hours (a nap
/// doesn't replace a night) and 9:30.
///
/// **Score.** `AnalyticsEngine.Rest.composite` with the need as it was known before that night and the regular
/// hours of that week.
public enum SleepBook {

    // MARK: Numbers

    public static let halfLifeNights = 3.0
    /// What is left of a debt after one night: 0.5^(1/3).
    public static let keep = pow(0.5, 1 / halfLifeNights)
    public static let clearBelowMin = 10.0
    public static let catchUpShare = 0.5, catchUpMostMin = 60.0
    /// A nap may shorten a night, not replace it (AASM and SRS consensus 2015: 6 hours or less isn't enough).
    public static let shortestAimMin = 360.0
    public static let longestAimMin = 570.0

    public static let windowDays = 42
    public static let startNights = 7, fullNights = 21, lowNights = 20
    public static let stepPerWeekMin = 15.0
    public static let wokeBeforeAlarmMin = 20.0
    /// The night before a learned one may be at most this much shorter than the need.
    public static let shortBeforeShare = 0.8
    /// Shorter than this isn't a night someone slept out.
    public static let shortestLearnedMin = 240.0
    public static let reboundMin = 75.0
    public static let bodyNights = 8, bodyGapMin = 30.0, bodyDropZ = 0.4
    /// A need set by hand below this gets a gentle note.
    public static let lowOwnMin = 420.0

    /// The age's target: 8 h for adults, 9 h under 18 (NSF and AASM).
    public static func prior(age: Int?) -> Double { AnalyticsEngine.Rest.populationNeedFloorHours(age: age) * 60 }

    // MARK: In

    public enum Wake: Equatable, Sendable { case own, alarm, unknown }

    /// The mornings the alarm could have woken someone, read once for a whole history.
    /// - first: by wake day, the first moment the alarm could go off. - since: the first day this was kept.
    /// - used: whether the alarm was ever used before that.
    public struct Mornings: Sendable {
        public let first: [String: Int], since: String?, used: Bool
        public init(first: [String: Int], since: String?, used: Bool) { self.first = first; self.since = since; self.used = used }
        /// Whether a night that ended at `end` on `day` ended without the alarm: none was set, or they were up 20
        /// minutes before it. Before this was kept, only someone who never used the alarm is known to have woken alone.
        public func woke(_ day: String, end: Int) -> Wake {
            if let a = first[day] { return end <= a - Int(SleepBook.wokeBeforeAlarmMin * 60) ? .own : .alarm }
            if let since, day >= since { return .own }
            return used ? .unknown : .own
        }
        /// Brings `first` up to date at `now`. A moment still ahead follows the plan's latest time and is set again
        /// each time; one that has passed stays. `held`: times the strap held or was sent. One that came while it was
        /// held may have buzzed, even if it was moved or cleared later, so it counts on its own day; one moved before
        /// it came never could. Only the last two days of them, so a stale time on the strap can't mark old mornings.
        public static func note(_ old: [String: Int], latest: Int?, held: [Int], now: Int, day: (Int) -> String) -> [String: Int] {
            var m = old.filter { $0.value <= now && $0.value > now - 400 * 86_400 }
            func could(_ at: Int) { let k = day(at); m[k] = min(m[k] ?? .max, at) }
            if let l = latest, l > now { could(l) }
            for at in held where at > now - 2 * 86_400 && at <= now { could(at) }
            return m
        }
    }

    /// One calendar day: the main night that ended on it, and other sleep that day.
    public struct Day: @unchecked Sendable {
        public var day: String
        /// The night's totals. Its sleep counts when `totalSleepMin` is above 0.
        public var metric: DailyMetric?
        public var start: Int?, end: Int?
        /// Other sleep that day, before and after the main night.
        public var napBefore: Double, napAfter: Double
        /// No night, but the strap was worn through it.
        public var awake: Bool
        public var woke: Wake
        public init(day: String, metric: DailyMetric?, start: Int? = nil, end: Int? = nil, napBefore: Double = 0, napAfter: Double = 0,
                    awake: Bool = false, woke: Wake = .unknown) {
            self.day = day; self.metric = metric; self.start = start; self.end = end
            self.napBefore = napBefore; self.napAfter = napAfter; self.awake = awake; self.woke = woke
        }
        var nightMin: Double? { metric?.totalSleepMin.flatMap { $0 > 0 ? $0 : nil } }
    }

    public struct Settings: Equatable, Sendable {
        public var age: Int?
        /// Minutes someone set themselves. Wins over what's learned.
        public var own: Double?
        public init(age: Int? = nil, own: Double? = nil) { self.age = age; self.own = own }
    }

    // MARK: Out

    /// HRV the morning after shorter nights against after nights that reached the need.
    public struct Body: Equatable, Sendable {
        public let shortNights: Int, enoughNights: Int
        /// Mean HRV in spreads from the person's normal, after short nights minus after enough.
        public let difference: Double
        public var costs: Bool { difference <= -bodyDropZ }
    }

    public struct Need: Equatable, Sendable {
        public enum Source: Equatable, Sendable { case start, learning, learned, own }
        public let minutes: Double
        public let source: Source
        /// Nights it learned from, within the last six weeks.
        public let nights: Int
        /// Their median, with the naps that counted toward them.
        public let usual: Double?
        /// Half the width of a 95 % range for that median: 1.86 × quartile spread ÷ √nights.
        public let margin: Double?
        /// What it moves toward: prior + min(1, nights ÷ 21) × (median − prior), within the bounds.
        public let target: Double
        public let prior: Double
        /// Longer nights when free.
        public let rebound: Bool
        public let body: Body?
        /// It may not fall now.
        public var held: Bool { rebound || body?.costs == true }
        public var isLow: Bool { source == .own && minutes < SleepBook.lowOwnMin }
    }

    /// One night, as it was known then.
    public struct Entry: @unchecked Sendable {
        public let day: String
        public let need: Need
        public let debtBefore: Double
        /// Naps since the night before, which count toward this night.
        public let naps: Double
        public let catchUp: Double
        public let aim: Double
        /// The night and those naps; nil without data. A night awake with the strap on is the naps alone.
        public let slept: Double?
        public let debtAfter: Double
        /// Same hours a day apart over that week, 0...1 (`SleepRegularity`).
        public let regularity: Double?
        public let score: Double?
    }

    /// The coming night.
    public struct Plan: Equatable, Sendable {
        public let need: Need
        public let debt: Double, naps: Double, catchUp: Double, aim: Double
        /// What is owed now: the debt less the naps since the newest night (`SleepBook.owed`).
        public var owed: Double { SleepBook.owed(debt: debt, napsSince: naps) }
    }

    public struct Result: Sendable {
        /// Oldest first, one for each day given.
        public let entries: [Entry]
        public let tonight: Plan
    }

    // MARK: Working it out

    public static func aim(need: Double, debt: Double, naps: Double) -> (catchUp: Double, aim: Double) {
        let top = max(longestAimMin, need)
        // Catch-up is what actually fits under the longest aim, so need + catch-up − naps is the aim.
        let c = max(0, min(debt * catchUpShare, catchUpMostMin, top - need + naps))
        return (c, min(top, max(min(shortestAimMin, need), need + c - naps)))
    }
    public static func debt(after before: Double, need: Double, slept: Double?) -> Double {
        let d = min(keep * before + (slept.map { need - $0 } ?? 0), ceiling(need: need))
        return d < clearBelowMin ? 0 : d
    }
    /// What is owed now, on the day of the newest night: the debt after it less the naps since. The book counts
    /// those naps with the next night, and tonight's aim already takes them off, so neither changes; only the
    /// figure for now does, so a nap shows at once. Under 10 minutes counts as none.
    public static func owed(debt: Double, napsSince: Double) -> Double {
        let d = max(0, debt - napsSince)
        return d < clearBelowMin ? 0 : d
    }
    /// Debt stops at one night's need. Lost sleep isn't paid back hour for hour: after a night without sleep,
    /// people get back only part of the lost hours, and function returns within one or two nights of recovery sleep;
    /// two weeks of 6-hour nights (about 28 hours short) impaired people about as much as one to two nights awake
    /// (Van Dongen 2003). So "14 hours owed" overstated both the harm and what can be slept off; past a night's
    /// worth the page says so in words.
    public static func ceiling(need: Double) -> Double { need }

    /// - Parameter days: one entry for every calendar day, oldest first; today last.
    public static func build(_ days: [Day], settings: Settings = .init()) -> Result {
        let prior = prior(age: settings.age)
        // What counts toward each night: the night and the naps since the one before.
        let naps = days.indices.map { i in days[i].napBefore + (i > 0 ? days[i - 1].napAfter : 0) }
        let slept: [Double?] = days.indices.map { i in
            if let n = days[i].nightMin { return n + naps[i] }
            return days[i].awake ? naps[i] : nil
        }
        var hrvZ: [Double?] = Array(repeating: nil, count: days.count)
        for i in days.indices {
            guard let v = days[i].metric?.avgHrv, v > 0 else { continue }
            let past = days[max(0, i - 21)..<i].compactMap { $0.metric?.avgHrv.flatMap { $0 > 0 ? log($0) : nil } }
            guard past.count >= 7 else { continue }
            let m = past.reduce(0, +) / Double(past.count)
            let sd = max(0.07, sqrt(past.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(past.count - 1)))
            hrvZ[i] = (log(v) - m) / sd
        }

        var needs: [Need] = [], before = prior
        // The need before night `i`, from the nights before it only.
        func learn(_ i: Int) -> Need {
            if let own = settings.own {
                return Need(minutes: own, source: .own, nights: 0, usual: nil, margin: nil, target: own, prior: prior, rebound: false, body: nil)
            }
            let from = max(0, i - windowDays)
            var obs: [Double] = [], all: [Double] = []
            for j in from..<i {
                guard let s = slept[j] else { continue }
                all.append(s)
                guard days[j].woke == .own, let n = days[j].nightMin, n >= shortestLearnedMin else { continue }
                if j > 0, let p = slept[j - 1], p < shortBeforeShare * needs[j].minutes { continue }
                obs.append(s)
            }
            let n = obs.count, usual = median(obs)
            let w = n < startNights ? 0 : min(1, Double(n) / Double(fullNights))
            let rebound = all.count >= startNights && (quantile(all, 0.9)! - median(all)!) >= reboundMin
            let low = n >= lowNights && !rebound ? prior - 90 : prior - 60, high = min(prior + 90, 600)
            var target = min(high, max(low, prior + w * ((usual ?? prior) - prior)))
            // The body: mornings after nights short of the need so far (never less than the age's target) against
            // nights that reached it. If short nights cost, the need is at least that.
            let ref = max(before, prior)
            var a: [Double] = [], b: [Double] = []
            for j in from..<i { if let s = slept[j], let z = hrvZ[j] { if s < ref - bodyGapMin { a.append(z) } else if s >= ref { b.append(z) } } }
            let body = a.count >= bodyNights && b.count >= bodyNights
                ? Body(shortNights: a.count, enoughNights: b.count, difference: a.reduce(0, +) / Double(a.count) - b.reduce(0, +) / Double(b.count)) : nil
            if body?.costs == true { target = max(target, ref) }
            if rebound { target = max(target, before) }
            let step = stepPerWeekMin / 7
            let m = min(before + step, max(before - step, target))
            let margin = n < startNights ? nil : max(5, 1.86 * (quantile(obs, 0.75)! - quantile(obs, 0.25)!) / Double(n).squareRoot())
            let source: Need.Source = n < startNights ? .start : n < fullNights || abs(m - target) > 1 ? .learning : .learned
            return Need(minutes: m, source: source, nights: n, usual: usual, margin: margin, target: target, prior: prior, rebound: rebound, body: body)
        }

        var entries: [Entry] = [], debt = 0.0
        for i in days.indices {
            let need = learn(i)
            needs.append(need)
            if settings.own == nil { before = need.minutes }
            let a = aim(need: need.minutes, debt: debt, naps: naps[i])
            let after = Self.debt(after: debt, need: need.minutes, slept: slept[i])
            let week = days[max(0, i - SleepRegularity.windowNights + 1)...i].compactMap { d -> (start: Int, end: Int)? in
                guard d.nightMin != nil, let s = d.start, let e = d.end else { return nil }
                return (s, e)
            }
            let reg = days[i].nightMin == nil ? nil : SleepRegularity.consistency(week)
            let score = days[i].metric.flatMap { AnalyticsEngine.Rest.composite(daily: $0, needHours: need.minutes / 60, consistency: reg) }
            entries.append(Entry(day: days[i].day, need: need, debtBefore: debt, naps: naps[i], catchUp: a.catchUp, aim: a.aim,
                                 slept: slept[i], debtAfter: after, regularity: reg, score: score))
            debt = after
        }
        let need = learn(days.count)
        let n = days.last?.napAfter ?? 0, a = aim(need: need.minutes, debt: debt, naps: n)
        return Result(entries: entries, tonight: Plan(need: need, debt: debt, naps: n, catchUp: a.catchUp, aim: a.aim))
    }

    static func median(_ v: [Double]) -> Double? { quantile(v, 0.5) }
    static func quantile(_ v: [Double], _ q: Double) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), p = q * Double(s.count - 1), lo = Int(p), hi = min(lo + 1, s.count - 1)
        return s[lo] + (p - Double(lo)) * (s[hi] - s[lo])
    }

    // MARK: Wake-up time

    /// When someone gets up, from the last two weeks of wake-ups (minutes after midnight, newest first). Taken on
    /// the clock face, so 23:50 and 00:10 are 20 minutes apart. When they're spread wider than 75 minutes, which
    /// shift work does, the newest one is the better guess, and `steady` is false. Needs four.
    public static func usualWake(_ wakes: [Int]) -> (minutes: Int, steady: Bool)? {
        let w = Array(wakes.prefix(14))
        guard w.count >= 4 else { return nil }
        let a = w.map { Double($0) / 1440 * 2 * .pi }
        let x = a.map(cos).reduce(0, +) / Double(a.count), y = a.map(sin).reduce(0, +) / Double(a.count)
        let r = min(1, (x * x + y * y).squareRoot())
        let mean = atan2(y, x) / (2 * .pi) * 1440
        // Circular spread in minutes: √(−2 ln R) on the clock.
        let spread = r <= 0 ? .infinity : (-2 * log(r)).squareRoot() / (2 * .pi) * 1440
        let round5 = { (m: Double) in ((Int((m / 5).rounded()) * 5) % 1440 + 1440) % 1440 }
        guard spread <= 75 else { return (round5(Double(w[0])), false) }
        // The median around that mean, so one odd morning doesn't pull it.
        let off = w.map { (((Double($0) - mean).truncatingRemainder(dividingBy: 1440)) + 2160).truncatingRemainder(dividingBy: 1440) - 720 }
        return (round5(mean + median(off)!), true)
    }

    // MARK: Kept for the engine

    /// What the app worked out for each night, kept where the engine reads it when it scores and stores a night,
    /// so the stored sleep score and recovery use the same need and regular hours as the pages.
    public struct Saved: Codable, Equatable, Sendable {
        public var need: [String: Double] = [:] { didSet { order = need.keys.sorted() } }
        public var regularity: [String: Double] = [:]
        public var tonight: Double?
        private var order: [String] = []
        private enum CodingKeys: String, CodingKey { case need, regularity, tonight }
        public init(need: [String: Double] = [:], regularity: [String: Double] = [:], tonight: Double? = nil) {
            self.need = need; self.regularity = regularity; self.tonight = tonight; order = need.keys.sorted()
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            need = try c.decodeIfPresent([String: Double].self, forKey: .need) ?? [:]
            regularity = try c.decodeIfPresent([String: Double].self, forKey: .regularity) ?? [:]
            tonight = try c.decodeIfPresent(Double.self, forKey: .tonight)
            order = need.keys.sorted()
        }
        public static func == (a: Saved, b: Saved) -> Bool { a.need == b.need && a.regularity == b.regularity && a.tonight == b.tonight }
        public static let key = "sleep.book.v1", usedKey = "sleep.book.used.v1"
        /// Set once every stored night has been scored with a saved need, or by a full pass that noted what it used.
        /// `.2`: the score of short nights changed.
        public static let rescoredKey = "sleep.book.rescored.2"

        /// The need for a day the app hasn't seen yet: after the newest day it knows, tonight's; else the newest
        /// one before it; else 8 h.
        public func need(on day: String) -> Double {
            if let n = need[day] { return n }
            var lo = 0, hi = order.count
            while lo < hi { let m = (lo + hi) / 2; if order[m] < day { lo = m + 1 } else { hi = m } }
            if lo == order.count, let t = tonight { return t }
            return lo > 0 ? need[order[lo - 1]]! : tonight ?? AnalyticsEngine.Rest.defaultNeedHours * 60
        }
        public func score(_ d: DailyMetric) -> Double? {
            AnalyticsEngine.Rest.composite(daily: d, needHours: need(on: d.day) / 60, consistency: regularity[d.day])
        }
        /// What was used for a day, to compare later: need, and regularity or −1.
        public func used(_ day: String) -> [Double] { [need(on: day), regularity[day] ?? -1] }

        public static func load(_ d: UserDefaults = .standard) -> Saved? {
            decoded(d, key) { try? JSONDecoder().decode(Saved.self, from: $0) }
        }
        public func save(_ d: UserDefaults = .standard) { if let x = try? JSONEncoder().encode(self) { d.set(x, forKey: Self.key) } }
        public static func loadUsed(_ d: UserDefaults = .standard) -> [String: [Double]] {
            decoded(d, usedKey) { try? JSONDecoder().decode([String: [Double]].self, from: $0) } ?? [:]
        }
        /// The app reads these on every refresh: decoded again only when the stored bytes changed.
        private static func decoded<T>(_ d: UserDefaults, _ key: String, _ decode: (Data) -> T?) -> T? {
            guard let data = d.data(forKey: key) else { return nil }
            lock.lock(); defer { lock.unlock() }
            if let c = decodedCache[key], c.data == data { return c.value as? T }
            let v = decode(data)
            decodedCache[key] = (data, v as Any)
            return v
        }
        nonisolated(unsafe) private static var decodedCache: [String: (data: Data, value: Any)] = [:]
        public static func noteUsed(_ u: [String: [Double]], _ d: UserDefaults = .standard) {
            guard !u.isEmpty else { return }
            let all = loadUsed(d).merging(u) { _, b in b }
            if let x = try? JSONEncoder().encode(all) { d.set(x, forKey: usedKey) }
        }
        /// Read once per scoring pass, behind a lock, as the pass reads it off the main thread.
        public static var forScoring: Saved {
            get { lock.lock(); defer { lock.unlock() }; return shared }
            set { lock.lock(); shared = newValue; lock.unlock() }
        }
        private static let lock = NSLock()
        nonisolated(unsafe) private static var shared = Saved()
    }
}
