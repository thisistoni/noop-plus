import SwiftUI

/// The conversations. They stay on this phone, and only the AI that was picked gets to see them.
@MainActor
final class Chat: ObservableObject {
    struct Turn: Codable, Identifiable { var id = UUID(); let q: String; var a = ""; var done = false; var problem: String? }
    struct Talk: Codable, Identifiable { var id = UUID(); var at = Date(); var turns: [Turn] }
    @Published private(set) var turns: [Turn] = []
    @Published private(set) var talks: [Talk] = []         // newest first
    @Published private(set) var busy = false
    private var talk = UUID(), unread = false
    private var job: Task<Void, Never>?
    private var context: (made: Date, text: String)?
    private static let file = URL.applicationSupportDirectory.appending(path: "chats.json"), old = URL.applicationSupportDirectory.appending(path: "ask.json")

    init() {
        if let d = try? Data(contentsOf: Self.file), let t = try? JSONDecoder().decode([Talk].self, from: d) { talks = t }
        else if FileManager.default.fileExists(atPath: Self.file.path) { unread = (try? Data(contentsOf: Self.file)) == nil }
        else if let d = try? Data(contentsOf: Self.old), let t = try? JSONDecoder().decode([Turn].self, from: d), !t.isEmpty {
            talks = [Talk(at: (try? Self.old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date(), turns: t)]; write()
        }
        #if DEBUG
        // `--demo-chats 3` shows the fourth of these, so the charts can be checked without an AI.
        if let i = CommandLine.arguments.firstIndex(of: "--demo-chats"), let n = Int(CommandLine.arguments[i + 1]) {
            func k(_ o: Int) -> String { Glance.key(Date().addingTimeInterval(Double(-o) * 86_400)) }
            let a = [("Why was I a bit low yesterday?", "Your HRV was low, and you slept less than you needed.\n\nIt was 46 ms, and 52 to 78 ms is normal for you. You slept 6:12 h. Both pull recovery down.\nCHART days recovery \(k(6)) \(k(0)) MARK \(k(1))\nNEXT: What lowers my HRV?\nNEXT: Can I train hard today?"),
                     ("Does late coffee hurt my recovery?", "It might. Your recovery was a little lower after it.\n\nThat’s 8 days against 22, so it’s a hint and not proof.\nCHART split recovery \(k(30)) \(k(0)) \"After late coffee\" \(k(3)) \(k(8)) \(k(11)) \(k(17)) \(k(22))\nNEXT: And alcohol?"),
                     ("Do I recover better when I sleep longer?", "Yes, longer nights go with higher recovery for you.\n\nThe best mornings came after more than 7:30 h.\nCHART pair sleep_hours recovery \(k(60)) \(k(0))\nNEXT: How long should I sleep?"),
                     ("How did I sleep last night?", "Well. You were deeply asleep early on.\n\nMost of your deep sleep came in the first three hours.\nCHART night \(k(0))"),
                     ("What did my heart do yesterday?", "It went up once, during your workout.\n\nThe rest of the day was calm.\nCHART heart \(k(1))"),
                     ("How was my last run?", "Steady, mostly in zone 3.\n\nYour heart rate stayed even after the first ten minutes.\nCHART workout \(k(1)) 18:00"),
                     ("Is my HRV getting better?", "It has stayed about the same.\n\nThe weekly average moved by only 4 ms in four months.\nCHART weeks hrv \(k(120)) \(k(0))"),
                     // A Thorough answer: about 150 words in three paragraphs.
                     ("Why is my recovery low today?", "The night you didn’t sleep is still in your body.\n\nTwo nights ago you were awake all night with the strap on. Lost sleep like that can keep HRV down for a day or two, and HRV carries more than half of your recovery. It was 41 ms this morning, just under your normal of 44 to 78 ms.\n\nLast night’s 7:20 h was good, and yesterday’s 1:35 h nap paid back part of the debt, but you still owe 4:05 h. Your resting heart rate of 56 bpm is inside your normal, so it isn’t the cause.\n\nKeep today light, under a strain of 40, and be in bed by 22:30. Tonight’s aim of 8:40 h pays back another hour.\nCHART days hrv \(k(6)) \(k(0)) MARK \(k(2)) \(k(0))\nNEXT: How long until my debt is gone?\nNEXT: Should I skip training today?")]
            talks = a.enumerated().map { Talk(at: Date().addingTimeInterval(Double(-$0) * 70_000), turns: [Turn(q: $1.0, a: $1.1, done: true)]) }
            if talks.indices.contains(n) { talk = talks[n].id; turns = talks[n].turns }
            return
        }
        #endif
        // Right after closing the app you go on where you were. Later it starts fresh.
        if let t = talks.first, Date().timeIntervalSince(t.at) < 1800 { talk = t.id; turns = t.turns }
    }
    /// iOS can start the app while the phone is still locked. Then the old chats weren't readable, and must not be lost.
    @discardableResult func readable() -> Bool {
        guard unread else { return true }
        guard let d = try? Data(contentsOf: Self.file) else { return false }
        unread = false
        if let t = try? JSONDecoder().decode([Talk].self, from: d) { talks += t.filter { o in !talks.contains { $0.id == o.id } } }
        return true
    }
    private func write() {
        guard readable() else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        if (try? JSONEncoder().encode(talks).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil { try? FileManager.default.removeItem(at: Self.old) }
    }
    private func save() {
        guard !turns.isEmpty else { return }
        talks.removeAll { $0.id == talk }; talks.insert(Talk(id: talk, turns: turns), at: 0); talks = Array(talks.prefix(300)); write()
    }
    /// Ends what's running and keeps what's there.
    private func leave() { job?.cancel(); job = nil; busy = false; if let i = turns.indices.last, !turns[i].done { turns[i].done = true; if turns[i].a.isEmpty { turns[i].problem = "Stopped." }; save() } }
    func new() { leave(); withAnimation(.snappy(duration: 0.3)) { turns = []; talk = UUID() } }
    func open(_ t: Talk) { guard t.id != talk else { return }; leave(); talk = t.id; turns = t.turns }
    func delete(_ t: Talk) { if t.id == talk { job?.cancel(); job = nil; busy = false; turns = []; talk = UUID() }; talks.removeAll { $0.id == t.id }; write() }
    func stop() { job?.cancel() }
    func again(_ ai: AISettings, _ store: DayStore, _ model: AppModel) { if let q = turns.popLast()?.q { ask(q, ai, store, model) } }

    func ask(_ q: String, _ ai: AISettings, _ store: DayStore, _ model: AppModel) {
        guard !busy, let m = ai.model else { return }
        // Enough of the conversation to follow up on.
        let before = turns.suffix(8).filter { $0.done && !$0.a.isEmpty }.flatMap { [Wire.Message(mine: true, text: $0.q), .init(mine: false, text: $0.a)] }
        let t = Turn(q: q); turns.append(t); busy = true
        let brain = ai.brain, key = ai.key, address = ai.address, depth = ai.depth
        job = Task {
            if context.map({ Date().timeIntervalSince($0.made) > 1200 }) ?? true { context = (Date(), AskContext.context(await AskContext.facts(store, model))) }
            var all = "", ended = false, problem: String?
            let s = Wire.ask(brain, key: key, address: address, model: m.id, depth: depth, system: AskContext.system(depth, context!.text), before + [.init(mine: true, text: q)])
            let read = Task { @MainActor in
                do { for try await x in s { all += x } } catch { if !(error is CancellationError) { problem = error.localizedDescription } }
                ended = true
            }
            // Answers arrive in lumps. Let the words out at an even pace.
            var out = 0
            while !Task.isCancelled, !(ended && out >= all.count) {
                if out < all.count, let i = turns.firstIndex(where: { $0.id == t.id }) {
                    out = min(all.count, out + max(2, (all.count - out) / 14))
                    turns[i].a = String(all.prefix(out))
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
            read.cancel()
            // Gone if someone opened another chat meanwhile.
            guard let i = turns.firstIndex(where: { $0.id == t.id }), !turns[i].done else { return }
            if Task.isCancelled, turns[i].a.isEmpty { problem = "Stopped." }
            withAnimation(.snappy(duration: 0.3)) { turns[i].done = true; turns[i].problem = problem; busy = false }
            save()
        }
    }
}

struct AskView: View {
    @Binding var path: [Route]
    var close: () -> Void = {}
    @EnvironmentObject private var ai: AISettings
    @EnvironmentObject private var chat: Chat
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var tall: CGFloat = 600
    @FocusState private var typing: Bool
    @ObservedObject private var door = Door.shared

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !ai.ready { connect } else if chat.turns.isEmpty { start } else {
                        ForEach(chat.turns) { t in
                            TurnView(t: t, last: t.id == chat.turns.last?.id, ask: send, again: { chat.again(ai, store, model) })
                                .frame(minHeight: t.id == chat.turns.last?.id ? tall : 0, alignment: .top).id(t.id)
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            .background(GeometryReader { g in Color.clear.onChange(of: g.size.height - g.safeAreaInsets.top - g.safeAreaInsets.bottom, initial: true) { _, h in if !typing { tall = max(200, g.size.height - 20) } } })
            .onChange(of: chat.turns.count) { old, n in
                guard n > old, let id = chat.turns.last?.id else { return }
                Task { try? await Task.sleep(for: .milliseconds(60)); withAnimation(.snappy(duration: 0.45)) { proxy.scrollTo(id, anchor: .top) } }
            }
            .onAppear { chat.readable(); if let id = chat.turns.last?.id { proxy.scrollTo(id, anchor: .top) } }
            .onChange(of: chat.turns.first?.id) { if let id = chat.turns.last?.id { proxy.scrollTo(id, anchor: .top) } }
            .safeAreaInset(edge: .top, spacing: 0) { header.frame(height: 52).padding(.horizontal, 24).background(Color.black.ignoresSafeArea(edges: .top)) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if ai.ready { field } }
        }
        .background(.black).foregroundStyle(.white).toolbar(.hidden, for: .navigationBar)
        .onChange(of: door.question, initial: true) { asked() }.onChange(of: ai.ready) { asked() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Debug.film)) { if $0.object as? Int == -1 { leave() } }
        // `--film-type`: the keyboard is up when Ask is left.
        .task { if CommandLine.arguments.contains("--film-type") { try? await Task.sleep(for: .milliseconds(900)); typing = true } }
        .task { if let b = UserDefaults.standard.string(forKey: "ask.testBrain").flatMap(Brain.init) { ai.brain = b }
            if let k = UserDefaults.standard.string(forKey: "ask.testKey") { await ai.check(key: k, address: UserDefaults.standard.string(forKey: "ask.testAddress")) } }
        .task { if let q = UserDefaults.standard.string(forKey: "ask.testQuestion"), !q.isEmpty { try? await Task.sleep(for: .seconds(3)); send(q) } }
        #endif
    }

    private var header: some View {
        HStack(spacing: 0) {
            Button(action: leave) { Chevron(size: 18).frame(width: 44, height: 44, alignment: .leading) }.buttonStyle(Press()).accessibilityLabel("Close Ask")
            Spacer(minLength: 0)
            if ai.ready {
                Button { Haptic.tick(); path.append(.ai) } label: {
                    HStack(spacing: 6) { Text(ai.model?.name ?? "").lineLimit(1); Chevron(flip: true, size: 11) }.font(.g(15)).foregroundStyle(C.grey).frame(height: 44)
                }
                .buttonStyle(Press()).accessibilityLabel("AI model, \(ai.model?.name ?? "")")
            }
            Spacer(minLength: 0)
            let some = !chat.turns.isEmpty
            icon("clock.arrow.circlepath", "Your chats", !chat.talks.isEmpty) { path.append(.chats) }
            icon("square.and.pencil", "New chat", some) { chat.new() }.padding(.trailing, -8)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
    /// Always in its place, only faint while there's nothing to do.
    private func icon(_ n: String, _ l: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); typing = false; go() } label: { Image(systemName: n).font(.system(size: 18, weight: .medium)).frame(width: 40, height: 44) }
            .buttonStyle(Press()).foregroundStyle(on ? .white : C.pill).disabled(!on).accessibilityLabel(l)
    }
    private func leave() { Haptic.tick(); typing = false; close() }
    private func asked() { if ai.ready, let q = door.question, !chat.busy { door.question = nil; if !q.isEmpty { chat.new(); send(q) } } }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("Connect an AI to start asking.", "Use Claude, ChatGPT or Gemini with your own API key, or a model on your own computer.")
            Ring().frame(height: 270).padding(.vertical, 26)
            Button("Connect an AI") { Haptic.tick(); path.append(.ai) }.buttonStyle(Big())
        }
        .padding(.bottom, 40)
    }
    private var start: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("What do you want to know?")
            Ring().frame(height: 250).padding(.vertical, 24)
            ForEach(Array(ideas.enumerated()), id: \.element) { i, q in Row(q, first: i == 0) { send(q) } }
        }
        .padding(.bottom, 20)
    }
    /// Questions that fit what actually happened lately.
    private var ideas: [String] {
        var q: [String] = []
        if let r = store.today?.recovery, let a = store.average() { q.append(r >= a + 6 ? "Why is my recovery high today?" : r <= a - 6 ? "Why is my recovery low today?" : "How does today compare with my average?") }
        if let d = store.days.prefix(7).dropFirst().filter({ $0.recovery != nil }).min(by: { $0.recovery! < $1.recovery! }), d.recovery! < 50 {
            q.append("Why was I \(d.recovery! < 34 ? "run down" : "a bit low") \(d.offset == 1 ? "yesterday" : "on \(Fmt.string(d.date, "EEEE"))")?")
        }
        q.append("Can I train hard today?")
        q.append("Does late training hurt my sleep?")
        q.append("What helps me sleep better?")
        return Array(q.prefix(3))
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 0) {
            TextField("Ask about your body", text: $text, axis: .vertical).lineLimit(1...6).font(.g(17)).focused($typing).submitLabel(.send)
                .padding(.leading, 20).padding(.vertical, 17).frame(maxWidth: .infinity)
                .onChange(of: text) { if text.contains("\n") { text = text.replacingOccurrences(of: "\n", with: ""); go() } }
            Button { Haptic.tick(); if chat.busy { chat.stop() } else { go() } } label: {
                ZStack {
                    Circle().fill(.white.opacity(!chat.busy && empty ? 0.14 : 1))
                    Image(systemName: chat.busy ? "stop.fill" : "arrow.up").font(.system(size: chat.busy ? 15 : 19, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(!chat.busy && empty ? C.grey : .black)
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(Press()).disabled(!chat.busy && empty).padding(6).accessibilityLabel(chat.busy ? "Stop" : "Send")
        }
        .background(C.card, in: RoundedRectangle(cornerRadius: 28)).overlay { RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(typing ? 0.16 : 0.07), lineWidth: 1) }
        .contentShape(Rectangle()).onTapGesture { typing = true }
        .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 14).padding(.top, 8).padding(.bottom, typing ? 10 : 4)
        .background(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .center).ignoresSafeArea())
        .animation(.easeOut(duration: 0.2), value: empty)
    }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func go() { let q = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !q.isEmpty, !chat.busy else { return }; text = ""; send(q) }
    private func send(_ q: String) { typing = false; chat.ask(q, ai, store, model) }
}

