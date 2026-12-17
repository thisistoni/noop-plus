import SwiftUI
import WhoopStore

enum Route: Hashable { case history, day(Int), recovery(Int), sleep(Int), settings, strap, connect, profile, bring, workouts, workout(Workout), signal(Signal), ai, server, health, journal, week(Int), moments, alerts, share, load, fitness, ecg, ecgOne(Ecg), breathe, stress, habits, answers, chats, alarm, workoutSettings, debt, month(Int), cycle }

/// The home page, and the same page for any past day.
struct DayView: View {
    @State var offset: Int
    var fromHistory = false
    @Binding var path: [Route]
    var openSleep: () -> Void = {}
    var openBody: () -> Void = {}
    @EnvironmentObject private var store: DayStore
    @State private var small = false
    @State private var sheet: How?

    init(offset: Int, fromHistory: Bool = false, path: Binding<[Route]>, openSleep: @escaping () -> Void = {}, openBody: @escaping () -> Void = {}) {
        self.openSleep = openSleep; self.openBody = openBody
        _offset = State(initialValue: offset); self.fromHistory = fromHistory; _path = path
    }

    var body: some View {
        Page(onScroll: { y in
            let s = y > 205
            if s != small { withAnimation(.easeOut(duration: 0.2)) { small = s } }
        }) { header } content: {
            if store.loaded, let d = store.day(offset) { DayContent(d: d, path: $path, sheet: $sheet, openSleep: openSleep, openBody: openBody).transition(.opacity) }      // no "Connect your strap" while the history is still being read
        }
        .task(id: [offset, store.version]) { if store.day(offset).map({ store.details[$0.key] == nil }) ?? false { await store.loadDetail(offset, join: true) } }
        .formulaSheet($sheet)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Debug.film)) { n in
            if !fromHistory, let o = n.object as? Int, o >= 0 { withAnimation(.snappy(duration: 0.35)) { offset = o } }
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: 0) {
            if fromHistory { BackButton("History") } else {
                Button { Haptic.tick(); path.append(.history) } label: {
                    HStack(spacing: 7) {
                        Text(store.day(offset)?.short ?? "Today").font(.g(17, .semi)).contentTransition(.numericText())
                        Chevron(size: 13).rotationEffect(.degrees(-90))
                    }
                    .frame(height: 44)
                }
                .buttonStyle(Press()).accessibilityHint("Opens your history")
            }
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    step(1, "Day before", flip: false)
                    if fromHistory {
                        Text(store.day(offset)?.short ?? "").font(.g(17, .semi)).frame(width: 96).contentTransition(.numericText())
                    }
                    step(-1, "Day after", flip: true)
                    if !fromHistory { StrapBadge { path.append(.strap) } }
                }
                .opacity(small ? 0 : 1).allowsHitTesting(!small).accessibilityHidden(small)
                if let d = store.day(offset) {
                    MiniScores(d: d).opacity(small ? 1 : 0).allowsHitTesting(small).accessibilityHidden(!small)
                }
            }
            if !fromHistory {
                Button { Haptic.tick(); path.append(.settings) } label: {
                    Image(systemName: "gearshape").font(.system(size: 20, weight: .medium)).frame(width: 44, height: 44, alignment: .trailing)
                }
                .buttonStyle(Press()).accessibilityLabel("Settings")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func step(_ by: Int, _ label: String, flip: Bool) -> some View {
        let to = offset + by, ok = to >= (fromHistory ? 1 : 0) && to <= store.oldest
        return Button { Haptic.tick(); withAnimation(.snappy(duration: 0.35)) { offset = to } } label: {
            Chevron(flip: flip).frame(width: 40, height: 44)
        }
        .buttonStyle(Press()).foregroundStyle(ok ? .white : Color(hex: 0x3B4049)).disabled(!ok).accessibilityLabel(label)
    }
}

private struct MiniScores: View {
    let d: Day
    @EnvironmentObject private var store: DayStore
    @Environment(\.toTop) private var toTop
    var body: some View {
        Button(action: toTop) {
            HStack(spacing: 16) {
                item(d.recovery.map(C.recovery) ?? C.faint, d.recovery.map(String.init) ?? "–")
                item(C.blue, d.sleepScore.map { String(Int($0.rounded())) } ?? "–")
                item(C.amber, store.strain(d).map { String(Int($0.rounded())) } ?? "–")
            }
            .font(.g(17, .medium)).monospacedDigit().frame(height: 44)
        }
        .buttonStyle(Press()).fixedSize().accessibilityLabel("Back to the top")
    }
    private func item(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) { Circle().fill(c).frame(width: 8, height: 8); Text(t) }
    }
}

