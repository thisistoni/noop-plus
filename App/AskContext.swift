import StrandAnalytics
import SwiftUI
import WhoopStore

/// What Ask sends along with a question: the readings as plain tables, what stands out in them, and how to answer.
@MainActor
enum AskContext {
    /// Everything the text is made from, read from the store once. Kept apart from the words, so made-up days
    /// (`AskCheck`, DEBUG) go through exactly the same text as real ones.
    struct Facts {
        struct Nap { var start: Date, end: Date, min: Double }
        /// What the night before a day was. `unrecorded` carries why, as far as the readings show it.
        enum Night: Equatable { case slept, awake, unrecorded(String?) }
        struct Row {
            var key: String, date: Date
            var recovery: Int?, sleepScore: Double?, asleep: Double?
            var need: Double?, aim: Double?, debt: Double?           // the night as the sleep book knew it then
            var bed: Date?, up: Date?
            var naps: [Nap] = []
            var deep: Double?, rem: Double?, strain: Double?, hrv: Double?, rhr: Double?, resp: Double?, temp: Double?, spo2: Double?, steps: Double?
            var yes: [String] = []                                   // journal answers, as habit names
            var night = Night.slept
            var hasData = true                                       // a metric or a night
            var offMin: Double?                                      // minutes without heart rate that day; nil when not read
            var offLongest: (from: Date, to: Date)?
            func value(_ s: Signal) -> Double? { switch s { case .hrv: hrv; case .rhr: rhr; case .resp: resp; case .temp: temp; case .ox: spo2; case .steps: steps } }
        }
        struct Tonight { var need: Double, source: String, owed: Double, aim: Double, catchUp: Double, debt: Double, naps: Double, bedtime: Int? }
        struct Spell { var what: String, from: Date, to: Date?; var ill: Bool { Spells.kind(what) == .ill }; var shift: Bool { Spells.kind(what) == .shift } }
        struct Workout { var start: Date, name: String, minutes: Double, strain: Double?, avg: Int?, top: Int? }

        var now = Date(), appDay: String?
        var age = 0, sex = "", heightCm = 0.0, weightKg = 0.0, highest = 190.0
        var recoveryNow: Int?, strainRange: ClosedRange<Int>?
        var illNow = false, shiftNow = false
        var onNow: [String] = []                                     // their own lasting things that are on now ("On holiday")
        var spells: [Spell] = []
        var usualWake: Int?
        var tonight: Tonight?
        var normals: [(Signal, Normal)] = []
        var rows: [Row] = []                                         // index is days ago
        var oldest = 0
        var workouts: [Workout] = []
        var marks: [(at: Date, note: String)] = []                   // the last three weeks; logged things have a note
        var load: (title: String, line: String)?
        var fitness: (age: Double, vo2: Double?)?
        var heart: [String] = []                                     // the hourly lines for today and yesterday
        func normal(_ s: Signal) -> Normal? { normals.first { $0.0 == s }?.1 }
    }

    /// The rules for how deep to go, then the readings.
    static func system(_ depth: Depth, _ context: String) -> String { rules(depth) + "\n\n" + context }

