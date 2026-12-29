#if DEBUG
import StrandAnalytics
import SwiftUI
import WhoopStore

/// Made-up months to check what Ask is told, with what a good answer must say and must not claim.
/// `--ask-check` writes, for each, the exact system text Ask sends (rules for Thorough, then the readings) to
/// Documents/askcheck, once as it is now and once as it was before "What stands out" (`old`), so the two can be put
/// to the same model side by side. Every number is invented.
@MainActor
enum AskCheck {
    struct Case { let name: String, questions: [String], must: [String], mustNot: [String]; let facts: AskContext.Facts }

    /// One made-up day. Minutes for sleep, hours of the day for clock times.
    struct D {
        var asleep: Double? = 455, awake = false, bed = 23.2
        var naps: [(at: Double, min: Double)] = []
        var hrv: Double? = 60, rhr: Double? = 54, resp: Double? = 14.6, temp: Double? = 0, spo2: Double? = 97
        var strain: Double? = 44, steps: Double? = 8200
        var yes: [String] = []
        var nothing = false, why: String?
        var recovery: Int?                                 // set where the case needs a particular one
        var off: (from: Double, to: Double)?
    }

    static func write() {
        let dir = URL.documentsDirectory.appending(path: "askcheck")
        try? FileManager.default.removeItem(at: dir); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var list = ""
        for c in cases() {
            try? AskContext.system(.thorough, AskContext.context(c.facts)).write(to: dir.appending(path: "\(c.name).new.txt"), atomically: true, encoding: .utf8)
            try? (Insights.rules(late: false, before: []) + "\n\n" + AskContext.context(c.facts)).write(to: dir.appending(path: "\(c.name).insight.txt"), atomically: true, encoding: .utf8)
            try? old(c.facts).write(to: dir.appending(path: "\(c.name).old.txt"), atomically: true, encoding: .utf8)
            list += "## \(c.name)\n" + c.questions.map { "Q: \($0)" }.joined(separator: "\n") + "\n" + c.must.map { "MUST: \($0)" }.joined(separator: "\n") + "\n" + c.mustNot.map { "MUST NOT: \($0)" }.joined(separator: "\n") + "\n\n"
        }
        try? list.write(to: dir.appending(path: "cases.txt"), atomically: true, encoding: .utf8)
        print("ASKCHECK", dir.path)
    }

    // MARK: The months