struct StrapBadge: View {
    let open: () -> Void
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var store: DayStore
    var body: some View {
        let pct = live.batteryPct ?? store.savedBattery
        Button { Haptic.tick(); open() } label: {
            HStack(spacing: 5) {
                Image(systemName: "applewatch.side.right").font(.system(size: 17)).hidden().overlay { StrapGlyph() }
                Text(pct.map { "\(Int($0.rounded()))%" } ?? "–").font(.g(15, .medium)).monospacedDigit()
            }
            .frame(width: 70, height: 44, alignment: .trailing).foregroundStyle(live.connected ? .white : C.grey)
        }
        .buttonStyle(Press())
        .accessibilityLabel(pct.map { "Strap battery \(Int($0.rounded())) percent" } ?? "Strap, not connected")
    }
}

struct StrapGlyph: View {
    var body: some View {
        Path { p in
            p.move(to: .init(x: 4.5, y: 6)); p.addLine(to: .init(x: 4.5, y: 1.5)); p.addLine(to: .init(x: 11.5, y: 1.5)); p.addLine(to: .init(x: 11.5, y: 6))
            p.move(to: .init(x: 4.5, y: 16)); p.addLine(to: .init(x: 4.5, y: 20.5)); p.addLine(to: .init(x: 11.5, y: 20.5)); p.addLine(to: .init(x: 11.5, y: 16))
            p.addRoundedRect(in: .init(x: 1.5, y: 6, width: 13, height: 10), cornerSize: .init(width: 3, height: 3))
        }
        .stroke(lineWidth: 1.7).frame(width: 16, height: 22)
    }
}

private struct DayContent: View {
    let d: Day
    @Binding var path: [Route]
    @Binding var sheet: How?
    let openSleep: () -> Void
    let openBody: () -> Void
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var model: AppModel

    private var strain: Double? { store.strain(d) }
    private var target: ClosedRange<Int>? { d.recovery.map(Say.target) }

    var body: some View {
        scores
        headline
        if store.oldest == 0, d.isEmpty {
            Row("Bring your history", "From a Noop backup, WHOOP, Apple Health and others") { path.append(.bring) }.padding(.top, 24)
        }
        if d.offset == 0 { TodayCard(path: $path, openBody: openBody); plan; RightNow(d: d, openBody: openBody) { path.append(.stress) } }
        if store.latest(.steps) != nil { StepsRow(d: d) { path.append(.signal(.steps)) } }
        DayChart(d: d, path: $path)
        if d.offset < 31, store.oldest > 0 { LogChips(d: d, path: $path) }
    }

    // MARK: The three scores