    static func facts(_ store: DayStore, _ model: AppModel) async -> Facts {
        var f = Facts()
        let p = model.profile, now = Date()
        f.now = now; f.appDay = store.today?.key
        f.age = p.age; f.sex = p.sex; f.heightCm = p.heightCm; f.weightKg = p.weightKg; f.highest = store.highest
        f.recoveryNow = store.today?.recovery; f.strainRange = store.target(store.today)?.range
        f.illNow = SpellStore.shared.ill != nil; f.shiftNow = SpellStore.shared.shift != nil
        let since = now.addingTimeInterval(-14 * 86_400).timeIntervalSince1970
        // Ill, night shift and their own lasting things, by the names on their list.
        for (name, all) in SpellStore.shared.stretches() {
            for s in all where (s.end ?? .infinity) > since {
                f.spells.append(.init(what: name, from: Date(timeIntervalSince1970: s.start), to: s.end.map { Date(timeIntervalSince1970: $0) }))
            }
            if Spells.kind(name) == nil, all.contains(where: \.open) { f.onNow.append(name) }
        }
        f.usualWake = store.usualWake
        if let n = store.tonight {
            let src = n.need.source == .own ? "set by them" : n.need.source == .start ? "starting value for their age, not learned yet" : "learned from \(n.need.nights) nights they woke on their own"
            f.tonight = .init(need: n.need.minutes, source: src, owed: n.owed, aim: n.aim, catchUp: n.catchUp, debt: n.debt, naps: n.naps, bedtime: store.bedtime)
        }
        f.normals = Signal.allCases.compactMap { s in store.normal(s).map { (s, $0) } }
        f.oldest = store.oldest

        let diary = Dictionary(grouping: await model.repo.journalEntries(days: 45).filter(\.answeredYes), by: \.day)
        let at = { (t: Int) in Date(timeIntervalSince1970: TimeInterval(t)) }
        for d in store.days.prefix(30 + 26 * 7) {
            let m = d.metric
            var r = Facts.Row(key: d.key, date: d.date)
            r.recovery = d.recovery; r.sleepScore = d.sleepScore; r.asleep = d.sleepMin
            if let b = d.book { r.need = b.need.minutes; r.aim = b.aim; r.debt = b.debtAfter }
            r.bed = d.night.map { at($0.start) }; r.up = d.night.map { at($0.end) }
            r.naps = d.naps.map { .init(start: at($0.start), end: at($0.end), min: $0.asleepMin) }
            r.deep = m?.deepMin; r.rem = m?.remMin; r.strain = store.strain(d); r.hrv = m?.avgHrv
            r.rhr = store.value(.rhr, d); r.resp = m?.respRateBpm; r.temp = store.value(.temp, d); r.spo2 = m?.spo2Pct; r.steps = store.value(.steps, d)
            r.yes = (diary[d.key] ?? []).map { Habit.label($0.question) }
            r.hasData = !d.isEmpty
            if d.night == nil {
                if store.awakeNights.contains(d.key) { r.night = .awake }
                else if d.offset < 15 {
                    // Why there's no night, as the score pages say it (`NoScore`).
                    await store.lookWhy(d)
                    switch store.noScore(.sleep, d) {
                    case .charging: r.night = .unrecorded("strap on the charger")
                    case .battery: r.night = .unrecorded("battery ran out")
                    case .off: r.night = .unrecorded("strap off")
                    case .syncing: r.night = .unrecorded("not synced yet")
                    default: r.night = .unrecorded(nil)
                    }
                } else { r.night = .unrecorded(nil) }
            }
            // Long stretches without heart rate, the same count the server gets (`DayStore.unworn`).
            if d.offset < 14, !d.isEmpty || d.offset == 0 {
                let c = Calendar.current, a = Int(c.startOfDay(for: d.date).timeIntervalSince1970), b = min(a + 86_400, Int(now.timeIntervalSince1970))
                let ts = await model.repo.hrBuckets(from: a, to: b - 1, bucketSeconds: 60).map(\.ts)
                if !ts.isEmpty {
                    let u = DayStore.unworn(ts, from: a, to: b)
                    r.offMin = u.minutes; r.offLongest = u.longest.map { (at($0.lowerBound), at($0.upperBound)) }
                }
            }
            f.rows.append(r)
        }
        f.workouts = store.workouts.filter { $0.start > now.addingTimeInterval(-45 * 86_400) }.prefix(60)
            .map { .init(start: $0.start, name: $0.name, minutes: $0.minutes, strain: $0.row.strain, avg: $0.row.avgHr, top: $0.row.maxHr) }
        f.marks = model.moments.filter { $0 > now.addingTimeInterval(-21 * 86_400) }.suffix(40).map { ($0, Moments.shared.note($0)) }
        f.load = store.load.map { ($0.title, $0.line) }
        f.fitness = store.fitness().map { ($0.age, $0.vo2) }
        for o in [0, 1] {
            guard let d = store.day(o) else { continue }
            await store.loadDetail(o)
            guard let h = store.details[d.key]?.heart, h.low != nil else { continue }
            f.heart.append("Average heart rate per hour, \(h.zoom.columns) hours from \(Fmt.string(Date(timeIntervalSince1970: Double(h.from)), "yyyy-MM-dd HH:mm")): " + h.columns.map { $0.bpm > 0 ? "\($0.bpm)" : "-" }.joined(separator: " "))
        }
        return f
    }

