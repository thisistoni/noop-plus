import Combine
import StrandAnalytics
import SwiftUI
import UserNotifications
import WidgetKit

/// Everything Noop+ may tell you about.
enum Alert: String, CaseIterable, Identifiable {
    case morning, bedtime, workout, health, battery, target, week, habit
    var id: String { rawValue }
    var name: String {
        switch self {
        case .morning: "Recovery is ready"; case .bedtime: "Time for bed"; case .workout: "Workout recognised"; case .health: "Unusual readings"
        case .battery: "Strap battery"; case .target: "Strain target reached"; case .week: "Your week"; case .habit: "Things you log most days"
        }
    }
    var sub: String {
        switch self {
        case .morning: "In the morning, once your night is in"
        case .bedtime: "Half an hour before"
        case .workout: "So you can save it with one tap"
        case .health: "When several are off at once"
        case .battery: "Before it would miss a night"
        case .target: "When you’ve done enough for the day"
        case .week: "Monday mornings"
        case .habit: "In the evening, when one is still missing"
        }
    }
    var place: Place { switch self { case .morning: .recovery; case .bedtime: .sleep; case .workout: .detected; case .health: .body; case .battery: .strap; case .target: .today; case .week: .week; case .habit: .log } }
}

/// Sends notifications and keeps the widgets up to date. Both follow the same event: new data from the strap.
@MainActor final class Alerts: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    @Published private(set) var allowed: Bool?          // nil: never asked
    @Published private(set) var denied = false
    private var model: AppModel!, store: DayStore!
    /// The strap charges much slower than it should, or not at all with a pack on it (`ChargeSpeed`).
    @Published private(set) var slow: ChargeSpeed.Slow?
    private var packSince: Int?
    private var bag = Set<AnyCancellable>()
    private var shown = Glance(), drawn = Date.distantPast
    private let d = UserDefaults.standard, center = UNUserNotificationCenter.current()

    func on(_ a: Alert) -> Bool { a == .battery ? model?.behavior.batteryAlerts ?? true : d.object(forKey: "alert." + a.rawValue) as? Bool ?? (a != .target && a != .habit) }
    func set(_ a: Alert, _ v: Bool) {
        objectWillChange.send()
        d.set(v, forKey: "alert." + a.rawValue)
        if a == .battery { model.behavior.batteryAlerts = v; silence(true) }
        if a == .bedtime { v ? bedtime() : center.removePendingNotificationRequests(withIdentifiers: ["bedtime"]) }
        if a == .habit { habits() }
    }

    func attach(_ m: AppModel, _ s: DayStore) {
        model = m; store = s; center.delegate = self
        m.behavior.illnessWatch = true; m.behavior.strainTargetNudge = false        // ours says it
        let save = UNNotificationAction(identifier: "save", title: "Save"), no = UNNotificationAction(identifier: "no", title: "Not a workout")
        // "Log it" opens the app to ask when: the effects go by the time, so it isn't guessed.
        let log = UNNotificationAction(identifier: "log", title: "Log it", options: .foreground), skip = UNNotificationAction(identifier: "skip", title: "Not today")
        center.setNotificationCategories([UNNotificationCategory(identifier: "workout", actions: [save, no], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: "habit", actions: [log, skip], intentIdentifiers: [])])
        s.$version.dropFirst().debounce(for: .seconds(4), scheduler: DispatchQueue.main).sink { [weak self] _ in Task { await self?.changed() } }.store(in: &bag)
        s.$details.dropFirst().debounce(for: .seconds(3), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.glance() }.store(in: &bag)
        m.live.$batteryPct.combineLatest(m.live.$charging).dropFirst().debounce(for: .seconds(5), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.charge() }.store(in: &bag)
        m.$moments.map { _ in () }.merge(with: Moments.shared.objectWillChange, SpellStore.shared.objectWillChange, Tags.shared.objectWillChange)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak self] in self?.habits() }.store(in: &bag)
        // What was logged from a widget or with Siri: as soon as it's there, and once the days are loaded.
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in Task { @MainActor in Alerts.shared.takeIn() } }, LogQueue.note as CFString, nil, .deliverImmediately)
        s.$loaded.filter { $0 }.sink { [weak self] _ in Task { self?.takeIn() } }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.takeIn() }.store(in: &bag)
        // The widget's buttons follow the list and the day's log.
        m.$moments.map { _ in () }.merge(with: Tags.shared.objectWillChange, Moments.shared.objectWillChange).dropFirst()
            .debounce(for: .seconds(0.6), scheduler: DispatchQueue.main).sink { [weak self] in self?.glance() }.store(in: &bag)
        Tags.shared.$all.dropFirst().debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { _ in NoopShortcuts.updateAppShortcutParameters() }.store(in: &bag)
        NoopShortcuts.updateAppShortcutParameters()
        m.live.$packSocPct.map { _ in () }.merge(with: m.live.$batterySamples.map { _ in () })
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak self] in self?.speed() }.store(in: &bag)
        // Every sign of life from the strap moves the notice about its silence.
        let l = m.live
        l.$heartRate.map { _ in () }.merge(with: l.$lastSyncedAt.map { _ in () }, l.$batterySamples.map { _ in () }, l.$lastEvent.map { _ in () })
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.silence() }.store(in: &bag)
        Task { await refresh() }
    }
    func refresh() async {
        let s = await center.notificationSettings().authorizationStatus
        allowed = s == .notDetermined ? nil : s != .denied; denied = s == .denied
    }
    func ask() async {
        if denied { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { await UIApplication.shared.open(u) }; return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound]); await refresh(); bedtime(); habits(); silence(true)
    }

    // MARK: When new data is in

    private func changed() async {
        guard store.loaded else { return }
        takeIn(); glance(); await look(); bedtime(); charge(); habits()
        guard let t = store.today else { return }
        let now = Date(), hour = Calendar.current.component(.hour, from: now)
        // The first version of a night can still grow, so it has to be over for a while.
        if let r = t.recovery, let n = t.night, (t.sleepMin ?? 0) >= 120, now.timeIntervalSince1970 - Double(n.end) > 1200, hour < 15 {
            post(.morning, "Recovery \(r)", [store.advice(t), store.action(t)].compactMap { $0 }.joined(separator: " ") + (t.sleepMin.map { " You slept \(Fmt.hours($0))." } ?? ""), key: t.key)
        }
        if let r = t.recovery, r >= 34, let a = store.target(t)?.range, let s = store.strain(t), s >= Double(a.lowerBound) {
            post(.target, Int(s.rounded()) > a.upperBound ? "Past today’s strain target" : "Strain target reached", "You’re at \(Int(s.rounded())), and \(a.lowerBound) to \(a.upperBound) suits today.", key: t.key)
        }
        if model.healthAlert != nil {
            let n = store.unusualNow().map(\.name)
            post(.health, "Some readings are unusual", (n.isEmpty ? "Last night was off from your normal." : "\(Fmt.list(n)): off from your normal.") + " Take it easy today.", key: t.key)
        }
        if let w = store.found {
            post(.workout, "Was this a workout?", "\(Fmt.span(w.minutes)) at \(Fmt.string(w.start, "HH:mm"))\(w.sure ? ", looks like \(w.sport.lowercased())" : "").", key: "\(Int(w.start.timeIntervalSince1970))", category: "workout",
                 info: ["from": w.start.timeIntervalSince1970, "to": w.end.timeIntervalSince1970, "sport": w.sport])
        }
        if Calendar.current.component(.weekday, from: now) == 2, hour >= 8, let w = store.week(1), w.days >= 4 { post(.week, "Your week", w.line, key: t.key) }
    }
    /// Reads two days of heart rate, so during a long sync it isn't done after every piece.
    private func look() async {
        guard model.activeWorkout == nil, later == nil else { return }
        let wait = 120 - Date().timeIntervalSince(looked)
        if wait > 0 { later = Task { try? await Task.sleep(for: .seconds(wait)); later = nil; await changed() }; return }
        looked = Date(); await store.lookForWorkout()
    }
    private var looked = Date.distantPast, later: Task<Void, Never>?

    /// Once per `key`, and not while someone is looking at the app, which shows the same thing.
    private func post(_ a: Alert, _ title: String, _ body: String, key: String, category: String = "", info: [String: Any] = [:]) {
        guard on(a), d.string(forKey: "alert.done." + a.rawValue) != key else { return }
        d.set(key, forKey: "alert.done." + a.rawValue)
        guard UIApplication.shared.applicationState != .active, allowed == true else { return }
        let c = UNMutableNotificationContent(); c.title = title; c.body = body; c.sound = .default; c.categoryIdentifier = category; c.userInfo = info
        if a == .health { c.interruptionLevel = .active }
        center.add(UNNotificationRequest(identifier: a.rawValue, content: c, trigger: nil))
    }
    private func bedtime() {
        center.removePendingNotificationRequests(withIdentifiers: ["bedtime"])
        guard on(.bedtime), allowed == true, let b = store.bedtime, let w = store.wake,
              // For someone who goes to bed after midnight, tonight can still be ahead in the first hours of the day.
              let at = [0, 1].compactMap({ Self.clock(b - 30, $0) }).first(where: { $0 > Date() }) else { return }
        let c = UNMutableNotificationContent(); c.title = "Bed by \(Fmt.clock(minutes: b))"; c.sound = .default
        c.body = "That gives you \(Fmt.hours(Double(w - b - 10))) before \(store.wakePhrase) at \(Fmt.clock(minutes: w))."
        center.add(UNNotificationRequest(identifier: "bedtime", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
    }

    /// A clock time `days` from today, right on days the clocks change too. `m` may lie before midnight or past 24:00.
    private static func clock(_ m: Int, _ days: Int) -> Date? {
        let c = Calendar.current, d = Int((Double(m) / 1440).rounded(.down)), k = m - d * 1440
        return c.date(byAdding: .day, value: days + d, to: c.startOfDay(for: Date())).flatMap { c.date(bySettingHour: k / 60, minute: k % 60, second: 0, of: $0) }
    }
    /// "Charge it this evening": from 18:00, or right away if that has begun, when the strap may stop before the coming
    /// night ends, with a reserve. Before its use is measured it goes by the model's rated life. Planned again with each
    /// new reading until its time has come, and at most one notice about charging a day, the engine's included (`ChargeNotice`).
    private func charge() {
        let id = "battery-evening", l = model.live, cal = Calendar.current, now = Date()
        guard allowed == true else { return }                 // not known yet right after a relaunch: what's planned stays
        let noticed = ChargeNotice.load(now: Int(now.timeIntervalSince1970)).noticed
        func drop() { center.removePendingNotificationRequests(withIdentifiers: [id]); ChargeNotice.save(noticed: noticed, plan: nil) }
        guard on(.battery), !l.isCharging else { return drop() }
        // Only a reading from the last two hours. Out of reach, what's planned stays as it is.
        guard let r = l.batterySamples.last, now.timeIntervalSince1970 - Double(r.ts) < 7200 else { return }
        // This evening until bedtime has passed (23:00 when unknown, midnight for a bedtime after it), then tomorrow's.
        let b = store.bedtime.map { ($0 % 1440 + 1440) % 1440 }, late = b.map { $0 >= 18 * 60 ? $0 : $0 < 12 * 60 ? 1439 : 23 * 60 } ?? 23 * 60
        let day = cal.startOfDay(for: now), today = now < (cal.date(bySettingHour: late / 60, minute: late % 60, second: 0, of: day) ?? day)
        guard let eve = cal.date(byAdding: .day, value: today ? 0 : 1, to: day).flatMap({ cal.date(bySettingHour: 18, minute: 0, second: 0, of: $0) }) else { return }
        // The night ends at the alarm or the usual time, at 9:00 while neither is known.
        let w = ((store.wake ?? 9 * 60) % 1440 + 1440) % 1440
        guard let end = (0...2).compactMap({ cal.date(byAdding: .day, value: $0, to: eve).flatMap { cal.date(bySettingHour: w / 60, minute: w % 60, second: 0, of: $0) } }).first(where: { $0 > eve }) else { return }
        let usable = BatteryEstimator.usableHours(soc: r.soc, estimate: l.batteryEstimate, ratedHours: l.batteryRatedHours)
        let at = BatteryEstimator.eveningWarning(now: Int(now.timeIntervalSince1970), evening: Int(eve.timeIntervalSince1970), nightEnd: Int(end.timeIntervalSince1970),
                                                 soc: r.soc, usableHours: usable, charging: l.charging)
        guard case .plan(let p) = ChargeNotice.evening(day: Repository.localDayKey(eve), at: at, noticed: noticed) else { return drop() }
        // Planned hours ahead, so no percentage: it would be old by then. And "may": the reserve is in it.
        let c = UNMutableNotificationContent(); c.title = "Charge your strap this evening"; c.sound = .default
        c.body = "It may not last until you get up at \(Fmt.clock(minutes: w))."
        let t = Date(timeIntervalSince1970: TimeInterval(p.at))
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: t.timeIntervalSince(now) < 5 ? nil : UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: t), repeats: false)))
        ChargeNotice.save(noticed: noticed, plan: p)
    }

    /// "Your strap is charging slowly": said while it can still be put right, once for each time on the charger.
    private func speed() {
        let id = "battery-slow", l = model.live, now = Int(Date().timeIntervalSince1970)
        packSince = l.packSocPct == nil ? nil : packSince ?? now
        let s = ChargeSpeed.slow(l.batterySamples, packSince: packSince, pack: l.packSocPct, now: now)
        if s != slow { slow = s }
        guard let s else {
            // Off the charger, or charging well again: the notice has done its job.
            if l.packSocPct == nil || ChargeSpeed.gaining(l.batterySamples, now: now) { center.removeDeliveredNotifications(withIdentifiers: [id]) }
            return
        }
        guard allowed == true, on(.battery), now - d.integer(forKey: "alert.slow") > 3 * 3600 else { return }
        d.set(now, forKey: "alert.slow")
        guard UIApplication.shared.applicationState != .active else { return }       // the strap page says it
        let c = UNMutableNotificationContent(), at = l.batterySamples.last.map { "At \(Int($0.soc.rounded()))%" } ?? "", why = "Check that the pack sits flat, with no metal in between."
        switch s {
        case .slow(let r): c.title = "Your strap is charging slowly"; c.body = "\(at), and only \(Int(r.rounded()))% more an hour. \(why)"
        case .nothing: c.title = "Your strap isn’t charging"; c.body = "\(at), with the battery pack on it. \(why)"
        }
        c.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    /// "Nothing from your strap since 14:20" (`SilentStrap`): planned anew with each contact, so it comes at its time even when
    /// the app isn't running, and once for each silence. Not after a low battery: that has its own notices.
    private func silence(_ again: Bool = false) {
        let id = "battery-silent", l = model.live
        let synced = l.lastSyncedAt ?? 0, last = Date(timeIntervalSince1970: max(synced, Double(l.batterySamples.last?.ts ?? 0), Double(l.lastFrameAtUnix ?? 0)))
        var may = allowed
        #if DEBUG
        if CommandLine.arguments.contains("--silent-anyway") { may = true }     // the simulator can't allow notifications without a tap
        #endif
        guard last.timeIntervalSince(heard) >= 300 || again && heard.timeIntervalSince1970 > 0, let may else { return }
        if last > heard {
            heard = last; d.set(heard.timeIntervalSince1970, forKey: "strap.heard")
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
        let at = SilentStrap.due(heard: heard, bedtime: store.bedtime, wake: store.wake), now = Date(), cal = Calendar.current
        guard may, on(.battery), at > now, (l.batterySamples.last?.soc ?? 100) > Double(BatteryNotifier.BatteryAlertPolicy.lowThreshold) else {
            return center.removePendingNotificationRequests(withIdentifiers: [id])
        }
        let c = UNMutableNotificationContent(), sameDay = cal.isDate(heard, inSameDayAs: at)
        c.title = "Nothing from your strap since \(Fmt.string(heard, sameDay ? "HH:mm" : "EEEE, HH:mm"))"; c.body = "It may be empty or out of reach."; c.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
        #if DEBUG
        print("SILENT \(c.title), planned for \(Fmt.string(at, "EEE HH:mm"))")
        #endif
    }
    /// The last contact, kept: after a restart the app only knows of the last full sync, which can be hours older.
    private lazy var heard = Date(timeIntervalSince1970: d.double(forKey: "strap.heard"))

    /// What was logged outside of the app goes into the log at its own time. The widgets get the new counts before it leaves
    /// the queue, so a count never drops in between.
    func takeIn() {
        guard let model, let store, store.loaded else { return }
        let q = LogQueue.all(); guard !q.isEmpty else { return }
        // Remembered by its own number, should the app be stopped between logging it and clearing it.
        var taken = d.stringArray(forKey: "log.taken") ?? []
        for x in q where !taken.contains(x.id) {
            Moments.shared.log(x.tag, at: Date(timeIntervalSince1970: x.at), model); taken.append(x.id)
        }
        d.set(Array(taken.suffix(50)), forKey: "log.taken")
        glance(); q.forEach(LogQueue.remove); WidgetCenter.shared.reloadTimelines(ofKind: "log")
    }

    /// One evening reminder, about an hour before bed, for things logged on at least 5 of the last 7 days and not yet today
    /// (`LogReminder`). Not while ill, not after "Not today", and gone again once they're logged.
    func habits() {
        let id = "habit", cal = Calendar.current, now = Date(), today = Repository.localDayKey(now)
        guard let model, let store, store.loaded else { return }
        let all = Moments.shared.entries(model), logged = Dictionary(grouping: all, by: \.tag).mapValues { Set($0.map { Repository.localDayKey($0.at) }) }
        let before = (1...LogReminder.days).compactMap { cal.date(byAdding: .day, value: -$0, to: now).map(Repository.localDayKey) }
        var asked = on(.habit) && allowed == true
        #if DEBUG
        if CommandLine.arguments.contains("--habit-anyway") { asked = true }     // the simulator can't allow notifications without a tap
        #endif
        let miss = asked && SpellStore.shared.ill == nil && d.string(forKey: "alert.done.habit") != today
            ? LogReminder.missing(logged, today: today, before: before, order: Tags.shared.list) : []
        center.removePendingNotificationRequests(withIdentifiers: [id])
        // What was asked about this evening and has been answered since: the notification goes, or says what's left, quietly.
        let sent = d.string(forKey: "alert.habit.asked") == today
        if miss.isEmpty || !sent { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        let t = LogReminder.time(bedtime: store.bedtime)
        var at = cal.date(bySettingHour: t / 60, minute: t % 60, second: 0, of: now) ?? now
        #if DEBUG
        if CommandLine.arguments.contains("--habit-soon") { at = now.addingTimeInterval(8) }
        print("HABIT missing \(miss) at \(Fmt.string(at, "HH:mm")), allowed \(allowed as Any)")
        #endif
        guard !miss.isEmpty else { return }
        let c = habit(miss, all, today, now)
        if at <= now {
            guard sent, d.stringArray(forKey: "alert.habit.what") != miss else { return }
            d.set(miss, forKey: "alert.habit.what")
            Task {
                guard await center.deliveredNotifications().contains(where: { $0.request.identifier == id }) else { return }
                c.sound = nil; c.interruptionLevel = .passive
                try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
            }
            return
        }
        d.set(today, forKey: "alert.habit.asked"); d.set(miss, forKey: "alert.habit.what")
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
    }
    private func habit(_ miss: [String], _ all: [Entry], _ today: String, _ now: Date) -> UNMutableNotificationContent {
        let cal = Calendar.current, c = UNMutableNotificationContent(); c.title = LogReminder.title(miss); c.sound = .default
        c.body = miss.count == 1 ? "You log it most days, and not yet today." : "You log them most days, and not yet today."
        if miss.count == 1, let t = miss.first {
            c.categoryIdentifier = "habit"
            let usual = LogReminder.usual(all.filter { $0.tag == t && $0.at > now.addingTimeInterval(-8 * 86_400) }.map { cal.component(.hour, from: $0.at) * 60 + cal.component(.minute, from: $0.at) })
            c.userInfo = ["tag": t, "day": today, "usual": usual ?? -1]
        } else { c.userInfo = ["day": today] }
        return c
    }

    // MARK: Widgets

    private func glance() {
        guard store.loaded, let t = store.today else { return }
        let x = store.details[t.key]
        var g = Glance(day: t.key, recovery: t.recovery, sleep: t.sleepScore.map { Int($0.rounded()) }, strain: store.strain(t).map { Int($0.rounded()) },
                       aim: t.recovery.flatMap { $0 >= 34 ? store.target(t)?.range.lowerBound : nil }, aimTo: t.recovery.flatMap { $0 >= 34 ? store.target(t)?.range.upperBound : nil }, asleep: t.sleepMin, head: store.advice(t),
                       battery: (model.live.batteryPct ?? store.savedBattery).map { Int($0.rounded()) }, bed: store.bedtime)
        if let h = x?.heart, h.low != nil { g.heart = h.columns.map(\.bpm); g.low = h.low; g.high = h.high; g.until = h.to }
        else if let o = Glance.load(), !o.heart.isEmpty { g.heart = o.heart; g.low = o.low; g.high = o.high; g.until = o.until }      // not read yet: keep the last chart
        if let n = t.night, let m = t.sleepMin {
            g.slept = .init(day: t.key, score: t.sleepScore.map { Int($0.rounded()) }, asleep: m, from: n.start, to: n.end,
                            stages: DepthChart.slices(n).map { $0 == "wake" ? "W" : $0 == "rem" ? "R" : $0 == "deep" ? "D" : "L" }.joined())
        } else { g.slept = Glance.load()?.slept }          // no night yet today: the last one stays, shown as old
        let key = Glance.key(Date()), here = Moments.shared.entries(model).filter { Glance.key($0.at) == key }
        g.logDay = key; g.log = Tags.shared.list.prefix(6).map { t in .init(tag: t, n: here.filter { $0.tag == t }.count) }
        guard g != shown else { return }
        // iOS allows a few dozen redraws a day, so small changes wait.
        var same = g; same.heart = shown.heart; same.low = shown.low; same.high = shown.high; same.until = shown.until; same.battery = shown.battery; same.strain = shown.strain
        guard same != shown || Date().timeIntervalSince(drawn) > 900 || UIApplication.shared.applicationState == .active else { return }
        g.save(); shown = g; drawn = Date(); WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Taps

    // Both answer iOS on the main thread. Written as `async` they answered from a background thread, and iOS stops the app for that
    // the moment a notification is tapped.
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in done([.banner, .list, .sound]) }
    }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let q = r.notification.request
        answer(q.identifier, r.actionIdentifier, q.content.userInfo, done)
    }
    /// What a tap or a button on a notification does. `done` is iOS's, and it's called on the main thread, whatever thread this came in on.
    nonisolated func answer(_ id: String, _ act: String, _ i: [AnyHashable: Any], _ done: @escaping () -> Void) {
        Task { @MainActor in
            if id == "habit" { habit(act, i["tag"] as? String, i["day"] as? String, i["usual"] as? Int) } else {
                var w: Draft?
                if let a = i["from"] as? Double, let b = i["to"] as? Double, let s = i["sport"] as? String { w = Draft(kind: .found, start: Date(timeIntervalSince1970: a), end: Date(timeIntervalSince1970: b), sport: s) }
                await tapped(id, act, w)
            }
            done()         // iOS may stop the app as soon as this is called
        }
    }
    /// "Not today" counts for that day only. "Log it" and a tap open Today at the log; "Log it" asks when, from the usual time.
    private func habit(_ act: String, _ tag: String?, _ day: String?, _ usual: Int?) {
        if act == "skip" { if let day { d.set(day, forKey: "alert.done.habit") }; center.removeDeliveredNotifications(withIdentifiers: ["habit"]); return }
        // On the day it asked about, also when it's tapped after midnight.
        let cal = Calendar.current, ymd = (day ?? "").split(separator: "-").compactMap { Int($0) }
        let on = ymd.count == 3 ? cal.date(from: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2])) : nil
        let at = usual.flatMap { u in u >= 0 ? cal.date(bySettingHour: u / 60, minute: u % 60, second: 0, of: on ?? Date()) : nil }.map { min($0, Date()) }
        Door.shared.log = .init(tag: act == "log" ? tag ?? "" : "", at: at)
        Door.shared.go(.log)
    }
    private func tapped(_ id: String, _ act: String, _ w: Draft?) async {
        if act == "save" || act == "no" {
            guard let w else { return }
            for _ in 0..<40 where !store.loaded { try? await Task.sleep(for: .milliseconds(500)) }
            if act == "save" { await store.save(w) } else { store.notAWorkout(w) }
        } else { Door.shared.go(id.hasPrefix("battery") ? .strap : Alert(rawValue: id)?.place ?? .today) }
    }
}

