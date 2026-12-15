import SwiftUI

struct RecoveryView: View {
    let offset: Int
    @EnvironmentObject private var store: DayStore
    @State private var sheet: How?

    var body: some View {
        Page { BackHeader(store.day(offset)?.short ?? "Back") } content: {
            if let d = store.day(offset), let r = d.recovery {
                Headline(value: "\(r)", name: "Recovery", line: line(d, r), info: d.terms.isEmpty ? nil : { sheet = .recovery(d) })
                if !d.terms.isEmpty {
                    Section2("What moved it").padding(.top, -16)
                    Waterfall(steps: steps(d, r))
                }
                HRVChart(d: d)
            }
        }
        .formulaSheet($sheet)
    }
    private func line(_ d: Day, _ r: Int) -> String {
        guard let a = store.average(offset) else { return "\(Say.state(r)) Your average needs four mornings." }
        return "\(Say.state(r)) " + (r == a ? "Right at your average." : "\(abs(r - a)) \(r < a ? "below" : "above") your average.")
    }

    /// Starts at a normal night, then puts in one real reading after the other, so the steps add up to the score.
    private func steps(_ d: Day, _ r: Int) -> [Waterfall.Step] {
        var z = 0.0, c = Int(DayStore.score(0).rounded())
        var out = [Waterfall.Step(name: "A normal night for you", value: "\(c)", from: 0, to: c, color: C.faint)]
        for t in d.terms {
            z += t.adds
            let n = Int(DayStore.score(z).rounded())
            out.append(.init(name: t.name, value: n == c ? "0" : Fmt.signed(Double(n - c)), from: min(c, n), to: max(c, n), color: n < c ? C.runDown : C.recovered))
            c = n
        }
        if c != r {
            out.append(.init(name: "Normal has shifted since", value: Fmt.signed(Double(r - c)), from: min(c, r), to: max(c, r), color: C.steady))
        }
        out.append(.init(name: d.name, value: "\(r)", from: 0, to: r, color: .white))
        return out
    }
}

struct Waterfall: View {
    struct Step: Identifiable { let name: String, value: String; let from: Int, to: Int; let color: Color; var id: String { name } }
    let steps: [Step]
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        let mid = steps.dropFirst().dropLast()
        let lo = Double((mid.map(\.from) + [steps.last!.to]).min()! - 14), hi = Double(steps.map(\.to).max()! + 4)
        ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
            VStack(alignment: .leading, spacing: 5) {
                HStack { Text(s.name); Spacer(); Text(s.value).monospacedDigit() }.font(.g(17, .medium))
                GeometryReader { g in
                    let a = max(0, (Double(s.from) - lo) / (hi - lo)), b = (Double(s.to) - lo) / (hi - lo)
                    Rectangle().fill(s.color).frame(width: max(0.015, b - a) * g.size.width)
                        .scaleEffect(x: on ? 1 : 0, anchor: .leading).offset(x: a * g.size.width)
                        .animation(calm ? nil : .spring(duration: 0.6).delay(Double(i) * 0.06 + 0.16), value: on)
                }
                .frame(height: 22)
            }
            .padding(.vertical, 9).accessibilityElement(children: .combine)
        }
        .onAppear { on = true }
    }
}

/// One dot per morning. The dashed line is your normal.
struct HRVChart: View {
    let d: Day
    @EnvironmentObject private var store: DayStore
    @State private var at: Int?
    /// Three weeks, or less while there aren't that many nights.
    private var span: Int {
        min(20, max(6, (store.days.last { $0.hrvMorning != nil }?.offset ?? 0) - d.offset))
    }
    private var points: [(i: Int, v: Double, d: Day)] {
        let n = span
        return (0...n).compactMap { i in store.day(d.offset + n - i).flatMap { x in x.hrvMorning.map { (i, $0, x) } } }
    }
    var body: some View {
        let p = points, span = CGFloat(span)
        if p.count > 1, let last = p.last {
            let n = d.hrvNormal, vs = p.map(\.v) + (n.map { [$0] } ?? [])
            let lo = vs.min()! - 5, hi = vs.max()! + 5
            HStack(alignment: .firstTextBaseline) {
                Text("HRV each morning").font(.g(15, .semi))
                Spacer()
                Text(at.flatMap { a in p.first { $0.i == a } }.map { "\($0.d.short), \(Int($0.v.rounded())) ms" } ?? (n == nil ? "ms" : "Dashed line is your normal")).foregroundStyle(C.grey).monospacedDigit()
            }
            .font(.g(15)).padding(.top, 28)
            GeometryReader { g in
                let y = { (v: Double, h: CGFloat) in h - CGFloat((v - lo) / (hi - lo)) * h }
                Dots(d.key, under: { c, s, live in
                    if let n {
                        var l = Path(); l.move(to: .init(x: 0, y: y(n, s.height))); l.addLine(to: .init(x: s.width - 32, y: y(n, s.height)))
                        c.stroke(l, with: .color(Color(hex: 0x3B4049)), style: .init(lineWidth: 1, dash: [3.5, 3.5]))
                    }
                    var l = Path(); l.addLines(live); c.stroke(l, with: .color(C.pill), style: .init(lineWidth: 2, lineJoin: .round))
                }) { s in
                    p.map { Dot(x: CGFloat($0.i) * (s.width - 40) / span, y: y($0.v, s.height), r: $0.i == last.i ? 6 : 3.4, c: $0.i == last.i ? .pure : .slate, delay: Double($0.i) * 0.022) }
                }
                let e = y(last.v, g.size.height), m = n.map { y($0, g.size.height) }
                if let n, let m { Text("\(Int(n.rounded()))").font(.g(13, .medium)).foregroundStyle(C.grey).position(x: g.size.width - 10, y: m) }
                Text("\(Int(last.v.rounded()))").font(.g(15, .semi)).position(x: g.size.width - 10, y: m.map { abs(e - $0) < 17 ? $0 + (e <= $0 ? -17 : 17) : e } ?? e)
                Scrub { f in
                    let want = f.map { Int(($0 * g.size.width / (g.size.width - 40) * span).rounded()) }
                    let n = want.flatMap { w in p.min { abs($0.i - w) < abs($1.i - w) }?.i }
                    if n != at { if n != nil { Haptic.tick() }; at = n }
                }
            }
            .frame(height: 220).padding(.top, 14).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityElement().accessibilityLabel("HRV \(Int(last.v.rounded())) milliseconds\(n.map { ", normally \(Int($0.rounded()))" } ?? "")")
            HStack { Text(span == 20 ? "3 weeks ago" : "\(Int(span)) days before"); Spacer(); Text(d.name).padding(.trailing, 26) }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 12)
        }
    }
}