    /// The readings, without the rules.
    static func context(_ f: Facts) -> String {
        var t = preamble(f)
        t += "\n# What stands out, last 14 days\n" + standOut(f) + "\n"
        t += "\n# Last 30 days, newest first\nA row belongs to the day the person woke up on. Sleep is the night before. Strain, steps and logged_that_day are that day's, so they come after that row's recovery and night and can't have changed them. logged_day_before is what they logged the day before: to see what something does, compare the recovery, HRV and sleep of rows with and without it there.\n"
        t += "night says what the night before was: slept, awake all night with the strap on, or not recorded and why. need_h is what they needed usually as known that evening, aim_h what that night should have been with catch-up, debt_h what was owed after it. nap_h is sleep outside the night that day.\n"
        t += "date,weekday,night,recovery,sleep_score,asleep_h,need_h,aim_h,debt_h,bed,up,nap_h,deep_min,rem_min,strain,hrv_ms,resting_bpm,breathing,skin_temp_diff_c,spo2,steps,logged_that_day,logged_day_before\n"
        // Every day from the first one with readings: a day with nothing in it says so instead of going missing.
        for r in f.rows.prefix(min(30, f.oldest + 1)) {
            var c: [String] = [r.key, Fmt.string(r.date, "EEE"), nightWords(r)]
            c += cells(r)
            c.append(dayBefore(r, f))
            t += c.joined(separator: ",") + "\n"
        }
        return t + tail(f)
    }

    /// What was logged and answered the day before, the only things that can have changed this row's night and morning.
    /// A tap before 4 in the morning still belongs to the evening.
    static func dayBefore(_ r: Facts.Row, _ f: Facts) -> String {
        let c = Calendar.current
        guard let d = c.date(byAdding: .day, value: -1, to: r.date) else { return "" }
        var all = Set(f.rows.first { $0.key == Glance.key(d) }?.yes ?? [])
        for m in f.marks where !m.note.isEmpty && c.isDate(m.at.addingTimeInterval(-4 * 3600), inSameDayAs: d) { all.insert(Tags.shared.tag(m.note)) }
        return all.sorted().map { $0.replacingOccurrences(of: ",", with: "") }.joined(separator: " / ")
    }

    static func nightWords(_ r: Facts.Row) -> String {
        switch r.night {
        case .awake: return "awake all night with the strap on"
        case _ where !r.hasData: return "nothing recorded"
        case .slept: return "slept"
        case .unrecorded(let why): return why.map { "not recorded: \($0)" } ?? "not recorded"
        }
    }

    /// The row from recovery to the journal, as the table has always had it.
    static func cells(_ r: Facts.Row) -> [String] {
        var c: [String] = [int(r.recovery.map(Double.init)), int(r.sleepScore), r.asleep.map(Fmt.hm) ?? ""]
        c += [r.need.map(Fmt.hm) ?? "", r.aim.map(Fmt.hm) ?? "", r.debt.map(Fmt.hm) ?? ""]
        c += [r.bed.map { Fmt.string($0, "HH:mm") } ?? "", r.up.map { Fmt.string($0, "HH:mm") } ?? ""]
        c.append(r.naps.isEmpty ? "" : Fmt.hm(r.naps.reduce(0) { $0 + $1.min }))
        c += [int(r.deep), int(r.rem), int(r.strain), int(r.hrv), int(r.rhr)]
        c.append(r.resp.map { String(format: "%.1f", $0) } ?? "")
        c.append(r.temp.map { String(format: "%.1f", $0) } ?? "")
        c += [int(r.spo2), int(r.steps)]
        c.append(r.yes.map { $0.replacingOccurrences(of: ",", with: "") }.joined(separator: " / "))
        return c
    }