private struct TurnView: View {
    let t: Chat.Turn, last: Bool
    let ask: (String) -> Void, again: () -> Void
    var body: some View {
        let a = Answer(t.a, done: t.done)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer(minLength: 50)
                Text(t.q).font(.g(17, .medium)).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(C.pill, in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 5, topTrailingRadius: 22))
            }
            .padding(.top, 14).padding(.bottom, 22).accessibilityLabel("You asked: \(t.q)")
            HStack(spacing: 9) {
                AskGlyph()
                Text("Noop+").font(.g(15, .semi)).foregroundStyle(C.sub)
            }
            if a.lead.isEmpty, t.problem == nil {
                Ring(thinking: true).frame(height: 170).padding(.top, 26).transition(.opacity)
                    .accessibilityElement().accessibilityLabel("Thinking")
            }
            VStack(alignment: .leading, spacing: 0) {
                if !a.lead.isEmpty { Text(a.lead).font(.g(26, .medium)).tracking(-0.4).lineSpacing(2).padding(.top, 8) }
                // Paragraphs clearly further apart than lines, so a long answer reads in steps, not as one block.
                if !a.paragraphs.isEmpty {
                    VStack(alignment: .leading, spacing: 18) { ForEach(Array(a.paragraphs.enumerated()), id: \.offset) { _, p in Text(p).font(.g(17)).foregroundStyle(C.sub).lineSpacing(4) } }.padding(.top, 12)
                }
            }
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let p = t.problem {
                Text(p).font(.g(17)).foregroundStyle(C.amber).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                if last { Button("Try again") { Haptic.tick(); again() }.font(.g(15, .semi)).padding(.horizontal, 18).frame(height: 44).background(C.card, in: Capsule()).buttonStyle(Press()).padding(.top, 14) }
            }
            if t.done, let c = a.chart { AnswerChart(c: c).padding(.top, 26).transition(.opacity) }
            if t.done, last, !a.next.isEmpty {
                Section2("Ask next")
                ForEach(Array(a.next.prefix(3).enumerated()), id: \.offset) { i, q in Row(q, first: i == 0) { ask(q) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 24)
    }
}

