import SwiftUI

/// A smooth line through every point. It never swings past a value, so it shows nothing that wasn't measured.
struct Curve {
    private(set) var p: [CGPoint]
    private var m: [CGFloat] = []

    init(_ points: [CGPoint]) {
        p = points
        guard p.count > 1 else { m = p.map { _ in 0 }; return }
        let d = (0..<p.count - 1).map { (p[$0 + 1].y - p[$0].y) / max(0.001, p[$0 + 1].x - p[$0].x) }
        m = p.indices.map { i in
            if i == 0 { return d[0] }
            if i == p.count - 1 { return d[i - 1] }
            return d[i - 1] * d[i] <= 0 ? 0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i])      // flat at every peak
        }
    }
    var path: Path {
        var l = Path(); guard let a = p.first else { return l }
        l.move(to: a)
        for i in 1..<max(1, p.count) {
            let w = (p[i].x - p[i - 1].x) / 3
            l.addCurve(to: p[i], control1: CGPoint(x: p[i - 1].x + w, y: p[i - 1].y + m[i - 1] * w), control2: CGPoint(x: p[i].x - w, y: p[i].y - m[i] * w))
        }
        return l
    }
    func y(_ x: CGFloat) -> CGFloat? {
        guard let a = p.first, let b = p.last, x >= a.x, x <= b.x else { return nil }
        guard let i = p.indices.dropFirst().first(where: { p[$0].x >= x }) else { return a.y }
        let h = p[i].x - p[i - 1].x; guard h > 0 else { return p[i].y }
        let t = (x - p[i - 1].x) / h, t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * p[i - 1].y + (t3 - 2 * t2 + t) * h * m[i - 1] + (3 * t2 - 2 * t3) * p[i].y + (t3 - t2) * h * m[i]
    }
}

