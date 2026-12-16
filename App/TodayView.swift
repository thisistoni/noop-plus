import SwiftUI
import WhoopStore

enum Route: Hashable { case history, day(Int), recovery(Int), sleep(Int), settings, strap, connect, profile, bring, workouts, workout(Workout), signal(Signal), ai, server, health, journal }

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
        .task(id: [offset, store.version]) { if store.day(offset).map({ store.details[$0.key] == nil }) ?? false { await store.loadDetail(offset) } }
        .formulaSheet($sheet)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Debug.film)) { n in
            if !fromHistory, let o = n.object as? Int { withAnimation(.snappy(duration: 0.35)) { offset = o } }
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
            Row("Bring your history", "From a Noop backup, WHOOP, Apple Health and others") { path.append(.settings) }.padding(.top, 24)
        }
        if d.offset == 0 { plan; RightNow(d: d, openBody: openBody) }
        DayChart(d: d, path: $path)
        if d.offset == 0, store.oldest > 0 { JournalChips(d: d) { path.append(.journal) } }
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
        let bed = store.usualWake.map { $0 - Int(DayStore.need) - 10 }
        if target != nil || bed != nil {
            Section2("Today’s plan")
            if let t = target, let r = d.recovery {
                Row(title: r >= 67 ? "Train hard" : r >= 34 ? "Train moderately" : "Keep it light",
                    sub: r < 34 ? "Stay under a strain of \(t.upperBound)" : "A strain of \(t.lowerBound) to \(t.upperBound) suits today", first: true,
                    action: { session.start(model) }) {
                    Text(model.activeWorkout == nil ? "Start" : "Open").font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 36).background(C.card, in: Capsule())
                }
            }
            if let b = bed, let w = store.usualWake {
                Row("Be in bed by \(Fmt.clock(minutes: b))", "For 8 hours before you usually get up, at \(Fmt.clock(minutes: w))", first: target == nil)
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
    let openBody: () -> Void
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Section2("Right now")
        HStack(alignment: .top, spacing: 0) {
            item(live.connected ? (model.bpm ?? live.heartRate).map(String.init) : nil, "Heart rate")
            item(store.details[d.key]?.stress.map { $0 < 1 ? "Low" : $0 < 2 ? "Medium" : "High" }, "Stress")
            Button { Haptic.tick(); openBody() } label: { item(body_, "Body") }.buttonStyle(Press())
        }
        .padding(.top, 8).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private var body_: String? {
        store.latest(.hrv).map { $0.day.offset < 2 } ?? false && store.normal(.hrv) != nil ? (store.unusualNow().isEmpty ? "Normal" : "Unusual") : nil
    }
    private func item(_ v: String?, _ n: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tight: v ?? "–", -0.6).font(.g(26, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
            Text(n).font(.g(15)).foregroundStyle(C.grey)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

/// One column per clock hour, as tall as the heart rate.
private struct DayChart: View {
    let d: Day
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @State private var at: Int?

    /// Names above the workouts. Those too close for two names share one.
    private func labels(_ x: DayDetail) -> [(at: Double, text: String)] {
        var groups: [[(at: Double, name: String)]] = []
        for w in x.workouts {
            let w = (at: (Double(w.startTs + w.endTs) / 2 - Double(x.from)) / 3600, name: Say.sport(w.sport))
            if let l = groups.last?.last, w.at - l.at < 5 { groups[groups.count - 1].append(w) } else { groups.append([w]) }
        }
        return groups.map { g in (g.map(\.at).reduce(0, +) / Double(g.count), g.count == 1 ? g[0].name : "\(g.count) workouts") }
    }
    private func level(_ bpm: Int) -> Int { bpm == 0 ? 0 : min(12, max(1, Int((Double(bpm - 41) / 8.5).rounded()))) }

    var body: some View {
        let x = store.details[d.key] ?? DayDetail()
        Section2(d.offset == 0 ? "Last 24 hours" : "That day")
        Text(read(x)).accessibilityIdentifier("dayRead").font(.g(17)).monospacedDigit().foregroundStyle(C.sub).frame(minHeight: 24, alignment: .leading)
        if store.details[d.key] == nil || x.low != nil {
        GeometryReader { g in
            Dots(x.hours.map { "\($0.bpm)\($0.kind)" }) { s in
                x.hours.enumerated().flatMap { c, h in
                    (0..<12).map { j in
                        let on = j < level(h.bpm)
                        let col: RGB = h.kind == .workout ? .amber : h.kind == .deep ? .deep : h.kind == .sleep ? .blue : .white
                        return Dot(x: (CGFloat(c) + 0.5) * s.width / 24, y: s.height - (CGFloat(j) + 0.5) * s.height / 12,
                                   r: on ? 4.3 : j == 0 && h.bpm == 0 ? 1.4 : 0, c: on ? col : .dim, delay: Double(c) * 0.011 + Double(j) * 0.008)
                    }
                }
            }
            if let at {
                Rectangle().fill(C.faint).frame(width: 1, height: g.size.height + 8).position(x: (CGFloat(at) + 0.5) * g.size.width / 24, y: g.size.height / 2 - 4)
            }
            ForEach(Array(labels(x).enumerated()), id: \.offset) { _, l in
                let col = min(23, max(0, Int(l.at))), top = x.hours[max(0, col - 1)...min(23, col + 1)].filter { $0.kind == .workout }.map { level($0.bpm) }.max() ?? 1
                Text(l.text).font(.g(13, .semi)).foregroundStyle(C.amber).fixedSize()
                    .position(x: min(0.9, max(0.1, l.at / 24)) * g.size.width, y: CGFloat(12 - top) * g.size.height / 12 - 12)
            }
            Scrub { f in
                let n = f.map { min(23, max(0, Int($0 * 24))) }
                if n != at { if n != nil { Haptic.tick() }; at = n }
            }
        }
        .frame(height: 140).padding(.top, 24).accessibilityIdentifier("dayChart").dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("Heart rate through the day. \(read(x))")
        GeometryReader { g in
            ForEach([0, 4, 8, 12, 16, 20], id: \.self) { h in
                Text(x.from == 0 ? "" : Fmt.clock(x.from + h * 3600)).font(.g(13)).foregroundStyle(C.grey).offset(x: CGFloat(h) / 24 * g.size.width)
            }
        }
        .frame(height: 18).padding(.top, 12).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
        }

        VStack(spacing: 0) {
            ForEach(Array(x.workouts.enumerated()), id: \.offset) { i, w in
                Row(Say.sport(w.sport), "\(when(w.startTs))\(Fmt.clock(w.startTs)) to \(Fmt.clock(w.endTs))",
                    value: w.strain.map { String(Int($0.rounded())) } ?? "", dot: C.amber) { path.append(.workout(Workout(row: w))) }
            }
            if x.workouts.isEmpty { Row("No workout", d.offset == 0 ? "In the last 24 hours" : "", dot: C.faint) }
            if let m = d.sleepMin, let n = d.night {
                Row("Slept \(Fmt.hours(m))", "\(Fmt.clock(n.start)) to \(Fmt.clock(n.end))", dot: C.blue) { path.append(.sleep(d.offset)) }
                ForEach(d.naps, id: \.start) { n in
                    Row("Also slept \(n.asleepMin < 59.5 ? Fmt.span(n.asleepMin) : Fmt.hours(n.asleepMin))", "\(Fmt.clock(n.start)) to \(Fmt.clock(n.end))", dot: C.blue) { path.append(.sleep(d.offset)) }
                }
            }
        }
        .padding(.top, 14)
        .onChange(of: d.key) { at = nil }
    }
    private func when(_ ts: Int) -> String {
        d.offset == 0 && !Calendar.current.isDateInToday(Date(timeIntervalSince1970: TimeInterval(ts))) ? "Yesterday, " : ""
    }
    private func read(_ x: DayDetail) -> AttributedString {
        if let at, x.hours[at].bpm > 0 {
            let h = x.hours[at]
            var a = AttributedString(Fmt.clock(x.from + at * 3600)); a.foregroundColor = .white; a.font = .g(17, .medium)
            let k = h.kind == .workout ? Say.sport(x.workouts.first { $0.endTs > x.from + at * 3600 && $0.startTs < x.from + (at + 1) * 3600 }?.sport ?? "") :
                h.kind == .deep ? "Mostly deep sleep" : h.kind == .sleep ? "Asleep" : "Awake"
            return a + AttributedString("  \(k)  \(h.bpm) bpm")
        }
        if let l = x.low, let h = x.high { return AttributedString("Heart rate \(l) to \(h) bpm") }
        return AttributedString(store.details[d.key] == nil ? " " : "No heart rate recorded")
    }
}
