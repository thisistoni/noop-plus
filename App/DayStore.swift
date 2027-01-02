import Combine
import StrandAnalytics
import SwiftUI
import WhoopProtocol
import WhoopStore

/// One part of the recovery score, worked out exactly as the engine does it.
struct RecoveryTerm: Identifiable {
    let name: String, detail: String
    let z: Double, weight: Double            // weight is already shared out over the readings that night has
    var adds: Double { z * weight }
    var id: String { name }
}

struct Night {
    let start: Int, end: Int
    let stages: [StageSegment]
    let sessions: [CachedSleepSession]       // the pieces it was recorded in
    /// Sleep added by hand where the strap has no readings yet is stored as one awake block with no efficiency
    /// (it's staged again once readings arrive). Until then the person's word counts: the whole span asleep.
    var unstaged: Bool { !sessions.isEmpty && sessions.allSatisfy { $0.userEdited && $0.efficiency == nil } && stages.allSatisfy { $0.stage == "wake" } }
    var asleepMin: Double {
        if unstaged { return Double(end - start) / 60 }
        return Double(stages.filter { $0.stage != "wake" }.reduce(0) { $0 + $1.end - $1.start }) / 60
    }
    /// Minutes inside the night the strap recorded nothing at all. They count as neither asleep nor awake.
    var unrecordedMin: Double {
        sessions.reduce(0) { sum, s in
            let covered = HypnogramCoverage.coveredSeconds(stagesJSON: s.stagesJSON)
            return covered > 0 ? sum + max(0, Double(s.endTs - s.effectiveStartTs) - covered) : sum
        } / 60
    }

    init(_ s: [CachedSleepSession]) {
        sessions = s
        start = s.map(\.effectiveStartTs).min() ?? 0; end = s.map(\.endTs).max() ?? 0
        stages = s.flatMap { x in (try? JSONDecoder().decode([StageSegment].self, from: Data((x.stagesJSON ?? "").utf8))) ?? [] }
            .sorted { $0.start < $1.start }
    }
}

struct Day: Identifiable {
    let key: String
    let offset: Int                          // days ago
    let date: Date
    let metric: DailyMetric?
    let night: Night?
    let naps: [Night]                        // any other sleep that ended that day
    let recovery: Int?
    let hrvNormal: Double?
    let hrvMorning: Double?
    var terms: [RecoveryTerm]
    /// This night as it was known then: the need, the debt, the aim, the regular hours and the score (`SleepBook`).
    var book: SleepBook.Entry?
    var id: String { key }

    var sleepMin: Double? { metric?.totalSleepMin.flatMap { $0 > 0 ? $0 : nil } }
    var strain: Double? { metric?.strain }
    /// How regular the hours were over the week up to this night, 0 to 1 (`SleepRegularity`). nil: too few nights.
    var regularity: Double? { book?.regularity }
    /// The one sleep score: the same on every page, in recovery and in the stored score.
    var sleepScore: Double? { book?.score }
    var isEmpty: Bool { metric == nil && night == nil }

    /// "Today", "Yesterday", "Friday 11"
    var name: String { offset == 0 ? "Today" : offset == 1 ? "Yesterday" : Fmt.string(date, "EEEE d") }
    var short: String { offset < 2 ? name : Fmt.string(date, "EEE d") }
}

extension NoScore.Why {
    /// A sentence for the score's own page, and Today's line under the scores.
    func line(_ s: NoScore.Score, _ d: Day) -> String {
        let that = d.offset == 0 ? "last night" : "that night"
        switch self {
        case .syncing: return "It appears once your strap has synced."
        case .charging: return "Your strap was on the charger \(that)."
        case .battery: return "Your strap’s battery ran out \(that)."
        case .off: return s == .strain ? "Your strap recorded no heart rate that day." : "Your strap recorded nothing \(that)."
        case .awake: return "No sleep, but your strap was on all night."
        case .short: return "Only \(Fmt.hours(d.sleepMin ?? 0)) asleep, too short to read HRV."
        case .holes: return "Your strap missed \(Fmt.hours(d.night?.unrecordedMin ?? 0)) of the night."
        case .noHRV: return "The night gave no usable HRV."
        case .learning(let n): return "Learning your normal: \(n) of 4 nights."
        case .unknown: return "No score for this day."
        }
    }
    /// A few words under a ring on Today, or nil to keep what it says.
    var few: String? {
        switch self {
        case .syncing, .unknown: nil
        case .charging: "on the charger"
        case .battery: "battery ran out"
        case .off: "strap was off"
        case .awake: "no sleep"
        case .short: "short night"
        case .holes: "gaps in the night"
        case .noHRV: "no HRV"
        case .learning(let n): "\(n) of 4 nights"
        }
    }
}

enum Fmt {
    /// "Breathing rate", "Breathing rate and skin temperature", "HRV, breathing rate and steps"
    static func list(_ names: [String]) -> String {
        let n = names.enumerated().map { i, x in i == 0 || x.dropFirst().first?.isUppercase == true ? x : x.prefix(1).lowercased() + x.dropFirst() }
        return n.count < 2 ? n.first ?? "" : n.dropLast().joined(separator: ", ") + " and " + n.last!
    }
    private static var cache: [String: DateFormatter] = [:]
    static func string(_ d: Date, _ f: String) -> String {
        if let c = cache[f] { return c.string(from: d) }
        let x = DateFormatter(); x.locale = Locale(identifier: "en_GB"); x.dateFormat = f; cache[f] = x
        return x.string(from: d)
    }
    static func clock(_ ts: Int) -> String { string(Date(timeIntervalSince1970: TimeInterval(ts)), "HH:mm") }
    static func clock(minutes m: Int) -> String { let q = (m % 1440 + 1440) % 1440; return String(format: "%02d:%02d", q / 60, q % 60) }
    static func hm(_ min: Double) -> String { let m = Int(min.rounded()); return "\(m / 60):" + String(format: "%02d", m % 60) }
    /// "8:07 h", so a length of time never looks like a time of day. Never split over two lines.
    static func hours(_ min: Double) -> String { hm(min) + "\u{00A0}h" }
    static func signed(_ v: Double, _ d: Int = 0) -> String {
        let s = String(format: "%.\(d)f", abs(v)); return (Double(s) == 0 ? "" : v < 0 ? "−" : "+") + s
    }
    static func span(_ min: Double) -> String {
        let m = Int(min.rounded()); return m == 1 ? "1 minute" : m < 60 ? "\(m) minutes" : m % 60 == 0 ? (m == 60 ? "1 hour" : "\(m / 60) hours") : "\(m / 60) h \(m % 60) min"
    }
}

