import StrandAnalytics
import SwiftUI
import UserNotifications
import WhoopProtocol
import WhoopStore

@main
struct NoopApp: App {
    @StateObject private var model: AppModel
    @StateObject private var store: DayStore
    @StateObject private var session = Session()
    @StateObject private var ai = AISettings()
    @StateObject private var chat = Chat()
    @StateObject private var health: HealthKitBridge
    @StateObject private var server: ServerLink
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    init() {
        let d = UserDefaults.standard
        if d.string(forKey: "selectedWhoopModel") == nil { d.set(WhoopModel.whoop5mg.rawValue, forKey: "selectedWhoopModel") }
        #if DEBUG
        Debug.beforeLaunch()
        #endif
        PuffinExperiment.migrateContinuousHrvOvernightDefault()
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        let store = DayStore(model: model)
        _store = StateObject(wrappedValue: store)
        Alerts.shared.attach(model, store)
        LockScreen.shared.attach(model, store)
        Alarm.shared.attach(model, store)
        EcgRecorder.tidy(model)
        OpenPlace.act = { if $0 == .moments { AppModel.shared?.markMoment() }; Door.shared.go($0) }
        _server = StateObject(wrappedValue: ServerLink(store: store, model: model))
        let health = HealthKitBridge(repo: model.repo, appleDeviceId: model.appleDeviceId, noopDeviceId: model.deviceId)
        _health = StateObject(wrappedValue: health)
        HealthWritebackBackgroundScheduler.register { [weak health] in
            guard let health else { return false }
            let ok = await health.writeBackAfterNewData()
            if health.auth != .authorized { HealthWritebackBackgroundScheduler.cancel() }
            return ok
        }
        model.healthWriteBack = { [weak health] in _ = await health?.writeBackAfterNewData() }
        SyncKeepAwake.shared.attach(to: model.live)
        RescoreBackgroundScheduler.register(perform: { [weak model] in await model?.runDeferredRescoreIfOwed() }, onExpire: {})
        StaleBatteryBackgroundScheduler.register(perform: { [weak model] in await model?.checkStrapNotSeen() })
        StaleBatteryBackgroundScheduler.schedule()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
            #if DEBUG
                // `--width 375`: the app in an iPhone SE wide column, to check narrow layouts.
                .frame(maxWidth: Debug.arg("--width").flatMap { Double($0) }.map { CGFloat($0) } ?? .infinity)
            #endif
                .environmentObject(model).environmentObject(model.ble).environmentObject(model.live)
                .environmentObject(model.repo).environmentObject(model.profile).environmentObject(store).environmentObject(session)
                .environmentObject(ai).environmentObject(chat).environmentObject(health).environmentObject(server)
                .preferredColorScheme(.dark)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .onChange(of: store.version) { server.soon() }
        .onChange(of: phase, initial: true) { _, p in
            if p == .active {
                model.ble.requestSync(.foreground); Alarm.shared.opened()
                Task { await model.runDeferredRescoreIfOwed() }
                Task { await HealthLink.resume(health, model) }
                server.soon()
                Task { await server.checkAsks() }
            } else if p == .background {
                HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: health.auth == .authorized)
                if RescoreBackgroundScheduler.isRescoreOwed { RescoreBackgroundScheduler.schedule() }
            }
        }
    }
}

struct RootView: View {
    enum Tab: String, CaseIterable { case today, sleep, training, body, ask }
    @State private var tab = Tab.today
    @State private var path: [Route] = []
    @State private var training: [Route] = []
    @State private var sleepPath: [Route] = []
    @State private var bodyPath: [Route] = []
    @State private var barBack = false
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var server: ServerLink
    #if DEBUG
    @State private var sheet: How?
    #endif