    private var scores: some View {
        ZStack(alignment: .top) {
            Tanks(recovery: d.recovery, sleep: d.sleepScore.map { $0 / 100 }, strain: strain,
                  aim: d.offset == 0 && (d.recovery ?? 0) >= 34 ? target?.lowerBound : nil)
                .frame(height: 152)
            HStack(alignment: .top, spacing: 20) {
                tile(d.recovery.map(String.init), "Recovery", recoveryNote) {
                    if d.recovery != nil { path.append(.recovery(d.offset)) } else { sheet = .first(store.nightsLearned) }
                }
                tile(d.sleepScore.map { String(Int($0.rounded())) }, "Sleep", d.sleepMin.map { Fmt.hours($0) + " asleep" } ?? "no night yet") {
                    if d.sleepMin != nil || d.offset > 0 { path.append(.sleep(d.offset)) } else { openSleep() }
                }
                tile(strain.map { String(Int($0.rounded())) }, "Strain", strainNote) { if strain != nil { sheet = .strain(d) } }
            }
        }
        .padding(.top, 10).dynamicTypeSize(...DynamicTypeSize.large)
    }
    private var recoveryNote: String {
        if d.recovery != nil { return store.average(d.offset).map { "average is \($0)" } ?? "learning you" }
        return store.nightsLearned < 4 ? "\(store.nightsLearned) of 4 nights" : "no night yet"
    }
    private var strainNote: String {
        guard let s = strain else { return "nothing yet" }
        if d.offset > 0 { return Say.load(s) }
        guard let t = target else { return "so far today" }
        if d.recovery! < 34 { return s > Double(t.upperBound) ? "enough for today" : "stay under \(t.upperBound)" }
        return s >= Double(t.lowerBound) ? "target reached" : "aim for \(t.lowerBound)+"
    }
    private func tile(_ v: String?, _ name: String, _ note: String, _ tap: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); tap() } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(tight: v ?? "–", -2.6).font(.fixed(48)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    .frame(height: 46).padding(.leading, -2).contentTransition(.numericText())
                Text(name).font(.g(16, .medium)).frame(height: 22)
                Text(note).font(.g(14)).foregroundStyle(C.grey).lineLimit(1).minimumScaleFactor(0.85).frame(height: 18)
            }
            .padding(.top, 164).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name) \(v ?? "not available"), \(note)").accessibilityAddTraits(.isButton)
    }

    // MARK: What it means

    private var headline: some View {
        let w = words
        return Button { Haptic.tick(); w.2() } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(w.0).font(.g(28, .medium)).tracking(-0.7)
                Text(w.1).font(.g(17)).foregroundStyle(C.sub)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(Press()).padding(.top, 22)
    }
    private var words: (String, String, () -> Void) {
        guard let r = d.recovery else {
            if store.oldest == 0, d.isEmpty {
                return ("Connect your strap.", "Your scores start with the first night it records.", { path.append(.strap) })
            }
            if store.nightsLearned < 4 {
                return ("Learning your normal.", "\(store.nightsLearned) of 4 nights so far. Recovery starts after the fourth.", { sheet = .first(store.nightsLearned) })
            }
            return d.offset == 0
                ? ("Last night isn’t in yet.", "It appears once your strap has synced.", { path.append(.strap) })
                : ("No recovery that day.", d.sleepMin == nil ? "The strap recorded no sleep that night." : "The night had too few readings to score.", {})
        }
        let open = { path.append(.recovery(d.offset)) }
        if d.offset == 0, r < 34, let t = target, let s = strain, s > Double(t.upperBound) {
            return ("That’s enough for today.", "Strain is at \(Int(s.rounded())), and under \(t.upperBound) suits you today.", open)
        }
        if d.offset == 0, r >= 34, let t = target, let s = strain, s >= Double(t.lowerBound) {
            return ("Target reached. Wind down.", "Strain is at \(Int(s.rounded())), and \(t.lowerBound) to \(t.upperBound) suits today.", open)
        }
        let head = d.offset > 0 ? Say.state(r) : r >= 67 ? "Recovered. Go hard today." : r >= 34 ? "Steady. Keep it moderate." : "Run down. Take it easy."
        return (head, reason, open)
    }
    /// The reading that moved the score the most.
    private var reason: String {
        guard let t = d.terms.max(by: { abs($0.adds) < abs($1.adds) }) else { return "Tap to see what moved it." }
        if abs(t.adds) < 0.08 { return "Everything was close to your normal." }
        let up = t.adds > 0
        if t.name == "Sleep score" { return up ? "A good night’s sleep lifted it." : "Sleep held it back. The night scored \(Int((d.sleepScore ?? 0).rounded()))." }
        return "\(t.name) \(up ? "lifted it" : "held it back"): \(t.detail)."
    }

    // MARK: Today only

    @ViewBuilder private var plan: some View {
        let bed = store.bedtime
        if target != nil || bed != nil {
            Section2("Today’s plan")
            if let t = target, let r = d.recovery {
                let done = r >= 34 && (strain ?? 0) >= Double(t.lowerBound)
                Row(title: done ? "You’ve done enough" : r >= 67 ? "Train hard" : r >= 34 ? "Train moderately" : "Keep it light",
                    sub: done ? "Anything more is up to you" : r < 34 ? "Stay under a strain of \(t.upperBound)" : "A strain of \(t.lowerBound) to \(t.upperBound) suits today", first: true,
                    action: done && model.activeWorkout == nil ? nil : { session.start(model) }) {
                    if !done || model.activeWorkout != nil { Text(model.activeWorkout == nil ? "Start" : "Open").font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 36).background(C.card, in: Capsule()) }
                }
            }
            if let b = bed, let w = store.wake {
                Row("Be in bed by \(Fmt.clock(minutes: b))", "For \(Fmt.span(Double(w - b - 10))) before \(store.wakeIsAlarm ? "your alarm" : "you usually get up"), at \(Fmt.clock(minutes: w))", first: target == nil) { path.append(.alarm) }
            }
        }
    }
}

