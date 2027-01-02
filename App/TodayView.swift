import StrandAnalytics
import SwiftUI
import WhoopStore

enum Route: Hashable { case history, day(Int), recovery(Int), sleep(Int), strain(Int), settings, strap, connect, profile, bring, workouts, workoutsWeek(Int), workout(Workout), signal(Signal), logged(String), ai, server, health, journal, week(Int), moments, alerts, share, load, fitness, ecg, ecgOne(Ecg), breathe, stress, habits, answers, chats, alarm, workoutSettings, debt, month(Int), cycle, ask }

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
    @State private var poster: Poster?
    @ObservedObject private var door = Door.shared

    init(offset: Int, fromHistory: Bool = false, path: Binding<[Route]>, openSleep: @escaping () -> Void = {}, openBody: @escaping () -> Void = {}) {
        self.openSleep = openSleep; self.openBody = openBody
        _offset = State(initialValue: offset); self.fromHistory = fromHistory; _path = path
    }

    var body: some View {
        Page(onScroll: { y in
            let s = y > 250
            if s != small { withAnimation(.easeOut(duration: 0.2)) { small = s } }
        }) { header } content: {
            if store.loaded, let d = store.day(offset) { DayContent(d: d, path: $path, sheet: $sheet, openSleep: openSleep, openBody: openBody).transition(.opacity) }      // no "Connect your strap" while the history is still being read
        }
        .onChange(of: door.log, initial: true) { if !fromHistory, door.log != nil, offset != 0 { withAnimation(.snappy(duration: 0.35)) { offset = 0 } } }
        .task(id: [offset, store.version]) { if store.day(offset).map({ store.details[$0.key] == nil }) ?? false { await store.loadDetail(offset, join: true) } }
        .formulaSheet($sheet).posterSheet($poster)
        #if DEBUG
        .task { if Debug.arg("--poster-sheet") == "rings" { try? await Task.sleep(for: .seconds(3)); poster = store.day(offset).flatMap { Poster.day($0, store) } } }
        .onReceive(NotificationCenter.default.publisher(for: Debug.film)) { n in
            if !fromHistory, let o = n.object as? Int, o >= 0 { withAnimation(.snappy(duration: 0.35)) { offset = o } }
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: 0) {
            if fromHistory { BackButton("History") } else {
                Button { Haptic.tick(); path.append(.history) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar").font(.system(size: 18, weight: .medium))
                        Text(store.day(offset)?.short ?? "Today").font(.g(17, .semi)).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.8)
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
                    share
                    if !fromHistory { StrapBadge { path.append(.strap) } }
                }
                .opacity(small ? 0 : 1).allowsHitTesting(!small).accessibilityHidden(small)
                if let d = store.day(offset) {
                    MiniScores(d: d).opacity(small ? 1 : 0).allowsHitTesting(small).accessibilityHidden(!small)
                }
            }
            if !fromHistory {
                Button { Haptic.tick(); path.append(.settings) } label: {
                    Image(systemName: "gearshape").font(.system(size: 20, weight: .medium)).frame(width: 36, height: 44, alignment: .trailing)
                }
                .buttonStyle(Press()).accessibilityLabel("Settings")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var share: some View {
        let p = store.day(offset).flatMap { Poster.day($0, store) }
        return Button { Haptic.tick(); poster = p } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .medium)).frame(width: 36, height: 44).offset(y: -1) }
            .buttonStyle(Press()).foregroundStyle(p == nil ? Color(hex: 0x3B4049) : .white).disabled(p == nil).accessibilityLabel("Share as a picture")
    }

    private func step(_ by: Int, _ label: String, flip: Bool) -> some View {
        let to = offset + by, ok = to >= (fromHistory ? 1 : 0) && to <= store.oldest
        return Button { Haptic.tick(); withAnimation(.snappy(duration: 0.35)) { offset = to } } label: {
            Chevron(flip: flip).frame(width: 36, height: 44)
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
            HStack(spacing: 14) {
                item(d.recovery, d.recovery.map(RGB.recovery) ?? .slate)
                item(d.sleepScore.map { Int($0.rounded()) }, .blue)
                item(store.strain(d).map { Int($0.rounded()) }, .amber)
            }
            .font(.g(17, .medium)).monospacedDigit().frame(height: 44)
        }
        .buttonStyle(Press()).fixedSize().accessibilityLabel("Back to the top")
    }
    /// The same rings, small enough for the header.
    private func item(_ v: Int?, _ c: RGB) -> some View {
        HStack(spacing: 6) {
            LightRing(p: Double(v ?? 0) / 100, lit: 1, col: c, has: v != nil).frame(width: 28, height: 28).frame(width: 20, height: 20)
                .animation(.snappy(duration: 0.5), value: v)
            Text(v.map(String.init) ?? "–").contentTransition(.numericText())
        }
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
            .frame(width: 64, height: 44, alignment: .trailing).foregroundStyle(live.isCharging ? C.ok : (pct ?? 100) < 15 ? C.runDownText : live.connected ? .white : C.grey)
        }
        .buttonStyle(Press())
        .accessibilityLabel(pct.map { "Strap battery \(Int($0.rounded())) percent\(live.isCharging ? ", charging" : $0 < 15 ? ", low" : "")" } ?? "Strap, not connected")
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
    @ObservedObject private var insights = Insights.shared

    private var strain: Double? { store.strain(d) }
    private var target: ClosedRange<Int>? { store.target(d)?.range }

    var body: some View {
        scores
        headline
            .background { if d.offset == 0 { InsightWatch(recovery: d.recovery) } }
        if store.oldest == 0, d.isEmpty {
            Row("Bring your history", "From a Noop backup, WHOOP, Apple Health and others", opens: true) { path.append(.bring) }.padding(.top, 24)
        }
        if d.offset == 0 { TodayCard(path: $path, openBody: openBody); plan; RightNow(d: d) { path.append(.stress) } }
        if d.offset < 31, store.oldest > 0 { LogChips(d: d, path: $path) }
        YourDay(d: d, path: $path)
        if store.latest(.steps) != nil { StepsRow(d: d) { path.append(.signal(.steps)) } }
        DayChart(d: d, path: $path)
    }

    // MARK: The three scores

    private var scores: some View {
        let learning = d.recovery == nil && store.nightsLearned < 4 && !(store.oldest == 0 && d.isEmpty) ? store.nightsLearned : nil
        return HStack(alignment: .top, spacing: 20) {
            tile(d.recovery, d.recovery.map(RGB.recovery) ?? .slate, "Recovery", recoveryNote, learning: learning, order: 0) {
                if d.recovery != nil { path.append(.recovery(d.offset)) } else { sheet = .first(store.nightsLearned) }
            }
            tile(d.sleepScore.map { Int($0.rounded()) }, .blue, "Sleep", d.sleepMin.map { Fmt.hours($0) + " asleep" } ?? store.noScore(.sleep, d).few ?? (d.offset == 0 ? "no night yet" : "no night"), order: 1) {
                if d.sleepMin != nil || d.offset > 0 { path.append(.sleep(d.offset)) } else { openSleep() }
            }
            tile(strain.map { Int($0.rounded()) }, .amber, "Strain", strainNote, aim: d.offset == 0 && d.recovery != nil ? target : nil, order: 2) {
                path.append(.strain(d.offset))
            }
        }
        .padding(.top, 12).dynamicTypeSize(...DynamicTypeSize.large)
        .task(id: "\(d.key) \(store.version)") { await store.lookWhy(d) }
    }
    private var recoveryNote: String {
        if d.recovery != nil { return store.average(d.offset).map { "average is \($0)" } ?? "learning you" }
        if store.nightsLearned < 4 { return "\(store.nightsLearned) of 4 nights" }
        return store.noScore(.recovery, d).few ?? (d.night != nil ? "no score" : d.offset == 0 ? "no night yet" : "no night")
    }
    private var strainNote: String {
        guard let s = strain else { let w = store.noScore(.strain, d); return w == .off ? "no heart rate" : w.few ?? "nothing yet" }
        if d.offset > 0 { return Say.load(s) }
        guard let t = target, let r = d.recovery else { return "so far today" }
        return r < 34 ? "stay under \(t.upperBound)" : "aim \(t.lowerBound) to \(t.upperBound)"
    }
    private func tile(_ v: Int?, _ col: RGB, _ name: String, _ note: String, aim: ClosedRange<Int>? = nil, learning: Int? = nil, order: Int, _ tap: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); tap() } label: {
            VStack(spacing: 0) {
                ScoreRing(value: v, col: col, aim: aim, learning: learning, order: order).frame(maxWidth: 104)
                Text(name).font(.g(16, .medium)).frame(height: 22).padding(.top, 10)
                Text(note).font(.g(14)).foregroundStyle(C.grey).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(height: 18)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel("\(name) \(v.map(String.init) ?? "not available"), \(note)").accessibilityAddTraits(.isButton)
    }

    // MARK: What it means

    private var headline: some View {
        let w = words
        return Button { Haptic.tick(); w.2() } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(w.0).font(.g(28, .medium)).tracking(-0.7)
                ScoreLine(text: w.1).font(.g(17)).foregroundStyle(C.sub)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        }
        .buttonStyle(Press()).padding(.top, 22)
    }
    private var words: (String, String, () -> Void) {
        guard let r = d.recovery else {
            if store.oldest == 0, d.isEmpty {
                return ("Connect your strap.", "Your scores start with the first night it records.", { path.append(.strap) })
            }
            if store.nightsLearned < 4 {
                return ("Learning your normal.", "\(store.nightsLearned) of 4 nights so far.", { sheet = .first(store.nightsLearned) })
            }
            let why = store.noScore(.recovery, d), known = why != .unknown && why != .syncing
            if d.offset == 0 { return known ? ("No recovery today.", why.line(.recovery, d), { path.append(.recovery(0)) }) : ("Last night isn’t in yet.", "It appears once your strap has synced.", { path.append(.strap) }) }
            return ("No recovery that day.", known ? why.line(.recovery, d) : d.sleepMin == nil ? "The strap recorded no sleep that night." : "No score for this day.", { path.append(.recovery(d.offset)) })
        }
        let open = { path.append(.recovery(d.offset)) }
        // The morning's words are about a day still to come; once its strain is done they've had their time.
        if let n = insights.today(d), n.late || !store.done(d), let head = n[.head], let why = n[.why] { return (head, why, open) }
        return (d.offset > 0 ? Say.state(r) : store.advice(d), reason, open)
    }
    /// The reading that moved the score the most.
    private var reason: String {
        guard let t = d.terms.max(by: { abs($0.adds) < abs($1.adds) }) else {
            guard let r = d.recovery, let a = store.average(d.offset) else { return "Tap to see more." }
            return r == a ? "Recovery is right at your average." : "Recovery is \(abs(r - a)) \(r < a ? "below" : "above") your average."
        }
        if abs(t.adds) < 0.08 { return "Everything was close to your normal." }
        let up = t.adds > 0
        if t.name == "Sleep score" { return up ? "A good night’s sleep lifted it." : "Sleep held it back. The night scored \(Int((d.sleepScore ?? 0).rounded()))." }
        return "\(t.name) \(up ? "lifted it" : "held it back"): \(t.detail)."
    }

    // MARK: Today only

    @ViewBuilder private var plan: some View {
        // Once the day's strain is done, the headline has said so.
        let done = target.map { t in Int((strain ?? 0).rounded()) >= (d.recovery ?? 0 < 34 ? t.upperBound : t.lowerBound) } ?? true
        let bed = store.bedtime, ill = store.isIll(d), train = !done
        if train || bed != nil || ill {
            Section2("Today’s plan")
            if ill {
                Row("Rest while you’re ill", "No strain target until you’re better. Tap Ill in your log to end it.", first: true)
            }
            if train, let t = target, let r = d.recovery {
                let v = Int((strain ?? 0).rounded())
                Row(r < 34 ? "Keep it light" : v < 5 ? "Get to a strain of \(t.lowerBound)" : "\(t.lowerBound - v) more strain to your target",
                    r < 34 ? "Stay under a strain of \(t.upperBound)" : store.session(d) ?? "A strain of \(t.lowerBound) to \(t.upperBound) suits today", first: true, opens: true) { path.append(.strain(0)) }
            }
            if let b = bed, let w = store.wake {
                let day = Calendar.current.dateComponents([.hour, .minute], from: Date()), now = (day.hour ?? 0) * 60 + (day.minute ?? 0)
                if let left = BedPlan.left(now: now, bed: b, wake: w, slept: d.night.map { Date().timeIntervalSince1970 - Double($0.end) < 6 * 3600 } ?? false) {
                    Row("Bedtime was \(Fmt.clock(minutes: b))", "\(Fmt.span(Double(left))) left until \(Fmt.clock(minutes: w))", first: !train && !ill, opens: true) { path.append(.alarm) }
                } else {
                    Row("Be in bed by \(Fmt.clock(minutes: b))", "For \(Fmt.span(Double(((w - b - 10) % 1440 + 1440) % 1440))), up at \(Fmt.clock(minutes: w))", first: !train && !ill, opens: true) { path.append(.alarm) }
                }
            }
        }
    }
}

