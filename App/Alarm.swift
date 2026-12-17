import AlarmKit
import AppIntents
import Combine
import StrandAnalytics
import SwiftUI
import UserNotifications
import WhoopProtocol

/// Wakes you with the strap, and with the iPhone if that didn't do it.
///
/// The strap keeps the times itself, so it buzzes even if this app isn't running: the latest time in slot 2, and for a smart
/// alarm the moment you'll have slept enough in slot 1. That moment is worked out again after every sync during the night.
/// Messages to the strap wait while it hands over its history, see `AlarmSendGate`.
@MainActor final class Alarm: ObservableObject {
    static let shared = Alarm()
    struct Plan: Codable, Equatable {
        var on = false, smart = false, minutes = 420, days = Set(1...7)       // 1 is Sunday, as in Calendar
        var recovered = false                                                 // smart: wake when recovered instead of when slept enough
        var phone = true
    }
    @Published var plan: Plan { didSet { guard plan != oldValue else { return }; if let x = try? JSONEncoder().encode(plan) { d.set(x, forKey: "alarm.plan") }; changed() } }
    @Published private(set) var next: Date?              // the latest time, the next time around
    @Published private(set) var early: Date?             // when the smart one is expected to go off
    /// What the strap said its slots hold, kept across launches with the strap it came from.
    @Published private(set) var stored: [UInt8: Int] = [:] { didSet { d.set(Dictionary(uniqueKeysWithValues: stored.map { (String($0.key), $0.value) }), forKey: "alarm.stored") } }
    @Published private(set) var refused = false          // iOS doesn't let us ring
    @Published private(set) var test: Test?
    enum Test { case waiting, worked, silent, away }

    static let phoneDelay: TimeInterval = 180, window: TimeInterval = 3 * 3600, shortest = 6 * 3600
    private let d = UserDefaults.standard
    private var model: AppModel!, store: DayStore!
    private var bag = Set<AnyCancellable>(), soon: Task<Void, Never>?, timer: Timer?
    private var ringing: (at: Date, for: Date)?          // when it went off and for which latest time, until it's stopped
    private var strapRang = Date.distantPast, calling: Task<Void, Never>?, phoneJob: Task<Void, Never>?
    private var strap: String? { didSet { d.set(strap, forKey: "alarm.strap") } }
    /// After a connect the strap is asked what it holds before anything is written: it can have lost it to another
    /// app, a reset or new firmware, and a rewrite of what it already has isn't worth a message.
    private var checked = true, asked: Date?, heard = Set<UInt8>()
    /// Writes per slot on this link, so a strap that answers with another time isn't written to all night.
    private var tries = AlarmSendGate.Tries()
    /// The slots the strap doesn’t take their time for, on this link.
    @Published private(set) var refusedNoted = Set<UInt8>()
    /// Since when messages wait for a sync to end, on this link. A new link starts its own wait.
    private var waitingSince: Date?, retryAt: Date?, retryJob: Task<Void, Never>?

    /// Everything up to here is over: stopped, or skipped.
    private var done: Date { get { Date(timeIntervalSince1970: d.double(forKey: "alarm.done")) } set { d.set(newValue.timeIntervalSince1970, forKey: "alarm.done") } }
    /// The latest time whose early buzz has already happened, so it happens once.
    private var early1: Date { get { Date(timeIntervalSince1970: d.double(forKey: "alarm.early")) } set { d.set(newValue.timeIntervalSince1970, forKey: "alarm.early") } }

    init() {
        plan = d.data(forKey: "alarm.plan").flatMap { try? JSONDecoder().decode(Plan.self, from: $0) } ?? Plan()
        stored = ((d.dictionary(forKey: "alarm.stored") as? [String: Int]) ?? [:]).reduce(into: [:]) { a, e in if let k = UInt8(e.key) { a[k] = e.value } }
        strap = d.string(forKey: "alarm.strap")
    }

