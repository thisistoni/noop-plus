import StrandAnalytics
import SwiftUI

/// One reading your strap takes, and what's normal for it.
enum Signal: String, CaseIterable, Identifiable {
    case hrv, rhr, resp, temp, ox, steps
    var id: String { rawValue }

    var name: String {
        switch self {
        case .hrv: "Heart rate variability"
        case .rhr: "Resting heart rate"
        case .resp: "Breathing rate"
        case .temp: "Skin temperature"
        case .ox: "Blood oxygen"
        case .steps: "Steps"
        }
    }
    var unit: String {
        switch self { case .hrv: "ms"; case .rhr: "bpm"; case .resp: "per min"; case .temp: UnitText.temperatureName; case .ox: "%"; case .steps: "" }
    }
    func text(_ v: Double) -> String {
        switch self {
        case .temp: Fmt.signed(UnitText.temperature(v), 1)
        case .resp: String(format: "%.1f", v)
        case .steps: Int(v.rounded()).formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
        default: "\(Int(v.rounded()))"
        }
    }
    /// The smallest gap the axis shows, so a steady reading looks steady.
    fileprivate var least: Double {
        switch self { case .hrv: 20; case .rhr: 10; case .resp: 3; case .temp: 1.5; case .ox: 6; case .steps: 4000 }
    }
}

/// What's usual for someone, and how it was worked out.
struct Normal: Equatable {
    var middle: Double, low: Double, high: Double
    var change: Double?                      // usual change from night to night, where the range comes from one
    func holds(_ v: Double) -> Bool { v >= low && v <= high }
}

@MainActor
extension DayStore {
    func value(_ s: Signal, _ d: Day) -> Double? {
        if s == .steps { return strapSteps(d) ?? (usesPhone(d) ? phoneSteps[d.key].map(Double.init) : nil) }
        guard let m = d.metric else { return nil }
        switch s {
        case .hrv: return m.avgHrv
        case .rhr: return m.restingHr.map(Double.init)
        case .resp: return m.respRateBpm
        case .temp:
            guard let t = m.skinTempDevC else { return nil }
            return t < 20 ? t : tempMiddle.map { t - $0 }       // some imports hold the temperature itself
        case .ox: return m.spo2Pct
        case .steps: return nil                             // handled above
        }
    }
    /// The strap counts. Today is counted fresh, the saved number can be an hour old.
    private func strapSteps(_ d: Day) -> Double? {
        let n = [d.offset == 0 ? details[d.key]?.steps : nil, d.metric?.steps].compactMap { $0 }.max()
        return n.map(Double.init)
    }
    /// Apple Health fills days without the strap, never adds to them. Today waits for the strap if it counted yesterday,
    /// or the number would change its source, and maybe drop, with the first sync of the morning.
    func usesPhone(_ d: Day) -> Bool { strapSteps(d) == nil && phoneSteps[d.key] != nil && (d.offset > 0 || day(1).flatMap(strapSteps) == nil) }
    private var tempMiddle: Double? {
        let t = days.compactMap { $0.metric?.skinTempDevC }.filter { $0 >= 20 }.sorted()
        return t.isEmpty ? nil : t[t.count / 2]
    }
    /// The newest reading of the last two weeks.
    func latest(_ s: Signal) -> (day: Day, v: Double)? {
        for d in days.prefix(14) { if let v = value(s, d) { return (d, v) } }
        return nil
    }
    func readings(_ s: Signal, _ n: Int) -> [Double] { days.prefix(n).compactMap { value(s, $0) } }

