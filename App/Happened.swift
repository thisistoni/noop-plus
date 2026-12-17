import StrandAnalytics
import SwiftUI
import WhoopStore

/// What was going on through a stretch of the day: sleep, naps, workouts and what was logged.
/// The Stress chart and Today's heart rate chart mark it the same way, and say it the same way under the finger.
struct Happened: Equatable {
    enum Kind { case sleep, nap, workout }
    struct Span: Equatable { let from: Int, to: Int, kind: Kind, name: String, glyph: Glyph; var strain: Int? }
    struct Logged: Equatable { let at: Int, name: String, glyph: Glyph }
    var spans: [Span] = [], logged: [Logged] = []

    /// The span that covers most of `t ..< t + step`, if any covers half of it.
    func span(_ t: Int, _ step: Int) -> Span? {
        spans.map { ($0, min($0.to, t + step) - max($0.from, t)) }.filter { $0.1 * 2 >= min(step, $0.0.to - $0.0.from) && $0.1 > 0 }.max { $0.1 < $1.1 }?.0
    }
    /// What was logged in `t ..< t + step`, by name, each once.
    func logged(_ t: Int, _ step: Int) -> [String] {
        logged.filter { $0.at >= t && $0.at < t + step }.map(\.name).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    /// "Cycling", "Asleep", "Napping": what the stretch was, if it was one of these.
    static func say(_ s: Span) -> String { s.kind == .sleep ? "Asleep" : s.kind == .nap ? "Napping" : s.name }
}

@MainActor extension DayStore {
    /// Everything that happened between `from` and `to`.
    func happened(from: Int, to: Int, workouts: [WorkoutRow]? = nil) -> Happened {
        var h = Happened(), now = Int(Date().timeIntervalSince1970)
        for d in days.prefix(40) {
            if let n = d.night, n.end > from, n.start < to { h.spans.append(.init(from: n.start, to: n.end, kind: .sleep, name: "Asleep", glyph: .moon)) }
            for n in d.naps where n.end > from && n.start < to { h.spans.append(.init(from: n.start, to: n.end, kind: .nap, name: "Nap", glyph: .moon)) }
        }
        for w in workouts ?? self.workouts.map(\.row) where w.endTs > from && w.startTs < min(to, now) {
            h.spans.append(.init(from: w.startTs, to: w.endTs, kind: .workout, name: Say.sport(w.sport), glyph: .sport(w.sport), strain: w.strain.map { Int($0.rounded()) }))
        }
        h.spans.sort { $0.from < $1.from }
        h.logged = model.moments.map { Int($0.timeIntervalSince1970) }.filter { $0 >= from && $0 < to }.sorted().map { t in
            let n = Moments.shared.note(Date(timeIntervalSince1970: Double(t))), tag = n.isEmpty ? "" : Tags.shared.tag(n)
            return .init(at: t, name: tag.isEmpty ? "a moment" : tag.lowercased(), glyph: tag.isEmpty ? .mark : .logged(tag))
        }
        return h
    }
}

/// The lane above a chart: a moon over sleep, the sport over a workout, a small mark for what was logged,
/// and a number where several crowd together. Their stretches run faintly along its floor.
struct HappenedLane: View {
    let h: Happened, from: Int, to: Int
    static let height: CGFloat = 30
    private struct Item { let x: CGFloat, glyph: Glyph, col: Color, size: CGFloat }

    var body: some View {
        Canvas { c, s in
            let w = s.width, len = CGFloat(max(1, to - from)), x = { (t: Int) in CGFloat(t - from) / len * w }, floor = s.height - 3
            var items: [Item] = []
            for sp in h.spans {
                let a = max(0, x(sp.from)), b = min(w, x(sp.to)); guard b > a else { continue }
                let col = sp.kind == .workout ? C.amber : C.blue
                var X = a + 1.5
                while X <= b - 1 { c.fill(Path(ellipseIn: CGRect(x: X - 0.8, y: floor - 0.8, width: 1.6, height: 1.6)), with: .color(col.opacity(0.7))); X += 3 }
                items.append(Item(x: (a + b) / 2, glyph: sp.glyph, col: sp.kind == .workout ? C.amber : C.blue, size: sp.kind == .nap ? 13 : sp.kind == .workout ? 17 : 15))
            }
            for l in h.logged {
                let X = x(l.at); guard X >= 0, X <= w else { continue }
                c.fill(Path(ellipseIn: CGRect(x: X - 1.3, y: floor - 1.3, width: 2.6, height: 2.6)), with: .color(C.grey))
                items.append(Item(x: X, glyph: l.glyph, col: C.sub, size: 14))
            }
            for g in Usual.crowd(items.map { Double($0.x) }, gap: 20) {
                let mid = min(w - 9, max(9, g.map { items[$0].x }.reduce(0, +) / CGFloat(g.count))), y = floor - 13
                if g.count == 1 { let i = items[g[0]]; i.glyph.draw(c, at: CGPoint(x: mid, y: y), size: i.size, color: i.col) } else {
                    c.fill(Path(ellipseIn: CGRect(x: mid - 9, y: y - 9, width: 18, height: 18)), with: .color(Color(hex: 0x1C2027)))
                    c.draw(Text("\(g.count)").font(.fixed(11.5, .medium)).foregroundColor(.white), at: CGPoint(x: mid, y: y + 0.5))
                }
            }
        }
        .frame(height: Self.height).allowsHitTesting(false).accessibilityHidden(true)
    }
}