    func attach(_ m: AppModel, _ s: DayStore) {
        model = m; store = s
        m.live.onSmartAlarmFired = { [weak self] in self?.strapFired() }
        m.live.onAlarmStored = { [weak self] id, at in self?.answered(id, at) }
        m.live.onSyncQuiet = { [weak self] in if self?.waitingSince != nil || self?.checked == false { self?.later(0.5) } }
        m.live.$connectSettled.dropFirst().sink { [weak self] _ in self?.linked() }.store(in: &bag)
        s.$version.dropFirst().sink { [weak self] _ in self?.later(3) }.store(in: &bag)
        // Another time zone or a changed clock: the same wake time is another moment.
        for n in [Notification.Name.NSSystemTimeZoneDidChange, UIApplication.significantTimeChangeNotification] {
            NotificationCenter.default.publisher(for: n).receive(on: DispatchQueue.main).sink { [weak self] _ in NSTimeZone.resetSystemTimeZone(); self?.later(1) }.store(in: &bag)
        }
        // The heart rate wakes this app every few seconds at night, a timer alone might sleep.
        m.live.$heartRate.throttle(for: .seconds(5), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in self?.check() }.store(in: &bag)
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in Task { @MainActor in Alarm.shared.check() } }
        later(1)
    }
    private func changed() {
        if !plan.on || !plan.smart { early = nil }
        store?.objectWillChange.send(); later(0.6)
    }
    private func later(_ s: Double) { soon?.cancel(); soon = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { await refresh() } } }

    // MARK: When

    private func after(_ t: Date) -> Date? { plan.on ? AppModel.nextSmartAlarmDate(minutes: plan.minutes, weekdays: plan.days, from: t) : nil }
    /// Minutes after midnight, if it goes off within the coming day. The bedtime goes by this.
    var tonight: Int? { guard let n = after(max(Date(), done)), n.timeIntervalSinceNow < 27 * 3600 else { return nil }; return plan.minutes }

    func refresh() async {
        guard model != nil else { return }
        let now = Date()
        // Today's time stays the one to look at until the iPhone has had its turn.
        next = after(max(now.addingTimeInterval(-Self.phoneDelay), done))
        // Whoever is using the app after the latest time is up.
        if let n = next, n <= now, UIApplication.shared.applicationState == .active { done = n; over(); next = after(now) }
        early = await expected(now)
        noteMorning(now)
        #if DEBUG
        if CommandLine.arguments.contains("--demo-asleep") { print("ALARM now", Fmt.string(now, "HH:mm:ss"), "early", early.map { Fmt.string($0, "HH:mm:ss") } ?? "none", "latest", next.map { Fmt.string($0, "EEE HH:mm") } ?? "none", "need", store.today?.book?.aim ?? 0, "tonight", store.tonight?.aim ?? 0) }
        #endif
        arm(now); ring()
    }

    private func expected(_ now: Date) async -> Date? {
        guard plan.smart, let n = next, early1 != n, n > now, n.timeIntervalSince(now) < 14 * 3600, let db = await model.repo.storeHandle() else { return nil }
        let t = Int(now.timeIntervalSince1970), latest = Int(n.timeIntervalSince1970), first = latest - Int(Self.window)
        let rows = (try? await db.sleepStateSamples(deviceId: model.repo.deviceId, from: latest - 14 * 3600, to: t)) ?? []
        let sleep = await Task.detached(priority: .utility) { SmartWake.sleep(rows.map { (ts: $0.ts, state: $0.state) }) }.value
        let key = Repository.localDayKey(n), today = store.today?.key == key ? store.today : nil
        var at: Int?
        if plan.recovered {
            if let r = today?.recovery, r >= 67, let s = sleep, s.seconds >= Self.shortest, t >= first, t < latest - 300 { at = t }
        } else {
            // What this night should bring, the same aim the Sleep page shows for it.
            let goal = today?.book?.aim ?? store.tonight?.aim ?? SleepBook.prior(age: nil)
            at = SmartWake.early(sleep, goal: Int(goal * 60), now: t, earliest: first, latest: latest)
        }
        // The strap only takes a time that's still ahead.
        return at.map { Date(timeIntervalSince1970: TimeInterval(max($0, t + 20))) }
    }

    // MARK: Which mornings it woke someone

    /// The first moment the alarm could wake someone, by the day of that morning. A moment still ahead follows the
    /// plan's latest time; one that has passed stays. A smart alarm's early time counts once the strap held it when it
    /// came, or the app buzzed then (`began`). Mornings kept before that counted from the start of the three hours,
    /// and stay so. The sleep need learns only from mornings it didn't wake someone (`SleepBook.Mornings`).
    private var mornings: [String: Int] {
        get { (d.dictionary(forKey: "alarm.mornings") as? [String: Int]) ?? [:] }
        set { d.set(newValue, forKey: "alarm.mornings") }
    }
    /// The times last sent to slots 1 and 2, in case the strap took one without answering.
    private var sent: [String: Int] {
        get { (d.dictionary(forKey: "alarm.sent") as? [String: Int]) ?? [:] }
        set { d.set(newValue, forKey: "alarm.sent") }
    }
    private func noted(_ now: Date) -> [String: Int] {
        let held = stored.filter { $0.key <= 2 }.map(\.value) + sent.values
        return SleepBook.Mornings.note(mornings, latest: next.map { Int($0.timeIntervalSince1970) }, held: held, now: Int(now.timeIntervalSince1970)) {
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0)))
        }
    }
    private func noteMorning(_ now: Date) {
        let m = noted(now)
        if m != mornings { mornings = m }
        if d.string(forKey: "alarm.mornings.since") == nil { d.set(Repository.localDayKey(now), forKey: "alarm.mornings.since") }
    }
    /// What's needed to tell for each night whether it ended without the alarm, read once (`SleepBook.Mornings.woke`).
    func wakes() -> SleepBook.Mornings {
        .init(first: noted(Date()), since: d.string(forKey: "alarm.mornings.since"), used: d.bool(forKey: "alarm.used"))
    }

    // MARK: The strap

    /// A new link: another strap starts from nothing, a 4.0 can't be asked and is written again, a 5.0 or MG is asked.
    private func linked() {
        let id = model.ble.connectedPeripheralUUID
        if id != strap || model.live.isFour { stored = [:] }
        strap = id; checked = model.live.isFour; asked = nil; heard = []; waitingSince = nil; tries = .init(); refusedNoted = []
        later(2)
    }
    private func answered(_ id: UInt8, _ at: Int) {
        stored[id] = at; heard.insert(id); tries.answered(id, at)
        if asked != nil, heard.isSuperset(of: [1, 2]) { asked = nil }
        // Not for the test's slot, nor a 4.0, which "answers" its own writes: that would undo "Buzz in 15 seconds".
        if id <= 2, !model.live.isFour { later(1) }
    }

    /// Sends what the strap doesn't have yet, once no history sync is running or about to start. Waiting has limits: an
    /// alarm that goes off soon, or a sync that has run too long, and the message goes anyway.
    private func arm(_ now: Date) {
        let four = model.live.isFour, t = Int(now.timeIntervalSince1970)
        let one = early ?? (four ? next.flatMap { $0 > now ? $0 : nil } : nil)
        var want: [UInt8: Int] = [1: one.map { Int($0.timeIntervalSince1970) } ?? 0]
        if !four { want[2] = next.flatMap { $0 > now ? Int($0.timeIntervalSince1970) : nil } ?? 0 }
        // An unanswered read: what the strap holds is unknown again, so it's written.
        if let a = asked, now.timeIntervalSince(a) >= AlarmSendGate.answerWait {
            for id in want.keys where !heard.contains(id) { stored[id] = nil }
            asked = nil
        }
        let untouched = !plan.on && !d.bool(forKey: "alarm.used")
        let verify = !checked && !untouched
        let wished = AlarmSendGate.changes(want: want, known: verify ? [:] : stored, now: t, untouched: untouched)
        let (change, refused) = verify ? (wished, []) : tries.allowed(wished)
        for id in refused where !refusedNoted.contains(id) {
            refusedNoted.insert(id)
            NightLog.note("alarm slot \(id): the strap keeps answering \(NightLog.clock(stored[id] ?? 0)) to \(NightLog.clock(wished[id] ?? 0)), no more writes on this link")
        }
        if !refusedNoted.isSubset(of: refused) { refusedNoted.formIntersection(refused) }
        guard verify || !change.isEmpty else { checked = true; waitingSince = nil; return }
        // Out of reach the next link brings it, and answers still on their way are worth waiting for.
        guard model.ble.alarmReachable, asked == nil else { return }
        let quiet = model.ble.syncQuiet, due = AlarmSendGate.due(changes: change, held: stored, now: t)
        if case .wait(let until) = AlarmSendGate.decide(now: now, quiet: quiet, waitingSince: waitingSince, due: due) {
            if waitingSince == nil { waitingSince = now; NightLog.note("alarm waits for the sync") }
            retry(at: until)
            return
        }
        if !quiet { NightLog.note("alarm goes during a sync: \(due.map { $0.timeIntervalSince(now) <= AlarmSendGate.soon } == true ? "it's due soon" : "the sync ran too long")") }
        waitingSince = nil
        if verify && quiet {
            asked = now; heard = []; checked = true
            for id in want.keys.sorted() { model.ble.readAlarm(id) }
            retry(at: now.addingTimeInterval(AlarmSendGate.answerWait + 1))
            return
        }
        checked = true
        for (id, at) in change.sorted(by: { $0.key < $1.key }) {
            guard model.ble.storeAlarm(id, at: at == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(at))) else { continue }
            tries.sent(id, at); sent[String(id)] = at
            if at > 0 { d.set(true, forKey: "alarm.used") }
        }
    }
    /// The heart rate's `check` comes by every few seconds at night, the task is for when it doesn't.
    private func retry(at t: Date) {
        retryAt = t; retryJob?.cancel()
        retryJob = Task { try? await Task.sleep(for: .seconds(max(0.5, t.timeIntervalSinceNow))); if !Task.isCancelled { retryAt = nil; later(0) } }
    }
    /// The strap has said it holds the next latest time.
    var onStrap: Bool { next.map { n in [1, 2].contains { stored[$0] == Int(n.timeIntervalSince1970) } } ?? false }

    /// The strap keeps answering the latest time with another one.
    var strapRefuses: Bool { !onStrap && refusedNoted.contains(model.live.isFour ? 1 : 2) }

    private func strapFired() {
        strapRang = Date(); NightLog.note("alarm: the strap says it buzzed")
        if test == .waiting { test = .worked; return }
        guard let n = next, n.timeIntervalSinceNow < Self.window + 300 else { return }
        began(n)
    }
    /// It's time. The strap does it by itself, and eight seconds later the app steps in if it didn't.
    private func check() {
        let now = Date()
        if let r = retryAt, r <= now { retryAt = nil; later(0) }
        if let r = ringing, now.timeIntervalSince(max(r.at, r.for)) > 600 { over(); later(0) }
        guard plan.on, let n = next, done < n else { return }
        if ringing == nil, now.timeIntervalSince(n) > Self.phoneDelay + 5 { later(0); return }
        guard let due = [early, n].compactMap({ $0 }).filter({ $0 <= now.addingTimeInterval(-8) }).max(), now.timeIntervalSince(due) < 120,
              calling == nil, (ringing?.at ?? .distantPast) < due.addingTimeInterval(-5) else { return }
        let strapDid = now.timeIntervalSince(strapRang) < 30
        began(n)
        guard !strapDid else { return }
        calling = Task {
            for _ in 0..<8 { if Task.isCancelled || ringing == nil { break }; model.buzz(loops: 6); try? await Task.sleep(for: .seconds(6)) }
            calling = nil
        }
    }
    private func began(_ n: Date) {
        ringing = (Date(), n)
        if n.timeIntervalSinceNow > 0 { var m = mornings; let k = Repository.localDayKey(n), t = Int(Date().timeIntervalSince1970); m[k] = min(m[k] ?? t, t); mornings = m }
        if n.timeIntervalSinceNow > 60 { early1 = n; early = nil }
        model.strapDoubleTapOverride = { [weak self] in self?.stop() }
    }
    private func over() { ringing = nil; calling?.cancel(); calling = nil; model.strapDoubleTapOverride = nil }

    /// You're up: nothing else goes off for this day.
    func stop() {
        guard let n = ringing?.for ?? next.flatMap({ $0 <= Date() ? $0 : nil }) else { return }
        done = max(done, n)
        over(); later(0)
    }
    /// Someone who opens the app after it went off is awake.
    func opened() { if ringing != nil { stop() } else { later(0.5) } }
    func skip() { if let n = next { done = n; early = nil; changed() } }
    var skipped: Date? { done > Date() ? done : nil }
    func unskip() { done = Date(); changed() }

    /// Asks the strap to buzz by itself in a few seconds, the same way it will in the morning.
    func tryIt() {
        guard test != .waiting else { return }
        guard model.live.connected, model.ble.storeAlarm(model.live.isFour ? 1 : 3, at: Date().addingTimeInterval(15)) else { test = .away; return }
        test = .waiting
        Task { try? await Task.sleep(for: .seconds(35)); if test == .waiting { test = .silent }; stored[1] = model.live.isFour ? nil : stored[1]; later(0) }
    }
    func forgetTest() { if test != .waiting { test = nil } }

    // MARK: The iPhone

    private func ring() {
        let want = !plan.on || !plan.phone ? [] : (0..<7).reduce(into: [Date]()) { a, _ in
            if let t = after(a.last ?? max(Date().addingTimeInterval(-Self.phoneDelay), done)) { a.append(t) }
        }.map { $0.addingTimeInterval(Self.phoneDelay) }
        let before = phoneJob, over = done.addingTimeInterval(Self.phoneDelay)
        phoneJob = Task { await before?.value; if #available(iOS 26, *) { await Ringer.keep(want, over: over) { self.refused = $0 } } else { await Self.notify(want) } }
    }
    /// Before iOS 26 an app can't ring like the Clock does, so it's a notification.
    private static func notify(_ want: [Date]) async {
        let c = UNUserNotificationCenter.current(), ids = (0..<7).map { "alarm\($0)" }
        c.removePendingNotificationRequests(withIdentifiers: ids)
        if want.isEmpty { return }
        _ = try? await c.requestAuthorization(options: [.alert, .sound])
        for (i, t) in want.enumerated() where t > Date() {
            let n = UNMutableNotificationContent(); n.title = "Time to get up"; n.sound = .default
            try? await c.add(UNNotificationRequest(identifier: ids[i], content: n, trigger: UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: t), repeats: false)))
        }
    }
}

