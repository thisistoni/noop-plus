import StrandAnalytics
import SwiftUI

/// Where the day's heart rate was higher than it should be while sitting still, with what was going on at the time.
struct StressView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    @Environment(\.scenePhase) private var phase
    @State private var a: Awake?
    @State private var at: Int?
    @State private var earlier: [(weekday: Int, day: String)]?
    private var past: Bool { a?.past == true }          // just up, there's nothing yet, so it shows the day before
    private static let rows = 18

    var body: some View {
        Page { BackHeader("Back") } content: {
            if let a, a.r.timeline.contains(where: \.hasData) {
                let h = store.happened(from: a.day, to: a.day + 86_400), code = a.code(h), b = Usual.bands(code)
                PageTitle(title(a, b, code, usual(a)?.bands), line(a, code))
                chart(a, h, code).padding(.top, 26)
                compare(a, b)
                Row("Breathe", opens: true) { path.append(.breathe) }.padding(.top, 20)
                Text("Your heart beats faster than normal while you hardly move. Coffee, excitement and illness count too. Exercise doesn’t.")
                    .font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            } else if a != nil { PageTitle("Nothing yet today.", "Wear your strap for an hour or two while you’re awake.") }
        }
        .task(id: "\(store.version)\(phase)\(store.loaded)") {
            guard phase == .active, store.loaded else { return }
            let x = await store.awake()
            if let x, !x.r.scored.isEmpty { a = x } else { a = await store.awake(1) ?? x ?? Awake(from: 0, to: 0, naps: [], past: false) }
            earlier = await store.stressDays()
            #if DEBUG
            if CommandLine.arguments.contains("--stress-new") { earlier = [] }     // as in the first days
            #endif
        }
        #if DEBUG
        .onAppear { if let p = Debug.arg("--pick").flatMap(Int.init) { at = p } }
        #endif
    }

    private func word(_ l: Double) -> String { l < 1 ? "Low" : l < 2 ? "Medium" : "High" }
    private var weekday: String { a.map { Fmt.string(Date(timeIntervalSince1970: Double($0.day)), "EEEE") } ?? "" }

    // MARK: What it says

    /// The words follow the same minutes the numbers below show, so they never disagree.
    private func title(_ a: Awake, _ b: [Int], _ code: String, _ usual: [Int]?) -> String {
        let busy = b[1] + b[2] > b[0]
        // The numbers below would say the opposite of a plain "tense".
        let less = usual.map { b[2] <= $0[2] - 30 } ?? false
        if past { return b[2] >= 60 ? less ? "Tense, but less than usual." : "Yesterday was tense." : busy ? "Yesterday was busy." : "Yesterday was calm." }
        if a.now != nil, let l = Self.last(code) {
            if l == "H" { return code.filter { "LMH".contains($0) }.suffix(6) == "HHHHHH" ? "Tense for hours now." : "Tense right now." }
            if l == "M" { return busy ? "A busy day so far." : "Busier right now." }
        }
        // The newest reading is too old for "now": say when it was.
        if a.now == nil, let l = Self.last(code), l != "L", let t = a.lastScored { return "\(l == "H" ? "Tense" : "Busier") until \(Fmt.clock(t))." }
        return b[2] >= 120 ? less ? "Tense, but less than usual." : "A tense day so far." : busy ? (a.now == nil ? "A busy day so far." : "A busy day, calmer now.") : "A calm day so far."
    }
    /// The newest level in the day's half hours.
    private static func last(_ code: String) -> Character? { code.last { "LMH".contains($0) } }
    private func line(_ a: Awake, _ code: String) -> String {
        if !past, a.now == nil, a.lastScored != nil, let l = Self.last(code), l != "L" { return "Nothing measured since. Wear your strap to see how it is now." }
        if !past, a.r.timeline.filter(\.hasData).count < 4 { return "Just begun. It fills in as the day goes on." }
        let calm = !past && a.now != nil && Self.last(code) == "L" ? ", calm again now." : "."
        for (c, w, least) in [("H", "High", 1), ("M", "Medium", 2)] as [(Character, String, Int)] {
            if let r = Self.run(code, c), r.count >= least { return "\(w) from \(Fmt.clock(a.day + r.lowerBound * 1800)) to \(Fmt.clock(a.day + r.upperBound * 1800 + 1800))" + calm }
        }
        return past ? "Low all day." : "Low all day. Your heart is doing what it should at rest."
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
        return VStack(alignment: .leading, spacing: 0) {
            Text(read(a, h)).font(.g(17)).monospacedDigit().foregroundStyle(C.sub).lineLimit(1).minimumScaleFactor(0.7).frame(height: 24, alignment: .leading)
            HappenedLane(h: h, from: a.day, to: a.day + 86_400).padding(.trailing, 50).padding(.top, 10)
            GeometryReader { g in
                let w = g.size.width - 50
                Dots("\(code)\(at ?? -1)\(a.r.timeline.count)") { s in
                    let pw = s.width / 48, ph = s.height / CGFloat(rows)
                    return (0..<48).flatMap { i -> [Dot] in
                        let t = a.day + i * 1800, sp = h.span(t, 1800), p = a.level(t), later = !past && t > now
                        // Up to a third of the rows below 1, two thirds below 2, so the red top third starts exactly where the words say high.
                        let n = p?.level.map { min(rows, Int($0 / 3 * Double(rows)) + 1) } ?? 0, dark = at.map { i > $0 } ?? false
                        return (0..<rows).map { k in
                            var c = RGB.dim, r: CGFloat = 0
                            if let sp, !later || sp.kind != .workout {
                                if sp.kind == .workout { c = .amber.times(0.7 - Double(k) * 0.022); r = pw * 0.3 } else { c = .blue.times(0.42 - Double(k) * 0.016); r = min(pw, ph) * 0.27 }
                            } else if k < n, !later { c = k >= rows * 2 / 3 ? .red : k >= rows / 3 ? .white : .slate; r = min(pw, ph) * 0.36 }
                            else if k == 0 { c = later ? .track : .dim; r = 1.2 }
                            if dark { c = c.times(0.38) }
                            if at == i, r > 1.2 { c = c.mix(.pure, 0.25) }
                            return Dot(x: (CGFloat(i) + 0.5) * pw, y: s.height - (CGFloat(k) + 0.5) * ph, r: r, c: c, delay: Double(i) * 0.012 + Double(k) * 0.01)
                        }
                    }
                }
                .frame(width: w)
                if let at {
                    Rectangle().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 1, height: g.size.height + 8).position(x: (CGFloat(at) + 0.5) * w / 48, y: g.size.height / 2)
                }
                ForEach([(1.0, "High"), (2, "Medium"), (3, "Low")], id: \.0) { i, t in
                    Text(t).font(.g(12)).foregroundStyle(C.grey).fixedSize().frame(width: 50, alignment: .trailing).position(x: g.size.width - 25, y: g.size.height * ((i - 0.5) / 3))
                }
                Scrub { f in let k = f.map { min(47, max(0, Int($0 * 48))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }.frame(width: w)
            }
            .frame(height: 112)
            GeometryReader { g in
                let w = g.size.width - 50
                ForEach(Array(stride(from: 0, through: 24, by: 3)), id: \.self) { hr in
                    let x = CGFloat(hr) / 24 * w
                    Circle().fill(C.faint).frame(width: 2, height: 2).position(x: x, y: 4)
                    if hr % 6 == 0 { Text(String(format: "%02d:00", hr)).font(.g(12)).monospacedDigit().foregroundStyle(C.grey).fixedSize().position(x: hr == 0 ? 17 : hr == 24 ? w - 17 : x, y: 17) }
                }
            }
            .frame(height: 26).padding(.top, 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement().accessibilityLabel(said(a, h, code))
    }
    /// The line above the chart: when the day was awake, or what was going on under the finger.
    private func read(_ a: Awake, _ h: Happened) -> AttributedString {
        guard let at else {
            return AttributedString(past ? "\(weekday), \(Fmt.clock(a.from)) to \(Fmt.clock(a.to)) awake" : "Awake since \(Fmt.clock(a.from))")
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
    @ViewBuilder private func compare(_ a: Awake, _ b: [Int]) -> some View {
        let u = usual(a)
        let against = u.map { $0.same ? "a usual \(weekday)" : "your usual days" }
        Section2(against.map { past ? "Against \($0)" : "So far, against \($0)" } ?? (past ? "Yesterday" : "So far today"))
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<3, id: \.self) { k in
                let d = u.map { b[k] - $0.bands[k] }
                VStack(alignment: .leading, spacing: 2) {
                    Text(["Low", "Medium", "High"][k]).font(.g(15)).foregroundStyle(C.grey)
                    Text(tight: b[k] < 60 ? "\(b[k]) min" : Fmt.hours(Double(b[k])), -0.7).font(.g(28, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                    Text(d.map { abs($0) < 10 ? "as usual" : "\(Self.length(abs($0))) \($0 > 0 ? "more" : "less")" } ?? " ")
                        .font(.g(15)).foregroundStyle(k == 2 && (d ?? 0) >= 10 ? C.runDownText : C.grey).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
        // Said once across the three, in the line the differences take later, so nothing moves when they come.
        .overlay(alignment: .bottomLeading) { if u == nil, earlier != nil { Text("Your usual shows after 3 days").font(.g(15)).foregroundStyle(C.grey).lineLimit(1) } }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private static func length(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
}