    func normal(_ s: Signal) -> Normal? {
        func of(_ b: BaselineState?, _ middle: Double? = nil) -> Normal? {
            guard let b, b.usable else { return nil }
            let c = Baselines.sigma(b), m = middle ?? b.baseline
            return Normal(middle: m, low: m - 2 * c, high: m + 2 * c, change: c)
        }
        switch s {
        case .hrv:
            // Compared in logs, as recovery does: the range is a share either side of the middle.
            guard let b = baselines?.hrvLn, b.usable else { return nil }
            let c = Baselines.sigma(b), m = exp(b.baseline)
            return Normal(middle: m, low: exp(b.baseline - 2 * c), high: exp(b.baseline + 2 * c), change: m * c)
        case .rhr: return of(baselines?.restingHR)
        case .resp: return of(baselines?.resp)
        case .temp:
            let v = days.prefix(90).reversed().compactMap { value(.temp, $0) }
            return of(Baselines.foldHistory(v, cfg: MetricCfg(minVal: -8, maxVal: 8, floorSpread: 0.3, halfLifeB: 14, halfLifeS: 21)), 0)
        case .ox: return Normal(middle: 97, low: 95, high: 100)
        case .steps:
            // Today isn't over, so it doesn't count yet.
            let v = days.dropFirst().prefix(30).compactMap { value(.steps, $0) }.sorted()
            guard v.count >= 4 else { return nil }
            return Normal(middle: v[v.count / 2], low: v[v.count / 10], high: v[min(v.count - 1, v.count * 9 / 10)])
        }
    }
    /// Days a month's chart covers: all 30 once they exist, and before that only those there are, so it always fills the width.
    var span30: Int { min(30, max(7, (days.prefix(30).last { d in Signal.allCases.contains { value($0, d) != nil } }?.offset ?? 0) + 1)) }
    func unusual(_ s: Signal, _ v: Double) -> Bool { s != .steps && normal(s).map { !$0.holds(v) } ?? false }

    /// The strap's readings from the newest night that are outside of their normal range.
    func unusualNow() -> [Signal] {
        Signal.allCases.filter { s in latest(s).map { $0.day.offset < 2 && unusual(s, $0.v) } ?? false }
    }
}

struct BodyView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var ble: BLEManager
    /// Stays once a strap with electrodes was there, so the row doesn't come and go with the connection.
    @AppStorage("ecg.seen") private var seen = false
    private var ecg: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--demo-live") { return true }
        #endif
        return seen || ble.isWhoop5MG
    }
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(DayStore.cycleKey) private var cycles = true

    var body: some View {
        let shown = Signal.allCases.filter { store.latest($0) != nil }
        Page {
            HStack { Text("Body").font(.g(17, .semi)); Spacer() }
        } content: {
            if shown.isEmpty {
                PageTitle("Learning what’s normal for you.", "Readings start after the first night with your strap on.").padding(.bottom, 14)
                if store.oldest == 0 { Row("Bring your history", "From WHOOP, Apple Health and others", first: true) { path.append(.bring) } }
            } else {
                PageTitle(title, line).padding(.bottom, 18)
                HStack(spacing: 7) {
                    Text("The last \(store.span30) days"); Spacer()
                    Circle().fill(C.amber).frame(width: 7, height: 7).shadow(color: C.amber, radius: 4); Text("Outside your normal")
                }
                .font(.g(15)).foregroundStyle(C.grey).padding(.bottom, 12).dynamicTypeSize(...DynamicTypeSize.large)
                ForEach(shown) { s in SignalRow(s: s) { path.append(.signal(s)) } }
            }
            Section2("Heart and mind")
            Row("Fitness age", store.fitness() == nil ? "After four nights" : "And your VO₂ max", value: store.fitness().map { "\(Int($0.age.rounded()))" } ?? "", first: true) { path.append(.fitness) }
            Row("Stress", "Through the day") { path.append(.stress) }
            Row("Breathe", "Calm down, with the strap as your guide") { path.append(.breathe) }
            if profile.cycleAwarenessApplies, cycles { Row("Cycle", "Your period and the next one", value: store.cycle.map { $0.stale ? "" : "Day \($0.day)" } ?? "") { path.append(.cycle) } }
            if ecg { Row("ECG", "40 seconds, right on the strap") { path.append(.ecg) } }
        }
        .task { if profile.cycleAwarenessApplies { await store.loadPeriods() } }
    }
    private var title: String {
        if store.nightsLearned < 4, store.normal(.hrv) == nil { return "Learning what’s normal for you." }
        let u = store.unusualNow()
        switch u.count {
        case 0: return "Everything is in your normal range."
        case 1: return "\(u[0].name) is unusual."
        default: return "\(u.count) readings are unusual."
        }
    }
    private var line: String {
        if store.nightsLearned < 4, store.normal(.hrv) == nil { return "Your own ranges need four nights." }
        let u = store.unusualNow()
        if u.isEmpty { return "" }
        if u.count == 1, let v = store.latest(u[0])?.v, let n = store.normal(u[0]) {
            return "\(u[0].text(v)) \(u[0].unit), usually \(u[0].text(n.low)) to \(u[0].text(n.high))."
        }
        return u.map { $0.name.prefix(1) + $0.name.dropFirst().lowercased() }.joined(separator: ", ") + "."
    }
}