private struct RightNow: View {
    let d: Day
    let openStress: () -> Void
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Section2("Right now")
        HStack(alignment: .top, spacing: 0) {
            let bpm = live.connected ? model.bpm ?? live.heartRate : nil
            item(bpm.map(String.init), "Heart rate, bpm", beat: bpm)
            if let s = store.details[d.key]?.stress { Button { Haptic.tick(); openStress() } label: { item(s < 1 ? "Low" : s < 2 ? "Medium" : "High", "Stress", opens: true) }.buttonStyle(Press()) }
        }
        .padding(.top, 8).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private func item(_ v: String?, _ n: String, beat: Int?? = .none, opens: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                Text(tight: v ?? "–", -0.6).font(.g(26, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                if let beat { Beat(bpm: beat, size: 24) }
            }
            HStack(spacing: 6) { Text(n).font(.g(15)).foregroundStyle(C.grey); if opens { Chevron(flip: true, size: 10).foregroundStyle(C.faint) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

/// The day's steps as they added up from midnight, a line of light, over a quiet line of dots for a usual day.
/// Days the strap didn't count through (Apple Health, imported totals) keep a line of dots: full is a usual day.
private struct StepsRow: View {
    let d: Day, open: () -> Void
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @State private var at: Int?                  // the quarter hour under the finger
    @State private var drawn: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm
    private static let axis: CGFloat = 34, high: CGFloat = 84

    /// Everything in steps. x from 0 at midnight to 1 at the next one.
    private struct Plan {
        var line: [CGPoint] = []                 // the day so far, y in steps
        var usual: [Double]?                     // at every quarter hour
        var now: Double?                         // where today is now
        var days = 0
        var top = 1.0
        var usualThen: Double? { usual.map { u in StepsThroughDay.value(u, at: now ?? 1) } }
    }
    private func plan(_ v: Double?) -> Plan {
        var p = Plan()
        let per = max(model.profile.stepTicksPerStep, 0.5), x = store.stepsThrough[d.key]
        p.usual = x?.usual.map { $0.map { $0 / per } }; p.days = x?.days ?? 0
        if d.offset == 0, let det = store.details[d.key] {
            let c = Calendar.current, until = det.stepsUntil
            p.now = c.isDate(Date(timeIntervalSince1970: TimeInterval(until)), inSameDayAs: d.date) ? StepsThroughDay.fraction(until, calendar: c) : 1
            if let l = det.stepLine {
                p.line = l.ticks.enumerated().map { CGPoint(x: CGFloat($0) / 96, y: CGFloat(Double($1) / per)) }
                // It ends at now, on the number above it.
                let end = v ?? Double(l.total) / per
                if let q = p.line.last, CGFloat(p.now ?? 1) > q.x + 0.001 { p.line.append(CGPoint(x: CGFloat(p.now ?? 1), y: CGFloat(end))) } else if !p.line.isEmpty { p.line[p.line.count - 1].y = CGFloat(end) }
            }
        } else if let l = x?.line {
            p.line = l.ticks.enumerated().map { CGPoint(x: CGFloat($0) / 96, y: CGFloat(Double($1) / per)) }
        }
        p.top = max(100, p.line.map { Double($0.y) }.max() ?? 0, p.usual?.last ?? 0) * 1.08
        return p
    }
    private static func nice(_ v: Double) -> Double { v < 1_000 ? (v / 50).rounded() * 50 : (v / 100).rounded() * 100 }

    var body: some View {
        let v = store.value(.steps, d), chart = !store.usesPhone(d) && store.hasStepLine(d), p = plan(v)
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptic.tick(); open() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(tight: v.map(Signal.steps.text) ?? "–", -0.6).font(.g(26, .medium)).monospacedDigit().contentTransition(.numericText())
                    Text("steps").font(.g(17)).foregroundStyle(C.grey)
                    Spacer(minLength: 8)
                    Text(side(v, p, chart)).font(.g(15)).monospacedDigit().foregroundStyle(C.grey).lineLimit(1).minimumScaleFactor(0.8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            if chart { graph(p) } else { dots(v) }
        }
        .padding(.top, 30).dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore).accessibilityLabel(say(v, p, chart)).accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .task(id: "\(d.key) \(store.version)") { if !store.usesPhone(d) { await store.loadSteps(d) } }
        .onChange(of: d.key) { at = nil }
        #if DEBUG
        .task { if let q = Debug.arg("--steps-at").flatMap(Int.init) { try? await Task.sleep(for: .seconds(4)); at = q } }
        #endif
    }

    // MARK: Words

    /// Right of the number: the usual by now, or under the finger the time, the steps until then and the usual ones.
    private func side(_ v: Double?, _ p: Plan, _ chart: Bool) -> AttributedString {
        if let at, chart {
            let f = Double(at) / 96, t = Fmt.clock(minutes: at * 15)
            var a = AttributedString(t); a.foregroundColor = .white; a.font = .g(15, .medium)
            let mine = p.line.last.map { f <= Double($0.x) + 0.0001 } ?? false ? Curve(p.line).y(CGFloat(f)).map { Double($0) } : nil
            let usual = p.usual.map { StepsThroughDay.value($0, at: f) }
            var rest: [String] = []
            if let mine { rest.append(Signal.steps.text(Self.nice(mine))) }
            if let usual { rest.append("usually \(Signal.steps.text(Self.nice(usual)))") }
            return a + AttributedString("  " + rest.joined(separator: ", "))
        }
        if chart {
            if let u = p.usualThen { return AttributedString("usually \(Signal.steps.text(Self.nice(u)))\(d.offset == 0 && (p.now ?? 1) < 1 ? " by now" : "")") }
            if store.stepsThrough[d.key] != nil, !p.line.isEmpty {
                let n = max(1, 7 - p.days); return AttributedString("usual after \(n) more day\(n == 1 ? "" : "s")")
            }
            return AttributedString(" ")
        }
        return AttributedString(usualDay.map { "usually \(Signal.steps.text($0))" } ?? "")
    }
    private var usualDay: Double? { store.normal(.steps).map { max(100, ($0.middle / 100).rounded() * 100) } }

    private func say(_ v: Double?, _ p: Plan, _ chart: Bool) -> String {
        let n = v.map(Signal.steps.text) ?? "No", so = d.offset == 0 ? " so far" : ""
        guard chart, let u = p.usualThen else { return "\(n) steps\(so)\(usualDay.map { ", usually \(Signal.steps.text($0))" } ?? "")" }
        let usual = "Usually \(Signal.steps.text(Self.nice(u)))\(d.offset == 0 && (p.now ?? 1) < 1 ? " by now" : " in a day")"
        guard let v else { return "No steps\(so). \(usual)." }
        let diff = Self.nice(abs(v - u))
        let how = diff < 100 ? "about as many as usual" : "\(Signal.steps.text(diff)) \(v > u ? "more" : "fewer") than usual"
        return "\(n) steps\(so). \(usual), \(how)."
    }

    // MARK: Drawing

    private func graph(_ p: Plan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { g in
                let w = g.size.width - Self.axis, h = g.size.height
                let pt = { (x: Double, v: Double) in CGPoint(x: CGFloat(x) * w, y: h - CGFloat(v / p.top) * h) }
                let usual = p.usual.map { u in u.enumerated().map { pt(Double($0) / 96, $1) } }
                // Where both lie on each other (a morning with no steps yet) only the day's own line shows: the usual one's dots would bead it.
                if let usual {
                    let own = Curve(p.line.map { pt(Double($0.x), Double($0.y)) }).path
                    UsualLine(p: usual).trim(from: 0, to: drawn).stroke(RGB.mid.color(0.75), style: .init(lineWidth: 2, lineCap: .round, dash: [0.01, 5]))
                        .frame(width: w)
                        .mask { Rectangle().padding(-6).overlay { own.stroke(style: .init(lineWidth: 9, lineCap: .round, lineJoin: .round)).blendMode(.destinationOut) }.compositingGroup() }
                }
                if !p.line.isEmpty {
                    Glow(token: "\(d.key) \(p.line.count) \(Int(p.top))", at: p.line.map { CGPoint(x: $0.x, y: $0.y / CGFloat(p.top)) }, tint: Signal.steps.tint, big: true,
                         lane: (p.usual ?? []).enumerated().map { CGPoint(x: CGFloat($0) / 96, y: CGFloat($1 / p.top)) })
                        .frame(width: w)
                }
                if p.usual != nil {
                    if let u = p.usualThen, let n = p.now, n < 1 {
                        Circle().fill(RGB.slate.color).frame(width: 5.4, height: 5.4).position(pt(n, u)).opacity(drawn)
                    }
                    if let e = p.usual?.last, e > 0, (p.now ?? 1) < 1 {     // a past day says it above
                        Text(Signal.steps.text(Self.nice(e))).font(.g(13)).monospacedDigit().foregroundStyle(C.grey).fixedSize()
                            .frame(width: 80, alignment: .trailing).position(x: g.size.width - 40, y: pt(1, e).y - 13)
                            .opacity(drawn)
                    }
                }
                if let at {
                    let f = Double(at) / 96, x = CGFloat(f) * w
                    Rectangle().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 1, height: h + 16).position(x: x, y: h / 2)
                    if let u = p.usual { Circle().fill(RGB.slate.color).frame(width: 6, height: 6).position(pt(f, StepsThroughDay.value(u, at: f))) }
                    if let last = p.line.last, CGFloat(f) <= last.x + 0.0001, let y = Curve(p.line).y(CGFloat(f)) {
                        Circle().fill(.white).frame(width: 9, height: 9).shadow(color: Signal.steps.tint.color.opacity(0.8), radius: 4).position(pt(f, Double(y)))
                    }
                }
                Scrub(tap: { Haptic.tick(); open() }) { f in
                    let q = f.map { min(96, max(0, Int(($0 * 96).rounded()))) }
                    if q != at {
                        if let q, q / 4 != (at ?? -4) / 4 || at == nil { Haptic.tick() }
                        at = q
                    }
                }
                .frame(width: w)
            }
            .frame(height: Self.high).padding(.top, 14)
            GeometryReader { g in
                ForEach([0, 6, 12, 18], id: \.self) { hr in
                    Text(Fmt.clock(minutes: hr * 60)).font(.g(13)).monospacedDigit().foregroundStyle(C.grey).offset(x: CGFloat(hr) / 24 * (g.size.width - Self.axis))
                }
            }
            .frame(height: 18).padding(.top, 10).accessibilityHidden(true)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .onAppear(perform: draw)
        .onChange(of: d.key) { drawn = 0; draw() }
    }
    private func draw() {
        if calm { drawn = 1; return }
        withAnimation(.easeInOut(duration: 1.1)) { drawn = 1 }
    }

    private func dots(_ v: Double?) -> some View {
        let part = usualDay.map { (v ?? 0) / max(1, $0) } ?? 0, tint = Signal.steps.tint.base
        return Group {
            if usualDay != nil {
                Dots("\(Int(part * 40))") { s in (0..<40).map { i in let on = Double(i) < part * 40; return Dot(x: (CGFloat(i) + 0.5) * s.width / 40, y: s.height / 2, r: on ? 3.4 : 1.4, c: on ? tint : .mid, delay: Double(i) * 0.01) } }
                    .frame(height: 12).padding(.top, 10)
            }
        }
    }
}

/// A line through every point, for the usual day's dots.
private struct UsualLine: Shape {
    let p: [CGPoint]
    func path(in rect: CGRect) -> Path { Curve(p).path }
}

/// What happened on the day, in order: the night, workouts, naps and what was logged, and the way to add a workout.
private struct YourDay: View {
    let d: Day
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @State private var open: Marked?

    private enum Event {
        case workout(Workout), moment(Date), night(Night, Double), nap(Night)
        var start: Int { switch self { case .workout(let w): w.row.startTs; case .moment(let m): Int(m.timeIntervalSince1970); case .night(let n, _), .nap(let n): n.start } }
        var id: String {
            switch self {
            case .workout(let w): "w\(w.id)"
            case .moment(let m): "m\(m.timeIntervalSince1970)"
            case .night(let n, _): "s\(n.start)"
            case .nap(let n): "n\(n.start)"
            }
        }
    }
    /// From midnight on, and until now on a day that isn't over. The night and naps belong to the day they ended on.
    private var events: [Event] {
        let a = Calendar.current.startOfDay(for: d.date), b = d.offset == 0 ? Date() : Calendar.current.date(byAdding: .day, value: 1, to: a) ?? a
        var e: [Event] = store.workouts.filter { $0.start >= a && $0.start < b }.map { .workout($0) } + model.moments.filter { $0 >= a && $0 < b }.map { .moment($0) } + d.naps.map { .nap($0) }
        if let m = d.sleepMin, let n = d.night { e.append(.night(n, m)) }
        return e.sorted { $0.start < $1.start }
    }
    private func times(_ a: Int, _ b: Int) -> String { "\(Fmt.clock(a)) to \(Fmt.clock(b))" }

    var body: some View {
        let e = events
        if !e.isEmpty || d.offset == 0 {
            Section2(d.offset == 0 ? "Your day" : "That day")
            VStack(spacing: 0) {
                ForEach(Array(e.enumerated()), id: \.element.id) { i, x in
                    switch x {
                    case .workout(let w):
                        Row(title: w.name, sub: times(w.row.startTs, w.row.endTs), glyph: (.sport(w.row.sport), C.amber), first: i == 0, opens: true, action: { path.append(.workout(w)) }) { StrainValue(v: w.row.strain) }
                    case .moment(let m): MomentRow(at: m, first: i == 0) { open = Marked(at: m) }
                    case .night(let n, let min):
                        Row("Slept \(Fmt.hours(min))", times(n.start, n.end), glyph: (.moon, C.blue), first: i == 0, opens: true) { path.append(.sleep(d.offset)) }
                    case .nap(let n):
                        Row("Napped \(n.asleepMin < 59.5 ? Fmt.span(n.asleepMin) : Fmt.hours(n.asleepMin))", times(n.start, n.end), glyph: (.moon, C.blue), first: i == 0, opens: true) { path.append(.sleep(d.offset)) }
                    }
                }
            }
            .sheet(item: $open) { m in Sheet { MomentSheet(mark: m) } }
            HStack(spacing: 10) {
                if d.offset == 0 { Button(model.activeWorkout == nil ? "Start a workout" : "Back to it") { Haptic.tick(); session.start(model) } }
                Button("Add a workout") { Haptic.tick(); session.draft = blank }
            }
            .buttonStyle(Halves()).padding(.top, 12)
        }
    }
    /// An hour that ended half an hour ago, or at six in the evening on an earlier day.
    private var blank: Draft {
        let end = d.offset == 0 ? Date().addingTimeInterval(-1800) : Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: d.date) ?? d.date
        return Draft(kind: .new, start: end.addingTimeInterval(-3600), end: end, sport: store.workouts.first.map { Say.sport($0.row.sport) }.flatMap { $0 == "Workout" ? nil : $0 } ?? "Strength")
    }
}

/// Two quiet buttons side by side.
private struct Halves: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.g(16, .medium)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 48)
            .background(C.card, in: Capsule()).opacity(configuration.isPressed ? 0.6 : 1).animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Heart rate in columns: bright up to the average, faint up to the highest reading.
private struct DayChart: View {
    let d: Day
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @State private var at: Int?
    @State private var zoom = Zoom.day
    @State private var from = 0                  // where the zoomed-in part starts
    @State private var near: HeartWindow?
    @State private var touched: Int?             // the time last looked at, so zooming in goes there
    private static let axis: CGFloat = 34