    /// Who they are, now, their need and debt, and their normal ranges.
    static func preamble(_ f: Facts) -> String {
        var t = "# Now\n\(Fmt.string(f.now, "EEEE, yyyy-MM-dd HH:mm"))\n"
        if let k = f.appDay, k != Glance.key(f.now) { t += "It's after midnight, so the app still counts this as \(k). That row is today, and its night is last night.\n" }
        t += "Person: \(f.age) years, \(f.sex), \(Int(f.heightCm)) cm, \(Int(f.weightKg)) kg. Highest heart rate \(Int(f.highest)) bpm.\n"
        if let r = f.recoveryNow, let a = f.strainRange { t += "Strain that suits today, from their own last four weeks and recovery: \(r < 34 ? "under \(a.upperBound)" : "\(a.lowerBound) to \(a.upperBound)").\n" }
        if f.illNow { t += "They marked themselves ill, so training advice is paused.\n" }
        if f.shiftNow { t += "They are working night shifts.\n" }
        if !f.onNow.isEmpty { t += "Marked as on now, until they end it: \(f.onNow.map { "\"\($0)\"" }.joined(separator: ", ")).\n" }
        if let w = f.usualWake { t += "Usually gets up at \(Fmt.clock(minutes: w)).\n" }
        if let n = f.tonight {
            t += "Sleep need, what they usually need: \(Fmt.hours(n.need)) (\(n.source)).\n"
            t += "Sleep debt now: \(Fmt.hours(n.owed)), naps since last night already taken off. Tonight's aim, need plus catch-up: \(Fmt.hours(n.aim)) (need \(Fmt.hours(n.need)), plus \(Fmt.hours(n.catchUp)) to catch up, which is half of this morning's debt of \(Fmt.hours(n.debt)) and 1 h at most, minus \(Fmt.hours(n.naps)) of naps, at least 6 h)\(n.bedtime.map { ", in bed by \(Fmt.clock(minutes: $0))" } ?? "").\n"
        }
        let n = f.normals.map { s, x in "\(s.name) \(s.text(x.low)) to \(s.text(x.high)) \(s.unit)" }
        if !n.isEmpty { t += "Normal ranges: " + n.joined(separator: "; ") + ".\n" }
        return t
    }

    /// Weeks before, workouts, moments, load, fitness and the heart rate by the hour.
    static func tail(_ f: Facts) -> String {
        var t = ""
        if f.oldest > 30 {
            t += "\n# Before that, weekly averages\nweek_ending,recovery,asleep_h,strain,hrv_ms,resting_bpm\n"
            for w in 0..<26 {
                let ds = f.rows.dropFirst(30 + w * 7).prefix(7).filter(\.hasData)
                guard let x = ds.first else { continue }
                var c: [String] = [x.key, int(mean(ds.compactMap { $0.recovery.map(Double.init) }))]
                c.append(mean(ds.compactMap(\.asleep)).map(Fmt.hm) ?? "")
                c += [int(mean(ds.compactMap(\.strain))), int(mean(ds.compactMap(\.hrv))), int(mean(ds.compactMap(\.rhr)))]
                t += c.joined(separator: ",") + "\n"
            }
        }
        if !f.workouts.isEmpty {
            t += "\n# Workouts, newest first\nstart,sport,minutes,strain,average_bpm,highest_bpm\n"
            for x in f.workouts { t += "\(Fmt.string(x.start, "yyyy-MM-dd HH:mm")),\(x.name),\(Int(x.minutes)),\(int(x.strain)),\(x.avg.map(String.init) ?? ""),\(x.top.map(String.init) ?? "")\n" }
        }
        if !f.marks.isEmpty {
            t += "\n# Moments they marked\n"
            for m in f.marks { t += "\(Fmt.string(m.at, "yyyy-MM-dd HH:mm")) \(m.note.isEmpty ? "no note" : m.note)\n" }
        }
        if let l = f.load { t += "\nTraining load: \(l.title). \(l.line)\n" }
        if let x = f.fitness { t += "Fitness age: \(Int(x.age.rounded()))\(x.vo2.map { ", VO2 max about \(Int($0.rounded()))" } ?? "").\n" }
        for h in f.heart { t += "\n" + h + "\n" }
        return t
    }

    // MARK: What stands out

    /// The last two weeks in plain sentences, worked out here so the AI doesn't have to find them in the table:
    /// nights without sleep or without readings, short nights, the debt, long naps, readings outside the normal range,
    /// what was logged, being ill or on nights, and the strap off for hours. Only what there is.
    static func standOut(_ f: Facts) -> String {
        let window = Array(f.rows.prefix(min(14, f.oldest + 1)))
        let day = { (r: Facts.Row) in Fmt.string(r.date, "EEE yyyy-MM-dd") }
        var out: [String] = []
        let awake = window.filter { $0.night == .awake }
        if !awake.isEmpty { out.append("No sleep at all the night before \(list(awake.map(day))): awake all night with the strap on.") }
        let missing = window.enumerated().compactMap { i, r -> String? in
            guard case .unrecorded(let why) = r.night, !(i == 0 && why == "not synced yet") else { return nil }
            return day(r) + (!r.hasData ? " (nothing recorded that day)" : why.map { " (\($0))" } ?? "")
        }
        if !missing.isEmpty { out.append("Nights not recorded, sleep unknown: the night before \(list(missing)).") }
        // An hour and a half short of the need: well past an ordinary night's spread.
        let short = window.filter { r in r.asleep.map { $0 < (r.need ?? 480) - 90 } ?? false }
        if !short.isEmpty { out.append("Short nights: " + list(short.map { "\(Fmt.hours($0.asleep!)) before \(day($0)) (need \(Fmt.hours($0.need ?? 480)))" }) + ".") }
        if let t = f.tonight {
            let peak = window.compactMap { r in r.debt.map { (r, $0) } }.max { $0.1 < $1.1 }
            if t.owed >= 30 || (peak?.1 ?? 0) >= 120 {
                var s = "Sleep debt now: \(Fmt.hours(t.owed))" + (t.naps > 0 ? ", after \(Fmt.hours(t.naps)) of naps today." : ".")
                if let p = peak, p.1 >= 120, p.1 > t.owed + 15 { s += " Highest in these two weeks: \(Fmt.hours(p.1)), after the night before \(day(p.0))." }
                out.append(s)
            }
        }
        let naps = window.flatMap { r in r.naps.filter { $0.min >= 60 }.map { "\(Fmt.hours($0.min)) on \(day(r)), \(Fmt.string($0.start, "HH:mm")) to \(Fmt.string($0.end, "HH:mm"))" } }
        if !naps.isEmpty { out.append("Naps of an hour or more: \(list(naps)).") }
        // Days of "a big day" strain (`Say.load`), so a hard block isn't summed up as nothing standing out.
        let big = window.compactMap { r in r.strain.flatMap { $0 >= 67 ? "\(Int($0.rounded())) on \(day(r))" : nil } }
        if big.count >= 2 { out.append("Big strain days, 67 or more: \(list(big)).") }
        for s in [Signal.hrv, .rhr, .resp, .temp, .ox] {
            guard let n = f.normal(s) else { continue }
            for low in [true, false] {
                let hits = window.compactMap { r in r.value(s).flatMap { v in (low ? v < n.low : v > n.high) ? "\(s.text(v)) \(s.unit) on \(day(r))" : nil } }
                if !hits.isEmpty { out.append("\(s.name) \(low ? "below" : "above") their normal of \(s.text(n.low)) to \(s.text(n.high)) \(s.unit): \(list(hits)).") }
            }
        }
        // Logged with a tap and answered in the journal, by name.
        let first = window.last.map { Calendar.current.startOfDay(for: $0.date) } ?? f.now
        var logged: [String: Set<String>] = [:]
        for m in f.marks where !m.note.isEmpty && m.at >= first { logged[Tags.shared.tag(m.note), default: []].insert(Fmt.string(m.at, "EEE yyyy-MM-dd")) }
        for r in window { for y in r.yes { logged[y, default: []].insert(day(r)) } }
        if !logged.isEmpty {
            let parts = logged.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }.map { k, v in
                let d = v.sorted { $0.suffix(10) > $1.suffix(10) }             // newest first, by the date after the weekday
                return v.count <= 7 ? "\(k) on \(list(Array(d.reversed())))" : "\(k) on \(v.count) days, last on \(d[0])"
            }
            out.append("Logged: " + parts.joined(separator: "; ") + ".")
        }
        for s in f.spells {
            let from = Fmt.string(s.from, "EEE yyyy-MM-dd HH:mm")
            out.append(s.ill ? "Marked ill \(s.to.map { "from \(from) to \(Fmt.string($0, "EEE yyyy-MM-dd HH:mm"))" } ?? "since \(from), still ill")."
                     : s.shift ? "Working night shifts \(s.to.map { "from \(from) to \(Fmt.string($0, "EEE yyyy-MM-dd"))" } ?? "since \(from)")."
                     : "Marked \"\(s.what)\" \(s.to.map { "from \(from) to \(Fmt.string($0, "EEE yyyy-MM-dd HH:mm"))" } ?? "since \(from), still on").")
        }
        let off = window.compactMap { r -> String? in
            guard let m = r.offMin, m >= 180, let l = r.offLongest, l.to.timeIntervalSince(l.from) >= 7200 else { return nil }
            return "\(Fmt.hours(m)) on \(day(r)), longest \(Fmt.string(l.from, "HH:mm")) to \(Fmt.string(l.to, "HH:mm"))"
        }
        if !off.isEmpty { out.append("Strap off for hours: \(list(off)).") }
        if out.isEmpty { out.append("Nothing stands out: every night was recorded and long enough, little sleep debt, no long naps, readings within their normal ranges, no big strain days, nothing logged.") }
        // Said outright, so a reading that is fine today isn't taken for a cause because it differs from the last few days.
        if let r = window.first {
            let fine = [Signal.hrv, .rhr, .resp, .temp].compactMap { s in r.value(s).flatMap { v in f.normal(s).flatMap { s.holds(v, $0) ? "\(s.name.prefix(1).lowercased() + s.name.dropFirst()) \(s.text(v)) \(s.unit)" : nil } } }
            if !fine.isEmpty { out.append("Inside their normal range today: \(list(fine)).") }
        }
        return out.joined(separator: "\n")
    }
    private static func list(_ x: [String]) -> String { x.count < 2 ? x.first ?? "" : x.dropLast().joined(separator: ", ") + " and " + x.last! }
    static func int(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "" }
    static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    // MARK: Rules

    static func rules(_ depth: Depth) -> String {
        let body = depth == .quick
            ? "- Then an empty line, then at most three short sentences with the reason."
            : """
            - Then an empty line, then the body. For a simple question, or what a word means, at most three short sentences. For "why", "compare", "should I" and planning questions, up to about 150 words in two or three short paragraphs with an empty line between them, each making one point.
            """
        return """
        You answer questions inside Noop+, an app that reads someone's fitness strap. You see their own readings below. Talk to them as "you", like a friend who knows the subject well.

        Before you answer:
        - Look at the last three nights, the sleep debt, naps and "What stands out" first, then explain today's reading with them. A night without sleep or a short night two days ago still matters today.
        - Name the biggest cause first. Never blame a reading that is inside their normal range; say it was normal.
        - If the question takes something for granted that the readings don't show, say so kindly and answer what is true.
        - If they marked themselves ill, say so, and say rest is what helps now, not training.

        How to answer:
        - The first line is the answer itself: one or two short plain sentences, at most 14 words together. The app shows it large.
        \(body)
        - Use their real numbers with units, for example "6:45 h" or "52 ms", and compare with their own normal.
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
        - Recovery compares last night's HRV (more than half of the weight), resting heart rate (about a fifth), sleep score, breathing and skin temperature with the person's own normal.
        - Recovery and the sleep score are worked out from the main night alone. After a night without sleep there is no recovery that morning. Sleep debt isn't part of either formula, but lost sleep can keep HRV low and resting heart rate high for a day or two after.
        - The sleep score is half how long they slept against their usual need, the rest how much of the night they were asleep, how regular their hours were, and a little how much was deep and REM sleep. Those count only for the share of the need they slept, so a short night can't score well.
        - Sleep debt: each night adds what it fell short of their need and takes off what it went over, and what is owed halves every three nights on its own. It never goes above one night's need. A night awake with the strap on counts as no sleep; a night not recorded only lets it fade. Only sleep pays it back: a workout or a rest day doesn't.
        - Naps don't change recovery or the sleep score, for better or worse, but they pay back sleep debt: a nap comes off what is owed at once and shortens tonight's aim. A long nap often shows how much sleep was missing.
        - Tonight's aim is their need plus half the debt, 1 h at most, minus naps since last night, and never under 6 h.
        - Strain grows more slowly the higher it gets, so 100 is almost out of reach. Today's row is still growing.
        - The night column says when a night was awake or not recorded. Any other empty field means it wasn't measured. Never invent a reading. If the readings can't answer the question, say so in the first line and say what would.
        - Few days never prove a cause. Say "might" when you compare a handful of days, and say how many there are.
        - Don't add general warnings. Only if a reading or what they describe sounds urgent, tell them plainly to get medical help.
        """
    }
}