/// A line of light over a field of dots that fades into the dark.
/// Within the usual range it's in its tint, white towards now. Where it leaves that range it turns amber, or white-hot for a reading.
struct Glow: View {
    let token: AnyHashable
    /// Both from 0 to 1. y grows upwards.
    let at: [CGPoint]
    var usual: ClosedRange<CGFloat>?
    var tint = Tint.plain
    /// Points that get a dot of their own, on top of the newest.
    var marks: [Int: RGB] = [:]
    var big = true
    /// The point under the finger.
    var pick: Int?
    /// The newest point lights up. Not for a stretch that's over, like a night.
    var end = true
    /// Another line to measure this one against, 0 to 1 like `at`. The field of dots ends a little above it and never goes on
    /// under it, so the dots show how far this line is ahead, and two kinds of dots never mix.
    var lane: [CGPoint] = []
    @State private var shown: CGFloat = 0
    /// The newest point lights up once the line has arrived there.
    @State private var lit = false
    @State private var run = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    private func place(_ s: CGSize) -> [CGPoint] { at.map { CGPoint(x: $0.x * s.width, y: (1 - $0.y) * s.height) } }
    /// 0 within the usual range, 1 well outside of it. `y` as on the screen.
    private func heat(_ y: CGFloat, _ h: CGFloat) -> CGFloat {
        guard let u = usual else { return 0 }
        let v = 1 - y / h, out = max(v - u.upperBound, u.lowerBound - v)
        return min(1, max(0, out * h / (big ? 5 : 2.5)))
    }
    /// 0 on the lane, 1 from 12 points away, soft in between.
    private static func clear(_ q: CGPoint, of l: [CGPoint]) -> CGFloat {
        guard l.count > 1 else { return 1 }
        var best = CGFloat.infinity
        for i in 1..<l.count where q.x > l[i - 1].x - 12 && q.x < l[i].x + 12 {
            let a = l[i - 1], b = l[i], dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
            let t = len > 0 ? min(1, max(0, ((q.x - a.x) * dx + (q.y - a.y) * dy) / len)) : 0
            best = min(best, hypot(q.x - a.x - t * dx, q.y - a.y - t * dy))
        }
        return min(1, max(0, (best - 5) / 7))
    }
    /// How high the lane is at `x`, as on the screen.
    private static func height(of l: [CGPoint], at x: CGFloat) -> CGFloat? {
        guard let a = l.first, let b = l.last, x >= a.x - 0.5, x <= b.x + 0.5 else { return nil }
        guard let i = l.indices.dropFirst().first(where: { l[$0].x >= x }) else { return b.y }
        let w = l[i].x - l[i - 1].x; return w > 0 ? l[i - 1].y + (l[i].y - l[i - 1].y) * min(1, max(0, (x - l[i - 1].x) / w)) : l[i].y
    }
    private static func mix(_ a: RGB, _ b: RGB, _ t: CGFloat) -> Color {
        Color(.sRGB, red: (a.r + (b.r - a.r) * t) / 255, green: (a.g + (b.g - a.g) * t) / 255, blue: (a.b + (b.b - a.b) * t) / 255)
    }
    private func shade(_ cool: RGB, _ h: CGFloat, _ pad: CGFloat) -> GraphicsContext.Shading {
        let n = 40
        return .linearGradient(Gradient(stops: (0...n).map { i in
            let t = CGFloat(i) / CGFloat(n); return .init(color: Self.mix(cool, tint.hot, heat(t * h, h)), location: t)
        }), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h))
    }

    var body: some View {
        let pad: CGFloat = 44, edge: CGFloat = 12
        ZStack {
            Canvas { c, full in
                let s = CGSize(width: full.width - 2 * pad, height: full.height - 2 * pad)
                c.translateBy(x: pad, y: pad)
                let l = Curve(place(s)), line = l.path, other = lane.map { CGPoint(x: $0.x * s.width, y: (1 - $0.y) * s.height) }
                // The field of dots, brightest right under the line.
                let g: CGFloat = big ? 7 : 5, r: CGFloat = big ? 1.5 : 1, n = Int(s.width / g), step = s.width / CGFloat(max(1, n)), deep = s.height * (big ? 0.95 : 1.15)
                for i in 0...n {
                    let x = CGFloat(i) * step; guard let top = l.y(min(x, l.p.last?.x ?? 0)), x <= (l.p.last?.x ?? 0) + 0.5 else { continue }
                    let hot = heat(top, s.height) * (reading ? 0.25 : 1), old = 0.45 + 0.55 * x / s.width, floor = Self.height(of: other, at: x)
                    var y = (top / g).rounded(.up) * g + (big ? 2 : 1)
                    while y <= s.height + (big ? 0 : 4) {
                        let d = max(0, 1 - (y - top) / deep), free = floor.map { $0 - y < 5 ? 0 : Self.clear(CGPoint(x: x, y: y), of: other) } ?? 1
                        if free > 0 { c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(Self.mix(tint.base, tint.hot, hot).opacity(max(0.2, pow(d, 1.6) * (big ? 0.95 : 0.8)) * old * free))) }
                        y += g
                    }
                }
                // Two soft layers of light, then the line itself. The past is a little darker.
                c.drawLayer { k in
                    k.drawLayer { b in b.opacity = 0.55; b.addFilter(.blur(radius: big ? 16 : 8)); b.stroke(line, with: shade(tint.deep, s.height, pad), style: .init(lineWidth: big ? 12 : 7, lineCap: .round, lineJoin: .round)) }
                    k.drawLayer { b in b.opacity = 0.6; b.addFilter(.blur(radius: big ? 5 : 2.5)); b.stroke(line, with: shade(tint.base, s.height, pad), style: .init(lineWidth: big ? 4.5 : 3, lineCap: .round, lineJoin: .round)) }
                    // Its colour in the past, and lighter towards now. Never grey.
                    k.stroke(line, with: shade(tint.base, s.height, pad), style: .init(lineWidth: big ? 2.5 : 2, lineCap: .round, lineJoin: .round))
                    k.drawLayer { b in
                        b.opacity = reading ? 0.55 : 1
                        b.stroke(line, with: shade(.pure, s.height, pad), style: .init(lineWidth: big ? 2.5 : 2, lineCap: .round, lineJoin: .round))
                        b.blendMode = .destinationIn
                        b.fill(Path(CGRect(x: -pad, y: -pad, width: full.width, height: full.height)), with: .linearGradient(Gradient(colors: [.white.opacity(0), .white]), startPoint: CGPoint(x: s.width * 0.1, y: 0), endPoint: CGPoint(x: s.width * 0.9, y: 0)))
                    }
                    for (i, tint) in marks where l.p.indices.contains(i) {
                        let q = l.p[i], r: CGFloat = big ? 4 : 2.6
                        k.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(Self.mix(tint, tint, 0)))
                    }
                    k.blendMode = .destinationIn
                    k.fill(Path(CGRect(x: -pad, y: -pad, width: full.width, height: full.height)), with: .linearGradient(Gradient(colors: [.white.opacity(0.7), .white]), startPoint: .zero, endPoint: CGPoint(x: s.width * 0.8, y: 0)))
                }
            }
            .padding(-pad)
            // It draws itself from left to right.
            .mask(alignment: .leading) {
                GeometryReader { g in
                    let w = g.size.width + 2 * pad
                    LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.75), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: w * 1.34, height: g.size.height + 2 * pad).offset(x: -pad - w * 1.34 * (1 - shown), y: -pad)
                }
            }
            GeometryReader { g in
                let p = place(g.size)
                if let i = pick, p.indices.contains(i) {
                    let q = p[i]
                    // What comes after the finger steps back. Only a little above and below the chart, so it never dims
                    // the line of text that says what's under the finger.
                    Rectangle().fill(.black.opacity(0.62)).frame(width: max(0, g.size.width - q.x + pad), height: g.size.height + 2 * edge).offset(x: q.x, y: -edge)
                    Rectangle().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom)).frame(width: 1, height: g.size.height + 2 * edge).position(x: q.x, y: g.size.height / 2)
                    light(heat(q.y, g.size.height) > 0, 6).position(q)
                } else if end, let q = p.last {
                    light(heat(q.y, g.size.height) > 0, big ? 6 : 4.2).position(q).opacity(lit ? 1 : 0).scaleEffect(lit ? 1 : 0.3, anchor: UnitPoint(x: q.x / max(1, g.size.width), y: q.y / max(1, g.size.height)))
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .onAppear(perform: draw)
        .onChange(of: token) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { shown = 0; lit = false }; draw() }
        .task(id: run) {
            guard run > 0, !lit else { return }
            try? await Task.sleep(for: .seconds(big ? 0.75 : 0.65))
            if !Task.isCancelled { withAnimation(.spring(duration: 0.45, bounce: 0.4)) { lit = true } }
        }
    }
    private func draw() {
        if calm { shown = 1; lit = true; return }
        run += 1
        withAnimation(.easeInOut(duration: big ? 1 : 0.9)) { shown = 1 }
    }
    /// A reading's newest point is white-hot outside the usual, a light version of its colour inside.
    private func light(_ hot: Bool, _ r: CGFloat) -> some View {
        let c = hot && !reading ? tint.hot.color : tint.color
        return Circle().fill(hot ? tint.hot.color : reading ? tint.base.mix(.pure, 0.6).color : .white).frame(width: 2 * r, height: 2 * r)
            .shadow(color: c.opacity(0.8), radius: r * 0.8).shadow(color: c.opacity(hot && reading ? 0.8 : 0.5), radius: r * 2.4)
    }
    private var reading: Bool { tint.hot == .pure }
}