extension LiveState {
    /// The strap's own flag can stay off through a whole charge, so a rising level counts too.
    var isCharging: Bool { charging == true || ChargeSpeed.gaining(batterySamples, now: Int(Date().timeIntervalSince1970)) }
}

struct AlertsView: View {
    @ObservedObject private var a = Alerts.shared
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Page { BackHeader("Settings") } content: {
            PageTitle("Notifications", a.allowed == true ? "Only what’s worth knowing." : a.denied ? "They’re switched off in iOS Settings." : "Noop+ stays quiet until you allow it.").padding(.bottom, 14)
            if a.allowed != true { Button(a.denied ? "Open iOS Settings" : "Allow notifications") { Haptic.tick(); Task { await a.ask() } }.buttonStyle(Big()).padding(.bottom, 16) }
            VStack(spacing: 0) { ForEach(Array(Alert.allCases.enumerated()), id: \.element.id) { i, x in Toggle2(x.name, x.sub, on: a.on(x), first: i == 0) { a.set(x, $0) } } }
                .opacity(a.allowed == true ? 1 : 0.4).disabled(a.allowed != true)
        }
        .task(id: phase) { await a.refresh() }
    }
}

/// At most one of these on Today: the most important thing to know or to answer.
struct TodayCard: View {
    @Binding var path: [Route]
    let openBody: () -> Void
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @ObservedObject private var alerts = Alerts.shared
    @AppStorage("card.health") private var seenHealth = ""
    @AppStorage("card.week") private var seenWeek = ""
    @AppStorage("card.alerts") private var seenAlerts = false
    @AppStorage(Insights.seen) private var seenInsights = false
    @EnvironmentObject private var ai: AISettings
    @ObservedObject private var insights = Insights.shared