/// One answer, taken apart while it's still arriving.
struct Answer {
    var lead = "", next: [String] = []
    /// The body in paragraphs. Lines within one are joined, so a model that breaks after every sentence still reads as prose.
    var paragraphs: [String] = []
    var chart: ChartSpec?
    var text: String { paragraphs.joined(separator: "\n\n") }

    init(_ raw: String, done: Bool) {
        var lines = raw.replacingOccurrences(of: "**", with: "").components(separatedBy: "\n"), open: [String] = []
        // The last line may still turn into an instruction, so it waits until that's clear.
        if !done, let l = lines.last, !l.isEmpty, ["CHART", "NEXT:"].contains(where: { $0.hasPrefix(String(l.trimmingCharacters(in: .whitespaces).prefix(5))) }) { lines.removeLast() }
        func close() { if !open.isEmpty { paragraphs.append(open.joined(separator: " ")); open = [] } }
        for l in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if l.hasPrefix("CHART") { chart = ChartSpec(l) ?? chart }
            else if l.hasPrefix("NEXT:") { let q = l.dropFirst(5).trimmingCharacters(in: .whitespaces); if !q.isEmpty { next.append(q) } }
            else if lead.isEmpty { lead = l }
            else if l.isEmpty { close() }
            else { open.append(l) }
        }
        close()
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
