import SwiftUI

struct RecoveryView: View {
    let offset: Int
    @EnvironmentObject private var store: DayStore
    @State private var sheet: How?
    @State private var poster: Poster?
    @ObservedObject private var insights = Insights.shared

    var body: some View {
        let pic = store.day(offset).flatMap { Poster.day($0, store) }
        Page { HStack { BackButton(store.day(offset)?.short ?? "Back"); Spacer(); if let pic { ShareIcon { poster = pic } } } } content: {
            if let d = store.day(offset), let r = d.recovery {
                Hero(value: r, name: "Recovery", line: line(d, r), col: .recovery(r), info: d.terms.isEmpty ? nil : { sheet = .recovery(d) })
                if !d.terms.isEmpty {
                    Section2("What moved it")
                    Waterfall(steps: steps(d, r))
                }
                TrendSection(score: .recovery, offset: offset)
                HRVChart(d: d)
            } else if let d = store.day(offset) {
                Hero(value: nil, name: "Recovery", line: store.noScore(.recovery, d).line(.recovery, d), col: .slate, info: { sheet = .recovery(d) })
                TrendSection(score: .recovery, offset: offset)
            }
        }
        .formulaSheet($sheet).posterSheet($poster)
        .task(id: "\(offset) \(store.version)") { if let d = store.day(offset) { await store.lookWhy(d) } }
    }
    private func line(_ d: Day, _ r: Int) -> String {
        if let t = insights.line(.recovery, d) { return t }
        guard let a = store.average(offset) else { return "\(Say.state(r)) Your average needs four mornings." }
        return "\(Say.state(r)) " + (r == a ? "Right at your average." : "\(abs(r - a)) \(r < a ? "below" : "above") your average.")
    }

    /// Starts at a normal night, then puts in one real reading after the other, so the steps add up to the score.
    private func steps(_ d: Day, _ r: Int) -> [Waterfall.Step] {
        var z = 0.0, c = Int(DayStore.score(0).rounded())
        var out = [Waterfall.Step(name: "A normal night for you", value: "\(c)", from: 0, to: c, color: RGB(0x5A616C))]
        for t in d.terms {
            z += t.adds
            let n = Int(DayStore.score(z).rounded())
            out.append(.init(name: t.name, value: n == c ? "0" : Fmt.signed(Double(n - c)), detail: t.detail, from: min(c, n), to: max(c, n), color: Tint.of(t.name).base))
            c = n
        }
        out.append(.init(name: d.name, value: "\(r)", from: 0, to: r, color: .recovery(r)))
        return out
    }
}

/// Each reading in its own colour, lit over the part of the scale it moved the score by.
struct Waterfall: View {
    struct Step: Identifiable { let name: String, value: String; var detail = ""; let from: Int, to: Int; let color: RGB; var id: String { name } }
    let steps: [Step]
    var body: some View {
        let mid = steps.dropFirst().dropLast()
        let lo = Double((mid.map(\.from) + [steps.last!.to]).min()! - 14), hi = Double(steps.map(\.to).max()! + 4)
        ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.name).lineLimit(1)
                    // The reading itself and the usual one, as the stages have theirs on Sleep.
                    if !s.detail.isEmpty { Text(s.detail).font(.g(15)).foregroundStyle(C.grey).lineLimit(1).minimumScaleFactor(0.75) }
                    Spacer(minLength: 4); Text(s.value).fixedSize()
                }
                .font(.g(17, .medium)).monospacedDigit()
                DotBar(from: max(0, (Double(s.from) - lo) / (hi - lo)), to: (Double(s.to) - lo) / (hi - lo), col: s.color, order: i)
            }
            .padding(.vertical, 9).accessibilityElement(children: .combine)
        }
    }
}

/// A line through every morning. The dotted one is your normal.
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
                Text(at.flatMap { a in p.first { $0.i == a } }.map { "\($0.d.short), \(Int($0.v.rounded())) ms" } ?? (n == nil ? "ms" : "Dotted line is your normal")).foregroundStyle(C.grey).monospacedDigit()
            }
            .font(.g(15)).padding(.top, 28)
            GeometryReader { g in
                let y = { (v: Double, h: CGFloat) in h - CGFloat((v - lo) / (hi - lo)) * h }
                if let n { Dotted(y: y(n, g.size.height)).frame(width: g.size.width - 40) }
                Glow(token: "\(d.key)\(p.map(\.v))", at: p.map { CGPoint(x: CGFloat($0.i) / span, y: CGFloat(($0.v - lo) / (hi - lo))) }, tint: Signal.hrv.tint, pick: at.flatMap { a in p.firstIndex { $0.i == a } }).frame(width: g.size.width - 40)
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
