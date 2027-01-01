import SwiftUI

extension Signal {
    /// The two heart readings are lines of light. The others are a mark a night, each in its own form, so no two rows look alike.
    var line: Bool { self == .hrv || self == .rhr }
    /// "usually 56 to 89", in the words and units the row shows.
    func usual(_ n: Normal?) -> String {
        guard let n else { return "usual range after four \(self == .steps ? "days" : "nights")" }
        return "usually \(text(n.low)) to \(text(n.high))" + (self == .temp ? " \(unit)" : "")
    }
}

/// A reading over days, in its own form and colour: the same on Body, small, and on its own page, large.
/// Outside the usual range a mark turns white-hot, and the farthest of each run carries its value.
struct ReadingChart: View {
    let s: Signal
    let p: [(i: Int, v: Double)]                // place and value, oldest first, places without a reading left out
    let count: Int                              // places in all
    let normal: Normal?
    var big = false
    var pick: Int?                              // the place under the finger
    static let gutter: CGFloat = 40             // the scale on the right of a big chart

    /// Where a place sits across the plot. Lines run from the first reading to the newest; marks stand in columns.
    static func x(_ i: Int, _ s: Signal, _ count: Int, _ a: Int, _ b: Int, _ w: CGFloat) -> CGFloat {
        s.line ? (a == b ? w : CGFloat(i - a) / CGFloat(b - a) * w) : (CGFloat(i) + 0.5) * w / CGFloat(max(1, count))
    }
    /// Steps swing a lot from day to day, so only a day far beyond the usual ones counts as outside.
    private func hot(_ v: Double) -> Bool {
        guard let n = normal else { return false }
        return s == .steps ? v > n.high * 1.25 || v < n.low * 0.6 : !s.holds(v, n)
    }
    /// Of each run of places outside the usual, the one farthest out. The newest one's value is already written above the chart.
    private var named: Set<Int> {
        guard let n = normal else { return [] }
        var out: Set<Int> = [], run: [(i: Int, v: Double)] = [], last = -2
        func flush() { if let f = run.max(by: { abs($0.v - n.middle) < abs($1.v - n.middle) }) { out.insert(f.i) }; run = [] }
        for q in p {
            if hot(q.v) { if q.i != last + 1 { flush() }; run.append(q); last = q.i } else { flush(); last = -2 }
        }
        flush()
        if let l = p.last { out.remove(l.i) }
        return out
    }