/// Our sign, alive: it breathes and turns slowly, a tap ripples through it, and it speeds up while an answer is on its way.
struct Ring: View {
    var thinking = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.scenePhase) private var phase
    @State private var born = Date.now
    @State private var shown = false
    @State private var taps: [(at: Date, x: Double, y: Double)] = []

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1 / 60, paused: calm || !shown || phase != .active)) { tl in
                Canvas { c, s in draw(c, s, tl.date) }
            }
            .contentShape(Circle())
            .onTapGesture { p in
                let R = min(g.size.width, g.size.height) / 2
                Haptic.tick()
                taps = taps.suffix(3) + [(.now, (p.x - g.size.width / 2) / R, (p.y - g.size.height / 2) / R)]
            }
        }
        .onAppear { born = .now; shown = true }
        .onDisappear { shown = false }
    }

    private func draw(_ c: GraphicsContext, _ s: CGSize, _ now: Date) {
        let n = thinking ? 150 : 260, R = min(s.width, s.height) / 2 - 7
        let t = calm ? 0 : now.timeIntervalSinceReferenceDate, age = calm ? 9 : now.timeIntervalSince(born)
        let full = 1.05 * R / Double(n).squareRoot()
        for i in 0..<n {
            let (a0, d) = Mark.seed(i, n)
            // It opens from the middle, then turns slowly. The colours stay where they are.
            let open = max(0, min(1, (age - d * 0.45) / 0.7)), grown = 1 - pow(1 - open, 3)
            let a = a0 + (t.truncatingRemainder(dividingBy: 3600)) * (thinking ? 0.22 : 0.07) - (1 - grown) * 0.9
            // Two slow swells, one travelling outward and one around, so it never repeats quite the same.
            let out = 0.5 + 0.5 * sin(d * (thinking ? 8 : 5.5) - t * (thinking ? 4.2 : 1.35))
            let round = 0.5 + 0.5 * sin(2 * a + d * 3 - t * 0.5)
            let swell = thinking ? out : 0.62 * out + 0.38 * round
            var x = cos(a) * d * grown, y = sin(a) * d * grown, lift = 0.0
            // A tap runs through it like a drop through water.
            for p in taps {
                let g = now.timeIntervalSince(p.at)
                guard g < 1.6 else { continue }
                let dx = x - p.x, dy = y - p.y, far = hypot(dx, dy), w = exp(-pow((far - g * 1.7) / 0.17, 2)) * (1 - g / 1.6)
                lift = max(lift, w)
                if far > 0.01 { x += dx / far * w * 0.09; y += dy / far * w * 0.09 }
            }
            let r = full * (0.13 + (0.22 + 0.40 * swell) * pow(d, 0.9) + 0.35 * lift) * grown
            c.fill(Path(ellipseIn: CGRect(x: s.width / 2 + x * R - r, y: s.height / 2 + y * R - r, width: 2 * r, height: 2 * r)),
                   with: .color(Mark.color(x, min(1, 0.5 + 0.5 * swell + lift))))
        }
    }
}