/// Recovery, sleep, strain: three tanks of 96 dots.
struct Tanks: View {
    let recovery: Int?, sleep: Double?, strain: Double?, aim: Int?
    private struct Key: Hashable { let a: Int?, b: Int?, c: Int?, d: Int? }
    var body: some View {
        Dots(Key(a: recovery, b: sleep.map { Int($0 * 96) }, c: strain.map { Int($0) }, d: aim)) { s in
            let g: CGFloat = 20, bw = (s.width - 2 * g) / 3, sx = bw / 8, sy = s.height / 12
            let v: [(Double, RGB)] = [(Double(recovery ?? 0) / 100, RGB.recovery(recovery ?? 0)), (min(1, sleep ?? 0), .blue), ((strain ?? 0) / 100, .amber)]
            return (0..<288).map { i in
                let b = i / 96, j = i % 96, on = j < Int((v[b].0 * 96).rounded())
                let room = b == 2 && !on && j < Int((Double(aim ?? 0) * 0.96).rounded())
                return Dot(x: CGFloat(b) * (bw + g) + (CGFloat(j % 8) + 0.5) * sx, y: s.height - (CGFloat(j / 8) + 0.5) * sy,
                           r: on ? min(sx, sy) * 0.39 : room ? 2.3 : 1.3, c: on ? v[b].1 : room ? .aim : .dim,
                           delay: Double(j / 8) * 0.026 + Double(b) * 0.06)
            }
        }
    }
}

private struct RightNow: View {
    let d: Day
    let openBody: () -> Void, openStress: () -> Void
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Section2("Right now")
        HStack(alignment: .top, spacing: 0) {
            let bpm = live.connected ? model.bpm ?? live.heartRate : nil
            item(bpm.map(String.init), "Heart rate", beat: bpm)
            Button { Haptic.tick(); openStress() } label: { item(store.details[d.key]?.stress.map { $0 < 1 ? "Low" : $0 < 2 ? "Medium" : "High" }, "Stress") }.buttonStyle(Press())
            Button { Haptic.tick(); openBody() } label: { item(body_, "Body") }.buttonStyle(Press())
        }
        .padding(.top, 8).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private var body_: String? {
        store.latest(.hrv).map { $0.day.offset < 2 } ?? false && store.normal(.hrv) != nil ? (store.unusualNow().isEmpty ? "Normal" : "Unusual") : nil
    }
    private func item(_ v: String?, _ n: String, beat: Int?? = .none) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                Text(tight: v ?? "–", -0.6).font(.g(26, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                if let beat { Beat(bpm: beat, size: 24) }
            }
            Text(n).font(.g(15)).foregroundStyle(C.grey)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

/// The day's steps. A full line of dots is as many as on a usual day.
private struct StepsRow: View {
    let d: Day, open: () -> Void
    @EnvironmentObject private var store: DayStore
    var body: some View {
        let v = store.value(.steps, d), usual = store.normal(.steps).map { max(100, ($0.middle / 100).rounded() * 100) }, part = usual.map { (v ?? 0) / max(1, $0) } ?? 0
        // Today: where you usually are at this time, as Apple Health shows it. Rounded, so it doesn't twitch.
        let byNow = d.offset == 0 && !store.usesPhone(d) ? store.stepsByNow.map { Double(Int((Double($0) / 50).rounded()) * 50) } : nil
        let mark = usual.flatMap { u in byNow.map { min(39, Int($0 / max(1, u) * 40)) } }
        Button { Haptic.tick(); open() } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(tight: v.map(Signal.steps.text) ?? "–", -0.6).font(.g(26, .medium)).monospacedDigit().contentTransition(.numericText())
                    Text("steps").font(.g(17)).foregroundStyle(C.grey)
                    Spacer(minLength: 8)
                    if let byNow { Text("usually \(Signal.steps.text(byNow)) by now").font(.g(15)).monospacedDigit().foregroundStyle(C.grey) }
                    else if let usual { Text("usually \(Signal.steps.text(usual))").font(.g(15)).monospacedDigit().foregroundStyle(C.grey) }
                }
                if usual != nil {
                    Dots(Int(part * 40)) { s in (0..<40).map { i in let on = Double(i) < part * 40; return Dot(x: (CGFloat(i) + 0.5) * s.width / 40, y: s.height / 2, r: on ? 3.4 : i == mark ? 2.6 : 1.4, c: on ? .white : i == mark ? .slate : .mid, delay: Double(i) * 0.01) } }
                        .frame(height: 12).padding(.top, 10)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).padding(.top, 30).dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(v.map(Signal.steps.text) ?? "No") steps\(byNow.map { ", usually \(Signal.steps.text($0)) by now" } ?? usual.map { ", usually \(Signal.steps.text($0))" } ?? "")").accessibilityAddTraits(.isButton)
    }
}

/// Heart rate in columns: bright up to the average, faint up to the highest reading.
private struct DayChart: View {
    let d: Day
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @State private var open: Marked?
    @State private var at: Int?
    @State private var zoom = Zoom.day
    @State private var from = 0                  // where the zoomed-in part starts
    @State private var near: HeartWindow?
    @State private var touched: Int?             // the time last looked at, so zooming in goes there
    private static let axis: CGFloat = 34