    @State private var welcome = false
    @ObservedObject private var door = Door.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .overlay { Opening() }
        #if DEBUG
            .overlay { if CommandLine.arguments.contains("--faces") { Faces() } }
            .overlay { if CommandLine.arguments.contains("--rings") { RingStates() } }
            .overlay { if CommandLine.arguments.contains("--glyphs") { GlyphSheet() } }
        #endif
    }
    private var content: some View {
        bar
        .fullScreenCover(isPresented: $welcome) { Onboarding(step: welcomeStep) { welcome = false } }
        .onChange(of: store.loaded, initial: true) { if Onboarding.needed(store) { welcome = true } }
        .sheet(isPresented: $session.choosing, onDismiss: { if model.activeWorkout != nil { session.live = true } }) { Sheet { StartSheet() } }
        .fullScreenCover(isPresented: $session.live, onDismiss: finished) { LiveView() }
        .sheet(item: $session.draft) { d in Sheet { DraftSheet(d: d) { w in if d.kind != .edit { withAnimation(.snappy(duration: 0.35)) { tab = .training }; training = [.workout(w)] } } } }
        // Ask isn't a tab (`AskButton`). Should the tab bar get there all the same, it goes back and Ask opens.
        .onChange(of: tab) { old, new in if new == .ask { tab = old; openAsk(in: old) } }
        .task { AskButton.shared.open = { Haptic.tick(); openAsk() }; for _ in 0..<40 where !AskButton.shared.hold() { try? await Task.sleep(for: .milliseconds(150)) } }
        .onChange(of: scenePhase) { if scenePhase == .active { AskButton.shared.hold() } }
        .onOpenURL { door.go($0) }
        // A sign-in from an AI app, noticed when Noop+ comes to the front.
        .sheet(item: Binding(get: { server.watching ? nil : server.knock }, set: { if $0 == nil { server.knock = nil } })) { a in
            Sheet { AskCard(a: a, sheet: true) { server.knock = nil } }
        }
        .onChange(of: door.open, initial: true) { if let p = door.open { door.open = nil; enter(p) } }
        .alert("Not saved", isPresented: Binding(get: { session.note != nil }, set: { if !$0 { session.note = nil } })) { Button("OK") {} } message: { Text(session.note ?? "") }
        .tint(.white)
        #if DEBUG
        .onAppear { path = Debug.path; tab = Debug.tab; training = Debug.training; Debug.live(model, session) }
        .task {
            try? await Task.sleep(for: .seconds(2.5))
            sheet = Debug.sheet(store)
            if let n = Debug.workout, store.workouts.indices.contains(n) { training = [.workout(store.workouts[n])] }
            await Debug.bring(model)
            if CommandLine.arguments.contains("--film") {
                for o in [1, 2, 3, 0] { NotificationCenter.default.post(name: Debug.film, object: o); try? await Task.sleep(for: .seconds(1.25)) }
                for t in [Tab.sleep, .training, .body, .today] { withAnimation(.snappy(duration: 0.35)) { tab = t }; try? await Task.sleep(for: .seconds(1.9)) }
            }
            if CommandLine.arguments.contains("--edit-check") { await Debug.editCheck(store) }
            if CommandLine.arguments.contains("--tap-check") { await Debug.tapCheck() }
            // `--film-ask` opens Ask and leaves it again; with `--film-quick` it leaves while Ask is still coming in.
            if CommandLine.arguments.contains("--film-ask") { openAsk(); try? await Task.sleep(for: .seconds(CommandLine.arguments.contains("--film-quick") ? 0.45 : 2.5)); NotificationCenter.default.post(name: Debug.film, object: -1)
                // `--film-again`: and a second time, as the first opening builds the page.
                if CommandLine.arguments.contains("--film-again") { try? await Task.sleep(for: .seconds(1.5)); openAsk(); try? await Task.sleep(for: .seconds(2)); NotificationCenter.default.post(name: Debug.film, object: -1) } }
            // `--film-push`: a page pushed by the system, to set Ask's own move beside it.
            if CommandLine.arguments.contains("--film-push") { try? await Task.sleep(for: .seconds(1.5)); path = [.history]; try? await Task.sleep(for: .seconds(2)); path = [] }
            if CommandLine.arguments.contains("--server-actions") { await Debug.actions(server) }
            if let l = Debug.link { await server.link(l.0, code: l.1) }
            // `--add-log "Matcha,Late screen"` and `--add-lasting "On holiday,Injured"`: things to log, usual or lasting, without typing.
            for t in (Debug.arg("--add-log") ?? "").split(separator: ",") { Tags.shared.add(String(t)) }
            for t in (Debug.arg("--add-lasting") ?? "").split(separator: ",") { Tags.shared.add(String(t), lasting: true) }
            // `--spell ill|shift`: starts an ill spell or a night shift, if none is on. `--spell ill:1` starts it a day ago, at this time; several with commas, `--spell "ill:1,On holiday:2"`, also one's own.
            for x in (Debug.arg("--spell") ?? "").split(separator: ",") {
                let k = x.split(separator: ":")
                SpellStore.shared.start(named: String(k[0]), at: Calendar.current.date(byAdding: .day, value: -(k.count > 1 ? Int(k[1]) ?? 0 : 0), to: Date()) ?? Date())
            }
            // `--spell-flip "Ill:2"`: as a tap on Ill on the day two days back. `--spell-remove Ill`: as Delete on its newest stretch in "All entries".
            for x in (Debug.arg("--spell-flip") ?? "").split(separator: ",") {
                let k = x.split(separator: ":")
                SpellStore.shared.flip(named: String(k[0]), day: Calendar.current.date(byAdding: .day, value: -(k.count > 1 ? Int(k[1]) ?? 0 : 0), to: Date()) ?? Date())
            }
            if let n = Debug.arg("--spell-remove"), let s = Spells.load(named: n).last { SpellStore.shared.remove(named: n, s) }
            // `--answer-ask yes|no`: answers the newest waiting sign-in, to test it without tapping.
            if let y = Debug.arg("--answer-ask") {
                await server.checkAsks(); try? await Task.sleep(for: .seconds(2))
                if let a = server.remote?.asks.first { await server.answer(a, yes: y == "yes"); print("ANSWERED", a.word, server.problem ?? "ok") }
            }
            // `--ask-check`: what Ask would send for each made-up month, now and before, to Documents/askcheck.
            if CommandLine.arguments.contains("--ask-check") { AskCheck.write() }
            if CommandLine.arguments.contains("--poster") { await Debug.poster(store) }
            if CommandLine.arguments.contains("--demo-day") { await Debug.day(model, store) }
            if CommandLine.arguments.contains("--demo-heart") { await Debug.heart(model, store) }
            if let n = Debug.arg("--demo-cycle").flatMap(Int.init) { await Debug.cycle(model, store, n) }
            if CommandLine.arguments.contains("--demo-live"), !CommandLine.arguments.contains("--tour") { Debug.connected(model) }
            if let b = Debug.arg("--demo-battery").flatMap(Double.init) { model.live.batteryPct = b; model.live.charging = CommandLine.arguments.contains("--demo-charging") }
            // `--demo-charge 14`: half an hour on the charger, gaining that much an hour.
            if let r = Debug.arg("--demo-charge").flatMap(Double.init) {
                let now = Int(Date().timeIntervalSince1970); model.live.connected = true; model.live.encryptedBond = true; model.live.clearBatterySamples()
                model.live.seedBatterySamples(stride(from: 30, through: 0, by: -2).map { (ts: now - $0 * 60, soc: 40 - r * Double($0) / 60) }); model.live.batteryPct = 40
            }
            // `--demo-pack 64`: a battery pack on the strap, that full.
            if let b = Debug.arg("--demo-pack").flatMap(Double.init) { model.live.packSocPct = b }
            if CommandLine.arguments.contains("--demo-log") || CommandLine.arguments.contains("--demo-habit") { Debug.log(model, store) }
            // `--take-off "Sauna,Night shift"` and `--put-back …`: the list of things to log, without tapping.
            for t in (Debug.arg("--take-off") ?? "").split(separator: ",") { Tags.shared.remove(String(t)) }
            for t in (Debug.arg("--put-back") ?? "").split(separator: ",") { Tags.shared.back(String(t)) }
            if let p = Debug.place { door.go(p) }
            // `--log-ask Coffee` (or `-`): as "Log it" (or a tap) on the evening reminder, with 8:30 as the usual time.
            if let t = Debug.arg("--log-ask") { door.log = .init(tag: t == "-" ? "" : t, at: Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: Date())); door.go(.log) }
            if let k = Debug.draft { session.draft = k }
            if CommandLine.arguments.contains("--from-server") {
                await server.refresh()
                if let b = server.remote?.backups.first { print("FROM SERVER", await server.restore(b), server.problem ?? "") }
            }
            if Debug.onboard != nil { welcome = true }
            if CommandLine.arguments.contains("--delete-newest"), let w = store.workouts.first {
                await model.repo.deleteWorkout(w.row); await store.workoutsChanged()
            }
            if Debug.scroll > 0 { try? await Task.sleep(for: .seconds(1.5)); Debug.scrollAll(Debug.scroll) }
            if let p = Debug.arg("--press") { await Debug.press(p.components(separatedBy: "|")) }
        }
        .task { if CommandLine.arguments.contains("--tour") { await tour() } }
        .formulaSheet($sheet)
        #endif
    }

    private var welcomeStep: Int {
        #if DEBUG
        return Debug.onboard ?? 0
        #else
        return 0
        #endif
    }

    /// The system's glass tab bar, with Ask on its own at the side. Before iOS 26 we draw one ourselves.
    @ViewBuilder private var bar: some View {
        if #available(iOS 26.1, *) {
            TabView(selection: $tab) {
                SwiftUI.Tab(value: Tab.today) { today } label: { Label { Text("Today") } icon: { Icon.today.image(tab == .today) } }
                SwiftUI.Tab(value: Tab.sleep) { sleepPage } label: { Label { Text("Sleep") } icon: { Icon.sleep.image(tab == .sleep) } }
                SwiftUI.Tab(value: Tab.training) { trainingPages } label: { Label { Text("Training") } icon: { Icon.training.image(tab == .training) } }
                SwiftUI.Tab(value: Tab.body) { bodyPage } label: { Label { Text("Body") } icon: { Icon.body.image(tab == .body) } }
                SwiftUI.Tab(value: Tab.ask, role: .search) { Color.black.ignoresSafeArea() } label: { Label { Text("Ask") } icon: { Image(uiImage: AskGlyph.image) } }
            }
            .tabViewBottomAccessory(isEnabled: model.activeWorkout != nil && !session.live) {
                if let w = model.activeWorkout { LivePill(w: w, glass: true) { session.live = true } }
            }
            .sensoryFeedback(.selection, trigger: tab)
        } else {
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()
                page(.today) { today }
                page(.sleep) { sleepPage }
                page(.training) { trainingPages }
                page(.body) { bodyPage }
                // Like the system's bar, ours is away while Ask, or a page opened from it, is showing.
                let asking = stack(tab).wrappedValue.contains(.ask)
                VStack(spacing: 10) {
                    if let w = model.activeWorkout, !session.live, !asking {
                        LivePill(w: w) { session.live = true }.transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if !asking { TabBar(tab: $tab, ask: { openAsk() }) { if tab == .today { path = [] }; if tab == .sleep { sleepPath = [] }; if tab == .training { training = [] }; if tab == .body { bodyPath = [] } }.transition(.move(edge: .bottom).combined(with: .opacity)) }
                }
                .animation(.snappy(duration: 0.3), value: model.activeWorkout == nil).animation(.snappy(duration: 0.3), value: asking).ignoresSafeArea(edges: .bottom)
            }
        }
    }
    private var today: some View {
        NavigationStack(path: $path) {
            DayView(offset: 0, path: $path, openSleep: { withAnimation(.snappy(duration: 0.35)) { tab = .sleep } },
                    openBody: { withAnimation(.snappy(duration: 0.35)) { tab = .body } })
                .navigationDestination(for: Route.self) { go($0, $path) }
        }
    }
    private var trainingPages: some View {
        NavigationStack(path: $training) { TrainingView(path: $training).navigationDestination(for: Route.self) { go($0, $training) } }
    }
    private var sleepPage: some View {
        NavigationStack(path: $sleepPath) { SleepView(openAlarm: { sleepPath = [.alarm] }, openDebt: { sleepPath = [.debt] }).navigationDestination(for: Route.self) { go($0, $sleepPath) } }
    }
    private var bodyPage: some View {
        NavigationStack(path: $bodyPath) { BodyView(path: $bodyPath).navigationDestination(for: Route.self) { go($0, $bodyPath) } }
    }

    private func go(_ r: Route, _ path: Binding<[Route]>) -> some View { screen(r, path).modifier(BarAway(path: path, back: $barBack, r: r)) }
    @ViewBuilder private func screen(_ r: Route, _ path: Binding<[Route]>) -> some View {
        switch r {
        case .history: HistoryView(path: path)
        case .day(let o): DayView(offset: o, fromHistory: true, path: path)
        case .recovery(let o): RecoveryView(offset: o)
        case .strain(let o): StrainView(offset: o, back: tab == .training ? "Training" : nil, path: path)
        case .sleep(let o): SleepView(offset: o, back: store.day(o)?.short ?? "Back", openDebt: { path.wrappedValue.append(.debt) })
        case .settings: SettingsView(path: path)
        case .strap: StrapView(path: path)
        case .connect: ConnectView(path: path)
        case .profile: ProfileView()
        case .bring: ImportView()
        case .workouts: WorkoutsView(path: path)
        case .workoutsWeek(let n): WorkoutsView(path: path, week: n)
        case .workout(let w): WorkoutView(w: w)
        case .signal(let s): SignalView(s: s, back: tab == .body ? "Body" : "Back")
        case .ai: AIView()
        case .server: ServerView()
        case .health: HealthView()
        case .journal: LogView(path: path)
        case .logged(let t): LoggedView(tag: t)
        case .habits: TagsView()
        case .answers: JournalView()
        case .chats: ChatsView()
        case .week(let n): WeekView(back: n, path: path)
        case .month(let n): MonthView(back: n, path: path)
        case .cycle: CycleView()
        case .moments: MomentsView()
        case .alerts: AlertsView()
        case .share: ShareHeartView()
        case .load: LoadView()
        case .fitness: FitnessView()
        case .ecg: EcgView(path: path)
        case .ecgOne(let e): EcgOneView(e: e)
        case .breathe: BreatheView()
        case .stress: StressView(path: path)
        case .alarm: AlarmView()
        case .workoutSettings: WorkoutSettings(path: path)
        case .debt: DebtView()
        case .ask: AskView(path: path, close: {
            // The bar comes back as Ask starts to go, as it went when Ask came. Left alone, SwiftUI shows it half a second after it's gone.
            // Set in the same pass as the pop, it showed a frame after the move began; one turn of the run loop puts it first.
            // Should Ask be opened again within that turn, it stays.
            barBack = true
            DispatchQueue.main.async { if barBack, let i = path.wrappedValue.firstIndex(of: .ask) { path.wrappedValue.removeSubrange(i...) } }
        })
        }
    }
    /// The pages open in a tab.
    private func stack(_ t: Tab) -> Binding<[Route]> { switch t { case .sleep: $sleepPath; case .training: $training; case .body: $bodyPath; default: $path } }
    /// Ask is a page pushed onto whatever is open, so the system moves it in, takes the tab bar with it and it can be swiped back.
    /// Its button in the tab bar only opens it. Open already, it goes back to its first page.
    private func openAsk(in t: Tab? = nil) {
        let p = stack(t ?? tab); barBack = false
        if let i = p.wrappedValue.firstIndex(of: .ask) { p.wrappedValue.removeSubrange((i + 1)...) } else { p.wrappedValue.append(.ask) }
    }
    private func enter(_ p: Place) {
        if p != .workout { session.live = false }
        session.choosing = false
        withAnimation(.snappy(duration: 0.35)) {
            switch p {
            case .sleep: tab = .sleep; sleepPath = []
            case .training, .workout: tab = .training; training = []
            case .body, .ecg, .breathe: tab = .body; bodyPath = p == .ecg ? [.ecg] : p == .breathe ? [.breathe] : []
            case .ask: openAsk()
            default: tab = .today; path = [.recovery: [.recovery(0)], .week: [.week(1)], .strap: [.strap], .moments: [.moments], .notifications: [.settings, .alerts]][p] ?? []
            }
        }
        if p == .workout {
            if let s = door.sport, model.activeWorkout == nil { door.sport = nil; model.startWorkout(sport: s); session.live = true } else { door.sport = nil; session.start(model) }
        }
        if p == .detected { Task { for _ in 0..<20 where store.found == nil { if store.loaded { await store.lookForWorkout() }; try? await Task.sleep(for: .milliseconds(400)) }; session.draft = store.found } }
    }
    /// A finished workout opens right away, in Training.
    private func finished() {
        guard let w = session.saved else { return }
        session.saved = nil
        withAnimation(.snappy(duration: 0.35)) { tab = .training }
        training = [.workout(w)]
        Task {
            for _ in 0..<15 where !store.workouts.contains(where: { $0.row.startTs == w.row.startTs }) {
                try? await Task.sleep(for: .milliseconds(200)); await store.loadWorkouts()
            }
            await store.workoutsChanged()
        }
    }
    private func page(_ t: Tab, @ViewBuilder _ v: () -> some View) -> some View {
        v().opacity(tab == t ? 1 : 0).allowsHitTesting(tab == t).accessibilityHidden(tab != t).animation(.easeInOut(duration: 0.22), value: tab)
    }
}

