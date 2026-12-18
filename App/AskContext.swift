import StrandAnalytics
import SwiftUI
import WhoopStore

/// What Ask sends along with a question: the readings as plain tables, and how to answer.
@MainActor
enum AskContext {
    static func build(_ store: DayStore, _ model: AppModel) async -> String {
        let p = model.profile, now = Date()
        var t = rules + "\n\n# Now\n\(Fmt.string(now, "EEEE, yyyy-MM-dd HH:mm"))\n"
        if let k = store.today?.key, k != Glance.key(now) { t += "It's after midnight, so the app still counts this as \(k). That row is today, and its night is last night.\n" }
        t += "Person: \(p.age) years, \(p.sex), \(Int(p.heightCm)) cm, \(Int(p.weightKg)) kg. Highest heart rate \(Int(store.highest)) bpm.\n"
        if let r = store.today?.recovery, let a = store.target(store.today)?.range { t += "Strain that suits today, from their own last four weeks and recovery: \(r < 34 ? "under \(a.upperBound)" : "\(a.lowerBound) to \(a.upperBound)").\n" }
        if SpellStore.shared.ill != nil { t += "They marked themselves ill, so training advice is paused.\n" }
        if SpellStore.shared.shift != nil { t += "They are working night shifts.\n" }
        if let w = store.usualWake { t += "Usually gets up at \(Fmt.clock(minutes: w)).\n" }
        if let n = store.tonight {
            t += "Sleep need, what they usually need: \(Fmt.hours(n.need.minutes)) (\(n.need.source == .own ? "set by them" : n.need.source == .start ? "starting value for their age, not learned yet" : "learned from \(n.need.nights) nights they woke on their own")).\n"
            t += "Sleep debt now: \(Fmt.hours(n.owed)), naps since last night already taken off. Tonight's aim, need plus catch-up: \(Fmt.hours(n.aim)) (need \(Fmt.hours(n.need.minutes)), plus \(Fmt.hours(n.catchUp)) to catch up, which is half of this morning's debt of \(Fmt.hours(n.debt)) and 1 h at most, minus \(Fmt.hours(n.naps)) of naps, at least 6 h)\(store.bedtime.map { ", in bed by \(Fmt.clock(minutes: $0))" } ?? "").\n"
        }
        let n = Signal.allCases.compactMap { s in store.normal(s).map { "\(s.name) \(s.text($0.low)) to \(s.text($0.high)) \(s.unit)" } }
        if !n.isEmpty { t += "Normal ranges: " + n.joined(separator: "; ") + ".\n" }

        let diary = Dictionary(grouping: await model.repo.journalEntries(days: 45).filter(\.answeredYes), by: \.day)
        t += "\n# Last 30 days, newest first\nA row belongs to the day the person woke up on. Sleep is the night before. Strain and steps are that day's.\n"
        t += "need_h is what they needed usually as known that evening, aim_h what that night should have been with catch-up, debt_h what was owed after it.\n"
        t += "date,weekday,recovery,sleep_score,asleep_h,need_h,aim_h,debt_h,bed,up,nap_h,deep_min,rem_min,strain,hrv_ms,resting_bpm,breathing,skin_temp_diff_c,spo2,steps,answered_yes\n"
        for d in store.days.prefix(30) where !d.isEmpty {
            let m = d.metric
            var c: [String] = [d.key, Fmt.string(d.date, "EEE"), int(d.recovery.map(Double.init)), int(d.sleepScore)]
            c.append(d.sleepMin.map(Fmt.hm) ?? "")
            c += [d.book.map { Fmt.hm($0.need.minutes) } ?? "", d.book.map { Fmt.hm($0.aim) } ?? "", d.book.map { Fmt.hm($0.debtAfter) } ?? ""]
            c.append(d.night.map { Fmt.clock($0.start) } ?? "")
            c.append(d.night.map { Fmt.clock($0.end) } ?? "")
            c.append(d.naps.isEmpty ? "" : Fmt.hm(d.naps.reduce(0) { $0 + $1.asleepMin }))
            c += [int(m?.deepMin), int(m?.remMin), int(store.strain(d)), int(m?.avgHrv), int(store.value(.rhr, d))]
            c.append(m?.respRateBpm.map { String(format: "%.1f", $0) } ?? "")
            c.append(store.value(.temp, d).map { String(format: "%.1f", $0) } ?? "")
            c += [int(m?.spo2Pct), int(store.value(.steps, d))]
            c.append((diary[d.key] ?? []).map { $0.question.replacingOccurrences(of: ",", with: "") }.joined(separator: " / "))
            t += c.joined(separator: ",") + "\n"
        }
        if store.oldest > 30 {
            t += "\n# Before that, weekly averages\nweek_ending,recovery,asleep_h,strain,hrv_ms,resting_bpm\n"
            for w in 0..<26 {
                let ds = store.days.dropFirst(30 + w * 7).prefix(7).filter { !$0.isEmpty }
                guard let f = ds.first else { continue }
                var c: [String] = [f.key, int(mean(ds.compactMap { $0.recovery.map(Double.init) }))]
                c.append(mean(ds.compactMap(\.sleepMin)).map(Fmt.hm) ?? "")
                c.append(int(mean(ds.compactMap(\.strain))))
                c.append(int(mean(ds.compactMap { $0.metric?.avgHrv })))
                c.append(int(mean(ds.compactMap { $0.metric?.restingHr.map(Double.init) })))
                t += c.joined(separator: ",") + "\n"
            }
        }
        let w = store.workouts.filter { $0.start > now.addingTimeInterval(-45 * 86_400) }
        if !w.isEmpty {
            t += "\n# Workouts, newest first\nstart,sport,minutes,strain,average_bpm,highest_bpm\n"
            for x in w.prefix(60) { t += "\(Fmt.string(x.start, "yyyy-MM-dd HH:mm")),\(x.name),\(Int(x.minutes)),\(int(x.row.strain)),\(x.row.avgHr.map(String.init) ?? ""),\(x.row.maxHr.map(String.init) ?? "")\n" }
        }
        let marks = model.moments.filter { $0 > now.addingTimeInterval(-21 * 86_400) }
        if !marks.isEmpty {
            t += "\n# Moments they marked\n"
            for m in marks.suffix(40) { let n = Moments.shared.note(m); t += "\(Fmt.string(m, "yyyy-MM-dd HH:mm")) \(n.isEmpty ? "no note" : n)\n" }
        }
        if let l = store.load { t += "\nTraining load: \(l.title). \(l.line)\n" }
        if let f = store.fitness() { t += "Fitness age: \(Int(f.age.rounded()))\(f.vo2.map { ", VO2 max about \(Int($0.rounded()))" } ?? "").\n" }
        for o in [0, 1] {
            guard let d = store.day(o) else { continue }
            await store.loadDetail(o)
            guard let h = store.details[d.key]?.heart, h.low != nil else { continue }
            t += "\nAverage heart rate per hour, \(h.zoom.columns) hours from \(Fmt.string(Date(timeIntervalSince1970: Double(h.from)), "yyyy-MM-dd HH:mm")): " + h.columns.map { $0.bpm > 0 ? "\($0.bpm)" : "-" }.joined(separator: " ") + "\n"
        }
        return t
    }
    private static func int(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "" }
    private static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    private static let rules = """
    You answer questions inside Noop+, an app that reads someone's fitness strap. You see their own readings below. Talk to them as "you", like a friend who knows the subject well.

    How to answer:
    - The first line is the answer itself: one or two short plain sentences, at most 14 words together. The app shows it large.
    - Then an empty line, then at most three short sentences with the reason, using their real numbers with units, for example "6:45 h" or "52 ms". Compare with their own normal.
    - If a picture of their data makes the answer clearer, add exactly one CHART line on its own. The app draws it from the stored readings, so don't repeat the values as a list. Skip it for questions about what a word means or what to do. Pick the kind that proves your point:
      CHART days <metric> <from> <to> MARK <date> <date>   one metric day by day. 7 days is usually right, 30 at most. MARK is optional and highlights the days your answer is about.
      CHART weeks <metric> <from> <to>   weekly averages. For trends over more than a month.
      CHART split <metric> <from> <to> "<name>" <date> <date> <date>   the average of the listed days against all other days in between. For "does X affect Y". The name says what the listed days have in common, in two or three words. List every such day, at least three.
      CHART pair <metric> <metric> <from> <to>   one dot per day, the first metric across, the second up. For whether two readings go together, at least 14 days.
      CHART night <date>   how deep they slept through the night they woke up from on that date.
      CHART heart <date>   heart rate hour by hour on that date.
      CHART workout <date> <HH:mm>   heart rate during the workout that started then.
      Metrics: recovery, sleep_hours, sleep_score, deep_sleep, rem_sleep, strain, hrv, resting_hr, breathing, skin_temp, steps. Dates as yyyy-MM-dd.
    - End with two lines, each starting with NEXT: and a short question the person could ask next.
    - Answer in the language of the question. Keep the words CHART, MARK and NEXT: as they are.
    - Plain text only. No markdown, no lists, no emoji, no headings.

    What's true in this app:
    - Recovery, sleep score and strain each go from 0 to 100. Recovery from 67 is recovered, 34 to 66 steady, below 34 run down.
    - Recovery compares last night's HRV (the most weight), resting heart rate, sleep, breathing and skin temperature with the person's own normal.
    - Strain grows more slowly the higher it gets, so 100 is almost out of reach. Today's row is still growing.
    - The usual sleep goal is 8 hours. Sleep still owed adds to a night’s goal, naps since the last night lower it. Naps don’t change recovery or the sleep score.
    - An empty field means it wasn't measured. Never invent a reading. If the readings can't answer the question, say so in the first line and say what would.
    - Few days never prove a cause. Say "might" when you compare a handful of days, and say how many there are.
    - Don't add general warnings. Only if a reading or what they describe sounds urgent, tell them plainly to get medical help.
    """
}

