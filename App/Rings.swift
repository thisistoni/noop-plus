import SwiftUI

/// Lifts with the opening, so the rings fill where they can be seen and not under the cover.
@MainActor @Observable final class Curtain {
    static let shared = Curtain()
    var open = false
}

/// One of the three scores as a ring of light, with its number inside. It fills when it first shows,
/// and travels from one value to the next when the day changes. At rest nothing is redrawn.
struct ScoreRing: View {
    let value: Int?                             // 0 to 100, nil while there's none
    let col: RGB
    var aim: ClosedRange<Int>?
    var learning: Int?                          // nights in so far, while recovery learns your normal
    var order = 0                               // each ring starts a little after the one before
    var waits = true
    var size: CGFloat = 36                      // of the number
    @State private var p = 0.0
    @State private var lit = 0.0
    @State private var shown = false
    @State private var tint: RGB?
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            LightRing(p: p, lit: lit, col: tint ?? col, has: value != nil && learning == nil, aim: aim.map { Double($0.lowerBound) / 100...Double($0.upperBound) / 100 })
                .frame(width: d * 1.4, height: d * 1.4).position(x: g.size.width / 2, y: g.size.height / 2)
            Group {
                if let n = learning {
                    HStack(spacing: d * 0.05) {
                        ForEach(0..<4, id: \.self) { i in
                            Circle().fill(i < n ? .white : RGB.slate.times(0.5).color).frame(width: d * 0.064, height: d * 0.064)
                                .scaleEffect(i < n ? 1 : 0.62).animation(calm ? nil : .spring(duration: 0.5, bounce: 0.4).delay(Double(i) * 0.06), value: n)
                        }
                    }
                } else {
                    Text(tight: value.map(String.init) ?? "–", -size * 0.045).font(.fixed(size)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText()).padding(.horizontal, d * 0.16)
                }
            }
            .frame(width: g.size.width, height: g.size.height).opacity(shown ? 1 : 0).offset(y: shown ? 0 : 6)
        }
        .aspectRatio(1, contentMode: .fit).allowsHitTesting(false)
        .onAppear { if !waits || Curtain.shared.open { start() } }
        .onChange(of: Curtain.shared.open) { if $1, waits { start() } }
        .onChange(of: value) { o, v in move(from: o) }
        .onChange(of: col) { withAnimation(calm ? nil : .easeInOut(duration: 0.5)) { tint = col } }
    }

    private var target: Double { Double(min(100, max(0, value ?? 0))) / 100 }
    private func start() {
        guard !shown else { return }
        tint = col
        if calm { p = target; lit = value == nil ? 0 : 1; shown = true; return }
        let wait = 0.12 + Double(order) * 0.08
        withAnimation(.easeOut(duration: 0.6).delay(wait + 0.13)) { shown = true }
        withAnimation(.spring(duration: 1.1, bounce: 0.12).delay(wait)) { p = target }
        if value != nil { withAnimation(.spring(duration: 0.45, bounce: 0.4).delay(wait + 0.85)) { lit = 1 } }
    }
    /// From the old value to the new one. A ring that had none fills from the top, as on first sight.
    private func move(from old: Int?) {
        guard shown else { return }
        if calm { p = target; lit = value == nil ? 0 : 1; return }
        if old == nil || value == nil {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { p = 0; lit = 0 }
        }
        withAnimation(.spring(duration: 0.9, bounce: 0.1).delay(Double(order) * 0.05)) { p = target }
        if value != nil, lit < 1 { withAnimation(.spring(duration: 0.45, bounce: 0.4).delay(0.7)) { lit = 1 } }
    }
}

/// The ring itself, redrawn on every step of an animation and never in between.
struct LightRing: View, Animatable {
    var p: Double, lit: Double, col: RGB
    var has = true
    var aim: ClosedRange<Double>?

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { .init(.init(p, lit), .init(col.r, .init(col.g, col.b))) }
        set { p = newValue.first.first; lit = newValue.first.second; col.r = newValue.second.first; col.g = newValue.second.second.first; col.b = newValue.second.second.second }
    }
    var body: some View {
        // The ring is the middle 1 / 1.4 of the canvas; the rest is room for its glow.
        Canvas { c, s in
            let d = min(s.width, s.height) / 1.4
            RingArt.draw(c, CGRect(x: (s.width - d) / 2, y: (s.height - d) / 2, width: d, height: d), p: has ? p : nil, lit: lit, .init(col: col, aim: aim))
        }
        .accessibilityHidden(true)
    }
}