/// One column in the heart rate chart: an hour, or less when zoomed in.
struct Hour: Equatable {
    enum Kind { case none, awake, sleep, deep, workout }
    var bpm = 0, top = 0, kind = Kind.none      // average and highest
}

/// How much of the day the heart rate chart shows.
enum Zoom: Int, CaseIterable {
    case day, sixHours, hour, tenMinutes
    var step: Int { [3600, 900, 150, 20][rawValue] }
    var columns: Int { self == .tenMinutes ? 30 : 24 }
    var length: Int { step * columns }
    /// Columns between two times on the axis.
    var tick: Int { self == .tenMinutes ? 6 : 4 }
}

/// A stretch of heart rate, ready to draw.
struct HeartWindow: Equatable {
    var zoom = Zoom.day, from = 0
    var columns = [Hour](repeating: Hour(), count: 24)
    var low: Int?, high: Int?, peak: Int?       // peak is when the highest reading was
    var to: Int { from + zoom.length }
}

/// Everything about one day that has to be read from the raw samples.
struct DayDetail {
    var from = 0                             // always a full hour
    var heart = HeartWindow()
    var workouts: [WorkoutRow] = []
    var liveStrain: Double?
    var zones: [Double] = []                 // minutes: below zone 1, then zones 1 to 5
    var resting = 60.0, highest = 190.0
    var built: StrainThroughDay.Result?      // how the strain came together, from midnight on
    var own: [WorkoutRow] = []               // the workouts of the day itself, from midnight to midnight
    var stress: Double?
    var steps: Int?                          // counted fresh for today, the saved number can be an hour old
    var stepLine: StepsThroughDay.Curve?     // today's steps through the day, from the same samples as `steps`
    var stepsUntil = 0                       // when that count was taken
}

/// A day's steps through the day against the usual day of the four weeks before it, in raw ticks.
struct StepsThrough: Equatable {
    var line: StepsThroughDay.Curve?         // the day itself: today from `DayDetail`, a past day from here
    var usual: [Double]?                     // the middle of the days before at each quarter hour; nil under seven days
    var days = 0                             // days with steps among the 28 before
}

@MainActor
final class DayStore: ObservableObject {
    @Published private(set) var days: [Day] = []           // index is days ago
    @Published private(set) var details: [String: DayDetail] = [:]
    @Published private(set) var loaded = false
    @Published private(set) var version = 0                // changes with every rebuild
    @Published private(set) var savedBattery: Double?
    @Published private(set) var workouts: [Workout] = []   // newest first
    @Published private(set) var weekZones: [Double]?       // minutes in each zone over the last seven days
    @Published private(set) var stepsThrough: [String: StepsThrough] = [:]   // by day key
    private var stepsAt: [String: Date] = [:]
    /// Finished days' step curves by strap and midnight, kept between launches with what they were read from.
    private var stepCache: [String: StepCacheEntry]?
    /// The strap counted steps through the day lately. Until a day's curves are read this says what the steps row
    /// will be (a chart or a line of dots), so it doesn't change size when they arrive.
    @Published private(set) var stepsFromStrap = UserDefaults.standard.bool(forKey: "steps.through")
    /// The first moment the strap counted steps. Days before it, from an import, only have totals.
    private var stepsSince = UserDefaults.standard.integer(forKey: "steps.since")
    private var thenCache: [String: (Int, ChargeBaselines.Resolved)] = [:]
    /// The normal each recent day's recovery was scored against, and whether it fell in the warm half of a cycle.
    private var scoredWith: [String: (ChargeBaselines.Resolved, Bool)] = [:]
    private var reading: [String: (version: Int, task: Task<Void, Never>)] = [:]
    private var zoneCache: [String: (strain: Double?, zones: [Double])] = [:]
    var targetMemo: [String: (version: Int, t: StrainTarget.Target?)] = [:]
    /// Each day's resting heart rate while awake (`AwakeResting.day`), read after the rest. Past days are kept.
    @Published var awakeRest: [String: Double] = [:]

    /// What Apple Health counted, by day. Only used where the strap counted nothing.
    @Published private(set) var phoneSteps: [String: Int] = [:]
    @Published var periods: [Int] = [] {                   // first days, as day numbers, oldest first
        didSet { if periods != oldValue, model.repo.loaded { rebuild() } }    // they decide the warm half of the cycle in recovery
    }
    @Published var periodEnds: [Int] = []                  // last days of a period, as day numbers, oldest first
    @Published var rescoring = false         // after sleep was changed by hand
    @Published var found: Draft?                           // looks like a workout, not saved yet

    let model: AppModel
    private var bag = Set<AnyCancellable>()
    /// The coming night: the need, the debt, the catch-up and the aim.
    @Published private(set) var tonight: SleepBook.Plan?
    /// A need someone set themselves, in minutes. It wins over what's learned.
    @Published var ownNeed: Double? = UserDefaults.standard.object(forKey: "sleep.need.own") as? Double {
        didSet { guard ownNeed != oldValue else { return }; UserDefaults.standard.set(ownNeed, forKey: "sleep.need.own"); workOutBook(); version += 1 }
    }
    /// When to be in bed for tonight's aim, to the nearest five minutes, with ten to fall asleep.
    var bedtime: Int? {
        guard let w = wake, let n = tonight else { return nil }
        return w - Int((n.aim / 5).rounded()) * 5 - 10
    }
    /// Minutes from falling asleep until heart rate settled, by day. Read after the rest.
    @Published private(set) var settled: [String: Double] = [:]