    private var marks: [Date] { model.moments.filter { $0.timeIntervalSince1970 >= Double(x.from) && $0.timeIntervalSince1970 < Double(x.from + 86_400) && x.from > 0 }.sorted() }
    private var x: DayDetail { store.details[d.key] ?? DayDetail() }
    private var w: HeartWindow { zoom == .day ? x.heart : near ?? x.heart }

    /// Names above the workouts. Those too close for two names share one.
    private func labels(_ h: HeartWindow) -> [(at: Double, text: String)] {
        var groups: [[(at: Double, name: String)]] = []
        for w in x.workouts where w.endTs > h.from && w.startTs < h.to {
            let a = max(w.startTs, h.from), b = min(w.endTs, h.to)
            let w = (at: (Double(a + b) / 2 - Double(h.from)) / Double(h.zoom.step), name: Say.sport(w.sport))
            if let l = groups.last?.last, w.at - l.at < 5 { groups[groups.count - 1].append(w) } else { groups.append([w]) }
        }
        return groups.map { g in (g.map(\.at).reduce(0, +) / Double(g.count), g.count == 1 ? g[0].name : "\(g.count) workouts") }
    }
    /// What the bottom and the top of the chart stand for. A full day always starts at 40, so days compare.
    private func scale(_ h: HeartWindow) -> (low: Double, high: Double) {
        guard let l = h.low, let t = h.high else { return (40, 150) }
        if h.zoom == .day { return (40, max(150, (Double(t) / 10).rounded(.up) * 10)) }
        let low = ((Double(l) - 3) / 10).rounded(.down) * 10
        return (low, max(low + 30, (Double(t) / 10).rounded(.up) * 10))
    }
    private func level(_ bpm: Int, _ s: (low: Double, high: Double)) -> Int {
        bpm == 0 ? 0 : min(12, max(1, Int(((Double(bpm) - s.low) / (s.high - s.low) * 12).rounded())))
    }

    // MARK: Moving around

    private var first: Int { x.from }
    private func last(_ z: Zoom) -> Int {
        let end = d.offset == 0 ? Int(Date().timeIntervalSince1970) : x.from + 86_400 - 1
        return max(first, (end / z.step + 1) * z.step - z.length)
    }
    private func go(_ z: Zoom) {
        guard z != zoom else { return }
        Haptic.tick(); at = nil
        if z != .day {
            let end = zoom != .day && from >= last(zoom)
            let middle = touched ?? (end || (zoom == .day && d.offset == 0) ? last(z) + z.length / 2 : zoom == .day ? x.heart.peak ?? first : from + zoom.length / 2)
            from = min(last(z), max(first, (middle - z.length / 2 + z.step / 2) / z.step * z.step))
        } else { touched = nil }
        zoom = z
    }
    private var title: String {
        if zoom == .day { return d.offset == 0 ? "Last 24 hours" : "That day" }
        if d.offset == 0, from >= last(zoom) { return ["", "Last 6 hours", "Last hour", "Last 10 minutes"][zoom.rawValue] }
        return "\(Fmt.clock(from)) to \(Fmt.clock(from + zoom.length))"
    }
    private func move(_ by: Int) { Haptic.tick(); at = nil; touched = nil; from = min(last(zoom), max(first, from + by * zoom.length)) }
    private func arrow(_ by: Int, _ l: String) -> some View {
        let ok = by < 0 ? from > first : from < last(zoom)
        return Button { move(by) } label: { Chevron(flip: by > 0).frame(width: 40, height: 44) }
            .buttonStyle(Press()).foregroundStyle(ok ? .white : Color(hex: 0x3B4150)).disabled(!ok).accessibilityLabel(l)
    }