private struct SignalRow: View {
    let s: Signal, open: () -> Void
    @EnvironmentObject private var store: DayStore

    var body: some View {
        if let (day, v) = store.latest(s) {
            Button { Haptic.tick(); open() } label: {
                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(s.name).font(.g(17))
                        Spacer()
                        Text(s.text(v)).font(.g(21, .medium)).monospacedDigit().foregroundStyle(store.unusual(s, v) ? C.amber : .white)
                        if !s.unit.isEmpty { Text(s.unit).font(.g(15)).foregroundStyle(C.grey) }
                    }
                    line
                    if day.offset > (s == .steps ? 0 : 1) {
                        Text("From \(day.short)").font(.g(13)).foregroundStyle(C.grey).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 14)
                .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: 1) }
            }
            .buttonStyle(Press())
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(s.name) \(s.text(v)) \(s.unit)\(store.unusual(s, v) ? ", unusual" : "")")
        }
    }
    /// The last 30 days. Only steps are an amount, so only they stand on the ground.
    @ViewBuilder private var line: some View {
        let n = store.span30, v = (0..<n).map { i in store.day(n - 1 - i).flatMap { store.value(s, $0) } }
        if s == .steps {
            let top = max(1, v.compactMap { $0 }.max() ?? 1)
            Columns(token: v, at: v.map { $0.map { $0 / top } }, big: false).frame(height: 46).padding(.vertical, 5)
        } else {
            // From the first night to the newest, so it always reaches both edges.
            let p = v.enumerated().compactMap { i, x in x.map { (i, $0) } }, a = p.first?.0 ?? 0, b = p.last?.0 ?? 0, u = store.normal(s), (lo, hi) = span(s, p.map(\.1), u), y = { (x: Double) in CGFloat((x - lo) / (hi - lo)) }
            Glow(token: "\(p.map(\.1))\(lo)\(hi)", at: p.map { CGPoint(x: a == b ? 1 : CGFloat($0.0 - a) / CGFloat(b - a), y: y($0.1)) }, usual: u.map { y($0.low)...y($0.high) }, big: false)
                .frame(height: 46).padding(.vertical, 5).padding(.trailing, 5)
        }
    }
}

/// Lowest and highest value a chart shows: the readings and the normal range, with air around them.
private func span(_ s: Signal, _ v: [Double], _ n: Normal?) -> (Double, Double) {
    var lo = min(v.min() ?? 0, n?.low ?? .infinity), hi = max(v.max() ?? 1, n?.high ?? -.infinity)
    if hi - lo < s.least { let m = (hi + lo) / 2; lo = m - s.least / 2; hi = m + s.least / 2 }
    return (lo, hi)
}

// MARK: - One reading

struct SignalView: View {
    let s: Signal
    var back = "Body"
    @EnvironmentObject private var store: DayStore
    @State private var range = 30
    @State private var sheet: How?