/// The tab bar is away on Ask and on pages opened from it, and there on pages under it, where Ask goes back to.
/// It's worked out from the path as it is now: a page's closure can still hold the path from before it was pushed,
/// and with that the bar stayed over Ask the first time it opened. `back`: Ask is being closed, and the bar comes along.
private struct BarAway: ViewModifier {
    @Binding var path: [Route]
    @Binding var back: Bool
    let r: Route
    func body(content: Content) -> some View {
        let away = r == .ask ? !back : path.firstIndex(of: .ask).map { (path.lastIndex(of: r) ?? 0) > $0 } == true
        content.toolbar(away ? .hidden : .automatic, for: .tabBar)
            .background { if r == .ask { SwipeBack(back: $back) } }
    }
}

/// The system's back swipe on Ask: the bar comes back as the finger starts to take Ask away, not after it's gone,
/// and goes again if Ask is let go and stays. SwiftUI alone only shows the bar once the swipe has landed.
private struct SwipeBack: UIViewRepresentable {
    @Binding var back: Bool
    func makeUIView(context: Context) -> Watch { Watch() }
    func updateUIView(_ v: Watch, context: Context) { v.back = { back = $0 } }

    final class Watch: UIView {
        var back: (Bool) -> Void = { _ in }
        private weak var nav: UINavigationController?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var r: UIResponder? = self
            while let n = r, !(n is UIViewController) { r = n.next }
            let found = (r as? UIViewController)?.navigationController
            guard found !== nav else { return }
            swipes(nav).forEach { $0.removeTarget(self, action: #selector(moved)) }
            nav = found
            swipes(nav).forEach { $0.addTarget(self, action: #selector(moved)) }
        }
        // The swipe from the edge, and since iOS 26 the one from anywhere on the page.
        private func swipes(_ n: UINavigationController?) -> [UIGestureRecognizer] {
            guard let n else { return [] }
            var g = [n.interactivePopGestureRecognizer]
            if #available(iOS 26.0, *) { g.append(n.interactiveContentPopGestureRecognizer) }
            return g.compactMap { $0 }
        }
        // The page leaving is the one this view is on, so pages opened from Ask, swiped back to Ask, leave the bar away.
        @objc private func moved(_ g: UIGestureRecognizer) {
            guard g.state == .began, let c = nav?.transitionCoordinator, let from = c.view(forKey: .from) ?? c.viewController(forKey: .from)?.view,
                  isDescendant(of: from) else { return }
            back(true)
            c.animate(alongsideTransition: nil) { [weak self] in if $0.isCancelled { self?.back(false) } }
        }
    }
}

private struct TabBar: View {
    @Binding var tab: RootView.Tab
    let ask: () -> Void, again: () -> Void
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                item(.today, "Today", .today); item(.sleep, "Sleep", .sleep)
                item(.training, "Training", .training); item(.body, "Body", .body)
            }
            .padding(5).background(C.card, in: Capsule())
            Button { Haptic.tick(); ask() } label: {
                label("Ask", false) { AskGlyph() }.frame(width: 64, height: 64).background(C.card, in: Circle())
            }
            .buttonStyle(Press()).foregroundStyle(.white)
        }
        .frame(height: 64).padding(.horizontal, 14).padding(.bottom, 18).dynamicTypeSize(...DynamicTypeSize.large)
    }
    private func go(_ t: RootView.Tab) { Haptic.tick(); if t == tab { again() } else { withAnimation(.snappy(duration: 0.35)) { tab = t } } }
    private func item(_ t: RootView.Tab, _ n: String, _ icon: Icon) -> some View {
        Button { go(t) } label: {
            label(n, tab == t) { icon.image(tab == t) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { if tab == t { Capsule().fill(C.pill).matchedGeometryEffect(id: "pill", in: ns) } }
        }
        .buttonStyle(Press()).foregroundStyle(tab == t ? .white : C.grey).accessibilityAddTraits(tab == t ? .isSelected : [])
    }
    private func label(_ n: String, _ on: Bool, @ViewBuilder _ icon: () -> some View) -> some View {
        VStack(spacing: 2) { icon().frame(height: 24); Text(n).font(.g(12, .medium)) }
    }
}

struct AskGlyph: View {
    /// The same nine dots for the system's tab bar, which wants an image.
    @MainActor static let image: UIImage = {
        let r = ImageRenderer(content: AskGlyph()); r.scale = 3
        return (r.uiImage ?? UIImage()).withRenderingMode(.alwaysTemplate)
    }()
    var body: some View {
        Canvas { c, _ in
            for y in 0..<3 { for x in 0..<3 {
                let r: CGFloat = x == 1 && y == 1 ? 2.7 : (x + y) % 2 == 1 ? 1.7 : 1
                c.fill(Path(ellipseIn: CGRect(x: 5 + CGFloat(x) * 7 - r, y: 5 + CGFloat(y) * 7 - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            } }
        }
        .frame(width: 24, height: 24)
    }
}

#if DEBUG
extension RootView {
    /// `--tour`: one calm walk through the app for a screen film, from the opening on. Moves by itself, taps nothing.
    @MainActor fileprivate func tour() async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func go(_ t: Tab) { withAnimation(.snappy(duration: 0.35)) { tab = t } }
        func day(_ o: Int) { NotificationCenter.default.post(name: Debug.film, object: o) }
        // A live heart rate from the first frame, not two seconds in.
        if CommandLine.arguments.contains("--demo-live") { Debug.connected(model) }
        while !store.loaded || !Curtain.shared.open { try? await Task.sleep(for: .milliseconds(30)) }
        await wait(Debug.tourWait("open", 3.6))
        await Debug.glide(Debug.tourWait("today", 630), 3.6); await wait(4.2)
        await Debug.glide(0, 1.6); await wait(1.0)
        day(1); await wait(2.4); day(2); await wait(2.4); day(0); await wait(1.8)
        go(.sleep); await wait(2.4)
        await Debug.glide(Debug.tourWait("sleep", 300), 1.8); await wait(2.4)
        go(.body); await wait(4.6)
        go(.today); await wait(1.4)
        if let d = store.day(0) { sheet = .recovery(d) }; await wait(5.5)
        sheet = nil; await wait(3)
        print("TOUR done")
    }
}

/// `--faces` shows the widgets in their real sizes.
/// `--rings`: every state a score ring can be in, side by side.
private struct RingStates: View {
    var body: some View {
        let all: [(String, Int?, RGB, ClosedRange<Int>?, Int?)] = [("none", nil, .slate, nil, nil), ("learning", nil, .slate, nil, 2), ("zero", 0, .recovery(0), nil, nil),
            ("red", 21, .recovery(21), nil, nil), ("yellow", 52, .recovery(52), nil, nil), ("full", 100, .recovery(100), nil, nil),
            ("sleep", 84, .blue, nil, nil), ("strain", 62, .amber, 67...86, nil), ("past aim", 95, .amber, 67...86, nil)]
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20), count: 3), spacing: 18) {
            ForEach(all.indices, id: \.self) { i in
                VStack(spacing: 8) { ScoreRing(value: all[i].1, col: all[i].2, aim: all[i].3, learning: all[i].4, order: i % 3, waits: false); Text(all[i].0).font(.system(size: 14)).foregroundStyle(.gray) }
            }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
    }
}

private struct Faces: View {
    var body: some View {
        let g = Glance.load() ?? .sample, old = { var g = Glance.sample; g.day = "2020-01-01"; g.until = 0; g.slept?.day = Glance.key(Date().addingTimeInterval(-3 * 86_400)); return g.at(Date()) }()
        let none = { var g = Glance.sample.at(Date()); g.slept = nil; g.sleep = nil; return g }()
        let s = WorkoutAttributes.ContentState(bpm: 148, zone: 4, strain: 42, since: Date().addingTimeInterval(-1934), far: "5.42 km"), p = WorkoutAttributes.ContentState(bpm: 96, zone: 1, strain: 42, paused: 1934)
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 12) { box(158, 158) { ScoresFace(g: g, f: .systemSmall) }; box(158, 158) { HeartFace(g: .sample, f: .systemSmall) } }
                box(338, 158) { ScoresFace(g: g, f: .systemMedium) }
                box(338, 158) { LogFace(log: Glance.sample.log!, f: .systemMedium) }
                HStack(spacing: 12) { box(158, 158) { LogFace(log: Glance.sample.log!, f: .systemSmall) }; box(158, 158) { LogFace(log: Glance.sample.log!, f: .systemSmall).environment(\.widgetRenderingMode, .accented) } }
                HStack(spacing: 12) { night(158) { SleepFace(g: g, f: .systemSmall, now: .now) }; night(158) { SleepFace(g: none, f: .systemSmall, now: .now) } }
                night(338) { SleepFace(g: g, f: .systemMedium, now: .now) }
                HStack(spacing: 12) { night(158) { SleepFace(g: old, f: .systemSmall, now: .now) }; VStack(spacing: 6) { lock(160, 72) { SleepFace(g: g, f: .accessoryRectangular, now: .now) }; HStack { lock(72, 72) { SleepFace(g: g, f: .accessoryCircular, now: .now) }; lock(72, 72) { ScoresFace(g: g, f: .accessoryCircular) } } } }
                lock(172, 76) { ScoresFace(g: g, f: .accessoryRectangular) }
                // Tinted home screen: no sky, everything in one colour, told apart by brightness.
                HStack(spacing: 12) { box(158, 158) { ScoresFace(g: g, f: .systemSmall).environment(\.widgetRenderingMode, .accented) }; box(158, 158) { SleepFace(g: g, f: .systemSmall, now: .now).environment(\.widgetRenderingMode, .accented) } }
                box(338, 158) { HeartFace(g: g, f: .systemMedium) }
                LockFace(sport: "Running", s: s, stale: false).background(.black, in: RoundedRectangle(cornerRadius: 24)).frame(width: 360)
                LockFace(sport: "Strength", s: p, stale: false).background(.black, in: RoundedRectangle(cornerRadius: 24)).frame(width: 360)
                HStack(spacing: 12) { box(158, 158) { ScoresFace(g: old, f: .systemSmall) }; VStack { box(160, 72, 4) { HeartFace(g: g, f: .accessoryRectangular) } } }
            }
            .frame(maxWidth: .infinity).padding(.top, 10)
        }
        .background(Color(hex: 0x3A4A60).ignoresSafeArea())
    }
    private func box(_ w: CGFloat, _ h: CGFloat, _ pad: CGFloat = 16, @ViewBuilder _ v: () -> some View) -> some View { v().padding(pad).frame(width: w, height: h).background(.black, in: RoundedRectangle(cornerRadius: 22)) }
    private func night(_ w: CGFloat, @ViewBuilder _ v: () -> some View) -> some View { v().padding(16).frame(width: w, height: 158).background(SleepFace.sky, in: RoundedRectangle(cornerRadius: 22)).clipShape(RoundedRectangle(cornerRadius: 22)) }
    /// The lock screen draws in white on the wallpaper.
    private func lock(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ v: () -> some View) -> some View { v().frame(width: w, height: h).environment(\.widgetRenderingMode, .vibrant) }
}