    private func dots(_ w: HeartWindow, _ s: CGSize) -> [Dot] {
        let sc = scale(w), cw = s.width / CGFloat(w.zoom.columns), rh = s.height / 12, full: CGFloat = w.zoom.columns > 24 ? 3.7 : 4.3
        var out: [Dot] = []
        for (c, h) in w.columns.enumerated() {
            let on = level(h.bpm, sc), top = level(h.top, sc)
            let col: RGB = h.kind == .workout ? .amber : h.kind == .deep ? .deep : h.kind == .sleep ? .blue : .white
            for j in 0..<12 {
                let r: CGFloat = j < on ? full : j < top ? 2.6 : j == 0 && h.bpm == 0 ? 1.4 : 0
                out.append(Dot(x: (CGFloat(c) + 0.5) * cw, y: s.height - (CGFloat(j) + 0.5) * rh, r: r,
                               c: j < on ? col : j < top ? col.faded : .dim, delay: Double(c) * 0.011 + Double(j) * 0.008))
            }
        }
        return out
    }

    var body: some View {
        let x = x, w = w, n = w.zoom.columns, sc = scale(w)
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            Button { go(Zoom(rawValue: zoom.rawValue + 1) ?? .day) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Section2(title).fixedSize().monospacedDigit().contentTransition(.numericText())
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(C.grey)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Press()).accessibilityIdentifier("dayZoom").accessibilityHint("Changes the time frame")
            Spacer(minLength: 0)
            HStack(spacing: 0) { arrow(-1, "Earlier"); arrow(1, "Later") }
                .padding(.vertical, -12).padding(.trailing, -12).opacity(zoom == .day ? 0 : 1).disabled(zoom == .day).accessibilityHidden(zoom == .day)
        }
        Text(read(x, w)).accessibilityIdentifier("dayRead").font(.g(17)).monospacedDigit().foregroundStyle(C.sub)
            .lineLimit(1).minimumScaleFactor(0.75).frame(height: 24, alignment: .leading)
        if store.details[d.key] == nil || x.heart.low != nil {
        GeometryReader { g in
            let width = g.size.width - Self.axis
            Dots(w.columns.map { "\($0.bpm)/\($0.top)\($0.kind)" } + ["\(sc.low)-\(sc.high)"]) { dots(w, $0) }
            .frame(width: width)
            if let at {
                Rectangle().fill(C.faint).frame(width: 1, height: g.size.height + 8).position(x: (CGFloat(at) + 0.5) * width / CGFloat(n), y: g.size.height / 2 - 4)
            }
            ForEach([0.0, 0.5, 1.0], id: \.self) { f in
                Text("\(Int((sc.low + (sc.high - sc.low) * f).rounded()))").font(.g(13)).monospacedDigit().foregroundStyle(C.grey).fixedSize()
                    .frame(width: Self.axis, alignment: .trailing).position(x: g.size.width - Self.axis / 2, y: g.size.height * (1 - f) + (f == 0 ? -6 : f == 1 ? 6 : 0))
            }
            ForEach(Array(labels(w).enumerated()), id: \.offset) { _, l in
                let col = min(n - 1, max(0, Int(l.at))), top = w.columns[max(0, col - 1)...min(n - 1, col + 1)].map { level($0.top, sc) }.max() ?? 1
                Text(l.text).font(.g(13, .semi)).foregroundStyle(C.amber).fixedSize()
                    .position(x: min(0.9, max(0.1, l.at / Double(n))) * width, y: CGFloat(12 - top) * g.size.height / 12 - 12)
            }
            ForEach(marks, id: \.self) { m in
                let p = (m.timeIntervalSince1970 - Double(w.from)) / Double(w.zoom.length)
                if p >= 0, p < 1 { Circle().stroke(.white, lineWidth: 1.6).frame(width: 7, height: 7).position(x: p * width, y: g.size.height + 5) }
            }
            Scrub { f in
                let v = f.map { min(n - 1, max(0, Int($0 * CGFloat(n)))) }
                if let v { touched = w.from + v * w.zoom.step + w.zoom.step / 2 }
                if v != at { if v != nil { Haptic.tick() }; at = v }
            }
            .frame(width: width)
        }
        .frame(height: 140).padding(.top, 24).accessibilityIdentifier("dayChart").dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("Heart rate. \(String(read(x, w).characters))")
        GeometryReader { g in
            ForEach(Array(stride(from: 0, to: n, by: w.zoom.tick)), id: \.self) { c in
                Text(w.from == 0 ? "" : Fmt.clock(w.from + c * w.zoom.step)).font(.g(13)).monospacedDigit().foregroundStyle(C.grey).offset(x: CGFloat(c) / CGFloat(n) * (g.size.width - Self.axis))
            }
        }
        .frame(height: 18).padding(.top, 12).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
        }