extension LiveState {
    /// A 4.0 has a single alarm slot, a 5.0 and MG have six.
    var isFour: Bool { UserDefaults.standard.string(forKey: "selectedWhoopModel").flatMap(WhoopModel.init)?.deviceFamily == .whoop4 }
}

@available(iOS 26, *) private enum Ringer {
    struct Nothing: AlarmMetadata {}
    /// One alarm for each of the next seven times, so a single day can be called off.
    private static func id(_ i: Int) -> UUID { UUID(uuidString: "A1A2A3A4-0000-4000-8000-00000000000\(i)")! }
    @MainActor static func keep(_ want: [Date], over: Date, refused: (Bool) -> Void) async {
        let m = AlarmManager.shared, have = (try? m.alarms) ?? []
        let used = want.map { id(Calendar.current.component(.weekday, from: $0)) }
        // One that's ringing is only ended if you've got up, never because the next one is being set.
        for a in have {
            if a.state == .alerting { if case .fixed(let t)? = a.schedule, t <= over { try? m.stop(id: a.id) } } else if !used.contains(a.id) { try? m.cancel(id: a.id) }
        }
        guard !want.isEmpty else { return refused(false) }
        if m.authorizationState == .notDetermined, UIApplication.shared.applicationState == .active { _ = try? await m.requestAuthorization() }
        refused(m.authorizationState == .denied)
        guard m.authorizationState == .authorized else { return }
        for (t, i) in zip(want, used) where t > Date() {
            if let a = have.first(where: { $0.id == i }) {
                if a.state == .alerting { continue }
                if case .fixed(let x)? = a.schedule, abs(x.timeIntervalSince(t)) < 1 { continue }
                try? m.cancel(id: i)
            }
            let alert: AlarmPresentation.Alert
            if #available(iOS 26.1, *) { alert = .init(title: "Time to get up") }
            else { alert = .init(title: "Time to get up", stopButton: .init(text: "Stop", textColor: .white, systemImageName: "stop.fill")) }
            _ = try? await m.schedule(id: i, configuration: .alarm(schedule: .fixed(t), attributes: AlarmAttributes<Nothing>(presentation: .init(alert: alert), tintColor: C.blue), stopIntent: StopAlarm()))
        }
    }
}
/// Runs when the iPhone's alarm is stopped, so the strap is quiet too.
struct StopAlarm: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop the alarm"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { Alarm.shared.stop(); return .result() }
}