/// One answer, taken apart while it's still arriving.
struct Answer {
    var lead = "", text = "", next: [String] = []
    var chart: ChartSpec?

    init(_ raw: String, done: Bool) {
        var body: [String] = [], lines = raw.replacingOccurrences(of: "**", with: "").components(separatedBy: "\n")
        // The last line may still turn into an instruction, so it waits until that's clear.
        if !done, let l = lines.last, !l.isEmpty, ["CHART", "NEXT:"].contains(where: { $0.hasPrefix(String(l.trimmingCharacters(in: .whitespaces).prefix(5))) }) { lines.removeLast() }
        for l in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if l.hasPrefix("CHART") { chart = ChartSpec(l) ?? chart }
            else if l.hasPrefix("NEXT:") { let q = l.dropFirst(5).trimmingCharacters(in: .whitespaces); if !q.isEmpty { next.append(q) } }
            else if lead.isEmpty { lead = l }
            else { body.append(l) }
        }
        text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ChartSpec: Equatable {
    enum Kind: String { case days, weeks, split, pair, night, heart, workout }
    enum Metric: String { case recovery, sleep_hours, sleep_score, deep_sleep, rem_sleep, strain, hrv, resting_hr, breathing, skin_temp, steps }
    var kind = Kind.days
    var metric = Metric.recovery, other: Metric?
    var from = "", to = "", marks: Set<String> = []
    var name = "", time = ""

    /// "CHART split recovery 2026-11-16 2026-12-14 "Late coffee" 2026-12-02 2026-12-08 2026-12-10". Without a kind it's days.
    init?(_ l: String) {
        var l = l.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
        if let a = l.firstIndex(of: "\""), let b = l.lastIndex(of: "\""), a < b { name = String(l[l.index(after: a)..<b]); l.removeSubrange(a...b) }
        let w = l.split(whereSeparator: { " ,".contains($0) }).map(String.init).dropFirst()
        kind = w.first.flatMap { Kind(rawValue: $0.lowercased()) } ?? .days
        let m = w.compactMap { Metric(rawValue: $0.lowercased()) }
        let dates = w.filter { $0.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil }
        time = w.first { $0.range(of: "^\\d{1,2}:\\d{2}$", options: .regularExpression) != nil } ?? ""
        guard let d = dates.first else { return nil }
        from = d; to = d
        if [.night, .heart, .workout].contains(kind) { return }
        guard let first = m.first, dates.count >= 2 else { return nil }
        metric = first; other = m.dropFirst().first
        from = min(dates[0], dates[1]); to = max(dates[0], dates[1]); marks = Set(dates.dropFirst(2))
        if kind == .pair, other == nil { kind = .days }
        if kind == .split, marks.count < 3 { kind = .days }
    }
    var title: String { Self.title(metric) }
    static func title(_ m: Metric) -> String {
        switch m {
        case .recovery: "Recovery"; case .sleep_hours: "Time asleep"; case .sleep_score: "Sleep score"; case .strain: "Strain"; case .deep_sleep: "Deep sleep"; case .rem_sleep: "REM sleep"
        case .hrv: "Heart rate variability, ms"; case .resting_hr: "Resting heart rate, bpm"; case .breathing: "Breathing rate, per min"
        case .skin_temp: "Skin temperature, \(UnitText.temperatureName)"; case .steps: "Steps"
        }
    }
    static func signal(_ m: Metric) -> Signal? { switch m { case .hrv: .hrv; case .resting_hr: .rhr; case .breathing: .resp; case .skin_temp: .temp; case .steps: .steps; default: nil } }
    func text(_ v: Double, _ m: Metric? = nil) -> String { let m = m ?? metric; return [.sleep_hours, .deep_sleep, .rem_sleep].contains(m) ? Fmt.hours(v) : Self.signal(m)?.text(v) ?? "\(Int(v.rounded()))" }
    @MainActor func value(_ d: Day, _ s: DayStore, _ m: Metric? = nil) -> Double? {
        switch m ?? metric {
        case .recovery: d.recovery.map(Double.init); case .sleep_hours: d.sleepMin; case .sleep_score: d.sleepScore; case .strain: s.strain(d)
        case .deep_sleep: d.metric?.deepMin; case .rem_sleep: d.metric?.remMin
        default: Self.signal(m ?? metric).flatMap { s.value($0, d) }
        }
    }
}