    init(model: AppModel) {
        self.model = model
        // Not before the history is in: there's one line to the database, and working on nothing held it up for a second.
        model.repo.$refreshSeq.receive(on: DispatchQueue.main).sink { [weak self] _ in if self?.model.repo.loaded == true { self?.rebuild() } }.store(in: &bag)
        // Ill or a night shift started or ended: everything that reads them is worked out again. Ill nights leave
        // the normal, so the scores from that day on are stored again too.
        SpellStore.shared.changed = { [weak self] k, from in
            guard let self, self.model.repo.loaded else { return }
            self.rebuild()
            if k == .ill {
                let back = (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: from), to: Date()).day ?? 0) + 2
                Task { await self.model.intelligence.analyzeRecent(maxDays: min(120, max(3, back + ChargeBaselines.windowDays)), triggerLabel: "ill", preserveUnscoredHistory: true) }
            }
        }
    }

    var today: Day? { days.first }
    var baselines: ChargeBaselines.Resolved? { model.repo.chargeBaselines }
    /// How far back there is anything to see.
    var oldest: Int { days.last(where: { !$0.isEmpty })?.offset ?? 0 }
    func day(_ o: Int) -> Day? { days.indices.contains(o) ? days[o] : nil }

    /// Average over the 30 days before and including `o`. Needs four mornings.
    func average(_ o: Int = 0) -> Int? {
        let r = days.dropFirst(o).prefix(30).compactMap(\.recovery)
        return r.count < 4 ? nil : Int((Double(r.reduce(0, +)) / Double(r.count)).rounded())
    }
    /// Nights with a usable HRV so far, out of the four recovery needs.
    var nightsLearned: Int { min(4, days.prefix(21).filter { $0.metric?.avgHrv != nil }.count) }

    /// When the coming night ends: at the alarm, or at the usual time.
    var wake: Int? { Alarm.shared.tonight ?? shiftWake ?? usualWake }
    var wakeIsAlarm: Bool { Alarm.shared.tonight != nil }
    /// The usual time of getting up, in minutes after midnight. With wake-ups spread wide, as with shifts, the latest one.
    var usualWake: Int? { wakeUp?.minutes }
    /// The end of tonight in words: "your alarm", "you usually get up", or with changing hours "you got up today".
    var wakePhrase: String { wakeIsAlarm ? "your alarm" : shiftWake != nil ? "you get up after your night shift" : wakeUp?.steady == false ? "you got up today" : "you usually get up" }
    /// "Usual wake-up", or, when the hours change a lot, the time they got up today.
    var wakeName: String { shiftWake != nil ? "After the shift" : wakeUp?.steady == false ? "Up as today" : "Usual wake-up" }
    private var wakeUp: (minutes: Int, steady: Bool)? {
        SleepBook.usualWake(days.prefix(14).compactMap { $0.night.map { n -> Int in
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(n.end)))
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        } })
    }

    /// Today in a few words, the same on Today, in the widget and in the morning's notification.
    func advice(_ d: Day) -> String { d.recovery != nil && isIll(d) ? "Rest until you’re better." : note(d).map { DayNote.head($0, span: Fmt.hours) } ?? "" }
    /// What to do with today, for the morning's notification.
    func action(_ d: Day) -> String? { note(d).flatMap { DayNote.action($0) } }
    func done(_ d: Day) -> Bool { note(d).map(DayNote.done) ?? false }
    private func note(_ d: Day) -> DayNote.Facts? {
        guard let r = d.recovery else { return nil }
        let before = (1...30).map { day(d.offset + $0) }, whole = { (x: Double?) in x.map { Int($0.rounded()) } }
        return .init(recovery: r, before: before.map { $0?.recovery }, strain: whole(strain(d)), target: target(d)?.range,
                     strains: before.prefix(3).map { x in whole(x.flatMap { strain($0) }) }, asleepMin: d.sleepMin, needMin: d.book?.need.minutes, debtMin: d.offset == 0 ? debt() ?? 0 : 0)
    }
    func strain(_ d: Day) -> Double? {
        #if DEBUG
        if d.offset == 0, let v = Debug.arg("--demo-strain").flatMap(Double.init) { return v }
        #endif
        return StrainScorer.effectiveEffort(live: d.offset == 0 ? details[d.key]?.liveStrain : nil, stored: d.strain)
    }

    // MARK: Days

    private func rebuild() {
        let repo = model.repo
        let now = Date(), todayKey = Repository.logicalDayKey(now)
        guard let today = Self.date(todayKey) else { return }
        let first = repo.days.first(where: { $0.totalSleepMin != nil || $0.strain != nil || $0.recovery != nil })?.day
        let back = first.flatMap(Self.date).map { Calendar.current.dateComponents([.day], from: $0, to: today).day ?? 0 } ?? 0
        let byKey = Dictionary(repo.days.map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
        let sleeps = Dictionary(grouping: repo.sleeps) { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.endTs))) }
        let tz = TimeZone.current.secondsFromGMT()
        // The usual middle of the night, as the engine learns it, so both take the same sleep for the night.
        let middle = SleepStageTotals.habitualMidsleepSec(repo.sleeps.map { s in
            .init(start: s.effectiveStartTs, end: s.endTs, dayKey: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval((s.effectiveStartTs + s.endTs) / 2))))
        }, offsetSec: tz)
        let hrvEpoch = Baselines.hrvBaselineEpoch(), recEpoch = Baselines.recoveryBaselineEpoch()
        // Nights while ill stay out of the normal (`Spells`), as in the engine.
        let ill = illDays, illKey = ill.sorted().joined()
        let all = repo.days, rows = (imported: Spells.dropIll(repo.chargeRows.imported, ill: ill), own: Spells.dropIll(repo.chargeRows.own, ill: ill))
        // What a day was measured against only changes when an earlier day does.
        var sum = Hasher(), sums: [String: Int] = [:]
        for m in (rows.imported + rows.own).sorted(by: { $0.day < $1.day }) {
            sums[m.day] = { var h = sum; h.combine(hrvEpoch); h.combine(recEpoch); h.combine(illKey); return h.finalize() }()
            sum.combine(m.day); sum.combine(m.avgHrv); sum.combine(m.restingHr); sum.combine(m.respRateBpm); sum.combine(m.skinTempC)
        }
        // The warm second half of a logged cycle, seen from each day, as the engine sees it.
        let starts = periods.map { Repository.localDayKey(Self.date($0)) }
        let skinDev = Dictionary(all.compactMap { m in m.skinTempDevC.map { (m.day, $0) } }, uniquingKeysWith: { _, b in b })
        let recent = (0..<120).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today).map(Repository.localDayKey) }
        let missing = recent.filter { k in thenCache[k].map { $0.0 != (sums[k] ?? 0) } ?? true }
        for (k, b) in ChargeBaselines.beforeEach(days: missing, imported: rows.imported, own: rows.own,
                                                 hrvEpoch: hrvEpoch, recoveryEpoch: recEpoch) {
            thenCache[k] = (sums[k] ?? 0, b)
        }

        var built: [Day] = (0...min(max(back, 34), 3660)).map { o in
            let date = Calendar.current.date(byAdding: .day, value: -o, to: today)!, key = Repository.localDayKey(date)
            let m = byKey[key]
            var night: Night?, naps: [Night] = []
            if let s = sleeps[key], !s.isEmpty {
                let b = s.map { SleepStageTotals.NightBlock(start: $0.effectiveStartTs, end: $0.endTs) }
                // None when the day has only a nap: an evening on the sofa is no night.
                let ix = SleepStageTotals.mainNightGroupIndices(b, offsetSec: tz, habitualMidsleepSec: middle) ?? []
                if !ix.isEmpty { night = Night(ix.map { s[$0] }) }
                naps = s.indices.filter { !ix.contains($0) }.map { Night([s[$0]]) }
                    .filter { x in (x.asleepMin > 0 || x.edited) && night.map { x.end <= $0.start || x.start >= $0.end } ?? true }.sorted { $0.start < $1.start }
            }
            var normal: Double?
            if let m, m.recovery != nil || m.avgHrv != nil, o < 120, let b = thenCache[key]?.1 {
                // Each day is scored against the nights before it only, so this is the normal its score was made with.
                normal = b.hrvLn.usable ? exp(b.hrvLn.baseline) : nil
                let second = !starts.isEmpty && CycleForecast.secondHalf(on: key, starts: starts, skinDevByDay: skinDev)
                scoredWith[key] = (b, second)
            }
            return Day(key: key, offset: o, date: date, metric: m, night: night, naps: naps,
                       recovery: m?.recovery.map { Int($0.rounded()) }, hrvNormal: normal, hrvMorning: m?.avgHrv, terms: [])
        }
        #if DEBUG
        // `--demo-gap 0:off,2:charging,4:battery` takes those days' nights away, as if the strap had seen none. `nap` leaves the naps.
        for (o, g) in Self.demoGaps where built.indices.contains(o) {
            let d = built[o]; built[o] = Day(key: d.key, offset: o, date: d.date, metric: nil, night: nil, naps: g == "nap" ? d.naps : [], recovery: nil, hrvNormal: nil, hrvMorning: nil, terms: [])
        }
        #endif
        #if DEBUG
        // `--demo-recovery 72`: this morning's recovery, to see what the day asks for then.
        if let r = Debug.arg("--demo-recovery").flatMap(Int.init) {
            let d = built[0]; built[0] = Day(key: d.key, offset: 0, date: d.date, metric: d.metric, night: d.night, naps: d.naps, recovery: r, hrvNormal: d.hrvNormal, hrvMorning: d.hrvMorning, terms: [])
        }
        #endif
        days = built
        workOutBook()
        let seen = Set(details.keys).union([todayKey])
        loaded = repo.loaded
        version += 1
        // One after the other, with what's on the first page first.
        Task {
            savedBattery = await repo.latestBattery()?.soc
            await loadDetail(0, join: true)
            if let t = day(0) { await loadSteps(t) }
            await findAwakeNights()
            await loadSettle()
            await loadWorkouts()
            await loadAwakeRest()
            let n = Dictionary(await repo.appleDailyRows().compactMap { r in r.steps.flatMap { $0 > 0 ? (r.day, $0) : nil } }, uniquingKeysWith: max)
            if n != phoneSteps { phoneSteps = n }
            for d in days where d.offset > 0 && seen.contains(d.key) { await loadDetail(d.offset, join: true) }
            await loadWeek()
        }
    }

    /// Nights without sleep where the strap was on. Found from the heart rate, so they're known a moment after the rest.
    @Published private(set) var awakeNights: Set<String> = []
    /// Need, debt, aim and score for every night, oldest first, then recovery's parts, which use that score.
    private func workOutBook() {
        let ill = illDays, wakes = Alarm.shared.wakes()
        let input = days.reversed().map { d -> SleepBook.Day in
            let first = { (n: Night) in n.start < d.night?.start ?? 0 }
            return SleepBook.Day(day: d.key, metric: d.metric, start: d.night?.start, end: d.night?.end,
                                 napBefore: d.naps.filter(first).reduce(0) { $0 + $1.asleepMin },
                                 napAfter: d.naps.filter { !first($0) }.reduce(0) { $0 + $1.asleepMin },
                                 awake: awakeNights.contains(d.key), woke: ill.contains(d.key) ? .unknown : d.night.map { wakes.woke(d.key, end: $0.end) } ?? .unknown)
        }
        let r = SleepBook.build(input, settings: .init(age: model.profile.age > 0 ? model.profile.age : nil, own: ownNeed))
        var all = days
        for (i, e) in r.entries.reversed().enumerated() where all.indices.contains(i) {
            all[i].book = e
            all[i].terms = []
            // Shown only when it adds up to the saved score: an imported score, or one saved with another need, wasn't
            // made this way. A saved one is brought up to date right after, see `keep`.
            if let m = all[i].metric, let (b, second) = scoredWith[all[i].key] {
                let t = Self.terms(m, b, secondHalf: second, sleep: e.score)
                if let rec = m.recovery, !t.isEmpty, abs(Self.score(t.reduce(0) { $0 + $1.adds }) - rec) < 0.01 { all[i].terms = t }
                #if DEBUG
                // `--demo-terms`: made-up days show what moved their recovery too, though their score wasn't worked out from it.
                if CommandLine.arguments.contains("--demo-terms"), !t.isEmpty { all[i].terms = t }
                #endif
            }
        }
        days = all
        tonight = r.tonight
        keep(r)
    }

    /// Hands the need and regular hours of each night to the engine, and has it score again the nights it stored
    /// with other ones: all of them once, then only what changed.
    private var lastHeal = Date.distantPast
    private func keep(_ r: SleepBook.Result) {
        // Built whole, so its days are put in order once.
        var need: [String: Double] = [:], regularity: [String: Double] = [:]
        for e in r.entries where e.score != nil { need[e.day] = e.need.minutes; if let g = e.regularity { regularity[e.day] = g } }
        let s = SleepBook.Saved(need: need, regularity: regularity, tonight: r.tonight.need.minutes)
        if s != SleepBook.Saved.load() { s.save() }
        // Never in the background, where iOS can end it and it would start again each time; not while an earlier pass
        // is owed, nor before the engine's full-history repair, which does this job as well (one pass, not two).
        guard model.repo.loaded, !model.intelligence.computing, Date().timeIntervalSince(lastHeal) > 600,
              !RescoreBackgroundScheduler.isBackgrounded, !RescoreBackgroundScheduler.isRescoreOwed,
              !IntelligenceEngine.historyRepairPending else { return }
        let first = !UserDefaults.standard.bool(forKey: SleepBook.Saved.rescoredKey), used = SleepBook.Saved.loadUsed()
        let stale = first ? days.last { $0.sleepMin != nil } : days.last { d in
            guard let u = used[d.key], u.count == 2 else { return false }
            let now = s.used(d.key)
            return abs(u[0] - now[0]) > 0.05 || abs(u[1] - now[1]) > 0.0005
        }
        guard let o = stale?.offset else { return }
        lastHeal = Date()
        Task {
            // Checked again here: the app can have left the screen since. A pass cut short is not marked done.
            guard !RescoreBackgroundScheduler.isBackgrounded else { lastHeal = .distantPast; return }
            await model.intelligence.analyzeRecent(maxDays: o + 2, triggerLabel: "sleep need", preserveUnscoredHistory: true) {
                if first { UserDefaults.standard.set(true, forKey: SleepBook.Saved.rescoredKey) }
            }
        }
    }
    /// Heart rate and battery around days without a score, read when one is looked at (`NoScore`).
    @Published private(set) var gaps: [String: NoScore.Facts] = [:]
    /// Why a day has no score, as far as the readings show it.
    func noScore(_ s: NoScore.Score, _ d: Day) -> NoScore.Why {
        var f = gaps[d.key] ?? .init()
        // Said only once all of it is in: no history coming in, and a full sync since the night (or the day) ended.
        let cal = Calendar.current, start = cal.startOfDay(for: d.date), over = cal.date(byAdding: .day, value: 1, to: start) ?? start
        let end = s == .strain ? over : d.night.map { Date(timeIntervalSince1970: Double($0.end)) } ?? cal.date(bySettingHour: 8, minute: 0, second: 0, of: start) ?? start
        f.current = NoScore.allIn(until: end.timeIntervalSince1970, syncedAt: model.live.lastSyncedAt, backfilling: model.live.backfilling)
        f.dayOver = Date() >= over
        #if DEBUG
        if Self.demoGaps[d.offset] != nil { f.current = true }
        #endif
        if let n = d.night { f.night = true; f.asleepMin = d.sleepMin ?? n.asleepMin; f.spanMin = Double(n.end - n.start) / 60; f.unrecordedMin = n.unrecordedMin }
        f.hrv = d.metric?.avgHrv != nil; f.sleepScored = d.sleepScore != nil
        f.learned = days.dropFirst(d.offset).prefix(21).filter { $0.metric?.avgHrv != nil }.count
        f.awake = awakeNights.contains(d.key)
        let why = NoScore.why(s, f)
        return why == .syncing && d.offset > 0 && model.live.lastSyncedAt == nil ? .unknown : why          // only imports: no strap will bring it
    }
    private var gapsAt: [String: Int] = [:]
    /// The night is 22:00 to 08:00, as for an awake night. Read again whenever something new is in, as late history
    /// can fill a past day too.
    func lookWhy(_ d: Day) async {
        guard d.recovery == nil || d.sleepScore == nil || d.strain == nil, gapsAt[d.key] != version else { return }
        gapsAt[d.key] = version
        let day = Int(Calendar.current.startOfDay(for: d.date).timeIntervalSince1970), end = day + 8 * 3600, start = end - 10 * 3600
        var f = NoScore.Facts()
        f.nightWornMin = Double(await model.repo.hrBuckets(from: start, to: end - 1, bucketSeconds: 300).count * 5)
        f.dayWornMin = Double(await model.repo.hrBuckets(from: day, to: day + 86_399, bucketSeconds: 300).count * 5)
        if let db = await model.repo.storeHandle() {
            let b = ((try? await db.batterySamples(deviceId: model.repo.deviceId, from: start - 12 * 3600, to: end, limit: 5000)) ?? []).compactMap { x in x.soc.map { (ts: x.ts, soc: $0) } }
            f.lastSoc = b.last?.soc
            var low = Double.infinity
            for x in b where x.ts >= start { low = min(low, x.soc); f.nightRise = max(f.nightRise, x.soc - low) }
        }
        #if DEBUG
        if let g = Self.demoGaps[d.offset] { f.nightWornMin = 0; f.nightRise = g == "charging" ? 40 : 0; f.lastSoc = g == "battery" ? 9 : 60 }
        #endif
        if gaps[d.key] != f { gaps[d.key] = f }
    }
    #if DEBUG
    static let demoGaps: [Int: String] = Dictionary((Debug.arg("--demo-gap") ?? "").split(separator: ",").compactMap { x in
        let p = x.split(separator: ":"); return Int(p[0]).map { ($0, p.count > 1 ? String(p[1]) : "off") } }, uniquingKeysWith: { a, _ in a })
    #endif

    /// A night counts as awake when there's no sleep, but heart rate for at least 80 % of 22:00 to 08:00. Two weeks back, as the debt.
    private func findAwakeNights() async {
        let now = Date().timeIntervalSince1970
        var found: Set<String> = []
        for d in days.prefix(SleepDebt.defaultWindowNights + 1) where d.night == nil {
            let end = Calendar.current.startOfDay(for: d.date).timeIntervalSince1970 + 8 * 3600, start = end - 10 * 3600
            guard now > end else { continue }
            let b = await model.repo.hrBuckets(from: Int(start), to: Int(end) - 1, bucketSeconds: 300)
            if b.count >= 96 { found.insert(d.key) }
        }
        if found != awakeNights { awakeNights = found; workOutBook(); version += 1 }
    }
    /// Minutes from `a` to `b` without a single heart rate reading, counted by the minute, and the longest such
    /// stretch. The server gets the first for each day, Ask both, so "strap off" means the same everywhere.
    nonisolated static func unworn(_ ts: [Int], from a: Int, to b: Int) -> (minutes: Double, longest: Range<Int>?) {
        let seen = Set(ts.map { ($0 - a) / 60 }), n = (b - a) / 60
        var best: Range<Int>?, run = 0
        for m in 0...max(0, n) {
            if m < n, !seen.contains(m) { run += 1; continue }
            if run > (best?.count ?? 0) { best = (m - run)..<m }
            run = 0
        }
        return (Double(max(0, n - seen.count)), best.map { (a + $0.lowerBound * 60)..<(a + $0.upperBound * 60) })
    }
    /// Resting heart rate while awake, each day (`AwakeResting.day`). A finished day is worked out once and kept;
    /// today again each time. Half a year back, for the fitness age chart.
    private func loadAwakeRest() async {
        let key = "rest.awake.v1"
        var kept = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:], out = awakeRest
        let ws = workouts.map { (Int($0.start.timeIntervalSince1970), Int($0.row.endTs)) }
        for d in days.prefix(190) where d.metric != nil || d.offset == 0 {
            if d.offset > 0, let v = kept[d.key] { if v > 0 { out[d.key] = v }; continue }
            let a = Int(Calendar.current.startOfDay(for: d.date).timeIntervalSince1970), b = d.offset == 0 ? Int(Date().timeIntervalSince1970) : a + 86_400
            let asleep = ([d, day(d.offset - 1)].compactMap { $0 }).flatMap { x in [x.night].compactMap { $0 } + x.naps }.map { ($0.start, $0.end) }
            let buckets = await model.repo.hrBuckets(from: a, to: b - 1, bucketSeconds: 300).map { AwakeResting.Bucket(ts: $0.ts, bpm: $0.bpm, low: $0.minBpm, high: $0.maxBpm) }
            let v = AwakeResting.day(buckets, asleep: asleep, workouts: ws)
            if d.offset > 0, !buckets.isEmpty { kept[d.key] = v ?? -1 }
            out[d.key] = v
            if Task.isCancelled { return }
        }
        UserDefaults.standard.set(kept.filter { k, _ in days.prefix(200).contains { $0.key == k } }, forKey: key)
        if out != awakeRest { awakeRest = out; version += 1 }
    }
    /// How long heart rate took to settle after falling asleep, for the last three weeks of nights.
    private func loadSettle() async {
        var s = settled
        for d in days.prefix(22) {
            guard let n = d.night, s[d.key] == nil else { continue }
            let b = await model.repo.hrBuckets(from: n.start, to: min(n.end, n.start + 5 * 3600), bucketSeconds: 300)
            if let m = NightNote.settle(b.map { (ts: $0.ts, bpm: $0.bpm) }, onset: n.start) { s[d.key] = m }
        }
        if s != settled { settled = s }
    }

    static func date(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) : nil
    }

    private static func terms(_ m: DailyMetric, _ b: ChargeBaselines.Resolved, secondHalf: Bool, sleep: Double?) -> [RecoveryTerm] {
        typealias R = RecoveryScorer
        guard let hrv = m.avgHrv, hrv > 0, let rhr = m.restingHr, b.hrvLn.usable else { return [] }
        func z(_ v: Double, _ s: BaselineState) -> Double { (v - s.baseline) / Baselines.sigma(s) }
        func n(_ v: Double, _ d: Int = 0) -> String { String(format: "%.\(d)f", v) }
        // HRV is compared in logs, so its normal is the middle in ms: e to the power of the ln normal.
        var t: [(String, String, Double, Double)] = [
            ("Heart rate variability", "\(n(hrv)) ms, normally \(n(exp(b.hrvLn.baseline)))", z(log(hrv), b.hrvLn), R.wHRV)]
        if b.restingHR.usable {
            t.append(("Resting heart rate", "\(rhr) bpm, normally \(n(b.restingHR.baseline))", -z(Double(rhr), b.restingHR), R.wRHR))
        }
        if let s = sleep ?? m.efficiency.map({ $0 * 100 }) {
            t.append(("Sleep score", "\(n(s)), a good night is \(n(R.sleepPerfCenter * 100))", (s / 100 - R.sleepPerfCenter) / R.sleepPerfScale, R.wSleep))
        }
        if let r = m.respRateBpm, b.resp.usable {
            t.append(("Breathing rate", "\(n(r, 1)) a minute, normally \(n(b.resp.baseline, 1))",
                      R.respTermZ(r, mean: b.resp.baseline, spread: b.resp.spread), R.wResp))
        }
        if let d = m.skinTempDevC {
            let counted = R.skinTempDevForScore(d, secondHalf: secondHalf)
            let why = counted != d ? ", partly expected in this half of your cycle" : ""
            t.append(("Skin temperature", "\(Fmt.signed(d, 1)) °C from normal\(why)", -abs(counted) / R.skinTempScaleC, R.wSkinTemp))
        }
        let w = t.reduce(0) { $0 + $1.3 }
        return t.map { RecoveryTerm(name: $0.0, detail: $0.1, z: $0.2, weight: $0.3 / w) }
    }

    static func score(_ z: Double) -> Double {
        100 / (1 + exp(-RecoveryScorer.logisticK * (z - RecoveryScorer.logisticZ0)))
    }

    /// The day's steps through the day and the usual day of the 28 before it, the middle at each quarter hour from the
    /// days with steps (seven at least). A finished day's curve is kept until a sync brings more of its samples, so in
    /// general only today is counted again. Today's own line comes with its count in `readDetail`.
    func loadSteps(_ d: Day) async {
        let key = d.key
        if let a = stepsAt[key], Date().timeIntervalSince(a) < 30 { return }
        stepsAt[key] = Date()
        let repo = model.repo, device = repo.deviceId, cal = Calendar.current, start = cal.startOfDay(for: d.date)
        guard let s = await repo.storeHandle() else { return }
        if stepCache == nil { stepCache = await Task.detached(priority: .utility) { Self.readStepCache() }.value }
        // The day itself when it's over, and the 28 before it. Their quarter hours on the local clock, daylight saving included.
        let dates = (d.offset == 0 ? [] : [start]) + (1...28).compactMap { cal.date(byAdding: .day, value: -$0, to: start) }
        let marks = await Task.detached(priority: .utility) { dates.map { StepsThroughDay.marks(day: $0, calendar: cal) } }.value
        guard let tallies = try? await s.stepSampleTallies(deviceId: device, windows: marks.map { ($0[0], $0[96]) }) else { return }
        var curves: [StepsThroughDay.Curve?] = [], changed = false
        for (m, tally) in zip(marks, tallies) {
            let k = "\(device) \(m[0])"
            if let e = stepCache?[k], e.tally == tally { curves.append(e.curve); continue }
            var c: StepsThroughDay.Curve?
            // At most 86,400 samples on a day (one a second), 90,000 when the clock goes back: read one day at a time,
            // so no day is ever cut off.
            if !tally.hasPrefix("0:"), let t = try? await s.stepSamples(deviceId: device, from: m[0], to: m[96] - 1, limit: 100_000) {
                c = await Task.detached(priority: .utility) { StepsThroughDay.curve(t, marks: m) }.value
            }
            stepCache?[k] = StepCacheEntry(tally: tally, curve: c); changed = true
            curves.append(c)
        }
        if changed, let all = stepCache {
            let keep = Int(Date().timeIntervalSince1970) - 120 * 86_400
            let kept = all.filter { (Int($0.key.split(separator: " ").last ?? "") ?? 0) > keep }
            stepCache = kept
            Task.detached(priority: .utility) { Self.writeStepCache(kept) }
        }
        let before = d.offset == 0 ? curves : Array(curves.dropFirst())
        let v = StepsThrough(line: d.offset == 0 ? nil : curves.first ?? nil, usual: StepsThroughDay.usual(before.compactMap { $0 }),
                             days: before.filter { ($0?.total ?? 0) > 0 }.count)
        if stepsThrough[key] != v { stepsThrough[key] = v }
        if d.offset == 0 {
            let on = v.days > 0 || details[key]?.stepLine != nil
            if on != stepsFromStrap { stepsFromStrap = on; UserDefaults.standard.set(on, forKey: "steps.through") }
            if let t = try? await s.firstStepSample(deviceId: device), t != stepsSince { stepsSince = t; UserDefaults.standard.set(t, forKey: "steps.since") }
        }
    }
    /// Whether the strap counted that day through the day, as far as it's known before its curves are read.
    func hasStepLine(_ d: Day) -> Bool {
        if d.offset == 0, let x = details[d.key] { return x.stepLine != nil || stepsThrough[d.key]?.usual != nil || stepsFromStrap }
        if let v = stepsThrough[d.key] { return d.offset == 0 ? v.usual != nil || stepsFromStrap : v.line != nil }
        let k = "\(model.repo.deviceId) \(Int(Calendar.current.startOfDay(for: d.date).timeIntervalSince1970))"
        if let e = stepCache?[k] { return e.curve != nil }
        return stepsFromStrap && d.date.addingTimeInterval(86_400).timeIntervalSince1970 > Double(stepsSince)
    }
    struct StepCacheEntry: Codable { var tally: String; var curve: StepsThroughDay.Curve? }
    private nonisolated static var stepCacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("steps-through-day.json")
    }
    private nonisolated static func readStepCache() -> [String: StepCacheEntry] {
        (try? Data(contentsOf: stepCacheURL)).flatMap { try? JSONDecoder().decode([String: StepCacheEntry].self, from: $0) } ?? [:]
    }
    private nonisolated static func writeStepCache(_ c: [String: StepCacheEntry]) {
        try? JSONEncoder().encode(c).write(to: stepCacheURL, options: .atomic)
    }

    // MARK: One day, up close

    /// With `join`, it waits for a reading of the same data that's already under way instead of starting another.
    func loadDetail(_ o: Int, join: Bool = false) async {
        guard let d = day(o) else { return }
        if join, let r = reading[d.key], r.version == version { return await r.task.value }
        let v = version, t = Task { await readDetail(d) }
        reading[d.key] = (v, t)
        await t.value
        if reading[d.key]?.task == t { reading[d.key] = nil }
    }
    /// What stress was when the app was last open, if that's under an hour ago. Shown until the new one is worked out.
    private static var lastStress: Double? {
        guard let a = UserDefaults.standard.array(forKey: "stress.last.2") as? [Double], a.count == 2, (0..<3600).contains(Date().timeIntervalSince1970 - a[0]) else { return nil }
        return a[1]
    }
    private func readDetail(_ d: Day) async {
        let o = d.offset
        let repo = model.repo, profile = model.profile, now = Int(Date().timeIntervalSince1970)
        var x = DayDetail()
        // Today shows the last 24 hours. A past day starts at 22:00 the evening before, so its night is in one piece.
        let midnight = Calendar.current.startOfDay(for: d.date)
        x.from = o == 0 ? (now / 3600 - 23) * 3600 : Int(midnight.timeIntervalSince1970) - 7200
        let to = o == 0 ? now : x.from + 86_400

        let allRows = await repo.workoutRows(days: o + 3)
        x.workouts = allRows.filter { $0.endTs > x.from && $0.startTs < to && Self.counts($0) }.sorted { $0.startTs < $1.startTs }
        x.heart = await heart(d, .day, from: x.from, workouts: x.workouts)

        // Strain counts from midnight to midnight, as the engine does.
        let a = Int(midnight.timeIntervalSince1970), b = o == 0 ? now : a + 86_399
        let hr = await repo.hrSamples(from: a, to: b, limit: 200_000)
        let rest = resting(d), top = highest, sex = profile.sex
        x.resting = rest; x.highest = top
        x.own = allRows.filter { $0.endTs > a && $0.startTs <= b && Self.counts($0) }.sorted { $0.startTs < $1.startTs }
        let spans = x.own.map { $0.startTs..<max($0.startTs + 1, $0.endTs) }, quarters = StepsThroughDay.marks(day: d.date, calendar: .current)
        let r = await Task.detached(priority: .userInitiated) { () -> (Double?, [Double], StrainThroughDay.Result?) in
            (StrainScorer.strain(hr, maxHR: top, restingHR: rest, method: .edwards, sex: sex), Self.zoneMinutes(hr, rest: rest, top: top),
             StrainThroughDay.make(hr, marks: quarters, until: b, workouts: spans, restingHR: rest, maxHR: top))
        }.value
        x.liveStrain = r.0; x.zones = r.1; x.built = r.2
        if o == 0 { x.stress = details[d.key].map(\.stress) ?? Self.lastStress }
        if o == 0, let s = await repo.storeHandle(), let t = try? await s.stepSamples(deviceId: repo.deviceId, from: a, to: b, limit: 120_000) {
            let per = max(profile.stepTicksPerStep, 0.5), m = StepsThroughDay.marks(day: d.date, calendar: .current)
            let r = await Task.detached(priority: .userInitiated) { (StepsCounter.stepsInWindow(t).map { Int((Double($0) / per).rounded()) }, StepsThroughDay.curve(t, marks: m, until: b)) }.value
            x.steps = r.0; x.stepLine = r.1; x.stepsUntil = b
        }
        details[d.key] = x
        // Takes by far the longest, so the rest doesn't wait for it.
        if o == 0 { Task {
            let s = await awake()?.now
            if details[d.key]?.stress != s { details[d.key]?.stress = s }
            UserDefaults.standard.set(s.map { [Date().timeIntervalSince1970, $0] }, forKey: "stress.last.2")
        } }
    }

    /// Heart rate from `from` on, in the columns `zoom` asks for.
    func heart(_ d: Day, _ zoom: Zoom, from: Int, workouts: [WorkoutRow]) async -> HeartWindow {
        var x = HeartWindow(zoom: zoom, from: from, columns: .init(repeating: Hour(), count: zoom.columns))
        let step = zoom.step, size = min(300, step), n = zoom.columns
        let buckets = await model.repo.hrBuckets(from: from, to: min(x.to - 1, Int(Date().timeIntervalSince1970)), bucketSeconds: size)
        guard let top = buckets.max(by: { $0.maxBpm < $1.maxBpm }) else { return x }
        x.low = buckets.map(\.minBpm).min().map { Int($0.rounded()) }
        x.high = Int(top.maxBpm.rounded())
        x.peak = await model.repo.hrSamples(from: top.ts, to: top.ts + size - 1, limit: 2000).max { $0.bpm < $1.bpm }?.ts ?? top.ts

        let spans = [d, d.offset > 0 ? day(d.offset - 1) : nil].compactMap { $0 }.flatMap { [$0.night].compactMap { $0 } + $0.naps }
        let stages = spans.flatMap(\.stages)
        func over(_ a: Int, _ b: Int, _ s: Int, _ e: Int) -> Int { max(0, min(b, e) - max(a, s)) }
        // A workout is always one block: the column holding most of it, and any column it fills at least half of.
        var busy = Set<Int>()
        for w in workouts {
            let s = (0..<n).map { c in over(from + c * step, from + (c + 1) * step, w.startTs, w.endTs) }
            for c in 0..<n where s[c] * 2 >= step { busy.insert(c) }
            if let m = s.max(), m > 0, let c = s.firstIndex(of: m) { busy.insert(c) }
        }
        for c in 0..<n {
            let a = from + c * step, b = a + step, isW = busy.contains(c)
            let all = buckets.filter { $0.ts >= a && $0.ts < b }
            var q = all
            if !workouts.isEmpty {
                let same = q.filter { h in workouts.contains { over(h.ts, h.ts + size, $0.startTs, $0.endTs) * 2 >= size } == isW }
                if !same.isEmpty { q = same }
            }
            guard !q.isEmpty else { continue }
            x.columns[c].bpm = Int((q.map(\.bpm).reduce(0, +) / Double(q.count)).rounded())
            x.columns[c].top = Int((all.map(\.maxBpm).max() ?? 0).rounded())
            let asleep = spans.map { over(a, b, $0.start, $0.end) }.reduce(0, +)
            let deep = stages.filter { $0.stage == "deep" }.map { over(a, b, $0.start, $0.end) }.reduce(0, +)
            x.columns[c].kind = isW ? .workout : asleep * 2 >= step ? (deep * 2 > asleep ? .deep : .sleep) : .awake
        }
        return x
    }

    // MARK: Workouts

    /// Anything someone started themselves, and what was recognised on its own from five minutes up.
    nonisolated static func counts(_ w: WorkoutRow) -> Bool { w.endTs - w.startTs >= (w.source == "manual" ? 60 : 300) }
    var highest: Double { model.profile.effortHRmax ?? Double(StrainScorer.defaultMaxHR()) }
    func resting(_ d: Day?) -> Double { d?.metric?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR }

    func loadWorkouts() async { workouts = await model.repo.workoutRows().filter(Self.counts).map(Workout.init) }

    /// After a workout was saved, changed or deleted.
    func workoutsChanged() async {
        await loadWorkouts()
        for d in days where details[d.key] != nil { await loadDetail(d.offset) }
        await loadWeek()
    }

    private func loadWeek() async {
        var sum = [Double](repeating: 0, count: 6)
        for d in days.prefix(7) {
            if d.offset > 0, let c = zoneCache[d.key], c.strain == d.strain { for i in 0..<6 { sum[i] += c.zones[i] }; continue }
            let a = Int(Calendar.current.startOfDay(for: d.date).timeIntervalSince1970), rest = resting(d), top = highest
            let hr = await model.repo.hrSamples(from: a, to: a + 86_399, limit: 200_000)
            let z = await Task.detached(priority: .utility) { Self.zoneMinutes(hr, rest: rest, top: top) }.value
            zoneCache[d.key] = (d.strain, z)
            for i in 0..<6 { sum[i] += z[i] }
        }
        weekZones = sum
    }

    func workoutDetail(_ w: Workout) async -> WorkoutDetail {
        let r = w.row, repo = model.repo
        var x = WorkoutDetail()
        x.resting = resting(days.first { $0.key == Repository.localDayKey(w.start) }); x.highest = highest
        let b = await repo.workoutHrBuckets(from: r.startTs, to: r.endTs, source: r.source)
        x.line = b.indices.map { i in
            let near = b[max(0, i - 3)...min(b.count - 1, i + 3)]
            return HeartPoint(ts: b[i].ts, bpm: near.map(\.bpm).reduce(0, +) / Double(near.count))
        }
        let hr = await repo.hrSamples(from: r.startTs, to: r.endTs, limit: 200_000), rest = x.resting, top = x.highest
        if hr.count > 1 { x.zones = await Task.detached(priority: .userInitiated) { Self.zoneMinutes(hr, rest: rest, top: top) }.value }
        if let f = await repo.workoutHeartRateRecovery(from: r.startTs, to: r.endTs, maxHR: top, source: r.source), let one = f.bpmAfter1Minute {
            x.drop = (f.endHR, one)
        }
        if (r.distanceM ?? 0) >= 50, let route = RouteStore.load(startTs: r.startTs, sport: r.sport) { x.route = RouteMath.decode(route.polyline) }
        return x
    }

    /// Minutes in each strain zone, with the engine's own edges: 50 to 90 % of the way from resting to highest.
    nonisolated static func zoneMinutes(_ hr: [HRSample], rest: Double, top: Double) -> [Double] {
        var z = [Double](repeating: 0, count: 6)
        guard top > rest, hr.count > 1 else { return z }
        var prev = 0.0
        for i in hr.indices {
            if i + 1 < hr.count {
                let d = abs(Double(hr[i + 1].ts - hr[i].ts))
                prev = min(d > 0 ? d / 60 : 1 / 60, StrainScorer.maxSampleGapMin)
            }
            let p = (Double(hr[i].bpm) - rest) / (top - rest) * 100
            z[p < 50 ? 0 : min(5, Int(p / 10) - 4)] += prev
        }
        return z
    }
}

/// Words for the numbers.
enum Say {
    static func state(_ r: Int) -> String { r >= 67 ? "Recovered." : r >= 34 ? "Steady." : "Run down." }
    /// Imports, Apple Health and the list each have their own name for lifting weights. It's one sport.
    private static let strength: Set = ["strength", "strengthtraining", "traditionalstrengthtraining", "functionalstrengthtraining", "weightlifting", "weighttraining"]
    static func sport(_ s: String) -> String {
        if s == "detected" || s.isEmpty { return "Workout" }
        return strength.contains(s.lowercased().filter(\.isLetter)) ? "Strength" : s.prefix(1).uppercased() + s.dropFirst()
    }
    static let zones = ["Warming up", "Light", "Steady", "Hard", "Very hard", "Max"]
    static func load(_ s: Double) -> String { s >= 67 ? "a big day" : s >= 48 ? "moderate" : "light" }
}