// MARK: - The page

struct AlarmView: View {
    @ObservedObject private var a = Alarm.shared
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var store: DayStore

    var body: some View {
        Page { BackHeader("Back") } content: {
            Headline(value: Fmt.clock(minutes: a.plan.minutes), name: !a.plan.on ? "Alarm is off" : a.plan.smart ? "Smart alarm" : "Fixed alarm", line: line)
                .opacity(a.plan.on ? 1 : 0.45).animation(.easeOut(duration: 0.2), value: a.plan.on)
            VStack(spacing: 0) {
                Toggle2("Alarm", "Your strap buzzes, without a sound", on: a.plan.on, first: true) { a.plan.on = $0 }
                Row(title: a.plan.smart ? "Wake me by" : "Wake me at") {
                    DatePicker("Time", selection: Binding(get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(a.plan.minutes) * 60) },
                                                          set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); a.plan.minutes = (c.hour ?? 7) * 60 + (c.minute ?? 0) }), displayedComponents: .hourAndMinute)
                        .labelsHidden().tint(C.blue)
                }
                days
            }
            .padding(.top, 18)
            Section2("How it wakes you")
            kind("Fixed", "At exactly \(Fmt.clock(minutes: a.plan.minutes))", on: !a.plan.smart, first: true) { a.plan.smart = false }
            kind("Smart, when you’ve slept enough", "Up to three hours earlier, \(Fmt.clock(minutes: a.plan.minutes)) at the latest", on: a.plan.smart && !a.plan.recovered) { a.plan.smart = true; a.plan.recovered = false }
            kind("Smart, when you’ve recovered", "Once recovery reaches 67, after 6 hours of sleep or more. \(Fmt.clock(minutes: a.plan.minutes)) at the latest", on: a.plan.smart && a.plan.recovered) { a.plan.smart = true; a.plan.recovered = true }
            Section2("If you sleep through it")
            Toggle2("Your iPhone rings too", phone, on: a.plan.phone, first: true) { a.plan.phone = $0 }
            Text("Double tap your strap to stop the alarm, or open Noop+. Then your iPhone stays quiet.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            Section2("Try it")
            Row("Buzz in 15 seconds", tested, first: true) { a.tryIt() }
            if a.plan.on, let n = a.skipped ?? a.next {
                Row(a.skipped == nil ? "Skip \(day(n))" : "Turn \(day(n)) back on", a.skipped == nil ? "Only this once" : "You skipped this one") { a.skipped == nil ? a.skip() : a.unskip() }
            }
        }
        .onDisappear { a.forgetTest() }
    }
    private var line: String {
        guard a.plan.on else { return "Turn it on to be woken by your strap." }
        guard let n = a.next else { return "Choose at least one day." }
        let when = day(n).prefix(1).uppercased() + day(n).dropFirst()
        if a.strapRefuses, live.connected {
            return "\(when). Your strap doesn’t take this time. " + (a.plan.phone && !a.refused ? "Your iPhone rings at \(Fmt.string(n.addingTimeInterval(Alarm.phoneDelay), "HH:mm"))." : "Let your iPhone ring too, below.")
        }
        if !a.onStrap { return "\(when). \(live.connected ? "Sending it to your strap." : "Your strap gets it once it’s in reach.")" }
        if let e = a.early { return "\(when), probably at about \(Fmt.string(e, "HH:mm"))." }
        return "\(when). It’s on your strap."
    }
    private func day(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? "today" : Calendar.current.isDateInTomorrow(d) ? "tomorrow" : Fmt.string(d, "EEEE") }
    private var phone: String {
        if #available(iOS 26, *) { return a.refused ? "Allow alarms for Noop+ in iOS Settings first" : "Three minutes later, also on silent" }
        return "Three minutes later, as a notification"
    }
    private var tested: String {
        switch a.test {
        case nil: "Put your strap on first"
        case .waiting: "Wait for it"
        case .worked: "Your strap buzzed by itself. It works."
        case .silent: "Your strap didn’t report a buzz. Keep the iPhone on."
        case .away: "Your strap isn’t in reach"
        }
    }
    private func kind(_ t: String, _ sub: String, on: Bool, first: Bool = false, _ go: @escaping () -> Void) -> some View {
        Row(title: t, sub: sub, first: first, action: { withAnimation(.snappy(duration: 0.2)) { go() } }) {
            Circle().strokeBorder(on ? C.blue : C.faint, lineWidth: on ? 7 : 1.5).frame(width: 24, height: 24)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private var days: some View {
        let cal = Calendar.current, order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 0) {
            ForEach(order, id: \.self) { w in
                let on = a.plan.days.contains(w)
                Button {
                    Haptic.tick()
                    // An empty choice would mean every day, so the last one stays.
                    if !on { a.plan.days.insert(w) } else if a.plan.days.count > 1 { a.plan.days.remove(w) }
                } label: {
                    // While the alarm is off, its days stay marked, but quietly, so nothing looks switched on.
                    let lit = on && a.plan.on
                    Text(cal.veryShortStandaloneWeekdaySymbols[w - 1]).font(.g(15, .semi)).foregroundStyle(lit ? .black : on ? C.sub : C.faint)
                        .frame(width: 40, height: 40).background(lit ? .white : C.card, in: Circle())
                        .overlay { if on && !lit { Circle().strokeBorder(C.faint, lineWidth: 1.5) } }
                        .frame(maxWidth: .infinity, minHeight: 48).animation(.easeOut(duration: 0.2), value: lit)
                }
                .buttonStyle(Press()).accessibilityLabel(cal.weekdaySymbols[w - 1]).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 10).dynamicTypeSize(...DynamicTypeSize.large)
        .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: 1) }
    }
}

/// Leads there from the top of the Sleep page, and shows when it goes off. Lit when that's the coming night.
struct AlarmChip: View {
    @ObservedObject private var a = Alarm.shared
    let open: () -> Void
    var body: some View {
        let lit = a.tonight != nil
        Button { Haptic.tick(); open() } label: {
            HStack(spacing: 6) {
                Image(systemName: a.plan.on ? "alarm.fill" : "alarm").font(.system(size: 14, weight: .semibold)).foregroundStyle(lit ? Color(hex: 0xFFC46B) : Color(hex: 0xA9B4D0))
                Text(a.plan.on ? Fmt.clock(minutes: a.plan.minutes) : "Alarm").font(.g(15, .semi)).monospacedDigit().foregroundStyle(lit ? .white : Color(hex: 0xC9D1E6))
            }
            .padding(.horizontal, 13).frame(height: 34).background(.white.opacity(0.1), in: Capsule()).frame(height: 44)
        }
        .buttonStyle(Press()).accessibilityLabel(a.plan.on ? "Alarm at \(Fmt.clock(minutes: a.plan.minutes))\(lit ? "" : ", not for the coming night")" : "Alarm, off")
    }
}