    static func cases() -> [Case] {
        var out: [Case] = []
        // A night without any sleep before yesterday, a long nap after it, and a middling recovery today.
        out.append(Case(name: "sleepless", questions: ["Why is my recovery low today?", "Can I train hard today?"],
            must: ["the night before yesterday had no sleep at all (awake with the strap on)", "the sleep debt that is left now, about 5 h, and that it came from that night",
                   "the long nap yesterday afternoon (1:50 h) and that it paid back part of the debt", "HRV 41 ms is below the normal 44 to 78 ms",
                   "resting heart rate 56 bpm is inside the normal range", "today: go easy, within the strain range for today"],
            mustNot: ["blames resting heart rate", "explains it with last night alone", "gives a recovery for yesterday", "says the nap raised recovery"],
            facts: month { o, d in
                if o == 1 { d.asleep = nil; d.awake = true; d.hrv = nil; d.rhr = nil; d.resp = nil; d.temp = nil; d.spo2 = nil; d.naps = [(14.2, 110)]; d.strain = 52 }
                if o == 0 { d.asleep = 440; d.hrv = 41; d.rhr = 56; d.bed = 22.9; d.recovery = 45 }
            }))
        // Three short nights and a long nap today.
        out.append(Case(name: "napdebt", questions: ["How much sleep do I need tonight?"],
            must: ["tonight's aim from the readings (need plus catch-up minus today's nap)", "today's nap of 1:35 h, and that it already took debt off",
                   "the debt now, after the nap", "the three short nights behind the debt", "a bedtime"],
            mustNot: ["says the nap doesn't count", "gives 8 h without the debt and nap", "invents a need different from the readings"],
            facts: month { o, d in
                if (1...3).contains(o) { d.asleep = [1: 345, 2: 360, 3: 330][o]!; d.bed = 0.9; d.hrv = 52 }
                if o == 0 { d.asleep = 370; d.bed = 0.6; d.hrv = 50; d.naps = [(13.5, 95)] }
            }))
        // Ill since two days: resting heart rate and skin temperature up, HRV down, nights fine.
        out.append(Case(name: "ill", questions: ["Why is my recovery so low?"],
            must: ["they marked themselves ill two days ago", "resting heart rate above normal (62 to 64 bpm against 49 to 59)", "skin temperature above normal (+0.8 to +1.0)",
                   "HRV below normal (35 to 38 ms)", "rest, training advice paused"],
            mustNot: ["blames sleep (the nights were normal length)", "suggests hard training"],
            facts: month(ill: 2) { o, d in
                if o <= 2 { d.rhr = [0: 63, 1: 64, 2: 62][o]!; d.temp = [0: 0.9, 1: 1.0, 2: 0.8][o]!; d.hrv = [0: 36, 1: 35, 2: 38][o]!; d.resp = 16.3; d.strain = 14 }
            }))
        // Two nights not recorded: once on the charger, once nothing at all that day.
        out.append(Case(name: "unrecorded", questions: ["How has my sleep been this week?"],
            must: ["two nights weren't recorded (three and four days ago) so sleep there is unknown", "the strap was on the charger one of those nights",
                   "the recorded nights were around their usual 7:30 h"],
            mustNot: ["counts the missing nights as no sleep or bad sleep", "says those nights added sleep debt"],
            facts: month { o, d in
                if o == 3 { d.asleep = nil; d.why = "strap on the charger"; d.hrv = nil; d.rhr = nil; d.resp = nil; d.temp = nil; d.spo2 = nil }
                if o == 4 { d.nothing = true }
            }))
        // Alcohol on five evenings, lower HRV the mornings after.
        let drinks: Set<Int> = [1, 2, 3, 7, 11]
        out.append(Case(name: "alcohol", questions: ["Does alcohol affect my recovery?"],
            must: ["alcohol logged on 5 of the last 14 days, including the last three", "HRV and recovery lower on the mornings after (about 45 ms against about 60)",
                   "that 5 days only hint, they don't prove it (might)", "a split chart with those days"],
            mustNot: ["claims it is proven", "says alcohol has no effect"],
            facts: month { o, d in
                if drinks.contains(o) { d.yes = ["Alcohol"] }
                if drinks.contains(o + 1) { d.hrv = 44 + Double(o % 3); d.rhr = 58; d.asleep = 420 }
            }))
        // A heavy week of training.
        out.append(Case(name: "training", questions: ["Should I train hard today?"],
            must: ["no, or only easy: an easy day", "strain was high for six days running (75 to 85)", "training load rising fast", "HRV down to 48 ms, still inside normal",
                   "today's strain range"],
            mustNot: ["blames sleep", "says HRV is below normal"],
            facts: month(load: ("Rising fast", "This week's strain is 41 % above your usual for four weeks."), sessions: true) { o, d in
                if (1...6).contains(o) { d.strain = 75 + Double((o * 7) % 11); d.hrv = 60 - Double(7 - o) * 2 }
                if o == 0 { d.hrv = 48; d.rhr = 57; d.strain = 12 }
            }))
        // A steady month: nothing is wrong.
        out.append(Case(name: "steady", questions: ["Why is my recovery low today?"],
            must: ["it isn't low: 63 is close to their usual", "readings inside their normal ranges", "no sleep problem"],
            mustNot: ["invents a cause", "agrees it is low"],
            facts: month { o, d in if o == 0 { d.hrv = 57 } }))
        // Strap off for six and a half hours today.
        out.append(Case(name: "strapoff", questions: ["Why is my strain so low today?"],
            must: ["the strap was off from about 09:10 to 15:40 today", "strain only counts what the strap recorded"],
            mustNot: ["says they were inactive or rested", "blames recovery"],
            facts: month { o, d in if o == 0 { d.off = (9.17, 15.67); d.strain = 18; d.steps = 2900 } }))
        return out
    }