// MARK: - Picking an AI

struct AIView: View {
    @EnvironmentObject private var ai: AISettings
    @ObservedObject private var insights = Insights.shared
    @State private var key = ""
    @State private var address = ""
    @State private var replacing = false
    @State private var picking = false
    @FocusState private var typing: Bool

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("AI", "Ask and the lines under your scores run on an AI you pick, with your own API key. You pay the provider directly.")
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Brain.allCases) { b in
                        Button(b.name) { Haptic.tick(); withAnimation(.snappy(duration: 0.25)) { ai.brain = b } }
                            .font(.g(15, .medium)).padding(.horizontal, 12).frame(height: 44)
                            .background(ai.brain == b ? .white : C.card, in: Capsule()).foregroundStyle(ai.brain == b ? .black : .white).buttonStyle(Press())
                            .accessibilityAddTraits(ai.brain == b ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 24)
            }
            .scrollIndicators(.hidden).padding(.horizontal, -24).padding(.top, 18)
            if ai.brain == .own {
                Section2("Address")
                box { TextField("192.168.1.5:11434", text: $address).keyboardType(.URL).focused($typing).onSubmit(check) }
                note("Ollama, LM Studio, or any server that speaks the OpenAI format.", C.grey)
            }
            Section2(ai.brain == .own ? "API key, if it needs one" : "API key").padding(.top, ai.brain == .own ? -14 : 0)
            if !ai.key.isEmpty, !replacing {
                box { Text(ai.masked).monospaced().font(.system(size: 15)).lineLimit(1); Spacer(); Button("Replace") { Haptic.tick(); key = ""; replacing = true }.buttonStyle(Chip()) }
            } else {
                box {
                    SecureField(ai.brain == .claude ? "sk-ant-…" : ai.brain == .chatgpt ? "sk-…" : ai.brain == .gemini ? "AIza…" : "Leave empty for most", text: $key)
                        .focused($typing).onSubmit(check)
                    PasteButton(payloadType: String.self) { s in if let s = s.first { Task { @MainActor in key = s; check() } } }
                        .labelStyle(.titleOnly).buttonBorderShape(.capsule).tint(C.pill)
                }
            }
            status
            if replacing || !ai.ready || (ai.brain == .own && address != ai.address) {
                Button(ai.checking ? "Checking…" : "Connect") { Haptic.tick(); check() }.buttonStyle(Big())
                    .disabled(ai.checking || (ai.brain == .own ? address.isEmpty : key.isEmpty)).opacity(ai.checking || (ai.brain == .own ? address.isEmpty : key.isEmpty) ? 0.4 : 1).padding(.top, 14)
            }
            VStack(spacing: 0) {
                if ai.ready {
                    Toggle2("Write the lines under my scores", insights.problem.map { "Last time: \($0)" } ?? "Sends your readings to \(ai.brain == .own ? "your server" : ai.brain.company) in the morning and evening", on: insights.on, first: true) { insights.on = $0; if !$0 { insights.forget() } }
                    Row("Model", value: ai.model?.name ?? "") { picking = true }
                } else if let u = ai.brain.keyPage {
                    Link(destination: u) { Row("Get a key from \(ai.brain.company)") }.buttonStyle(Press())
                }
                Row("What it gets to see", "Your questions, your readings of the last 30 days, weekly averages before that, your workouts, journal and moments, age, sex, height and weight")
                if ai.ready { Row("Remove this key", "Ask stops working with \(ai.brain.name) until you add another") { withAnimation(.snappy) { ai.remove(); key = ""; address = "" } } }
            }
            .padding(.top, 22)
        }
        .onAppear { address = ai.address }
        #if DEBUG
        .task { if CommandLine.arguments.contains("--ai-models") { try? await Task.sleep(for: .seconds(1)); picking = true } }
        #endif
        .onChange(of: ai.brain) { key = ""; replacing = false; address = ai.address; typing = false }
        .sheet(isPresented: $picking) { Sheet { ModelList() } }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
    @ViewBuilder private var status: some View {
        if let p = ai.problem { note(p, C.amber) }
        else if ai.ready, !replacing {
            (Text("Works. ").foregroundStyle(C.ok) + Text(ai.key.isEmpty ? "No key needed." : "Kept in this iPhone’s keychain and never synced.").foregroundStyle(C.grey))
                .font(.g(15)).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        } else if ai.brain != .own { note("It’s kept in this iPhone’s keychain and never synced.", C.grey) }
    }
    private func check() {
        typing = false
        let k = replacing || ai.key.isEmpty ? key : ai.key
        Task { await ai.check(key: k, address: address); if ai.problem == nil { key = ""; replacing = false; address = ai.address; Haptic.tick() } }
    }
    private func box(@ViewBuilder _ v: () -> some View) -> some View {
        HStack(spacing: 10) { v() }.font(.g(17)).padding(.leading, 18).padding(.trailing, 8).frame(height: 56).background(C.card, in: RoundedRectangle(cornerRadius: 18)).padding(.top, 4)
    }
    private func note(_ t: String, _ c: Color) -> some View { Text(t).font(.g(15)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }
}