    /// Named places too close to read apart: the one farther out keeps its value.
    private func spaced(_ tips: [(i: Int, at: CGPoint, v: Double, up: Bool, hot: Bool)]) -> Set<Int> {
        let n = named, mid = normal?.middle ?? 0
        var kept: [(x: CGFloat, up: Bool)] = [], out: Set<Int> = []
        for t in tips.filter({ n.contains($0.i) }).sorted(by: { abs($0.v - mid) > abs($1.v - mid) }) where !kept.contains(where: { $0.up == t.up && abs($0.x - t.at.x) < 32 }) {
            kept.append((t.at.x, t.up)); out.insert(t.i)
        }
        return out
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width - (big ? Self.gutter : 0), h = g.size.height, plan = plan(CGSize(width: w, height: h)), says = spaced(plan.tips)
            Canvas { c, _ in
                for l in plan.rules {
                    var d = Path()
                    for x in stride(from: CGFloat(1), to: w, by: 5) { d.addEllipse(in: CGRect(x: x - 0.9, y: l.y - 0.9, width: 1.8, height: 1.8)) }
                    c.fill(d, with: .color(l.c.color(l.a)))
                }
            }
            .frame(width: w)
            if s.line {
                Glow(token: "\(count)\(p.map(\.v))\(big)", at: plan.line, usual: plan.usual, tint: s.tint, big: big, pick: pick.flatMap { k in p.firstIndex { $0.i == k } })
                    .frame(width: w)
            } else if s == .resp {
                Breaths(token: "\(count)\(p.map(\.v))\(big)", marks: plan.breaths, tint: s.tint, w: min(big ? 5 : 3.6, w / CGFloat(max(1, count)) * 0.32), bottom: h)
                    .frame(width: w)
            } else {
                Dots("\(s)\(count)\(p.map(\.v))\(pick ?? -1)\(Int(w))\(Int(h))") { _ in plan.dots }.frame(width: w)
            }
            ForEach(plan.tips.filter { $0.i != p.last?.i || !s.line }, id: \.i) { t in
                if t.hot { HotPoint(tint: s.tint, r: big ? 3.4 : 2.6).position(t.at) }
                if says.contains(t.i) {
                    Text(s.text(t.v)).font(.g(12, .medium)).monospacedDigit().foregroundStyle(.white).fixedSize()
                        .shadow(color: .black, radius: 1.5).shadow(color: .black, radius: 3)
                        .position(x: min(w - 12, max(12, t.at.x)), y: t.at.y + (t.up ? -12 : 13))
                }
            }
            if big {
                ForEach(plan.scale, id: \.t) { m in
                    Text(m.t).font(.g(13, .medium)).monospacedDigit().foregroundStyle(C.grey).fixedSize()
                        .frame(width: Self.gutter, alignment: .trailing).position(x: g.size.width - Self.gutter / 2, y: m.y)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Where everything goes

    private struct Plan {
        var dots: [Dot] = [], line: [CGPoint] = [], usual: ClosedRange<CGFloat>?
        var breaths: [Breaths.Mark] = []
        var tips: [(i: Int, at: CGPoint, v: Double, up: Bool, hot: Bool)] = []
        var rules: [(y: CGFloat, c: RGB, a: Double)] = []
        var scale: [(y: CGFloat, t: String)] = []
    }

    private func plan(_ z: CGSize) -> Plan {
        var o = Plan()
        let w = z.width, h = z.height, tint = s.tint, a = p.first?.i ?? 0, b = p.last?.i ?? 0
        let x = { (i: Int) in Self.x(i, s, count, a, b, w) }
        let dim = { (i: Int) -> Double in pick.map { $0 == i ? 1 : 0.4 } ?? 1 }
        let col = max(1, w / CGFloat(max(1, count)))
        func usualRules(_ y: (Double) -> CGFloat, _ c: RGB) {
            guard let n = normal else { return }
            o.rules += [(y(n.high), c, 0.42), (y(n.low), c, 0.42)]
            let up = y(n.high), down = y(n.low)
            o.scale += [(up, s.text(n.high)), (max(up + 17, down), s.text(n.low))]
        }
        switch s {
        case .hrv, .rhr, .resp:
            // Room above and below for the names of the marks, and breaths never shrink to nothing.
            let v = p.map(\.v) + [normal?.low, normal?.high].compactMap { $0 }
            var lo = v.min() ?? 0, hi = v.max() ?? 1
            if hi - lo < s.least { let m = (hi + lo) / 2; lo = m - s.least / 2; hi = m + s.least / 2 }
            let d = hi - lo
            lo -= d * (s == .resp ? 0.75 : 0.2); hi += d * 0.24
            let y = { (v: Double) in (1 - CGFloat((v - lo) / (hi - lo))) * h }
            usualRules(y, tint.base)
            if s == .resp {
                let me = p.last?.i
                o.breaths = p.map { q in .init(x: x(q.i), top: y(q.v), hot: hot(q.v), me: q.i == me, k: dim(q.i)) }
                o.tips = p.map { q in (q.i, CGPoint(x: x(q.i), y: y(q.v) + 3), q.v, true, hot(q.v)) }      // names above, clear of the breath
            } else {
                o.line = p.map { CGPoint(x: x($0.i) / max(1, w), y: 1 - y($0.v) / h) }
                o.usual = normal.map { (1 - y($0.low) / h)...(1 - y($0.high) / h) }
                o.tips = p.map { q in (q.i, CGPoint(x: x(q.i), y: y(q.v)), q.v, q.v > (normal?.middle ?? 0), hot(q.v)) }
            }
        case .temp:
            // Dots up from zero when warmer than usual, down when cooler. One dot is 0.05 degrees while it fits.
            let mid = h / 2, pitch: CGFloat = big ? 7 : 4.4, rows = max(1, Int((mid - 11) / pitch))
            let most = max(0.3, p.map { abs($0.v) }.max() ?? 0.3), per = max(0.05, (most / Double(rows) / 0.05).rounded(.up) * 0.05)
            let y = { (v: Double) in mid - CGFloat(v / per) * pitch }
            o.rules.append((mid, .slate, 0.3))
            if let n = normal { o.rules += [(y(n.high), .slate, 0.3), (y(n.low), .slate, 0.3)]; o.scale += [(y(n.high), s.text(n.high)), (mid, "0"), (y(n.low), s.text(n.low))] }
            let r: CGFloat = min(big ? 2.8 : 2, col * 0.3)
            for q in p {
                let n = Int((abs(q.v) / per).rounded()), up = q.v >= 0, hotq = hot(q.v), k = dim(q.i)
                o.dots.append(Dot(x: x(q.i), y: mid, r: 1.1, c: RGB.slate.times(0.45 * k), delay: Double(q.i) * 0.015))
                for j in stride(from: 1, through: n, by: 1) {
                    let tip = j == n, t = Double(j) / Double(max(n, 3))
                    o.dots.append(Dot(x: x(q.i), y: mid + (up ? -1 : 1) * CGFloat(j) * pitch, r: hotq && tip ? r * 1.3 : r,
                                      c: hotq && tip ? .pure : (up ? tint.base : Tint.cool).times((0.38 + 0.62 * t) * k), delay: Double(q.i) * 0.015 + Double(j) * 0.03))
                }
                o.tips.append((q.i, CGPoint(x: x(q.i), y: mid + (up ? -1 : 1) * CGFloat(max(n, 0)) * pitch), q.v, up, hotq))
            }
        case .ox:
            // Hanging from 100: the lower the oxygen, the longer the column.
            let top: CGFloat = 6, pitch: CGFloat = big ? 7.5 : 5, rows = max(2, Int((h - top - 16) / pitch))
            let floor = min(p.map(\.v).min() ?? 95, (normal?.low ?? 95) - 1), per = max(0.5, ((100 - floor) / Double(rows) / 0.5).rounded(.up) * 0.5)
            let y = { (v: Double) in top + CGFloat((100 - v) / per) * pitch }
            o.rules.append((y(normal?.low ?? 95), tint.base, 0.42))
            o.scale += [(top, "100"), (y(normal?.low ?? 95), s.text(normal?.low ?? 95))]
            let r: CGFloat = min(big ? 3 : 2.1, col * 0.32)
            for q in p {
                let n = Int(((100 - q.v) / per).rounded()), hotq = hot(q.v), k = dim(q.i)
                for j in 0...max(0, n) {
                    let tip = j == n, t = Double(j) / Double(max(1, n))
                    o.dots.append(Dot(x: x(q.i), y: top + CGFloat(j) * pitch, r: j == 0 ? 1.1 : hotq && tip ? r * 1.25 : r,
                                      c: j == 0 ? tint.base.times(0.35 * k) : hotq && tip ? .pure : tint.base.times((0.2 + 0.8 * pow(t, 1.6)) * k), delay: Double(q.i) * 0.015 + Double(j) * 0.03))
                }
                o.tips.append((q.i, CGPoint(x: x(q.i), y: top + CGFloat(n) * pitch), q.v, false, hotq))
            }
        case .steps:
            // A column of dots a day, with your usual day as a dotted line across.
            let pitch: CGFloat = big ? 8 : 5.2, rows = max(3, Int((h - 18) / pitch)), most = max(p.map(\.v).max() ?? 1, normal?.high ?? 1)
            let per = max(500, (most / Double(rows) / 500).rounded(.up) * 500), base = h - 3
            let y = { (v: Double) in base - CGFloat(v / per - 0.5) * pitch }
            let r: CGFloat = min(big ? 3.2 : 2.15, col * 0.32), me = p.last?.i
            if let n = normal { o.rules.append((y(n.middle), .white, 0.5)); o.scale.append((y(n.middle), s.text((n.middle / 100).rounded() * 100))) }
            o.scale.append((base - CGFloat(rows - 1) * pitch, s.text(Double(rows) * per)))
            for q in p {
                let n = min(rows, max(1, Int((q.v / per).rounded()))), hotq = hot(q.v), k = dim(q.i)
                for j in 0..<n {
                    let tip = j == n - 1, t = Double(j + 1) / Double(n)
                    o.dots.append(Dot(x: x(q.i), y: base - CGFloat(j) * pitch, r: hotq && tip ? r * 1.2 : r,
                                      c: hotq && tip ? .pure : (q.i == me ? tint.base.mix(.pure, 0.3) : tint.base).times((0.22 + 0.78 * t * t) * k), delay: Double(q.i) * 0.012 + Double(j) * 0.018))
                }
                o.tips.append((q.i, CGPoint(x: x(q.i), y: base - CGFloat(n - 1) * pitch), q.v, true, hotq))
            }
        }
        return o
    }
}

/// The sign for "outside your usual", the same in every colour: a white-hot point in the reading's own glow.
struct HotPoint: View {
    let tint: Tint
    var r: CGFloat = 2.6
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Circle().fill(.white).frame(width: 2 * r, height: 2 * r)
            .shadow(color: tint.color.opacity(0.9), radius: r * 1.1).shadow(color: tint.color.opacity(0.7), radius: r * 3)
            .opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.3)
            .onAppear { withAnimation(calm ? nil : .spring(duration: 0.45, bounce: 0.4).delay(0.7)) { on = true } }
    }
}

/// Breathing: each night a soft breath of light, rising to its rate.
private struct Breaths: View {
    struct Mark: Equatable { let x: CGFloat, top: CGFloat, hot: Bool, me: Bool, k: Double }
    let token: String, marks: [Mark], tint: Tint, w: CGFloat, bottom: CGFloat
    @State private var t = 0.0
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Rise(t: t, marks: marks, tint: tint, w: w, bottom: bottom)
            .onAppear(perform: grow)
            .onChange(of: token) { var x = Transaction(); x.disablesAnimations = true; withTransaction(x) { t = 0 }; grow() }
    }
    private func grow() { if calm { t = 1 } else { withAnimation(.linear(duration: 1.3)) { t = 1 } } }