/// A quiet line of fine dots across a chart.
struct Dotted: View {
    let y: CGFloat
    var body: some View {
        GeometryReader { g in
            Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: g.size.width, y: y)) }.stroke(C.faint, style: .init(lineWidth: 1.5, lineCap: .round, dash: [0.01, 6]))
        }
        .allowsHitTesting(false)
    }
}

/// A share of a whole as a row of dots, lit from `from` to `to` (both 0 to 1) over a quiet track of small ones.
struct DotBar: View {
    let from: Double, to: Double, col: RGB
    var order = 0                       // rows below start a little later
    var usual: ClosedRange<Double>?     // the usual stretch, as quiet dots where nothing is lit
    var body: some View {
        Dots("\(from) \(to) \(col.r) \(col.g) \(col.b) \(usual.map { "\($0)" } ?? "")") { s in
            let n = max(8, Int(s.width / 8.4)), step = s.width / CGFloat(n), first = min(n - 1, Int(from * Double(n)))
            return (0..<n).map { i in
                // Something to see even when the share is smaller than one dot.
                let m = (Double(i) + 0.5) / Double(n), on = (m >= from && m <= to) || (i == first && to > from)
                let quiet = !on && usual?.contains(m) == true
                return Dot(x: (CGFloat(i) + 0.5) * step, y: s.height / 2, r: on ? min(3.4, step * 0.4) : quiet ? 2.3 : 1.3, c: on ? col : quiet ? col.times(0.5) : .dim, delay: Double(order) * 0.06 + Double(i) * 0.008)
            }
        }
        .frame(height: 12)
    }
}