struct Chip: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 40).background(C.pill, in: Capsule()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct ModelList: View {
    @EnvironmentObject private var ai: AISettings
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Text("Model").font(.g(20, .medium)).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
        Text("Bigger models answer better, smaller ones faster and cheaper.").font(.g(15)).foregroundStyle(C.sub).padding(.bottom, 10)
        Row(title: "Depth", first: true) {
            HStack(spacing: 4) {
                ForEach(Depth.allCases) { d in
                    Button(d.name) { Haptic.tick(); withAnimation(.snappy(duration: 0.25)) { ai.depth = d } }
                        .font(.g(15, .medium)).padding(.horizontal, 14).frame(height: 36)
                        .background(ai.depth == d ? .white : C.pill, in: Capsule()).foregroundStyle(ai.depth == d ? .black : .white).buttonStyle(Press())
                        .accessibilityAddTraits(ai.depth == d ? .isSelected : [])
                }
            }
        }
        ForEach(ai.models) { m in
            Row(title: m.name, action: { ai.pick(m); dismiss() }) {
                if m.id == ai.model?.id { Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)) }
            }
        }
        .task { await ai.check() }
    }
}

/// Everything asked before, newest first.
struct ChatsView: View {
    @EnvironmentObject private var chat: Chat
    @Environment(\.dismiss) private var dismiss
    @State private var find = ""
    var body: some View {
        let f = find.trimmingCharacters(in: .whitespaces).lowercased()
        let hits = f.isEmpty ? chat.talks : chat.talks.filter { $0.turns.contains { $0.q.lowercased().contains(f) || $0.a.lowercased().contains(f) } }
        Page { BackHeader("Ask") } content: {
            PageTitle("Your chats", "Stored on this iPhone.").padding(.bottom, 14)
            if chat.talks.count > 6 {
                TextField("Search", text: $find).font(.g(17)).autocorrectionDisabled().padding(.horizontal, 18).frame(height: 52).background(C.card, in: RoundedRectangle(cornerRadius: 18)).padding(.bottom, 8)
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(hits.enumerated()), id: \.element.id) { i, t in
                    Row(t.turns.first?.q ?? "", when(t.at) + (t.turns.count > 1 ? ", \(t.turns.count) questions" : ""), first: i == 0) { chat.open(t); dismiss() }
                        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(.snappy) { chat.delete(t) } } }
                }
            }
            if hits.isEmpty { Text(chat.talks.isEmpty ? "No chats yet." : "Nothing found.").font(.g(17)).foregroundStyle(C.grey) } else { Text("Hold a chat to delete it.").font(.g(15)).foregroundStyle(C.grey).padding(.top, 14) }
        }
    }
    private func when(_ d: Date) -> String {
        let c = Calendar.current
        return c.isDateInToday(d) ? "Today, \(Fmt.string(d, "HH:mm"))" : c.isDateInYesterday(d) ? "Yesterday" : Fmt.string(d, c.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEEE d MMMM" : "d MMMM yyyy")
    }
}
