import StrandAnalytics
import SwiftUI
import WhoopStore

/// What Ask sends along with a question: the readings as plain tables, and how to answer.
@MainActor
enum AskContext {
    static func build(_ store: DayStore, _ model: AppModel) async -> String {
        let p = model.profile, now = Date()
        var t = rules + "\n\n# Now\n\(Fmt.string(now, "EEEE, yyyy-MM-dd HH:mm"))\n"
        t += "Person: \(p.age) years, \(p.sex), \(Int(p.heightCm)) cm, \(Int(p.weightKg)) kg. Highest heart rate \(Int(store.highest)) bpm.\n"
        if let r = store.today?.recovery { let a = Say.target(r); t += "Strain that suits today: \(r < 34 ? "under \(a.upperBound)" : "\(a.lowerBound) to \(a.upperBound)").\n" }
        if let w = store.usualWake { t += "Usually gets up at \(Fmt.clock(minutes: w)).\n" }
        if let n = store.tonight { t += "Sleep to aim for tonight: \(Fmt.hours(n.totalMin)) (usual \(Fmt.hours(n.baseMin)), plus \(Fmt.hours(n.debtMin)) owed, minus \(Fmt.hours(n.napMin)) of naps, at least 6 h)\(store.bedtime.map { ", in bed by \(Fmt.clock(minutes: $0))" } ?? "").\n" }
        let n = Signal.allCases.compactMap { s in store.normal(s).map { "\(s.name) \(s.text($0.low)) to \(s.text($0.high)) \(s.unit)" } }
        if !n.isEmpty { t += "Normal ranges: " + n.joined(separator: "; ") + ".\n" }

        let diary = Dictionary(grouping: await model.repo.journalEntries(days: 45).filter(\.answeredYes), by: \.day)
        t += "\n# Last 30 days, newest first\nA row belongs to the day the person woke up on. Sleep is the night before. Strain and steps are that day's.\n"
        t += "date,weekday,recovery,sleep_score,asleep_h,bed,up,nap_h,deep_min,rem_min,strain,hrv_ms,resting_bpm,breathing,skin_temp_diff_c,spo2,steps,answered_yes\n"
        for d in store.days.prefix(30) where !d.isEmpty {
            let m = d.metric
            var c: [String] = [d.key, Fmt.string(d.date, "EEE"), int(d.recovery.map(Double.init)), int(d.sleepScore)]
            c.append(d.sleepMin.map(Fmt.hm) ?? "")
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
        return t
    }
    private static func int(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "" }
    private static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    private static let rules = """
    You answer questions inside Noop+, an app that reads someone's fitness strap. You see their own readings below. Talk to them as "you", like a friend who knows the subject well.

    How to answer:
    - The first line is the answer itself: one or two short plain sentences, at most 14 words together. The app shows it large.
    - Then an empty line, then at most three short sentences with the reason, using their real numbers with units, for example "6:45 h" or "52 ms". Compare with their own normal.
    - If a picture of their data helps, add one line on its own: CHART <metric> <from date> <to date> MARK <date> <date>. Metrics: recovery, sleep_hours, sleep_score, strain, hrv, resting_hr, breathing, skin_temp, steps. Dates as yyyy-MM-dd. MARK is optional and highlights the days your answer is about. Seven days is usually right, thirty at most. The app draws it from the stored readings, so don't repeat the values as a list.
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
    enum Metric: String { case recovery, sleep_hours, sleep_score, strain, hrv, resting_hr, breathing, skin_temp, steps }
    let metric: Metric, from: String, to: String, marks: Set<String>

    /// "CHART sleep_hours 2026-12-08 2026-12-14 MARK 2026-12-10"
    init?(_ l: String) {
        let w = l.split(whereSeparator: { " ,".contains($0) }).map(String.init)
        guard w.count >= 4, let m = Metric(rawValue: w[1].lowercased()) else { return nil }
        let dates = w.dropFirst(2).filter { $0.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil }
        guard dates.count >= 2 else { return nil }
        metric = m; from = min(dates[0], dates[1]); to = max(dates[0], dates[1]); marks = Set(dates.dropFirst(2))
    }
    var title: String {
        switch metric {
        case .recovery: "Recovery"; case .sleep_hours: "Time asleep"; case .sleep_score: "Sleep score"; case .strain: "Strain"
        case .hrv: "Heart rate variability, ms"; case .resting_hr: "Resting heart rate, bpm"; case .breathing: "Breathing rate, per min"
        case .skin_temp: "Skin temperature, °C"; case .steps: "Steps"
        }
    }
    var signal: Signal? { switch metric { case .hrv: .hrv; case .resting_hr: .rhr; case .breathing: .resp; case .skin_temp: .temp; case .steps: .steps; default: nil } }
    func text(_ v: Double) -> String { metric == .sleep_hours ? Fmt.hours(v) : signal?.text(v) ?? "\(Int(v.rounded()))" }
    @MainActor func value(_ d: Day, _ s: DayStore) -> Double? {
        switch metric {
        case .recovery: d.recovery.map(Double.init); case .sleep_hours: d.sleepMin; case .sleep_score: d.sleepScore; case .strain: s.strain(d)
        default: signal.flatMap { s.value($0, d) }
        }
    }
}