    private var x: DayDetail { store.details[d.key] ?? DayDetail() }
    private var w: HeartWindow { zoom == .day ? x.heart : near ?? x.heart }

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
        let h = store.happened(from: w.from, to: w.to, workouts: x.workouts)
        Text(read(x, w, h)).accessibilityIdentifier("dayRead").font(.g(17)).monospacedDigit().foregroundStyle(C.sub)
            .lineLimit(1).minimumScaleFactor(0.75).frame(height: 24, alignment: .leading)
        if store.details[d.key] == nil || x.heart.low != nil {
        HappenedLane(h: w.from == 0 ? Happened() : h, from: w.from, to: w.to).padding(.trailing, Self.axis).padding(.top, 12)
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
            Scrub { f in
                let v = f.map { min(n - 1, max(0, Int($0 * CGFloat(n)))) }
                if let v { touched = w.from + v * w.zoom.step + w.zoom.step / 2 }
                if v != at { if v != nil { Haptic.tick() }; at = v }
            }
            .frame(width: width)
        }
        .frame(height: 140).padding(.top, 2).accessibilityIdentifier("dayChart").dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("Heart rate. \(String(read(x, w, h).characters)). " + h.spans.map { "\(Happened.say($0)) \(Fmt.clock($0.from)) to \(Fmt.clock($0.to))" }.joined(separator: ". "))
        GeometryReader { g in
            ForEach(Array(stride(from: 0, to: n, by: w.zoom.tick)), id: \.self) { c in
                Text(w.from == 0 ? "" : Fmt.clock(w.from + c * w.zoom.step)).font(.g(13)).monospacedDigit().foregroundStyle(C.grey).offset(x: CGFloat(c) / CGFloat(n) * (g.size.width - Self.axis))
            }
        }
        .frame(height: 18).padding(.top, 12).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
        }

