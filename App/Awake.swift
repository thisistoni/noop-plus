import StrandAnalytics
import WhoopProtocol
import Foundation

/// Stress over one stretch of being awake: from getting up until now, or until falling asleep. Midnight doesn't matter, and naps are left out.
struct Awake {
    let from: Int, to: Int, naps: [(Int, Int)], past: Bool
    var r = DaytimeStress.Result.empty
    /// The person's own calm heart rate awake, which the levels are measured from. Nothing in the first days.
    var calm: Double?
    /// How it is right now: the newest scored hour, if it ended at most 45 minutes ago. Older than that, nothing:
    /// "right now" would be wrong (it used to allow three hours).
    var now: Double? { past ? nil : r.timeline.last { $0.hasData && $0.startTs + 3600 >= to - Self.freshFor }?.level }
    static let freshFor = 2700
    /// When the newest scored stretch ended.
    var lastScored: Int? { r.timeline.last(where: \.hasData).map { min(to, $0.startTs + 3600) } }
    /// One point for every half hour, also where nothing was measured, so the time axis is true.
    var points: [DaytimeStress.HourPoint] {
        guard let a = r.timeline.first?.startTs, let b = r.timeline.last?.startTs else { return [] }
        let by = Dictionary(r.timeline.map { ($0.startTs, $0) }, uniquingKeysWith: { a, _ in a })
        return stride(from: a, through: b, by: 1800).map { by[$0] ?? .init(hour: 0, startTs: $0, level: nil, meanHR: nil, rmssd: nil) }
    }
    /// The calendar day it belongs to, as midnight.
    var day: Int { Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double(from))).timeIntervalSince1970) }
    /// Its level in each half hour from midnight, or nil.
    func level(_ t: Int) -> DaytimeStress.HourPoint? { r.timeline.last { $0.startTs <= t && t < $0.startTs + 1800 } }
    /// The day as one character per half hour (`Usual.code`), with sleep and naps as "s" and workouts as "w".
    func code(_ h: Happened) -> String {
        String((0..<48).map { i in
            let t = day + i * 1800
            if let s = h.span(t, 1800) { return s.kind == .workout ? "w" : "s" }
            guard let p = level(t), t < to else { return "." }
            return p.maskedForActivity ? "w" : Usual.code(p.level)
        })
    }
    /// The level in each half hour from midnight, as numbers: nothing where `code` has sleep, a nap or a workout.
    func levels(_ h: Happened) -> [Double?] {
        (0..<48).map { i in
            let t = day + i * 1800
            guard h.span(t, 1800) == nil, t < to, let p = level(t), !p.maskedForActivity else { return nil }
            return p.level
        }
    }
}

@MainActor extension DayStore {
    private static var kept: [Int: (key: String, a: Awake)] = [:]

    /// The current stretch, and with `back` 1 the one before it.
    func awake(_ back: Int = 0) async -> Awake? {
        let now = Int(Date().timeIntervalSince1970), nights = days.prefix(4).compactMap(\.night).sorted { $0.start > $1.start }
        let midnight = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        var from: Int, to = now
        // Without a night in the last day, the strap was off. Then it counts from midnight.
        if let n = nights.first, now - n.end < 86_400 { from = n.end } else { from = midnight }
        if back == 1 { to = nights.first.map { from == $0.end ? $0.start : from } ?? from; from = nights.first { $0.end < to && to - $0.end < 86_400 }?.end ?? to - 16 * 3600 }
        guard to > from else { return nil }
        let naps = days.prefix(4).flatMap(\.naps).map { ($0.start, $0.end) }.filter { $0.1 > from && $0.0 < to }
        let repo = model.repo, key = "\(from) \(back == 1 ? to : 0) \(naps.map { "\($0.0)-\($0.1)" }) " + (await repo.hrFingerprintUnion(from: from, to: to))
        if let k = Self.kept[back], k.key == key { return k.a }
        let a = await stretch(from: from, to: to, naps: naps, past: back == 1)
        Self.kept[back] = (key, a); return a
    }

    /// Stress from `from` to `to`, with the naps left out.
    private func stretch(from: Int, to: Int, naps: [(Int, Int)], past: Bool) async -> Awake {
        var a = Awake(from: from, to: to, naps: naps, past: past)
        let repo = model.repo
        let all = await repo.hrSamples(from: from, to: to, limit: 200_000)
        guard all.count >= DaytimeStress.minHourHRSamples else { return a }
        let gravity = await repo.gravitySamplesUnion(from: from, to: to, limit: 200_000)
        let start = Date(timeIntervalSince1970: Double(from)), tz = TimeZone.current.secondsFromGMT(for: start)
        let mode = await DaytimeStressMode.selected(repo: repo, startOfToday: Calendar.current.startOfDay(for: start), personalBaseline: true)
        if case .baselineRelative(let hr, _) = mode { a.calm = hr.baseline }
        // The naps are taken out off the main thread too: a day can have tens of thousands of readings.
        a.r = await Task.detached(priority: .utility) {
            let hr = naps.isEmpty ? all : all.filter { s in !naps.contains { $0.0 <= s.ts && s.ts <= $0.1 } }
            return hr.count >= DaytimeStress.minHourHRSamples ? DaytimeStress.analyze(hr: hr, rr: [], gravity: gravity, tzOffsetSeconds: tz, mode: mode, includeTimeline: true, anyHour: true) : .empty
        }.value
        return a
    }