    var body: some View {
        Page { BackHeader(back) } content: {
            if let (d, v) = store.latest(s) {
                Headline(value: s.text(v), name: s.name, line: line(d, v), unit: s.unit)
                SignalChart(s: s, days: range).padding(.top, 26)
                HStack(spacing: 0) {
                    ForEach([(7, "Week"), (30, "Month"), (365, "Year")], id: \.0) { n, t in
                        Button { Haptic.tick(); range = n } label: {
                            Text(t).font(.g(15, .semi)).frame(maxWidth: .infinity).frame(height: 44)
                                .background(range == n ? .white : .clear, in: Capsule()).foregroundStyle(range == n ? .black : C.grey)
                        }
                        .buttonStyle(Press()).accessibilityAddTraits(range == n ? .isSelected : [])
                    }
                }
                .padding(.top, 22).animation(.snappy(duration: 0.25), value: range)
                HStack(spacing: 2) {
                    Text("Your normal").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
                    Button { Haptic.tick(); sheet = .range(s) } label: { InfoGlyph().frame(width: 44, height: 44) }
                        .buttonStyle(Press()).accessibilityLabel("How your normal is worked out").padding(.vertical, -10)
                }
                .padding(.top, 34).padding(.bottom, 6)
                if let n = store.normal(s) {
                    Row(s == .ox ? "Usual for adults" : "Usual range", s == .steps ? "Most of your days" : "Between the dotted lines", value: s == .temp ? "\(s.text(n.low)) to \(s.text(n.high)) \(s.unit)" : "\(s.text(n.low)) to \(s.text(n.high))", first: true)
                } else {
                    Row("Usual range", "Needs four \(s == .steps ? "days" : "nights")", value: "–", first: true)
                }
                let m = store.readings(s, 30)
                Row("30-day average", "Over \(m.count) \(s == .steps ? "day" : "night")\(m.count == 1 ? "" : "s")", value: m.isEmpty ? "–" : s.text(m.reduce(0, +) / Double(m.count)))
                if s == .hrv || s == .rhr || s == .resp, let (d, w) = farthest { Row("Furthest from normal", d.name, value: s.text(w)) }
            }
        }
        .formulaSheet($sheet)
        #if DEBUG
        .onAppear { let a = CommandLine.arguments; if let i = a.firstIndex(of: "--range"), a.indices.contains(i + 1) { range = Int(a[i + 1]) ?? 30 } }
        #endif
    }
    private var farthest: (Day, Double)? {
        guard let n = store.normal(s) else { return nil }
        return store.days.prefix(30).compactMap { d in store.value(s, d).map { (d, $0) } }.max { abs($0.1 - n.middle) < abs($1.1 - n.middle) }
    }
    private func line(_ d: Day, _ v: Double) -> String {
        let when = d.offset == 0 ? "" : d.offset == 1 ? "Yesterday. " : "From \(d.short). "
        if s == .steps { return (d.offset == 0 ? "So far today." : when) + (store.usesPhone(d) ? " From Apple Health." : "") }
        guard let n = store.normal(s) else { return when + "Your normal needs four nights." }
        if s == .ox { return when + (n.holds(v) ? "Normal. 95 or more is usual for adults." : "Lower than the 95 or more that’s usual for adults.") }
        if s == .temp { return when + (!n.holds(v) ? (v > 0 ? "Warmer than usual for you." : "Colder than usual for you.") : abs(v) < 0.15 ? "Right at your normal." : "Slightly \(v > 0 ? "warm" : "cool"), still normal.") }
        let a = s.text(n.middle), side = s.text(v) == a ? "Right at your normal." : "\(v < n.middle ? "Below" : "Above") your normal of \(a)"
        return when + (s.text(v) == a ? side : side + (n.holds(v) ? ", but within your range." : ", and outside of your range."))
    }
}

private struct SignalChart: View {
    let s: Signal, days: Int
    @EnvironmentObject private var store: DayStore
    @State private var at: Int?