    private struct Rise: View, Animatable {
        var t: Double
        let marks: [Mark], tint: Tint, w: CGFloat, bottom: CGFloat
        var animatableData: Double { get { t } set { t = newValue } }
        var body: some View {
            Canvas { c, _ in
                let n = Double(max(1, marks.count))
                for (i, m) in marks.enumerated() {
                    // Each one a little after the one before, overshooting softly.
                    let u = min(1, max(0, (t - Double(i) / n * 0.6) / 0.4)), e = 1 + 2.2 * pow(u - 1, 3) + 1.2 * pow(u - 1, 2)
                    guard u > 0 else { continue }
                    let top = bottom - (bottom - m.top) * CGFloat(e), wb: CGFloat = 1.2
                    var d = Path()
                    d.move(to: CGPoint(x: m.x - wb / 2, y: bottom))
                    d.addCurve(to: CGPoint(x: m.x - w, y: top + w), control1: CGPoint(x: m.x - wb / 2, y: bottom - (bottom - top) * 0.5), control2: CGPoint(x: m.x - w, y: top + w * 2.2))
                    d.addArc(center: CGPoint(x: m.x, y: top + w), radius: w, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                    d.addCurve(to: CGPoint(x: m.x + wb / 2, y: bottom), control1: CGPoint(x: m.x + w, y: top + w * 2.2), control2: CGPoint(x: m.x + wb / 2, y: bottom - (bottom - top) * 0.5))
                    d.closeSubpath()
                    let head = m.hot ? RGB.pure : m.me ? tint.base.mix(.pure, 0.35) : tint.base
                    if m.hot || m.me {
                        c.drawLayer { l in l.opacity = m.me && !m.hot ? 0.5 : 0.75; l.addFilter(.blur(radius: 5)); l.fill(d, with: .color(tint.color)) }
                    }
                    c.fill(d, with: .linearGradient(Gradient(stops: [.init(color: head.color((m.hot ? 0.95 : 0.85) * m.k), location: 0), .init(color: tint.base.color(0.32 * m.k), location: 0.35), .init(color: tint.base.color(0), location: 1)]),
                                                    startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)))
                }
            }
        }
    }
}