        Color.clear.frame(height: 0)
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
    private func read(_ x: DayDetail, _ w: HeartWindow, _ hap: Happened) -> AttributedString {
        let step = w.zoom.step
        if let at, w.columns.indices.contains(at), w.columns[at].bpm > 0 {
            let h = w.columns[at], t = w.from + at * step
            var a = AttributedString(step < 60 ? Fmt.string(Date(timeIntervalSince1970: TimeInterval(t)), "HH:mm:ss") : Fmt.clock(t))
            a.foregroundColor = .white; a.font = .g(17, .medium)
            let k = h.kind == .workout ? Say.sport(x.workouts.first { $0.endTs > t && $0.startTs < t + step }?.sport ?? "") :
                h.kind == .deep ? "Deep sleep" : h.kind == .sleep ? "Asleep" : "Awake"
            let logged = hap.logged(t, step).joined(separator: ", ")
            return a + AttributedString("  \(k)  \(h.bpm) bpm\(h.top > h.bpm ? ", up to \(h.top)" : "")") + AttributedString(logged.isEmpty ? "" : ", \(logged)")
        }
        if let l = w.low, let h = w.high { return AttributedString("Heart rate \(l) to \(h) bpm\(w.peak.map { ", highest at \(Fmt.clock($0))" } ?? "")") }
        return AttributedString(store.details[d.key] == nil ? " " : "No heart rate recorded")
    }
}
