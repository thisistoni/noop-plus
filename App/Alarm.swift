import AlarmKit
import AppIntents
import Combine
import StrandAnalytics
import SwiftUI
import UserNotifications

/// Wakes you with the strap, and with the iPhone if that didn't do it.
///
/// The strap keeps the times itself, so it buzzes even if this app isn't running: the latest time in slot 2, and for a smart
/// alarm the moment you'll have slept enough in slot 1. That moment is worked out again after every sync during the night.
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
    @Published private(set) var stored: [UInt8: Int] = [:]
    @Published private(set) var refused = false          // iOS doesn't let us ring
    @Published private(set) var test: Test?
    enum Test { case waiting, worked, silent, away }

    static let phoneDelay: TimeInterval = 180, window: TimeInterval = 3 * 3600, shortest = 6 * 3600
    private let d = UserDefaults.standard
    private var model: AppModel!, store: DayStore!
    private var bag = Set<AnyCancellable>(), soon: Task<Void, Never>?, timer: Timer?
    private var ringing: (at: Date, for: Date)?          // when it went off and for which latest time, until it's stopped
    private var strapRang = Date.distantPast, calling: Task<Void, Never>?, phoneJob: Task<Void, Never>?

    /// Everything up to here is over: stopped, or skipped.
    private var done: Date { get { Date(timeIntervalSince1970: d.double(forKey: "alarm.done")) } set { d.set(newValue.timeIntervalSince1970, forKey: "alarm.done") } }
    /// The latest time whose early buzz has already happened, so it happens once.
    private var early1: Date { get { Date(timeIntervalSince1970: d.double(forKey: "alarm.early")) } set { d.set(newValue.timeIntervalSince1970, forKey: "alarm.early") } }

    init() { plan = d.data(forKey: "alarm.plan").flatMap { try? JSONDecoder().decode(Plan.self, from: $0) } ?? Plan() }

    func attach(_ m: AppModel, _ s: DayStore) {
        model = m; store = s
        m.live.onSmartAlarmFired = { [weak self] in self?.strapFired() }
        m.live.onAlarmStored = { [weak self] id, at in self?.stored[id] = at }
        m.live.$connectSettled.dropFirst().sink { [weak self] _ in self?.stored = [:]; self?.later(2) }.store(in: &bag)
        s.$version.dropFirst().sink { [weak self] _ in self?.later(3) }.store(in: &bag)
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
        #if DEBUG
        if CommandLine.arguments.contains("--demo-asleep") { print("ALARM now", Fmt.string(now, "HH:mm:ss"), "early", early.map { Fmt.string($0, "HH:mm:ss") } ?? "none", "latest", next.map { Fmt.string($0, "EEE HH:mm") } ?? "none", "need", store.today.flatMap { store.need($0)?.totalMin } ?? 0, "tonight", store.tonight?.totalMin ?? 0) }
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
            let goal = today.flatMap { store.need($0)?.totalMin } ?? store.tonight?.totalMin ?? DayStore.need
            at = SmartWake.early(sleep, goal: Int(goal * 60), now: t, earliest: first, latest: latest)
        }
        // The strap only takes a time that's still ahead.
        return at.map { Date(timeIntervalSince1970: TimeInterval(max($0, t + 20))) }
    }

    // MARK: The strap

    /// Sends what the strap doesn't have yet. A minute more or less isn't worth a message.
    private func arm(_ now: Date) {
        let two = model.live.isFour ? nil : next.flatMap { $0 > now ? $0 : nil }
        let one = early ?? (model.live.isFour ? next.flatMap { $0 > now ? $0 : nil } : nil)
        for (id, at) in [(UInt8(1), one), (2, two)] {
            if id == 2, model.live.isFour { continue }
            let want = at.map { Int($0.timeIntervalSince1970) } ?? 0
            // Nothing was ever set here: nothing to clear either.
            if want == 0, !plan.on, !d.bool(forKey: "alarm.used") { continue }
            if let has = stored[id], want == 0 ? has == 0 || has < Int(now.timeIntervalSince1970) : abs(has - want) < (id == 1 ? 60 : 1) { continue }
            if model.ble.storeAlarm(id, at: at), want > 0 { d.set(true, forKey: "alarm.used") }
        }
    }
    /// The strap has said it holds the next latest time.
    var onStrap: Bool { next.map { n in [1, 2].contains { stored[$0] == Int(n.timeIntervalSince1970) } } ?? false }

    private func strapFired() {
        strapRang = Date()
        if test == .waiting { test = .worked; return }
        guard let n = next, n.timeIntervalSinceNow < Self.window + 300 else { return }
        began(n)
    }
    /// It's time. The strap does it by itself, and eight seconds later the app steps in if it didn't.
    private func check() {
        let now = Date()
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
                    Text(cal.veryShortStandaloneWeekdaySymbols[w - 1]).font(.g(15, .semi)).foregroundStyle(on ? .black : C.grey)
                        .frame(width: 40, height: 40).background(on ? .white : C.card, in: Circle()).frame(maxWidth: .infinity, minHeight: 48)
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
