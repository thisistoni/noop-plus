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
    private var bag = Set<AnyCancellable>()
    private var shown = Glance(), drawn = Date.distantPast
    private let d = UserDefaults.standard, center = UNUserNotificationCenter.current()

    func on(_ a: Alert) -> Bool { a == .battery ? model?.behavior.batteryAlerts ?? true : d.object(forKey: "alert." + a.rawValue) as? Bool ?? (a != .target && a != .habit) }
    func set(_ a: Alert, _ v: Bool) {
        objectWillChange.send()
        d.set(v, forKey: "alert." + a.rawValue)
        if a == .battery { model.behavior.batteryAlerts = v }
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
        Task { await refresh() }
    }
    func refresh() async {
        let s = await center.notificationSettings().authorizationStatus
        allowed = s == .notDetermined ? nil : s != .denied; denied = s == .denied
    }
    func ask() async {
        if denied { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { await UIApplication.shared.open(u) }; return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound]); await refresh(); bedtime(); habits()
    }

    // MARK: When new data is in

    private func changed() async {
        guard store.loaded else { return }
        glance(); await look(); bedtime(); charge(); habits()
        guard let t = store.today else { return }
        let now = Date(), hour = Calendar.current.component(.hour, from: now)
        // The first version of a night can still grow, so it has to be over for a while.
        if let r = t.recovery, let n = t.night, (t.sleepMin ?? 0) >= 120, now.timeIntervalSince1970 - Double(n.end) > 1200, hour < 15 {
            post(.morning, "Recovery \(r)", glanceHead(t) + (t.sleepMin.map { " You slept \(Fmt.hours($0))." } ?? ""), key: t.key)
        }
        if let r = t.recovery, r >= 34, let a = store.target(t)?.range, let s = store.strain(t), s >= Double(a.lowerBound) {
            post(.target, "Strain target reached", "You’re at \(Int(s.rounded())), and \(a.lowerBound) to \(a.upperBound) suits today.", key: t.key)
        }
        if model.healthAlert != nil {
            let n = store.unusualNow().map { $0.name.lowercased() }
            post(.health, "Some readings are unusual", (n.isEmpty ? "Last night was off from your normal." : "Off from your normal: \(n.joined(separator: ", ")).") + " Take it easy today.", key: t.key)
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
    private func glanceHead(_ t: Day) -> String { t.recovery.map { $0 >= 67 ? "Recovered. Go hard today." : $0 >= 34 ? "Steady. Keep it moderate." : "Run down. Take it easy." } ?? "" }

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
              let at = [b - 30, 1440 + b - 30].compactMap({ Calendar.current.date(byAdding: .minute, value: $0, to: Calendar.current.startOfDay(for: Date())) }).first(where: { $0 > Date() }) else { return }
        let c = UNMutableNotificationContent(); c.title = "Bed by \(Fmt.clock(minutes: b))"; c.sound = .default
        c.body = "That gives you \(Fmt.hours(Double(w - b - 10))) before \(store.wakePhrase) at \(Fmt.clock(minutes: w))."
        center.add(UNNotificationRequest(identifier: "bedtime", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
    }

    /// "Charge it this evening", once a day: from 18:00, or right away if that has begun, when the strap would stop before
    /// the coming night ends, with a reserve. Before its use is measured it goes by the model's rated life.
    private func charge() {
        let id = "battery-evening", l = model.live, cal = Calendar.current, now = Date()
        guard on(.battery), allowed == true, let pct = l.batteryPct ?? store.savedBattery, l.charging != true else { return center.removePendingNotificationRequests(withIdentifiers: [id]) }
        // This evening until bedtime has passed (23:00 when unknown, midnight for a bedtime after it), then tomorrow's.
        let b = store.bedtime.map { ($0 % 1440 + 1440) % 1440 }, late = b.map { $0 >= 18 * 60 ? $0 : $0 < 12 * 60 ? 1439 : 23 * 60 } ?? 23 * 60
        let day = cal.startOfDay(for: now), today = now < day.addingTimeInterval(Double(late) * 60)
        guard let eve = cal.date(byAdding: .day, value: today ? 0 : 1, to: day).map({ $0.addingTimeInterval(18 * 3600) }) else { return }
        // The night ends at the alarm or the usual time, at 9:00 while neither is known.
        let w = store.wake ?? 9 * 60, start = cal.startOfDay(for: eve)
        guard let end = [0, 1, 2].map({ start.addingTimeInterval(Double($0 * 1440 + w) * 60) }).first(where: { $0 > eve }) else { return }
        let usable = BatteryEstimator.usableHours(soc: pct, estimate: l.batteryEstimate, ratedHours: l.batteryRatedHours)
        guard let at = BatteryEstimator.eveningWarning(now: Int(now.timeIntervalSince1970), evening: Int(eve.timeIntervalSince1970), nightEnd: Int(end.timeIntervalSince1970),
                                                       soc: pct, usableHours: usable, charging: l.charging) else { return center.removePendingNotificationRequests(withIdentifiers: [id]) }
        let key = Repository.localDayKey(eve)
        guard d.string(forKey: "alert.done." + id) != key else { return }
        d.set(key, forKey: "alert.done." + id)
        let c = UNMutableNotificationContent(); c.title = "Charge your strap this evening"; c.sound = .default
        c.body = "At \(Int(pct.rounded()))% it would stop before you get up at \(Fmt.clock(minutes: w))."
        let t = Date(timeIntervalSince1970: TimeInterval(at))
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: t.timeIntervalSince(now) < 5 ? nil : UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: t), repeats: false)))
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
        // What was asked about this evening and has been answered since: the notification goes.
        if miss.isEmpty || d.string(forKey: "alert.habit.asked") != today { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        var at = cal.startOfDay(for: now).addingTimeInterval(Double(LogReminder.time(bedtime: store.bedtime)) * 60)
        #if DEBUG
        if CommandLine.arguments.contains("--habit-soon") { at = now.addingTimeInterval(8) }
        print("HABIT missing \(miss) at \(Fmt.string(at, "HH:mm")), allowed \(allowed as Any)")
        #endif
        guard !miss.isEmpty, at > now else { return }
        let c = UNMutableNotificationContent(); c.title = LogReminder.title(miss); c.sound = .default
        c.body = miss.count == 1 ? "You log it most days, and not yet today." : "You log them most days, and not yet today."
        if miss.count == 1, let t = miss.first {
            c.categoryIdentifier = "habit"
            let usual = LogReminder.usual(all.filter { $0.tag == t && $0.at > now.addingTimeInterval(-8 * 86_400) }.map { cal.component(.hour, from: $0.at) * 60 + cal.component(.minute, from: $0.at) })
            c.userInfo = ["tag": t, "day": today, "usual": usual ?? -1]
        } else { c.userInfo = ["day": today] }
        d.set(today, forKey: "alert.habit.asked")
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
    }

    // MARK: Widgets

    private func glance() {
        guard store.loaded, let t = store.today else { return }
        let x = store.details[t.key]
        var g = Glance(day: t.key, recovery: t.recovery, sleep: t.sleepScore.map { Int($0.rounded()) }, strain: store.strain(t).map { Int($0.rounded()) },
                       aim: t.recovery.flatMap { $0 >= 34 ? store.target(t)?.range.lowerBound : nil }, aimTo: t.recovery.flatMap { $0 >= 34 ? store.target(t)?.range.upperBound : nil }, asleep: t.sleepMin, head: glanceHead(t),
                       battery: (model.live.batteryPct ?? store.savedBattery).map { Int($0.rounded()) }, bed: store.bedtime)
        if let h = x?.heart, h.low != nil { g.heart = h.columns.map(\.bpm); g.low = h.low; g.high = h.high; g.until = h.to }
        else if let o = Glance.load(), !o.heart.isEmpty { g.heart = o.heart; g.low = o.low; g.high = o.high; g.until = o.until }      // not read yet: keep the last chart
        if let n = t.night, let m = t.sleepMin {
            g.slept = .init(day: t.key, score: t.sleepScore.map { Int($0.rounded()) }, asleep: m, from: n.start, to: n.end,
                            stages: DepthChart.slices(n).map { $0 == "wake" ? "W" : $0 == "rem" ? "R" : $0 == "deep" ? "D" : "L" }.joined())
        } else { g.slept = Glance.load()?.slept }          // no night yet today: the last one stays, shown as old
        guard g != shown else { return }
        // iOS allows a few dozen redraws a day, so small changes wait.
        var same = g; same.heart = shown.heart; same.low = shown.low; same.high = shown.high; same.until = shown.until; same.battery = shown.battery; same.strain = shown.strain
        guard same != shown || Date().timeIntervalSince(drawn) > 900 || UIApplication.shared.applicationState == .active else { return }
        g.save(); shown = g; drawn = Date(); WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Taps

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let id = r.notification.request.identifier, act = r.actionIdentifier
        let i = r.notification.request.content.userInfo
        if id == "habit" { await habit(act, i["tag"] as? String, i["day"] as? String, i["usual"] as? Int); return }
        var w: Draft?
        if let a = i["from"] as? Double, let b = i["to"] as? Double, let s = i["sport"] as? String { w = Draft(kind: .found, start: Date(timeIntervalSince1970: a), end: Date(timeIntervalSince1970: b), sport: s) }
        await tapped(id, act, w)         // iOS may stop the app as soon as this returns
    }
    /// "Not today" counts for that day only. "Log it" and a tap open Today at the log; "Log it" asks when, from the usual time.
    private func habit(_ act: String, _ tag: String?, _ day: String?, _ usual: Int?) {
        if act == "skip" { if let day { d.set(day, forKey: "alert.done.habit") }; center.removeDeliveredNotifications(withIdentifiers: ["habit"]); return }
        let at = usual.flatMap { $0 >= 0 ? Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double($0) * 60) : nil }.map { min($0, Date()) }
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

    var body: some View {
        let key = store.today?.key ?? ""
        Group {
            if model.healthAlert != nil, !store.unusualNow().isEmpty, seenHealth != key {
                card("Some readings are unusual", "\(store.unusualNow().map(\.name).joined(separator: ", ")). Take it easy today.", "See them", openBody, "Okay") { seenHealth = key }
            } else if let w = store.found {
                card("Was this a workout?", "\(Fmt.span(w.minutes)) \(Calendar.current.isDateInToday(w.start) ? "today" : Calendar.current.isDateInYesterday(w.start) ? "yesterday" : "on " + Fmt.string(w.start, "EEEE")) at \(Fmt.string(w.start, "HH:mm"))\(w.sure ? ". Looks like \(w.sport.lowercased())" : "").",
                     "Check and save", { session.draft = w }, "No") { store.notAWorkout(w) }
            } else if Calendar.current.component(.weekday, from: Date()) == 2, seenWeek != key, let w = store.week(1), w.days >= 4 {
                card("Your week", w.line, "Open", { seenWeek = key; path.append(.week(1)) }, "Later") { seenWeek = key }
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