    /// One dot a day. The year is drawn as weekly averages, so it stays a line you can follow.
    private var count: Int { days == 30 ? store.span30 : days == 7 ? 7 : min(52, max(8, store.oldest / 7 + 1)) }
    private var points: [(i: Int, v: Double, day: Day)] {
        if days <= 30 { return (0..<count).compactMap { i in store.day(count - 1 - i).flatMap { d in store.value(s, d).map { (i, $0, d) } } } }
        let all = count
        return (0..<all).compactMap { w in
            let ds = (0..<7).compactMap { store.day((all - 1 - w) * 7 + $0) }, v = ds.compactMap { store.value(s, $0) }
            return v.isEmpty ? nil : (w, v.reduce(0, +) / Double(v.count), ds.last!)
        }
    }
    /// What's written under the chart: where in time a few of the places are.
    private func ticks(_ a: Int, _ b: Int) -> [(i: Int, t: String)] {
        let week = days == 365, f = b - a > 40 ? "MMM" : days == 7 ? "EEE" : "d MMM"
        let name = { (i: Int) -> String in
            let back = (count - 1 - i) * (week ? 7 : 1)
            return back == 0 ? (week ? "Now" : "Today") : Fmt.string(Calendar.current.date(byAdding: .day, value: -back, to: Date())!, f)
        }
        return stride(from: b, through: a, by: -(days == 7 ? 1 : max(1, (b - a + 3) / 4))).map { ($0, name($0)) }
    }
    var body: some View {
        let p = points, n = store.normal(s), (lo, hi) = span(s, p.map(\.v), n)
        let sel = at.flatMap { a in p.first { $0.i == a } }, amount = s == .steps, top = max(1, p.map(\.v).max() ?? 1)
        // Nights run from the first reading to the newest, so the line always reaches both edges. Days have their fixed places.
        let a = amount ? 0 : p.first?.i ?? 0, b = amount ? count - 1 : p.last?.i ?? 0, wide = CGFloat(max(1, b - a))
        HStack {
            Text(days == 365 ? "Average each week" : amount ? "Each day" : "Each night").font(.g(15, .semi))
            Spacer()
            Text(sel.map { (days == 365 ? "Week of \(Fmt.string($0.day.date, "d MMM"))" : $0.day.short) + ", \(s.text($0.v)) \(s.unit)" } ?? "")
                .font(.g(15)).monospacedDigit()
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        GeometryReader { g in
            // Steps stand in columns of equal width, everything else runs from edge to edge.
            let w = g.size.width - (amount ? 0 : 38), h = g.size.height
            let x = { (i: Int) in amount ? (CGFloat(i) + 0.5) * w / CGFloat(count) : a == b ? w : CGFloat(i - a) * w / wide }, y = { (v: Double) in CGFloat((v - lo) / (hi - lo)) }
            if amount {
                Columns(token: "\(days)\(p.map(\.v))", at: (0..<count).map { i in p.first { $0.i == i }.map { $0.v / top } }, pick: sel?.i)
            } else {
                if let n {
                    let up = (1 - y(n.high)) * h, down = (1 - y(n.low)) * h
                    Dotted(y: up).frame(width: w); Dotted(y: down).frame(width: w)
                    // Kept apart when the range is narrow.
                    ForEach([(up, n.high), (max(up + 17, down), n.low)], id: \.1) { Text(s.text($0.1)).font(.g(13, .medium)).foregroundStyle(C.grey).fixedSize().frame(width: 60, alignment: .trailing).position(x: g.size.width - 30, y: $0.0) }
                }
                Glow(token: "\(days)\(p.map(\.v))", at: p.map { CGPoint(x: a == b ? 1 : CGFloat($0.i - a) / wide, y: y($0.v)) }, usual: n.map { y($0.low)...y($0.high) },
                     marks: days == 7 ? Dictionary(uniqueKeysWithValues: p.enumerated().map { ($0, store.unusual(s, $1.v) ? .amber : .pure) }) : [:], pick: sel.flatMap { q in p.firstIndex { $0.i == q.i } })
                    .frame(width: w)
            }
            Scrub { f in
                let want = f.map { amount ? Int($0 * CGFloat(count)) : a + Int(($0 * g.size.width / w * wide).rounded()) }
                let k = want.flatMap { w in p.min { abs($0.i - w) < abs($1.i - w) }?.i }
                if k != at { if k != nil { Haptic.tick() }; at = k }
            }
            ForEach(ticks(a, b), id: \.i) { t in
                let half = CGFloat(t.t.count) * 4
                Text(t.t).font(.g(13)).foregroundStyle(t.i == b ? .white : C.grey).fixedSize().position(x: min(max(half, x(t.i)), g.size.width - (amount ? half : 0)), y: h + 30)
            }
        }
        .frame(height: 220).padding(.top, 24).padding(.bottom, 42).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("\(s.name) over time, between \(s.text(p.map(\.v).min() ?? 0)) and \(s.text(p.map(\.v).max() ?? 0)) \(s.unit)")
        .onChange(of: days) { at = nil }
        #if DEBUG
        .onAppear { let a = CommandLine.arguments; if let i = a.firstIndex(of: "--pick"), a.indices.contains(i + 1) { at = Int(a[i + 1]) } }
        #endif
    }
}