    var body: some View {
        let key = store.today?.key ?? ""
        Group {
            if model.healthAlert != nil, !store.unusualNow().isEmpty, seenHealth != key {
                card("Some readings are unusual", "\(Fmt.list(store.unusualNow().map(\.name))). Take it easy today.", "See them", openBody, "Okay") { seenHealth = key }
            } else if let w = store.found {
                card("Was this a workout?", "\(Fmt.span(w.minutes)) \(Calendar.current.isDateInToday(w.start) ? "today" : Calendar.current.isDateInYesterday(w.start) ? "yesterday" : "on " + Fmt.string(w.start, "EEEE")) at \(Fmt.string(w.start, "HH:mm"))\(w.sure ? ". Looks like \(w.sport.lowercased())" : "").",
                     "Check and save", { session.draft = w }, "No") { store.notAWorkout(w) }
            } else if Calendar.current.component(.weekday, from: Date()) == 2, seenWeek != key, let w = store.week(1), w.days >= 4 {
                card("Your week", w.line, "Open", { seenWeek = key; path.append(.week(1)) }, "Later") { seenWeek = key }
            } else if ai.ready, !insights.on, !seenInsights, store.today?.recovery != nil {
                card("Should \(ai.brain.name) write the lines under your scores?", "It gets your readings in the morning and evening and says what they mean that day. It runs on your own key.", "Turn on", { withAnimation(.snappy) { seenInsights = true; insights.on = true } }, "No thanks") { seenInsights = true }
            } else if alerts.allowed == nil, !seenAlerts, store.nightsLearned >= 4 {
                card("Want to know when your recovery is ready?", "Noop+ can tell you in the morning, and when it’s time for bed.", "Allow", { seenAlerts = true; Task { await alerts.ask() } }, "No thanks") { seenAlerts = true }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
    private func card(_ t: String, _ sub: String, _ yes: String, _ go: @escaping () -> Void, _ no: String, _ away: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t).font(.g(17, .semi)).fixedSize(horizontal: false, vertical: true)
            Text(sub).font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
            HStack(spacing: 8) {
                Button { Haptic.tick(); go() } label: { Text(yes).font(.g(15, .semi)).foregroundStyle(.black).padding(.horizontal, 18).frame(height: 40).background(.white, in: Capsule()) }
                Button { Haptic.tick(); withAnimation(.snappy) { away() } } label: { Text(no).font(.g(15, .semi)).foregroundStyle(C.sub).padding(.horizontal, 14).frame(height: 40) }
            }
            .buttonStyle(Press()).padding(.top, 14)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).background(C.card, in: RoundedRectangle(cornerRadius: 24)).padding(.top, 22)
    }
}