    /// What a past day's stress rests on: the heart rate and the sleeps of that day and the thirty before it, which give the
    /// calm floor. A late sync or a corrected night there changes it, and the day is worked out again. Sleeps to the
    /// quarter hour, as a new pass can move one by a minute. A number that stays the same between launches.
    func stressBasis(_ d: Day) async -> Int {
        let c = Calendar.current, end = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: d.date)) ?? d.date
        guard let first = c.date(byAdding: .day, value: -31, to: end) else { return 0 }
        var h: UInt64 = 14_695_981_039_346_656_037
        func add(_ s: String) { for b in s.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 } }
        for i in 0..<31 {
            guard let a = c.date(byAdding: .day, value: i, to: first), let b = c.date(byAdding: .day, value: i + 1, to: first) else { continue }
            add(await StressLensCache.shared.print(model.repo, from: Int(a.timeIntervalSince1970), to: Int(b.timeIntervalSince1970) - 1))
        }
        for s in model.repo.sleeps where Double(s.endTs) > first.timeIntervalSince1970 && Double(s.effectiveStartTs) < end.timeIntervalSince1970 {
            add("\((s.effectiveStartTs + 450) / 900)-\((s.endTs + 450) / 900)")
        }
        return Int(h >> 12)          // fits a Double whole
    }

    /// Earlier whole days, each as its weekday and one character per half hour (`Awake.code`). Worked out once and kept,
    /// until what it rests on changes (`stressBasis`). Four weeks back, so each weekday can have its usual.
    func stressDays() async -> [(weekday: Int, day: String)] {
        var kept = UserDefaults.standard.dictionary(forKey: "stress.days.2") as? [String: String] ?? [:], out: [(weekday: Int, day: String)] = []
        for o in 1...28 {
            guard let d = day(o) else { continue }
            let basis = "\(await stressBasis(d)) "
            guard !Task.isCancelled else { return out }
            if kept[d.key]?.hasPrefix(basis) != true, let n = d.night {
                let to = day(o - 1)?.night.map(\.start) ?? n.end + 16 * 3600
                let naps = d.naps.map { ($0.start, $0.end) }.filter { $0.1 > n.end && $0.0 < to }
                let a = await stretch(from: n.end, to: to, naps: naps, past: true)
                guard !Task.isCancelled else { return out }
                if !a.r.scored.isEmpty { kept[d.key] = basis + a.code(happened(from: a.day, to: a.day + 86_400)) }      // none yet: it may still sync
            }
            if let c = kept[d.key]?.split(separator: " ", maxSplits: 1).last { out.append((Calendar.current.component(.weekday, from: d.date), String(c))) }
        }
        UserDefaults.standard.set(kept.filter { k, _ in days.prefix(40).contains { $0.key == k } }, forKey: "stress.days.2")
        return out
    }

    /// Half hours of a day awake and not in a workout, up to midnight: what its stress could have been read in.
    func wakingSlots(_ d: Day) -> Int {
        guard let n = d.night else { return 0 }
        let day = Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double(n.end))).timeIntervalSince1970)
        let to = min(day + 86_400, self.day(d.offset - 1)?.night.map(\.start) ?? n.end + 16 * 3600)
        let out = d.naps.map { ($0.start, $0.end) } + workouts.filter { $0.row.endTs > n.end && $0.row.startTs < to }.map { ($0.row.startTs, $0.row.endTs) }
        return (0..<48).filter { i in let m = day + i * 1800 + 900; return m >= n.end && m < to && !out.contains { $0.0 <= m && m < $0.1 } }.count
    }

    /// Stress in each half hour of earlier days (`Awake.levels`), for the log. Worked out once and kept, newest first, at
    /// most `most` new days each time; `owed`: the days still to read. Each is kept with what it was worked out from (its
    /// heart rate, the night after, naps and workouts), so history that arrives late or a workout saved later reads it again.
    func stressLevels(_ keys: Set<String>, most: Int) async -> (days: [String: [Double?]], owed: Int) {
        for k in ["stress.levels", "stress.levels.2", "stress.days"] { UserDefaults.standard.removeObject(forKey: k) }      // worked out on older scales
        var kept = UserDefaults.standard.dictionary(forKey: "stress.levels.3") as? [String: [String]] ?? [:], read = 0, owed = 0
        let repo = model.repo, rows = workouts.map(\.row)
        for d in days.dropFirst() where keys.contains(d.key) {
            guard let n = d.night, !Task.isCancelled else { continue }
            let next = day(d.offset - 1)?.night.map(\.start), to = next ?? n.end + 16 * 3600
            let naps = d.naps.map { ($0.start, $0.end) }.filter { $0.1 > n.end && $0.0 < to }
            let moved = rows.filter { $0.endTs > n.end && $0.startTs < to }.map { "\($0.startTs)-\($0.endTs)" }
            let from = "\(n.end) \(next ?? 0) \(naps.map { "\($0.0)-\($0.1)" }) \(moved) \(await stressBasis(d)) " + (await repo.hrFingerprintUnion(from: n.end, to: to))
            if kept[d.key]?.first == from { continue }
            guard read < most else { owed += 1; continue }
            read += 1
            let a = await stretch(from: n.end, to: to, naps: naps, past: true)
            kept[d.key] = [from, a.r.scored.isEmpty ? "" : LogStress.encode(a.levels(happened(from: a.day, to: a.day + 86_400)))]
        }
        if read > 0 { UserDefaults.standard.set(kept.filter { k, _ in days.prefix(LogCard.stressDays + 10).contains { $0.key == k } }, forKey: "stress.levels.3") }
        return (kept.filter { keys.contains($0.key) && ($0.value.last ?? "") != "" }.mapValues { LogStress.decode($0[1]) }, owed)
    }
}