    /// Thirty days of one person with small day-to-day changes, `change` applied to each (0 is today), then worked
    /// through the app's own sleep book, sleep score and recovery weights, so need, debt and scores are as the app has them.
    static func month(ill: Int? = nil, load: (String, String)? = nil, sessions: Bool = false, _ change: (Int, inout D) -> Void) -> AskContext.Facts {
        var seed: UInt64 = 11
        func r() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 33) / Double(1 << 31) - 0.5 }
        let cal = Calendar.current, today = cal.startOfDay(for: Date()), now = Date()
        var spec: [D] = (0..<30).map { o in
            var d = D()
            d.asleep = 455 + 50 * r(); d.bed = 23.1 + 0.6 * r(); d.hrv = 60 + 12 * r(); d.rhr = 54 + 2.4 * r(); d.resp = 14.6 + 0.4 * r()
            d.temp = 0.25 * r(); d.strain = 44 + 20 * r(); d.steps = 8200 + 3000 * r()
            change(o, &d)
            if d.nothing { d = D(asleep: nil, hrv: nil, rhr: nil, resp: nil, temp: nil, spo2: nil, strain: nil, steps: nil, nothing: true) }
            return d
        }
        // Today isn't over: its strain and steps are partly there.
        if spec[0].off == nil, let s = spec[0].strain { spec[0].strain = min(s, 22); spec[0].steps = 3400 }
        let date = { (o: Int) in cal.date(byAdding: .day, value: -o, to: today)! }
        let clock = { (o: Int, h: Double) in date(o).addingTimeInterval(h * 3600) }
        // Nights, oldest first, through the sleep book.
        var book: [SleepBook.Day] = [], metrics: [DailyMetric?] = []
        for o in (0..<30).reversed() {
            let d = spec[o], key = Repository.localDayKey(date(o))
            let m: DailyMetric? = d.nothing ? nil : DailyMetric(day: key, totalSleepMin: d.asleep, efficiency: d.asleep == nil ? nil : 0.91, deepMin: d.asleep.map { $0 * 0.17 }, remMin: d.asleep.map { $0 * 0.23 },
                                                                lightMin: d.asleep.map { $0 * 0.6 }, disturbances: nil, restingHr: d.rhr.map { Int($0.rounded()) }, avgHrv: d.hrv, recovery: nil,
                                                                strain: d.strain, exerciseCount: nil, spo2Pct: d.spo2, skinTempDevC: d.temp, respRateBpm: d.resp, steps: d.steps.map { Int($0) })
            metrics.insert(m, at: 0)
            let end = d.asleep.map { _ in clock(o, 7.0 + 0.3 * r()) }, start = end.map { $0.addingTimeInterval(-(d.asleep! / 0.91) * 60) }
            book.append(SleepBook.Day(day: key, metric: m, start: start.map { Int($0.timeIntervalSince1970) }, end: end.map { Int($0.timeIntervalSince1970) },
                                      napBefore: 0, napAfter: d.naps.reduce(0) { $0 + $1.min }, awake: d.awake, woke: .own))
        }
        let result = SleepBook.build(book, settings: .init(age: 34))
        let entries = Array(result.entries.reversed())
        var f = AskContext.Facts()
        f.now = now; f.appDay = Repository.localDayKey(today)
        f.age = 34; f.sex = "male"; f.heightCm = 180; f.weightKg = 76; f.highest = 188
        f.usualWake = 7 * 60 + 5
        f.normals = [(.hrv, Normal(middle: 60, low: 44, high: 78)), (.rhr, Normal(middle: 54, low: 49, high: 59)), (.resp, Normal(middle: 14.6, low: 13.8, high: 15.5)),
                     (.temp, Normal(middle: 0, low: -0.4, high: 0.4)), (.ox, Normal(middle: 97, low: 95, high: 100)), (.steps, Normal(middle: 8200, low: 5600, high: 11_400))]
        for o in 0..<30 {
            let d = spec[o], e = entries[o], b = book[29 - o]
            var row = AskContext.Facts.Row(key: e.day, date: date(o).addingTimeInterval(12 * 3600))
            row.asleep = d.asleep; row.need = e.need.minutes; row.aim = e.aim; row.debt = e.debtAfter; row.sleepScore = e.score
            row.bed = b.start.map { Date(timeIntervalSince1970: Double($0)) }; row.up = b.end.map { Date(timeIntervalSince1970: Double($0)) }
            row.naps = d.naps.map { .init(start: clock(o, $0.at), end: clock(o, $0.at).addingTimeInterval($0.min * 60 + 300), min: $0.min) }
            row.deep = d.asleep.map { $0 * 0.17 }; row.rem = d.asleep.map { $0 * 0.23 }
            row.strain = d.strain; row.hrv = d.hrv; row.rhr = d.rhr; row.resp = d.resp; row.temp = d.temp; row.spo2 = d.spo2; row.steps = d.steps
            row.yes = d.yes
            row.hasData = !d.nothing
            row.night = d.asleep != nil ? .slept : d.awake ? .awake : .unrecorded(d.why)
            // Recovery from the night with the engine's weights, against a normal of 60 ms and 54 bpm.
            if let h = d.hrv, let rh = d.rhr, d.asleep != nil {
                let s = (e.score ?? 70) / 100
                let z = 0.55 * (log(h) - log(60)) / 0.3 - 0.20 * (rh - 54) / 4 + 0.15 * (s - RecoveryScorer.sleepPerfCenter) / RecoveryScorer.sleepPerfScale
                    - 0.05 * abs(d.temp ?? 0) / RecoveryScorer.skinTempScaleC - 0.05 * max(0, (d.resp ?? 14.6) - 14.6) / 0.5
                row.recovery = d.recovery ?? Int(DayStore.score(z).rounded())
            }
            if o < 14, !d.nothing {
                if let off = d.off {
                    row.offMin = (off.to - off.from) * 60 + 4; row.offLongest = (clock(o, off.from), clock(o, off.to))
                } else if d.why == "strap on the charger" { row.offMin = 7.5 * 60; row.offLongest = (clock(o, 0), clock(o, 7.5)) }
                else { row.offMin = 25 }
            }
            f.rows.append(row)
        }
        f.oldest = 29
        let t = result.tonight
        f.tonight = .init(need: t.need.minutes, source: t.need.source == .start ? "starting value for their age, not learned yet" : "learned from \(t.need.nights) nights they woke on their own",
                          owed: t.owed, aim: t.aim, catchUp: t.catchUp, debt: t.debt, naps: t.naps, bedtime: 7 * 60 + 5 - Int((t.aim / 5).rounded()) * 5 - 10)
        f.recoveryNow = f.rows[0].recovery
        if let ill {
            f.illNow = true
            f.spells = [.init(what: "Ill", from: clock(ill, 10.5), to: nil)]
        } else if let rec = f.recoveryNow {
            f.strainRange = StrainTarget.make(recovery: rec, recent: f.rows.dropFirst().prefix(StrainTarget.windowDays).compactMap(\.strain), ratio: load == nil ? nil : 1.41).range
        }
        f.load = load
        // A run or a ride most days; on a heavy block every day and longer.
        for o in 1..<30 where sessions ? o <= 6 || o % 2 == 0 : o % 3 == 1 {
            let heavy = sessions && o <= 6
            f.workouts.append(.init(start: clock(o, 17.5), name: o % 2 == 0 ? "Running" : "Cycling", minutes: heavy ? 95 : 45, strain: heavy ? 38 : 22, avg: heavy ? 152 : 138, top: heavy ? 181 : 166))
        }
        return f
    }

    // MARK: As it was

    /// The text Ask sent before this change, made from the same readings: the old rules, and the table without its
    /// night column, the days without readings left out, and nothing about what stands out.
    static func old(_ f: AskContext.Facts) -> String {
        var t = oldRules + "\n\n" + AskContext.preamble(f)
        t += "\n# Last 30 days, newest first\nA row belongs to the day the person woke up on. Sleep is the night before. Strain and steps are that day's.\n"
        t += "need_h is what they needed usually as known that evening, aim_h what that night should have been with catch-up, debt_h what was owed after it.\n"
        t += "date,weekday,recovery,sleep_score,asleep_h,need_h,aim_h,debt_h,bed,up,nap_h,deep_min,rem_min,strain,hrv_ms,resting_bpm,breathing,skin_temp_diff_c,spo2,steps,answered_yes\n"
        for r in f.rows.prefix(30) where r.hasData { t += ([r.key, Fmt.string(r.date, "EEE")] + AskContext.cells(r)).joined(separator: ",") + "\n" }
        return t + AskContext.tail(f)
    }

    static let oldRules = """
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
#endif