        VStack(spacing: 0) {
            ForEach(Array(x.workouts.enumerated()), id: \.offset) { i, w in
                Row(Say.sport(w.sport), "\(when(w.startTs))\(Fmt.clock(w.startTs)) to \(Fmt.clock(w.endTs))",
                    value: w.strain.map { String(Int($0.rounded())) } ?? "", dot: C.amber) { path.append(.workout(Workout(row: w))) }
            }
            ForEach(marks, id: \.self) { m in MomentRow(at: m) { open = Marked(at: m) } }
            if x.workouts.isEmpty { Row("No workout", d.offset == 0 ? "In the last 24 hours" : "", dot: C.faint) }
            if let m = d.sleepMin, let n = d.night {
                Row("Slept \(Fmt.hours(m))", "\(Fmt.clock(n.start)) to \(Fmt.clock(n.end))", dot: C.blue) { path.append(.sleep(d.offset)) }
                ForEach(d.naps, id: \.start) { n in
                    Row("Also slept \(n.asleepMin < 59.5 ? Fmt.span(n.asleepMin) : Fmt.hours(n.asleepMin))", "\(Fmt.clock(n.start)) to \(Fmt.clock(n.end))", dot: C.blue) { path.append(.sleep(d.offset)) }
                }
            }
        }
        .padding(.top, 14)
        .sheet(item: $open) { m in Sheet { MomentSheet(mark: m) } }
        .onChange(of: d.key) { at = nil; touched = nil; zoom = .day; near = nil }
        #if DEBUG
        .task {
            guard let z = Debug.zoom else { return }
            try? await Task.sleep(for: .seconds(3))
            if z.1 > 0 { touched = x.from + z.1 * 3600 + 1800 }
            go(z.0); if z.2 { try? await Task.sleep(for: .seconds(3)); at = 18 }
        }
        #endif
        .task(id: "\(d.key) \(zoom) \(from) \(store.version)") {
            guard zoom != .day else { return }
            let h = await store.heart(d, zoom, from: from, workouts: x.workouts)
            if !Task.isCancelled { near = h }
        }
    }
    private func when(_ ts: Int) -> String {
        d.offset == 0 && !Calendar.current.isDateInToday(Date(timeIntervalSince1970: TimeInterval(ts))) ? "Yesterday, " : ""
    }
    private func read(_ x: DayDetail, _ w: HeartWindow) -> AttributedString {
        let step = w.zoom.step
        if let at, w.columns.indices.contains(at), w.columns[at].bpm > 0 {
            let h = w.columns[at], t = w.from + at * step
            var a = AttributedString(step < 60 ? Fmt.string(Date(timeIntervalSince1970: TimeInterval(t)), "HH:mm:ss") : Fmt.clock(t))
            a.foregroundColor = .white; a.font = .g(17, .medium)
            let k = h.kind == .workout ? Say.sport(x.workouts.first { $0.endTs > t && $0.startTs < t + step }?.sport ?? "") :
                h.kind == .deep ? "Deep sleep" : h.kind == .sleep ? "Asleep" : "Awake"
            return a + AttributedString("  \(k)  \(h.bpm) bpm\(h.top > h.bpm ? ", up to \(h.top)" : "")")
        }
        if let l = w.low, let h = w.high { return AttributedString("\(l) to \(h) bpm\(w.peak.map { ", highest at \(Fmt.clock($0))" } ?? "")") }
        return AttributedString(store.details[d.key] == nil ? " " : "No heart rate recorded")
    }
}
