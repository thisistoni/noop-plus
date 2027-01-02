import StrandAnalytics
import SwiftUI

/// Stress: how far the heart beats above its calm level while sitting still. First how it is now, then the day.
struct StressView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    @Environment(\.scenePhase) private var phase
    @State private var a: Awake?
    @State private var at: Int?
    @State private var sheet: How?
    @State private var earlier: [(weekday: Int, day: String)]?
    @State private var over: [Int: StressTrend.Day] = [:]
    @State private var allIn = false
    private var past: Bool { a?.past == true }          // just up, there's nothing yet, so it shows the day before
    private static let rows = 18

    var body: some View {
        Page { BackHeader("Back") } content: {
            if let a, a.r.timeline.contains(where: \.hasData) {
                let h = store.happened(from: a.day, to: a.day + 86_400), code = a.code(h), b = Usual.bands(code)
                Headline(value: newest(a).map { word($0.level ?? 0) } ?? "–", name: name(a), line: line(a), info: { sheet = .stress(calm: a.calm) })
                Section2(past ? "Yesterday" : "Today")
                chart(a, h, code).padding(.top, 2)
                times(a, b)
                Row("Breathe", opens: true) { path.append(.breathe) }.padding(.top, 20)
            } else if a != nil { PageTitle("No stress reading yet today.", "Wear your strap for an hour or two while you’re awake.") }
            if a != nil, store.oldest >= 2, !allIn || !over.isEmpty { StressOverTime(days: over, done: allIn) }
        }
        .formulaSheet($sheet)
        .task(id: "\(store.version)\(phase)\(store.loaded)") {
            guard phase == .active, store.loaded else { return }
            let x = await store.awake()
            if let x, !x.r.scored.isEmpty { a = x } else { a = await store.awake(1) ?? x ?? Awake(from: 0, to: 0, naps: [], past: false) }
            earlier = await store.stressDays()
            #if DEBUG
            if CommandLine.arguments.contains("--stress-new") { earlier = [] }     // as in the first days
            #endif
            await readBack()
        }
        #if DEBUG
        .onAppear { if let p = Debug.arg("--pick").flatMap(Int.init) { at = p } }
        #endif
    }

    /// The two months behind, a few days at a time: each is worked out once and kept (`stressLevels`).
    private func readBack() async {
        let all = store.days.dropFirst().prefix(59), keys = Set(all.map(\.key)), by = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        while !Task.isCancelled {
            let s = await store.stressLevels(keys, most: 8)
            guard !Task.isCancelled else { return }
            var o: [Int: StressTrend.Day] = [:]
            for (k, d) in by where d.night != nil { if let l = s.days[k] { o[d.offset] = .init(levels: l, awake: store.wakingSlots(d)) } else if s.owed == 0 { o[d.offset] = .init(levels: [], awake: store.wakingSlots(d)) } }
            if let a, !a.past { o[0] = .init(levels: a.levels(store.happened(from: a.day, to: a.day + 86_400)), awake: 0) }
            over = o; allIn = s.owed == 0
            if allIn { return }
        }
    }

    private func word(_ l: Double) -> String { l < 1 ? "Low" : l < 2 ? "Medium" : "High" }

    // MARK: What it says

    /// The newest hour with a level; for a day gone by, its highest.
    private func newest(_ a: Awake) -> DaytimeStress.HourPoint? { past ? a.r.peak ?? a.r.timeline.last(where: \.hasData) : a.r.timeline.last(where: \.hasData) }
    private func name(_ a: Awake) -> String {
        if past { return "Highest stress yesterday" }
        return a.now != nil ? "Stress right now" : "Stress at \(Fmt.clock(a.lastScored ?? a.to))"
    }
    /// The two numbers the word comes from.
    private func line(_ a: Awake) -> String {
        guard let p = newest(a), let hr = p.meanHR.map({ Int($0.rounded()) }) else { return "" }
        let when = past ? "At \(Fmt.clock(p.startTs)) your heart beat" : a.now != nil ? "Sitting still, your heart beats" : "Sitting still, your heart beat"
        return "\(when) \(hr) times a minute." + (a.calm.map { " Your calm is \(Int($0.rounded()))." } ?? "")
    }
    /// The day in a few words, above the chart.
    private func day(_ a: Awake, _ code: String) -> String {
        for (c, w, least) in [("H", "High", 1), ("M", "Medium", 2)] as [(Character, String, Int)] {
            if let r = Self.run(code, c), r.count >= least { return "\(w) from \(Fmt.clock(a.day + r.lowerBound * 1800)) to \(Fmt.clock(min(a.to, a.day + r.upperBound * 1800 + 1800)))" }
        }
        let low = code.contains("M") ? "Mostly low" : "Low"
        return past ? "\(low) all day" : "\(low) since you got up at \(Fmt.clock(a.from))"
    }
    /// The longest run of half hours at one level.
    private static func run(_ code: String, _ c: Character) -> ClosedRange<Int>? {
        var best: ClosedRange<Int>?, start: Int?
        for (i, x) in (Array(code) + ["."]).enumerated() {
            if x == c { start = start ?? i } else if let s = start { if (best?.count ?? 0) < i - s { best = s...(i - 1) }; start = nil }
        }
        return best
    }

    // MARK: The chart

    private func chart(_ a: Awake, _ h: Happened, _ code: String) -> some View {
        let rows = Self.rows, now = Int(Date().timeIntervalSince1970)
        // From getting up, to a full two hours: the night has no stress to show. At least the last eight hours of the day.
        let lo = min(32, max(0, (a.from - a.day) / 1800) / 4 * 4), n48 = 48 - lo, start = a.day + lo * 1800
        return VStack(alignment: .leading, spacing: 0) {
            Text(read(a, h, code)).font(.g(17)).monospacedDigit().foregroundStyle(C.sub).lineLimit(1).minimumScaleFactor(0.7).frame(height: 24, alignment: .leading)
            HappenedLane(h: h, from: start, to: a.day + 86_400).padding(.trailing, 58).padding(.top, 10)
            GeometryReader { g in
                let w = g.size.width - 58
                Dots("\(lo)\(code)\(at ?? -1)\(a.r.timeline.count)") { s in
                    let pw = s.width / CGFloat(n48), ph = s.height / CGFloat(rows)
                    return (lo..<48).flatMap { i -> [Dot] in
                        let t = a.day + i * 1800, sp = h.span(t, 1800), p = a.level(t), later = !past && t > now
                        // Up to a third of the rows below 1, two thirds below 2, so the red top third starts exactly where the words say high.
                        let n = p?.level.map { min(rows, Int($0 / 3 * Double(rows)) + 1) } ?? 0, dark = at.map { i > $0 } ?? false
                        return (0..<rows).map { k in
                            var c = RGB.dim, r: CGFloat = 0
                            if let sp, !later || sp.kind != .workout {
                                if sp.kind == .workout { c = .amber.times(0.7 - Double(k) * 0.022); r = pw * 0.3 } else { c = .blue.times(0.42 - Double(k) * 0.016); r = min(pw, ph) * 0.27 }
                            } else if k < n, !later { c = k >= rows * 2 / 3 ? .red : k >= rows / 3 ? .white : .slate; r = min(pw, ph) * 0.4 }
                            else if k == 0 { c = later ? .track : .dim; r = 1.2 }
                            if dark { c = c.times(0.38) }
                            if at == i, r > 1.2 { c = c.mix(.pure, 0.25) }
                            return Dot(x: (CGFloat(i - lo) + 0.5) * pw, y: s.height - (CGFloat(k) + 0.5) * ph, r: r, c: c, delay: Double(i - lo) * 0.012 + Double(k) * 0.01)
                        }
                    }
                }
                .frame(width: w)
                if let at {
                    Rectangle().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 1, height: g.size.height + 8).position(x: (CGFloat(at - lo) + 0.5) * w / CGFloat(n48), y: g.size.height / 2)
                }
                // Where one level ends and the next begins.
                ForEach([1.0, 2], id: \.self) { i in Rectangle().fill(C.line).frame(width: w, height: 1).position(x: w / 2, y: g.size.height * i / 3) }
                ForEach([(1.0, "High"), (2, "Medium"), (3, "Low")], id: \.0) { i, t in
                    Text(t).font(.g(13)).foregroundStyle(C.sub).fixedSize().frame(width: 58, alignment: .trailing).position(x: g.size.width - 29, y: g.size.height * ((i - 0.5) / 3))
                }
                Scrub { f in let k = f.map { min(47, max(lo, lo + Int($0 * Double(n48)))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }.frame(width: w)
            }
            .frame(height: 132)
            GeometryReader { g in
                let w = g.size.width - 58
                ForEach(Array(stride(from: lo / 2, to: 24, by: n48 > 24 ? 4 : 2)), id: \.self) { hr in
                    let x = CGFloat(hr * 2 - lo) / CGFloat(n48) * w
                    Circle().fill(C.faint).frame(width: 2, height: 2).position(x: x, y: 4)
                    Text(String(format: "%02d:00", hr)).font(.g(12)).monospacedDigit().foregroundStyle(C.grey).fixedSize().position(x: hr * 2 == lo ? 17 : x, y: 17)
                }
            }
            .frame(height: 26).padding(.top, 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement().accessibilityLabel(said(a, h, code))
    }
    /// The line above the chart: the day in a few words, or what was going on under the finger.
    private func read(_ a: Awake, _ h: Happened, _ code: String) -> AttributedString {
        guard let at else {
            return AttributedString(day(a, code))
        }
        let t = a.day + at * 1800, p = a.level(t)
        var main: String, rest = h.logged(t, 1800).joined(separator: ", ")
        if let s = h.span(t, 1800), past || t <= Int(Date().timeIntervalSince1970) || s.kind != .workout {
            main = Happened.say(s); if let k = s.strain { rest = "strain \(k)" + (rest.isEmpty ? "" : ", " + rest) }
        } else if !past, t > Int(Date().timeIntervalSince1970) { main = "Still to come"; rest = "" }
        else if let l = p?.level { main = "\(word(l)) stress" }
        else { main = p?.maskedForActivity == true ? "Moving" : "No reading" }
        var x = AttributedString(Fmt.clock(t)); x.foregroundColor = .white; x.font = .g(17, .medium)
        var m = AttributedString("  " + main); m.foregroundColor = .white
        return x + m + AttributedString(rest.isEmpty ? "" : "  " + rest)
    }
    private func said(_ a: Awake, _ h: Happened, _ code: String) -> String {
        let b = Usual.bands(code), spans = h.spans.map { "\(Happened.say($0)) \(Fmt.clock($0.from)) to \(Fmt.clock($0.to))" }
        return "Stress \(past ? "yesterday" : "today"). Low \(Fmt.hours(Double(b[0]))), medium \(Fmt.hours(Double(b[1]))), high \(Fmt.hours(Double(b[2]))). " + spans.joined(separator: ". ")
    }

    // MARK: Against the usual

    private func usual(_ a: Awake) -> (bands: [Int], same: Bool)? {
        let slot = past ? 48 : min(48, (Int(Date().timeIntervalSince1970) - a.day) / 1800 + 1)
        return earlier.flatMap { Usual.stress($0, weekday: Calendar.current.component(.weekday, from: Date(timeIntervalSince1970: Double(a.day))), upTo: slot) }.map { ($0.bands, $0.same) }
    }
    /// How long at each level, in the chart's colours. What's usual by this time of day comes once there's enough day to compare.
    private func times(_ a: Awake, _ b: [Int]) -> some View {
        let u = past || b.reduce(0, +) >= 240 ? usual(a) : nil
        return HStack(alignment: .top, spacing: 0) {
            ForEach(0..<3, id: \.self) { k in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) { Circle().fill([RGB.slate, .white, .red][k].color).frame(width: 8, height: 8); Text(["Low", "Medium", "High"][k]).font(.g(15)).foregroundStyle(C.sub) }
                    Text(tight: Self.length(b[k]), -0.7).font(.g(28, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                    if let u { Text("usually \(Self.length(u.bands[k]))").font(.g(15)).foregroundStyle(k == 2 && b[k] >= u.bands[k] + 30 ? C.runDownText : C.grey).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 22).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private static func length(_ m: Int) -> String { m < 60 ? "\(m) min" : Fmt.hours(Double(m)) }
}