private extension Array where Element == String { var pair: (String, String)? { count == 2 ? (self[0], self[1]) : nil } }
/// Simulator only: `--restore <file>`, `--backup <file>`, `--open history,day:3,recovery:3`, `--sheet recovery:3`, `--scroll 400`, `--tab sleep`.
enum Debug {
    static func arg(_ k: String) -> String? {
        let a = CommandLine.arguments; return a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }
    static var training: [Route] { arg("--workout") == "all" ? [.workouts] : [] }
    static var workout: Int? { arg("--workout").flatMap { Int($0) } }
    /// `--live Running:12` starts a workout with twelve made-up minutes behind it. `--live choose` opens the list.
    @MainActor static func live(_ model: AppModel, _ session: Session) {
        guard let a = arg("--live")?.split(separator: ":") else { return }
        if a[0] == "choose" { session.choosing = true; return }
        let n = Int(Date().timeIntervalSince1970), m = a.count > 1 ? (Int(a[1]) ?? 0) * 60 : 0
        func bpm(_ t: Int) -> Int { let x = Double(t); return Int(96 + 62 * min(1, x / 420) + 12 * sin(x / 70) + 2 * sin(x / 5)) }
        if model.activeWorkout == nil { model.startWorkout(sport: String(a[0])) }
        if m > 0 {
            var w = AppModel.ActiveWorkout(start: Date(timeIntervalSince1970: Double(n - m)), sport: String(a[0]))
            w.samples = (0..<m).map { .init(ts: n - m + $0, bpm: bpm($0)) }; w.peakHr = w.samples.map(\.bpm).max() ?? 0
            model.activeWorkout = w
            let hr = w.samples
            Task { try? await model.repo.storeHandle()?.insert(Streams(hr: hr, rr: [], events: [], battery: []), deviceId: model.repo.deviceId) }
        }
        session.live = a.count < 3
        if a.last == "done" { session.live = true; Task { try? await Task.sleep(for: .seconds(4)); session.finish(model) } }
        Task { var t = m; while model.activeWorkout != nil { model.live.heartRate = bpm(t); t += 1; try? await Task.sleep(for: .seconds(1)) } }
    }
    /// `--demo-squares half|two`: made-up workouts for the map of squares on Training only, over half a year or the last two
    /// weeks. Never saved. `--squares-pick 3` picks the day three days ago on it.
    static let squares: [Workout]? = {
        guard let a = arg("--demo-squares") else { return nil }
        let cal = Calendar.current, today = cal.startOfDay(for: Date()), sports = ["Running", "Strength", "Cycling", "Walking", "Yoga", "Swimming"]
        var seed: UInt64 = 7
        func next() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 33) / Double(1 << 31) }
        var out: [Workout] = []
        for o in 0..<(a == "two" ? 14 : 182) {
            let d = cal.date(byAdding: .day, value: -o, to: today)!, wd = cal.component(.weekday, from: d)
            // A holiday in late summer, a slow start, and busier lately.
            if (95...104).contains(o) || next() > (o > 150 ? 0.35 : wd == 2 || wd == 4 || wd == 7 ? 0.8 : 0.45) { continue }
            for k in 0..<(next() < 0.1 ? 2 : 1) {
                let r = next(), m = r < 0.2 ? 15 + r * 70 : r < 0.55 ? 30 + (r - 0.2) * 85 : r < 0.85 ? 60 + (r - 0.55) * 98 : 90 + (r - 0.85) * 260
                let s = Int(d.timeIntervalSince1970) + (wd == 1 || wd == 7 ? 9 : 7) * 3600 + k * 9 * 3600, e = s + Int(m * 60)
                out.append(Workout(row: WorkoutRow(startTs: s, endTs: e, sport: sports[Int(next() * 6) % 6], source: "debug", durationS: m * 60, energyKcal: m * 8, avgHr: 130,
                                                   maxHr: 160, strain: 30 + m / 4, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)))
            }
        }
        return out.sorted { $0.row.startTs > $1.row.startTs }
    }()
    static var squaresPick: String? { arg("--squares-pick").flatMap(Int.init).flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }.map(Repository.localDayKey) }
    /// The picture's sheet and `--poster`: `--poster-photo <file>` lays that photo behind, `--poster-shift -1…1` moves it sideways,
    /// `--poster-ink black|light|dark` picks the version, `--poster-off strain,average` leaves numbers off, `--poster-taps` outlines where a tap leaves one off.
    static var posterInk: Poster.Ink? { arg("--poster-ink").flatMap(Poster.Ink.init) }
    static var posterOff: Set<Poster.Num> { Set((arg("--poster-off") ?? "").split(separator: ",").compactMap { Poster.Num(rawValue: String($0)) }) }
    static var posterTaps: Bool { CommandLine.arguments.contains("--poster-taps") }
    static var posterPhoto: Poster.Photo? {
        guard let f = arg("--poster-photo"), let d = try? Data(contentsOf: URL(fileURLWithPath: f)), var p = Poster.Photo(d) else { return nil }
        p.shift = arg("--poster-shift").flatMap(Double.init).map { CGFloat($0) } ?? 0; return p
    }
    /// `--poster` writes all four pictures, on black and see-through (and on the photo of `--poster-photo`), to Documents/posters and prints where. The workout is `--workout N`
    /// (else the newest); `--poster-sport Name`, `--poster-minutes 180` (with a made-up line) and `--poster-plain` (no line, no strain) change it.
    @MainActor static func poster(_ store: DayStore) async {
        while !store.loaded { try? await Task.sleep(for: .milliseconds(200)) }
        let dir = URL.documentsDirectory.appending(path: "posters"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var all: [Poster] = [.squares(squares ?? store.workouts)]
        if let w0 = store.workouts.indices.contains(workout ?? 0) ? store.workouts[workout ?? 0] : nil {
            var x = await store.workoutDetail(w0), o = w0.row
            let m = arg("--poster-minutes").flatMap(Int.init), plain = CommandLine.arguments.contains("--poster-plain")
            if let m {
                x.line = stride(from: 0, to: m * 60, by: 30).map { t in let p = Double(t); return HeartPoint(ts: o.startTs + t, bpm: 96 + 50 * min(1, p / 600) + 14 * sin(p / 700) + 6 * sin(p / 130)) }
            }
            if plain { x.line = [] }
            let row = WorkoutRow(startTs: o.startTs, endTs: m.map { o.startTs + $0 * 60 } ?? o.endTs, sport: arg("--poster-sport") ?? o.sport, source: o.source, durationS: m.map { Double($0 * 60) } ?? o.durationS,
                                 energyKcal: o.energyKcal, avgHr: o.avgHr, maxHr: o.maxHr, strain: plain ? nil : o.strain, distanceM: o.distanceM, zonesJSON: o.zonesJSON, notes: o.notes, steps: o.steps)
            o = row; all.append(.workout(Workout(row: o), x))
        }
        // A day's rings and its night: `--poster-day N` (else the newest with a staged night), `--poster-rings 72,-,41` sets
        // the three scores (- for none), `--poster-night 180|600|woke` swaps in a made-up night of so many minutes, or one woken often.
        let o = arg("--poster-day").flatMap(Int.init) ?? (0...30).first { store.day($0)?.night?.stages.isEmpty == false } ?? 0
        if let d = store.day(o) {
            var v: [Poster.Num: Int] = [:]
            if case .rings(_, let x)? = Poster.day(d, store) { v = x }
            if let r = arg("--poster-rings")?.split(separator: ",", omittingEmptySubsequences: false), r.count == 3 { for (k, x) in zip([Poster.Num.recovery, .sleep, .strain], r) { v[k] = Int(x) } }
            if !v.isEmpty { all.append(.rings(d, v)) }
            let n = arg("--poster-night").map { madeUp(d, $0) } ?? d
            if n.night?.stages.isEmpty == false { all.append(.night(n)) }
        }
        let photo = posterPhoto, off = posterOff
        if let photo { print("POSTER photo", photo.image.size, photo.light ? "white text" : "dark text", "veils", photo.veil, "contrasts", photo.contrasts, "busy", photo.busy) }
        for p in all {
            for i in Poster.Ink.allCases { print("POSTER", p.png(i, .init(off: off), to: dir)?.path ?? "failed") }
            if let photo { for i in [Poster.Ink.light, .dark] { print("POSTER", p.png(i, .init(photo: photo, off: off), to: dir)?.path ?? "failed") } }
        }
    }
    /// The day with a made-up night ending when its own did: cycles of light, deep (less as it goes on), light and REM (more),
    /// a short waking now and then, or after every cycle and longer for `woke`.
    static func madeUp(_ d: Day, _ k: String) -> Day {
        let mins = Int(k) ?? 450, woke = k == "woke", end = d.night?.end ?? Int(Calendar.current.startOfDay(for: d.date).timeIntervalSince1970) + 7 * 3600, start = end - mins * 60
        var seed: UInt64 = 5, s: [StageSegment] = [], t = start
        func r() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 33) / Double(1 << 31) }
        while t < end {
            let late = Double(t - start) / Double(end - start)
            let parts = [("light", 12 + 10 * r()), ("deep", max(4, 42 * (1 - late)) * (0.7 + 0.6 * r())), ("light", 8 + 10 * r()), ("rem", (8 + 26 * late) * (0.7 + 0.6 * r()))]
                + (woke || r() < 0.3 ? [("wake", woke ? 3 + 9 * r() : 2 + 3 * r())] : [])
            for (q, m) in parts where t < end { let e = min(end, t + Int(m * 60)); s.append(StageSegment(start: t, end: e, stage: q)); t = e }
        }
        let json = String(decoding: (try? JSONEncoder().encode(s)) ?? Data(), as: UTF8.self)
        return Day(key: d.key, offset: d.offset, date: d.date, metric: nil, night: Night([CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: json)]),
                   naps: [], recovery: d.recovery, hrvNormal: nil, hrvMorning: nil, terms: [], book: d.book)
    }
    static var place: Place? { arg("--go").flatMap(Place.init) }
    static var draft: Draft? { arg("--draft") == "new" ? Draft(kind: .new, start: Date().addingTimeInterval(-11_400), end: Date().addingTimeInterval(-7_200), sport: "Strength") : nil }
    /// `--demo-live` pretends a strap is there and sends a heart rate.
    @MainActor static func connected(_ m: AppModel) {
        m.live.connected = true; m.live.encryptedBond = true; m.live.batteryPct = 80
        Task { var t = 0.0; while true { m.live.noteFrameRouted(); m.live.heartRate = Int(71 + 5 * sin(t / 9)); t += 1; try? await Task.sleep(for: .seconds(1)) } }
    }
    /// `--demo-day` fills today, once: coffee twice and a big meal, a nap, and two workouts close together, spread over the hours awake so far.
    @MainActor static func day(_ model: AppModel, _ store: DayStore) async {
        while !store.loaded { try? await Task.sleep(for: .milliseconds(200)) }
        let now = Int(Date().timeIntervalSince1970), up = store.today?.night?.end ?? now - 6 * 3600, span = Double(max(4 * 3600, now - up))
        let at = { (f: Double) in up + Int(span * f) }, date = { (t: Int) in Date(timeIntervalSince1970: Double(t)) }
        if !Moments.shared.entries(model).contains(where: { Calendar.current.isDateInToday($0.at) }) {
            Moments.shared.log("Coffee", at: date(at(0.08)), model); Moments.shared.log("Coffee", at: date(at(0.3)), model); Moments.shared.log("Big meal", at: date(at(0.32)), model)
        }
        if store.today?.naps.isEmpty != false { await store.addSleep(start: date(at(0.4)), end: date(at(0.4) + 1500)) }
        if !store.workouts.contains(where: { $0.row.source == "manual" && Calendar.current.isDateInToday($0.start) }) {
            for (f, len, sport, avg, strain, km) in [(0.6, 0.12, "Cycling", 141, 38.0, 14_200.0), (0.75, 0.08, "Strength", 118, 19.0, 0)] {
                let s = at(f), e = s + Int(span * len)
                await model.repo.saveManualWorkout(WorkoutRow(startTs: s, endTs: e, sport: sport, source: "manual", durationS: Double(e - s), energyKcal: Double(e - s) / 6, avgHr: avg,
                                                              maxHr: avg + 24, strain: strain, distanceM: km > 0 ? km : nil, zonesJSON: nil, notes: nil, steps: nil))
            }
            await store.workoutsChanged()
        }
    }
    /// `--demo-heart` gives the last three weeks of the demo a made-up heart rate, so the day charts and the usual stress have something to show.
    /// Every 10 s: stress needs 300 readings in an hour (5 minutes at the strap's 1 a second), and at 20 s an hour
    /// had 180, so a fresh demo showed "Nothing yet today" for every day.
    @MainActor static func heart(_ model: AppModel, _ store: DayStore) async {
        while !store.loaded { try? await Task.sleep(for: .milliseconds(200)) }
        let now = Int(Date().timeIntervalSince1970), from = now - 22 * 86_400
        // `--demo-stress`: three tense hours after every coffee of `--demo-log`, so the log has a stress effect to show.
        let tense = CommandLine.arguments.contains("--demo-stress")
        if tense { log(model, store) }
        let coffee = tense ? Moments.shared.entries(model).filter { $0.tag == "Coffee" }.map { Int($0.at.timeIntervalSince1970) } : []
        var hr: [HRSample] = []
        for t in stride(from: from, to: now, by: 10) {
            let x = Double(t), h = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: x))
            let asleep = store.days.prefix(25).contains { $0.night.map { t >= $0.start && t <= $0.end } ?? false || $0.naps.contains { t >= $0.start && t <= $0.end } }
            // A busy afternoon on some days, and the hour after lunch a little higher.
            let busy = (t / 86_400) % 3 != 1 && h >= 15 && h < 17 ? 16 + 6 * sin(x / 900) : 0
            var v = asleep ? 54 + 4 * sin(x / 5400) : 74 + 9 * sin(x / 2900) + 5 * sin(x / 611) + (h >= 12 && h < 14 ? 8 : 0) + busy
            if !asleep, coffee.contains(where: { t >= $0 && t < $0 + 3 * 3600 }) { v += 16 }
            if let w = store.workouts.prefix(40).first(where: { t >= $0.row.startTs && t <= $0.row.endTs }) {
                let p = Double(t - w.row.startTs); v = 92 + 52 * min(1, p / 500) + 13 * sin(p / 190)
            }
            if CommandLine.arguments.contains("--demo-found"), t > now - 10_800, t < now - 7_800 { let p = Double(t - now + 10_800); v = 88 + 60 * min(1, p / 400) + 9 * sin(p / 150) }
            hr.append(HRSample(ts: t, bpm: Int(v + 2.5 * sin(x / 37))))
        }
        var all = Streams(hr: hr, rr: [], events: [], battery: [])
        let per = max(model.profile.stepTicksPerStep, 0.5), walked = steps(from: from, to: now, per: per)
        all.steps = walked.samples
        // `--demo-asleep 400`: has been asleep for that many minutes right now.
        if let m = arg("--demo-asleep").flatMap(Int.init) { all.sleepState = stride(from: now - m * 60, to: now, by: 1).map { SleepStateSample(ts: $0, state: 2) } }
        guard let db = try? await model.repo.storeHandle() else { return }
        _ = try? await db.insert(all, deviceId: model.repo.deviceId)
        let rows = (try? await db.dailyMetrics(deviceId: model.repo.deviceId, from: "2000-01-01", to: "2100-01-01")) ?? []
        let daily = rows.enumerated().compactMap { i, d -> DailyMetric? in
            guard let data = try? JSONEncoder().encode(d), var o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            // The days the made-up strap counted get its count, the older ones a total only, as from an import.
            o["steps"] = walked.totals[d.day] ?? 5_200 + (i * 1_373) % 4_100
            return (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? JSONDecoder().decode(DailyMetric.self, from: $0) }
        }
        _ = try? await db.upsertDailyMetrics(daily, deviceId: model.repo.deviceId)
        if tense { UserDefaults.standard.removeObject(forKey: "stress.levels.3") }      // worked out before these readings were in
        await model.repo.refresh()
    }
    /// Steps like real days, one sample a minute: on weekdays a walk to the train and back, a walk at lunch, a few steps
    /// in the office every hour, some evenings a walk; at the weekend a long walk instead. No two days alike.
    /// `--demo-steps ahead|behind|few`: a busy morning today, a day at home today, or only the last four days counted.
    @MainActor static func steps(from: Int, to: Int, per: Double) -> (samples: [StepSample], totals: [String: Int]) {
        let cal = Calendar.current, mode = arg("--demo-steps")
        var out: [StepSample] = [], totals: [String: Int] = [:], counter = 4_000
        var day = cal.startOfDay(for: Date(timeIntervalSince1970: Double(from)))
        while Int(day.timeIntervalSince1970) < to {
            let m0 = Int(day.timeIntervalSince1970), n = DayStore.number(day), today = cal.isDateInToday(day)
            var g = UInt64(truncatingIfNeeded: n &* 2_654_435_761 &+ 97)
            func r() -> Double { g = g &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(g >> 11) / Double(1 << 53) }
            // Walks as (start minute, minutes, steps a minute).
            var walks: [(Int, Int, Double)] = []
            let weekday = cal.component(.weekday, from: day), weekend = weekday == 1 || weekday == 7
            let home = today && mode == "behind"
            if weekend {
                walks.append((Int(530 + r() * 60), 25, 14))                                  // a slow morning at home
                if weekday == 7 { walks.append((Int(630 + r() * 40), Int(70 + r() * 30), 84 + r() * 8)) }   // market and a long walk
                else { walks.append((Int(900 + r() * 60), Int(40 + r() * 20), 92 + r() * 8)) }               // an afternoon walk
                walks.append((Int(1_110 + r() * 40), 20, 30))
            } else {
                walks.append((Int(410 + r() * 30), 20, 16))                                  // getting ready
                if !home {
                    walks.append((Int(455 + r() * 15), Int(11 + r() * 4), 92 + r() * 10))       // to the train
                    for h in 9...16 where r() > 0.25 { walks.append((h * 60 + Int(r() * 50), 2, 45 + r() * 20)) }   // the office
                    if r() > 0.2 { walks.append((Int(730 + r() * 25), Int(14 + r() * 10), 86 + r() * 10)) }        // lunch
                    walks.append((Int(1_040 + r() * 40), Int(11 + r() * 4), 92 + r() * 10))      // home again
                } else {
                    for h in 9...16 where r() > 0.5 { walks.append((h * 60 + Int(r() * 50), 2, 30)) }
                }
                if r() > 0.5 { walks.append((Int(1_150 + r() * 45), Int(25 + r() * 20), 98 + r() * 8)) }   // an evening walk
                for k in 0..<6 where r() > 0.4 { walks.append((1_110 + k * 30 + Int(r() * 20), 2, 28)) }  // cooking, tidying
            }
            if today, mode == "ahead" { walks.append((Int(420 + r() * 10), 50, 104)) }                    // a long walk before work
            let first = today || mode != "few" || n >= DayStore.number(Date()) - 4 ? 0 : 1_440           // `few`: older days not counted
            var dayTicks: [StepSample] = []
            for minute in first..<1_440 {
                let t = m0 + minute * 60; guard t >= from, t < to else { continue }
                let s = walks.reduce(0.0) { a, w in minute >= w.0 && minute < w.0 + w.1 ? a + w.2 * (0.85 + 0.3 * r()) : a }
                let ticks = Int((s * per).rounded())
                counter = (counter + ticks) & 0xFFFF
                dayTicks.append(StepSample(ts: t, counter: counter, activityClass: ticks > 0 ? (s > 140 ? 2 : 1) : 0))
            }
            out += dayTicks
            if let k = StepsCounter.stepsInWindow(dayTicks) { totals[Repository.localDayKey(day)] = StepsThroughDay.steps(k, ticksPerStep: per) }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return (out, totals)
    }
    /// `--press "Sleep |Back to Today|Strain "`: presses the buttons whose spoken labels start like that, one after another, the way
    /// VoiceOver does. For Macs where UI tests don't start. A name that isn't on screen prints what is.
    @MainActor static func press(_ names: [String]) async {
        // Otherwise SwiftUI builds no labels and takes no presses.
        let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW)
        for x in ["_AXSSetAutomationEnabled", "_AXSApplicationAccessibilitySetEnabled"] {
            if let f = dlsym(lib, x) { unsafeBitCast(f, to: (@convention(c) (Int32) -> Void).self)(1) } else { print("PRESS no", x) }
        }
        try? await Task.sleep(for: .seconds(1.5))
        for n in names {
            var seen: [String] = [], hit: NSObject?, done = Set<ObjectIdentifier>()
            func look(_ o: NSObject) {
                guard hit == nil, done.insert(ObjectIdentifier(o)).inserted else { return }
                if let v = o as? UIView, v.isHidden || v.alpha < 0.01 { return }
                if let l = o.accessibilityLabel, !l.isEmpty {
                    seen.append(l)
                    if l.hasPrefix(n), o.isAccessibilityElement, UIScreen.main.bounds.intersects(o.accessibilityFrame) { hit = o; return }
                }
                for e in o.accessibilityElements ?? [] { (e as? NSObject).map(look) }
                let c = o.accessibilityElementCount(); if c > 0, c < 500 { for i in 0..<c { (o.accessibilityElement(at: i) as? NSObject).map(look) } }
                (o as? UIView)?.subviews.reversed().forEach(look)
            }
            for w in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).reversed() { look(w) }
            print("PRESS", n, hit.map { "\($0.accessibilityLabel ?? "") -> \($0.accessibilityActivate())" } ?? "not found in \(seen)"); fflush(stdout)
            try? await Task.sleep(for: .seconds(1.5))
        }
        print("PRESS done"); fflush(stdout)
    }
    /// `--tap-check` answers a notification's tap, its buttons and a reminder's, each from the main thread and from a background one,
    /// and prints the thread iOS is answered on. Anything but the main thread stops the app on a real tap.
    @MainActor static func tapCheck() async {
        let taps: [(String, String, [AnyHashable: Any])] = [
            ("morning", UNNotificationDefaultActionIdentifier, [:]), ("battery-low", UNNotificationDefaultActionIdentifier, [:]),
            ("workout", "save", [:]), ("workout", UNNotificationDismissActionIdentifier, [:]),
            ("habit", "skip", ["tag": "Sauna", "day": "2026-01-01", "usual": 600]), ("habit", "log", ["tag": "Sauna", "day": "2026-01-01", "usual": 600]),
        ]
        for (id, act, info) in taps {
            for back in [false, true] {
                let main: Bool = await withCheckedContinuation { c in
                    let go = { Alerts.shared.answer(id, act, info) { c.resume(returning: Thread.isMainThread) } }
                    if back { DispatchQueue.global().async(execute: go) } else { go() }
                }
                print("TAPCHECK \(id) \(act) from \(back ? "background" : "main"): answered on \(main ? "main" : "BACKGROUND")")
            }
        }
        print("TAPCHECK done")
    }
    /// `--edit-check` changes the latest night and nap that can be changed, takes it all back, and prints the day each time.
    @MainActor static func editCheck(_ store: DayStore) async {
        while !store.loaded || store.model.intelligence.computing { try? await Task.sleep(for: .milliseconds(300)) }
        guard let k = store.days.first(where: { d in d.night.map { store.canEdit($0, d) } ?? false })?.key else { print("EDIT nothing to change"); return }
        var day: Day { store.days.first { $0.key == k }! }
        func show(_ t: String) async {
            try? await Task.sleep(for: .milliseconds(500)); let from = Date()
            while store.rescoring { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(2)); let d = day, f = { (n: Night) in "\(Fmt.clock(n.start))-\(Fmt.clock(n.end)) \(Int(n.asleepMin))m x\(n.sessions.count)\(n.edited ? " edited" : "")" }
            print("EDIT", t, k, d.night.map(f) ?? "no night", "naps", d.naps.map(f), "total", d.metric?.totalSleepMin ?? -1, "sleep", d.sleepScore ?? -1, "recovery", d.metric?.recovery ?? -1, "took", Int(Date().timeIntervalSince(from)) - 2)
        }
        await show("before")
        let n = day.night!, at = { (t: Int) in Date(timeIntervalSince1970: Double(t)) }
        await store.change(n, start: at(n.start + 3600), end: at(n.end - 1800)); await show("shorter")
        await store.change(day.night!, start: at(n.start - 1200), end: at(n.end)); await show("longer")
        await store.resetSleep(day.night!); await show("reset")
        if let nap = day.naps.first {
            await store.change(nap, start: at(nap.start + 1800), end: at(nap.end)); await show("nap shorter")
            await store.resetSleep(day.naps.first!); await show("nap reset")
            await store.removeSleep(day.naps.first!); await show("nap gone")
            await store.resetSleep(nap); await show("nap back")
        }
        let free = n.end + 4 * 3600
        await store.addSleep(start: at(free), end: at(free + 3000)); await show("added")
        if let a = day.naps.first(where: \.added) { await store.change(a, start: at(a.start + 600), end: at(a.end)); await show("added changed"); print("EDIT still known as added:", day.naps.contains(where: \.added)) }
        if let a = day.naps.first(where: \.added) { await store.removeSleep(a); await show("added gone") } else { print("EDIT added one not found") }
        // A night that wasn't one: gone, also after its times were changed, and it stays gone when another night nearby goes back to the strap's times.
        func back(_ t: String) async {
            Night.never = []
            for w in store.model.repo.dismissedSleepManagementWindows() where w.start < n.end + 7200 && w.end > n.start - 7200 { await store.model.repo.allowSleepReDetection(startTs: w.start, endTs: w.end) }
            await store.resetSleep(n); await show(t)
        }
        await store.removeSleep(day.night!); await show("night gone")
        await store.resetSleep(n); await show("still gone after a reset nearby")
        await back("night back")
        await store.change(day.night!, start: at(n.start + 3600), end: at(n.end - 1800)); await show("shorter again")
        await store.removeSleep(day.night!); await show("changed night gone")
        await back("night back again")
    }
    /// `--demo-cycle 20`: four logged cycles, today is day 20, and warmer skin from day 16 on.
    @MainActor static func cycle(_ model: AppModel, _ store: DayStore, _ day: Int) async {
        while !store.loaded { try? await Task.sleep(for: .milliseconds(200)) }
        model.profile.sex = "female"
        await model.repo.deleteAllPeriodStarts()
        let first = DayStore.number(Date()) - day + 1, starts = [0, 28, 57, 85, 115].map { first - $0 }
        for s in starts { await model.repo.logPeriodStart(day: Repository.localDayKey(DayStore.date(s))) }
        // Ends for most of them: the one now once it's over, and all but one before it, which keeps only its start, as older logs do.
        for (i, s) in starts.enumerated() where (i == 0 && day > 6) || i == 1 || i >= 3 { await model.repo.logPeriodEnd(day: Repository.localDayKey(DayStore.date(s + (i == 1 ? 5 : 4)))) }
        guard let db = try? await model.repo.storeHandle() else { return }
        let rows = ((try? await db.dailyMetrics(deviceId: model.repo.deviceId, from: "2000-01-01", to: "2100-01-01")) ?? []).compactMap { d -> DailyMetric? in
            guard let data = try? JSONEncoder().encode(d), var o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let x = store.days.first(where: { $0.key == d.day }) else { return nil }
            let n = DayStore.number(x.date), c = n - (starts.first { $0 <= n } ?? n) + 1
            o["skinTempDevC"] = (c >= 16 ? 0.28 : -0.1) + 0.09 * sin(Double(n) * 2.3)
            return (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? JSONDecoder().decode(DailyMetric.self, from: $0) }
        }
        _ = try? await db.upsertDailyMetrics(rows, deviceId: model.repo.deviceId)
        await model.repo.refresh(); await store.loadPeriods()
    }
    @MainActor static func bring(_ model: AppModel) async {
        guard let a = arg("--bring")?.split(separator: ":", maxSplits: 1), a.count == 2, let s = ImportSource(rawValue: String(a[0])) else { return }
        await Importer.shared.start(s, URL(fileURLWithPath: String(a[1])), model)
        print("BRING", Importer.shared.done as Any)
    }
    /// `--tour-open 3`, `--tour-today1 600` …: the tour's waits and scroll points, to tune it without building again.
    static func tourWait(_ k: String, _ v: Double) -> Double { arg("--tour-\(k)").flatMap(Double.init) ?? v }
    /// The page in front scrolled to `y` over `s` seconds, eased in and out, a frame at a time, as a slow finger would.
    @MainActor static func glide(_ y: Double, _ s: Double) async {
        var all: [UIScrollView] = []
        func walk(_ v: UIView) { if let x = v as? UIScrollView, x.contentSize.height > x.bounds.height + 40, x.bounds.width > 300 { all.append(x) }; v.subviews.forEach(walk) }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }.forEach(walk)
        // The one showing: on screen, not hidden, the biggest.
        guard let sv = all.filter({ v in
            guard let w = v.window else { return false }
            var p: UIView? = v; while let q = p { if q.isHidden || q.alpha < 0.01 { return false }; p = q.superview }
            return v.convert(v.bounds, to: w).intersects(w.bounds.insetBy(dx: 10, dy: 10)) && abs(v.convert(v.bounds, to: w).minX) < 5
        }).max(by: { $0.bounds.height < $1.bounds.height }) else { return }
        let top = -sv.adjustedContentInset.top, end = max(top, sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
        let from = sv.contentOffset.y, to = min(end, top + y), start = CACurrentMediaTime()
        while true {
            let f = min(1, (CACurrentMediaTime() - start) / s), e = f < 0.5 ? 4 * f * f * f : 1 - pow(-2 * f + 2, 3) / 2
            sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: from + (to - from) * e)
            if f >= 1 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
    @MainActor static func scrollAll(_ y: CGFloat) {
        func walk(_ v: UIView) { if let s = v as? UIScrollView { let end = max(0, s.contentSize.height + s.adjustedContentInset.bottom + s.adjustedContentInset.top - s.bounds.height); s.setContentOffset(CGPoint(x: 0, y: min(y, end) - s.adjustedContentInset.top), animated: true) }; v.subviews.forEach(walk) }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).forEach(walk)
    }
    /// `--demo-log` fills the log with coffee most afternoons and alcohol some evenings of the last five weeks.
    @MainActor static func log(_ m: AppModel, _ store: DayStore) {
        // `--demo-habit`: a big meal at lunch on each of the last six days, but not today, for the evening reminder.
        if CommandLine.arguments.contains("--demo-habit"), !Moments.shared.entries(m).contains(where: { $0.tag == "Big meal" && !Calendar.current.isDateInToday($0.at) }) {
            let day = Calendar.current.startOfDay(for: Date())
            for o in 1...6 { Moments.shared.log("Big meal", at: day.addingTimeInterval(Double(-o) * 86_400 + 12.5 * 3600 + Double(o * 4) * 60), m) }
        }
        // `--demo-effects`: alcohol before the worst nights and a sauna before the best, so the log has clear effects to show.
        if CommandLine.arguments.contains("--demo-effects"), !Moments.shared.entries(m).contains(where: { $0.tag == "Reading" }) {
            let n = store.days.dropFirst().prefix(60).filter { $0.sleepScore != nil && $0.night != nil }.sorted { $0.sleepScore! < $1.sleepScore! }
            for (i, d) in n.enumerated() {
                let tag = i < 8 ? "Alcohol" : i >= n.count - 7 ? "Sauna" : i % 4 == 0 ? "Reading" : ""
                if !tag.isEmpty { Moments.shared.log(tag, at: Date(timeIntervalSince1970: Double(d.night!.start) - 7200), m) }
            }
        }
        guard !Moments.shared.entries(m).contains(where: { !Calendar.current.isDateInToday($0.at) }) else { return }
        let day = Calendar.current.startOfDay(for: Date())
        for o in 0..<35 {
            let d = day.addingTimeInterval(Double(-o) * 86_400)
            if o % 3 != 1, o > 0 { Moments.shared.log("Coffee", at: d.addingTimeInterval(15 * 3600 + Double(o * 7 % 50) * 60), m) }
            if o % 5 == 2 { Moments.shared.log("Alcohol", at: d.addingTimeInterval(21 * 3600), m) }
            if o == 3 { Moments.shared.log("Sauna", at: d.addingTimeInterval(19 * 3600), m) }
        }
    }
    static func beforeLaunch() {
        if let f = arg("--restore") { print("RESTORE", DataBackup.restore(from: URL(fileURLWithPath: f))) }
        if let f = arg("--backup") {
            Task { try? await Task.sleep(for: .seconds(8)); print("BACKUP", await DataBackup.writeBackup(checkpoint: { true }, to: URL(fileURLWithPath: f))) }
        }
    }
    @MainActor static func sheet(_ store: DayStore) -> How? {
        guard let a = arg("--sheet")?.split(separator: ":"), a.count == 2, let d = store.day(Int(a[1]) ?? 0) else { return nil }
        return a[0] == "debt" ? .debt : a[0] == "recovery" ? .recovery(d) : a[0] == "sleep" ? .sleep(d) : a[0] == "strain" ? .strain(d) : a[0] == "need" ? .need : a[0] == "learned" ? .learned : a[0] == "night" ? .night(d) : a[0] == "fitness" ? .fitness : .first(2)
    }
    /// `--film` goes through days and tabs on its own, for the film in the README.
    static let film = Notification.Name("film")
    /// `--server-actions` uses every switch on the server page once and prints what happened. Ends unlinked.
    @MainActor static func actions(_ s: ServerLink) async {
        await s.refresh(); await s.setAccess(false); await s.refresh(); print("ACT off", s.remote?.mcp.on == false, s.problem ?? "")
        await s.setAccess(true); await s.refresh(); print("ACT on", s.remote?.mcp.on == true)
        for a in s.remote?.apps ?? [] { await s.revoke(a) }
        await s.refresh(); print("ACT apps left", s.remote?.apps.count ?? -1)
        await s.unlink(deleting: true); print("ACT linked", s.linked, s.problem ?? "")
        await s.link("127.0.0.1:8099", code: "AAAAA-AAAAA"); print("ACT wrong code:", s.problem ?? "none")
        await s.link("127.0.0.1:9911", code: "AAAAA-AAAAA"); print("ACT not ours:", s.problem ?? "none")
        await s.link("127.0.0.1:1", code: "AAAAA-AAAAA"); print("ACT nobody:", s.problem ?? "none")
        await s.link("http://example.com", code: "AAAAA-AAAAA"); print("ACT plain http:", s.problem ?? "none")
    }
    /// `--link 127.0.0.1:8099=CODE`
    static var link: (String, String)? { arg("--link")?.split(separator: "=").map(String.init).pair }
    /// `--zoom 2:14:read` shows one hour of the heart rate around the 14th column and reads a value.
    static var zoom: (Zoom, Int, Bool)? {
        guard let a = arg("--zoom")?.split(separator: ":"), let z = Int(a[0]).flatMap(Zoom.init) else { return nil }
        return (z, a.count > 1 ? Int(a[1]) ?? 0 : 0, a.count > 2)
    }
    static var onboard: Int? { arg("--onboard").flatMap { Int($0) } }
    static var scroll: CGFloat { CGFloat(Double(arg("--scroll") ?? "") ?? 0) }
    static var tab: RootView.Tab { RootView.Tab(rawValue: arg("--tab") ?? "") ?? .today }
    static var path: [Route] {
        (arg("--open") ?? "").split(separator: ",").compactMap { s in
            let p = s.split(separator: ":"), n = p.count > 1 ? Int(p[1]) ?? 0 : 0
            switch p[0] {
            case "history": return .history
            case "day": return .day(n)
            case "recovery": return .recovery(n)
            case "strain": return .strain(n)
            case "sleep": return .sleep(n)
            case "settings": return .settings
            case "strap": return .strap
            case "connect": return .connect
            case "profile": return .profile
            case "bring": return .bring
            case "ai": return .ai
            case "health": return .health
            case "journal": return .journal
            case "logged": return p.count > 1 ? .logged(String(p[1])) : nil
            case "server": return .server
            case "week": return .week(n)
            case "month": return .month(n)
            case "cycle": return .cycle
            case "moments": return .moments
            case "alerts": return .alerts
            case "share": return .share
            case "load": return .load
            case "fitness": return .fitness
            case "ecg": return .ecg
            case "ecg1": return Ecg.all().last.map { .ecgOne($0) }
            case "alarm": return .alarm
            case "workouts": return .workoutSettings
            case "debt": return .debt
            case "breathe": return .breathe
            case "stress": return .stress
            case "habits": return .habits
            case "chats": return .chats
            case "signal": return Signal(rawValue: p.count > 1 ? String(p[1]) : "").map { .signal($0) }
            default: return nil
            }
        }
    }
}
#endif
