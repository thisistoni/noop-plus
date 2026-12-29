import SwiftUI

/// A page's one big score: our sign as a dial. Its seeds light up clockwise from the top as far as the score goes, in the
/// score's own colour, with the number in the middle. It fills when it first shows and travels when the day changes.
/// At rest nothing is redrawn.
struct ScoreDisc: View {
    let value: Int?                             // 0 to 100, nil while there's none
    let name: String
    let col: RGB
    var aim: ClosedRange<Int>?
    var learning: Int?                          // nights in so far, while recovery learns your normal
    var waits = false                           // for the opening's cover to lift
    static let size: CGFloat = 264
    @State private var p = 0.0
    @State private var shown = false
    @State private var tint: RGB?
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack {
            SeedDial(p: p, col: tint ?? col, has: value != nil && learning == nil, aim: aim.map { Double($0.lowerBound) / 100...Double($0.upperBound) / 100 })
                .frame(width: Self.size * SeedDial.room, height: Self.size * SeedDial.room)
            VStack(spacing: 0) {
                if let n = learning {
                    HStack(spacing: 11) {
                        ForEach(0..<4, id: \.self) { i in
                            Circle().fill(i < n ? .white : RGB.slate.times(0.5).color).frame(width: 13, height: 13).scaleEffect(i < n ? 1 : 0.62)
                        }
                    }
                    .frame(height: 74)
                } else {
                    Text(tight: value.map(String.init) ?? "–", -3.6).font(.fixed(78)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText()).frame(height: 74)
                }
                Text(name).font(.fixed(17, .medium))
            }
            .frame(width: Self.size * 0.56).opacity(shown ? 1 : 0).offset(y: shown ? 0 : 6)
        }
        .frame(width: Self.size, height: Self.size).frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name) \(value.map(String.init) ?? "not available")")
        .onAppear { if !waits || Curtain.shared.open { start() } }
        .onChange(of: Curtain.shared.open) { if $1, waits { start() } }
        .onChange(of: value) { if shown { withAnimation(calm ? nil : .spring(duration: 0.9, bounce: 0.1)) { p = target } } }
        .onChange(of: col) { withAnimation(calm ? nil : .easeInOut(duration: 0.5)) { tint = col } }
    }
    private var target: Double { Double(min(100, max(0, value ?? 0))) / 100 }
    private func start() {
        guard !shown else { return }
        tint = col
        if calm { p = target; shown = true; return }
        withAnimation(.easeOut(duration: 0.6).delay(0.2)) { shown = true }
        withAnimation(.spring(duration: 1.3, bounce: 0.1).delay(0.1)) { p = target }
    }
}

/// The dial itself, redrawn on every step of an animation and never in between.
struct SeedDial: View, Animatable {
    var p: Double, col: RGB
    var has = true
    var aim: ClosedRange<Double>?
    static let room: CGFloat = 1.36             // the canvas against the dial; the rest is for its glow

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { .init(p, .init(col.r, .init(col.g, col.b))) }
        set { p = newValue.first; col.r = newValue.second.first; col.g = newValue.second.second.first; col.b = newValue.second.second.second }
    }

    private struct Seed { let x, y, r, f: Double }
    /// The outer part of the sign; its middle is left free for the number. `f` is how far round a seed sits, 0 to 1 from the top.
    private static let seeds: [Seed] = (0..<300).compactMap { i in
        let (a, d) = Mark.seed(i, 300)
        guard d > 0.63 else { return nil }
        var f = (a + .pi / 2).truncatingRemainder(dividingBy: 2 * .pi) / (2 * .pi); if f < 0 { f += 1 }
        return Seed(x: cos(a) * d, y: sin(a) * d, r: 0.012 + 0.036 * pow((d - 0.63) / 0.37, 0.8), f: f)
    }

    var body: some View {
        Canvas { c, s in
            let R = min(s.width, s.height) / Self.room / 2 * 0.95, m = CGPoint(x: s.width / 2, y: s.height / 2)
            func circle(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: m.x + x * R - r, y: m.y + y * R - r, width: 2 * r, height: 2 * r)) }
            let full = has ? min(1, max(0, p)) : 0
            if full > 0.004 {
                var arc = Path()
                arc.addArc(center: m, radius: R * 0.86, startAngle: .radians(-.pi / 2), endAngle: .radians(-.pi / 2 + full * 2 * .pi), clockwise: false)
                c.drawLayer { l in
                    l.opacity = 0.42; l.addFilter(.blur(radius: R * 0.15))
                    l.stroke(arc, with: .color(col.color), style: .init(lineWidth: R * 0.2, lineCap: .round))
                }
            }
            for q in Self.seeds {
                // Each seed comes on over the last bit of the way, so the end is a soft edge and not a cut.
                let on = full <= 0 ? 0 : min(1, max(0, (full - q.f) / 0.02 + (full >= 1 ? 1 : 0)))
                let near = max(0, 1 - (full - q.f) / max(0.12, full * 0.45))        // brightest where the score ends
                let light = col.times(0.5 + 0.5 * min(1, q.f / max(full, 0.01))).mix(.pure, 0.35 * near)
                c.fill(circle(q.x, q.y, R * q.r * (0.5 + 0.5 * on)), with: .color(RGB.track.times(0.85).mix(light, on).color))
            }
            if let aim {
                var t = Path()
                let n = max(1, Int(((aim.upperBound - aim.lowerBound) * 2 * .pi * R * 1.08 / 6).rounded()))
                for i in 0...n {
                    let a = (aim.lowerBound + (aim.upperBound - aim.lowerBound) * Double(i) / Double(n)) * 2 * .pi - .pi / 2
                    t.addPath(circle(cos(a) * 1.08, sin(a) * 1.08, 1.5))
                }
                c.fill(t, with: .color(RGB.amber.times(0.8).color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The top of a page about one score: the dial, and one sentence under it.
struct Hero: View {
    let value: Int?, name: String, line: String, col: RGB
    var aim: ClosedRange<Int>?
    var info: (() -> Void)?
    var body: some View {
        VStack(spacing: 14) {
            ScoreDisc(value: value, name: name, col: col, aim: aim)
                .overlay(alignment: .topTrailing) {
                    if let info {
                        Button(action: info) { InfoGlyph(size: 24).frame(width: 44, height: 44) }
                            .buttonStyle(Press()).accessibilityLabel("How this is calculated").offset(x: 10, y: -6)
                    }
                }
            Text(line).font(.g(17)).foregroundStyle(C.sub).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
        .padding(.top, 20)
    }
}
