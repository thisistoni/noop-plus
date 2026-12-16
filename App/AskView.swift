import SwiftUI

/// The conversation. It stays on this phone, and only the AI that was picked gets to see it.
@MainActor
final class Chat: ObservableObject {
    struct Turn: Codable, Identifiable { var id = UUID(); let q: String; var a = ""; var done = false; var problem: String? }
    @Published private(set) var turns: [Turn] = []
    @Published private(set) var busy = false
    private var job: Task<Void, Never>?
    private var context: (made: Date, text: String)?
    private static let file = URL.applicationSupportDirectory.appending(path: "ask.json")

    init() {
        if let d = try? Data(contentsOf: Self.file), let t = try? JSONDecoder().decode([Turn].self, from: d) { turns = t }
    }
    private func save() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(turns).write(to: Self.file, options: [.atomic, .completeFileProtection])
    }
    func clear() { job?.cancel(); busy = false; context = nil; withAnimation(.snappy(duration: 0.3)) { turns = [] }; try? FileManager.default.removeItem(at: Self.file) }
    func stop() { job?.cancel() }
    func again(_ ai: AISettings, _ store: DayStore, _ model: AppModel) { if let q = turns.popLast()?.q { ask(q, ai, store, model) } }

    func ask(_ q: String, _ ai: AISettings, _ store: DayStore, _ model: AppModel) {
        guard !busy, let m = ai.model else { return }
        // Enough of the conversation to follow up on.
        let before = turns.suffix(8).filter { $0.done && !$0.a.isEmpty }.flatMap { [Wire.Message(mine: true, text: $0.q), .init(mine: false, text: $0.a)] }
        turns.append(Turn(q: q)); busy = true
        let i = turns.count - 1, brain = ai.brain, key = ai.key, address = ai.address
        job = Task {
            if context.map({ Date().timeIntervalSince($0.made) > 1200 }) ?? true { context = (Date(), await AskContext.build(store, model)) }
            var all = "", ended = false, problem: String?
            let s = Wire.ask(brain, key: key, address: address, model: m.id, system: context!.text, before + [.init(mine: true, text: q)])
            let read = Task { @MainActor in
                do { for try await x in s { all += x } } catch { if !(error is CancellationError) { problem = error.localizedDescription } }
                ended = true
            }
            // Answers arrive in lumps. Let the words out at an even pace.
            var out = 0
            while !Task.isCancelled, !(ended && out >= all.count) {
                if out < all.count {
                    out = min(all.count, out + max(2, (all.count - out) / 14))
                    turns[i].a = String(all.prefix(out))
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
            read.cancel()
            guard turns.indices.contains(i), turns[i].q == q else { return }
            if Task.isCancelled, turns[i].a.isEmpty { problem = "Stopped." }
            withAnimation(.snappy(duration: 0.3)) { turns[i].done = true; turns[i].problem = problem; busy = false }
            save()
        }
    }
}

struct AskView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var ai: AISettings
    @EnvironmentObject private var chat: Chat
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var tall: CGFloat = 600
    @FocusState private var typing: Bool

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
            .onAppear { if let id = chat.turns.last?.id { proxy.scrollTo(id, anchor: .top) } }
            .safeAreaInset(edge: .top, spacing: 0) { header.frame(height: 52).padding(.horizontal, 24).background(Color.black.ignoresSafeArea(edges: .top)) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if ai.ready { field } }
        }
        .background(.black).foregroundStyle(.white).toolbar(.hidden, for: .navigationBar)
        #if DEBUG
        .task { if let b = UserDefaults.standard.string(forKey: "ask.testBrain").flatMap(Brain.init) { ai.brain = b }
            if let k = UserDefaults.standard.string(forKey: "ask.testKey") { await ai.check(key: k, address: UserDefaults.standard.string(forKey: "ask.testAddress")) } }
        .task { if let q = UserDefaults.standard.string(forKey: "ask.testQuestion"), !q.isEmpty { try? await Task.sleep(for: .seconds(3)); send(q) } }
        #endif
    }

    private var header: some View {
        HStack {
            if chat.turns.isEmpty || !ai.ready { Text("Ask").font(.g(17, .semi)) } else {
                Button { Haptic.tick(); chat.clear() } label: { HStack(spacing: 7) { Chevron(size: 18); Text("New question").font(.g(17, .semi)) }.frame(height: 44) }.buttonStyle(Press())
            }
            Spacer()
            if ai.ready {
                Button { Haptic.tick(); path.append(.ai) } label: {
                    HStack(spacing: 6) { Text(ai.model?.name ?? "").lineLimit(1); Chevron(flip: true, size: 12) }.font(.g(15)).foregroundStyle(C.grey).frame(height: 44)
                }
                .buttonStyle(Press()).accessibilityLabel("AI model, \(ai.model?.name ?? "")")
            }
        }
    }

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
        HStack(spacing: 8) {
            TextField("Ask about your body", text: $text, axis: .vertical).lineLimit(1...4).font(.g(17)).focused($typing).submitLabel(.send)
                .padding(.leading, 20).padding(.vertical, 12)
                .onChange(of: text) { if text.contains("\n") { text = text.replacingOccurrences(of: "\n", with: ""); go() } }
            Button { Haptic.tick(); if chat.busy { chat.stop() } else { go() } } label: {
                Image(systemName: chat.busy ? "stop.fill" : "arrow.up").font(.system(size: chat.busy ? 15 : 19, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44).background(.white, in: Circle()).foregroundStyle(.black)
            }
            .buttonStyle(Press()).disabled(!chat.busy && empty).opacity(!chat.busy && empty ? 0.35 : 1).padding(6)
            .accessibilityLabel(chat.busy ? "Stop" : "Send")
        }
        .background(C.card, in: RoundedRectangle(cornerRadius: 28)).padding(.horizontal, 14).padding(.top, 8).padding(.bottom, below)
        .background(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .center).ignoresSafeArea())
    }
    private var below: CGFloat { if #available(iOS 26.1, *) { 10 } else { typing ? 10 : 92 } }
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
                if !a.text.isEmpty { Text(a.text).font(.g(17)).foregroundStyle(C.sub).lineSpacing(3).padding(.top, 10) }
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

/// The picture under an answer, always drawn from what's stored on this phone.
private struct AnswerChart: View {
    let c: ChartSpec
    @EnvironmentObject private var store: DayStore
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let days = store.days.filter { $0.key >= c.from && $0.key <= c.to }.reversed().suffix(31).map { $0 }
        let v = days.map { c.value($0, store) }, known = v.compactMap { $0 }
        if !known.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) { Text(c.title).font(.g(15, .semi)); Spacer(); Text(scale).font(.g(15)).foregroundStyle(C.grey) }
            if days.count <= 10, c.metric != .skin_temp { bars(days, v, known) } else { line(days, v, known) }
            }
        }
    }
    /// Red only where the reading itself is a bad one.
    private func bad(_ v: Double?) -> Bool { v.map { c.metric == .recovery ? $0 < 34 : c.metric == .sleep_hours ? $0 < 420 : false } ?? false }
    private var scale: String {
        switch c.metric { case .sleep_hours: "Full bar is 8 hours"; case .recovery, .sleep_score, .strain: "Out of 100"; default: "" }
    }
    private func bars(_ days: [Day], _ v: [Double?], _ known: [Double]) -> some View {
        let top: Double = switch c.metric { case .sleep_hours: 480; case .recovery, .sleep_score, .strain: 100; default: known.max()! }
        return VStack(spacing: 7) {
            ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                let m = c.marks.contains(d.key), red = bad(v[i])
                HStack(spacing: 12) {
                    Text(d.offset == 0 ? "Today" : Fmt.string(d.date, "EEE")).foregroundStyle(m ? (red ? C.runDownText : C.amber) : C.grey).frame(width: 46, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(C.card)
                            Rectangle().fill(m ? (red ? C.runDown : C.amber) : C.recovered).frame(width: on ? g.size.width * min(1, (v[i] ?? 0) / top) : 0)
                        }
                    }
                    .frame(height: 22)
                    Text(v[i].map(c.text) ?? "–").foregroundStyle(m ? (red ? C.runDownText : C.amber) : .white).frame(width: 58, alignment: .trailing)
                }
                .animation(calm ? nil : .spring(duration: 0.6).delay(Double(i) * 0.05), value: on).accessibilityElement(children: .combine)
            }
        }
        .font(.g(15, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).padding(.top, 14).dynamicTypeSize(...DynamicTypeSize.large)
        .onAppear { on = true }
    }
    @ViewBuilder private func line(_ days: [Day], _ v: [Double?], _ known: [Double]) -> some View {
        let lo = known.min()!, hi = max(known.max()!, lo + 0.01), n = CGFloat(max(1, days.count - 1))
        let p = v.enumerated().compactMap { i, x in x.map { (i, $0) } }
        GeometryReader { g in
            Dots("\(c.from)\(c.to)\(c.metric)", under: { x, _, live in
                var l = Path(); l.addLines(live); x.stroke(l, with: .color(C.pill), style: .init(lineWidth: 2, lineJoin: .round))
            }) { s in
                p.map { i, x in
                    let m = c.marks.contains(days[i].key)
                    return Dot(x: CGFloat(i) * (s.width - 52) / n, y: s.height - CGFloat((x - lo) / (hi - lo)) * s.height, r: m ? 6 : 3.4, c: m ? (bad(x) ? .red : .amber) : .slate, delay: Double(i) * 0.02)
                }
            }
            ForEach([(hi, 0.0), (lo, 1.0)], id: \.1) { Text(c.text($0.0)).font(.g(13, .medium)).foregroundStyle(C.grey).fixedSize().position(x: g.size.width - 16, y: $0.1 * g.size.height) }
        }
        .frame(height: 160).padding(.top, 20).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("\(c.title), between \(c.text(lo)) and \(c.text(hi))")
        HStack { Text(days.first!.short); Spacer(); Text(days.last!.short).padding(.trailing, 40) }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 12)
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
    @State private var key = ""
    @State private var address = ""
    @State private var replacing = false
    @State private var picking = false
    @FocusState private var typing: Bool

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("AI for Ask", "Ask runs on an AI you pick, with your own API key. You pay the provider directly.")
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
                    Row("Model", "List loaded from \(ai.brain.company)", value: ai.model?.name ?? "") { picking = true }
                } else if let u = ai.brain.keyPage {
                    Link(destination: u) { Row("Get a key from \(ai.brain.company)", "Opens their website", value: "") }.buttonStyle(Press())
                }
                Row("What it gets to see", "Your question, your readings of the last 30 days, weekly averages before that, your workouts, journal, age, sex, height and weight")
                if ai.ready { Row("Remove this key", "Ask stops working with \(ai.brain.name) until you add another") { withAnimation(.snappy) { ai.remove(); key = ""; address = "" } } }
            }
            .padding(.top, 22)
        }
        .onAppear { address = ai.address }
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
        ForEach(Array(ai.models.enumerated()), id: \.element.id) { i, m in
            Row(title: m.name, first: i == 0, action: { ai.pick(m); dismiss() }) {
                if m.id == ai.model?.id { Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)) }
            }
        }
        .task { await ai.check() }
    }
}
