import StrandAnalytics
import SwiftUI

/// How hard the last week was next to the last six, day by day.
struct Load {
    struct Spot { let day: Day, week: Double, usual: Double }
    enum State { case easy, steady, building, steep }
    let spots: [Spot]                        // oldest first
    var now: Spot { spots.last! }
    var ratio: Double { now.week / max(1, now.usual) }
    var state: State { ratio < 0.8 ? .easy : ratio <= 1.1 ? .steady : ratio <= 1.3 ? .building : .steep }
    var title: String { switch state { case .easy: "Easing off"; case .steady: ratio < 0.9 ? "A little lighter" : "Steady"; case .building: "Building up"; case .steep: "Rising fast" } }
    var line: String {
        let p = Int(((ratio - 1) * 100).rounded())
        return abs(p) < 3 ? "The last week was like your last six." : "The last week was \(abs(p))% \(p > 0 ? "harder" : "easier") than your last six."
    }
    var advice: String {
        switch state {
        case .easy: "Good for a rest week. If it stays like this, fitness slowly goes."
        case .steady: "Enough to keep what you have."
        case .building: "Fitness grows here. Keep an eye on your recovery."
        case .steep: "Your body has little time to adapt. Plan an easier day or two."
        }
    }
}

@MainActor extension DayStore {
    /// Strain is logarithmic, so it goes back to points first. Twice the points is twice the work.
    static func points(_ strain: Double) -> Double { pow(7201, strain / 100) - 1 }
    var load: Load? {
        let d = days.prefix(400).reversed().drop { strain($0) == nil }
        guard d.count >= 21, d.filter({ strain($0) != nil }).count * 10 >= d.count * 6 else { return nil }
        var week = 0.0, usual = 0.0, out: [Load.Spot] = []
        let first = d.prefix(14).compactMap { strain($0) }.map(Self.points), seed = first.reduce(0, +) / Double(max(1, first.count)); week = seed; usual = seed
        for x in d {
            // Today isn't over, so it only counts once it's above what the day would usually bring.
            guard let s = strain(x).map(Self.points) ?? (x.offset == 0 ? nil : usual), x.offset > 0 || s > week else { continue }
            week += (s - week) * (1 - exp(-1 / 7)); usual += (s - usual) * (1 - exp(-1 / 42)); out.append(.init(day: x, week: week, usual: usual))
        }
        return out.count > 14 ? Load(spots: out) : nil
    }
}

struct LoadView: View {
    @EnvironmentObject private var store: DayStore
    var body: some View {
        Page { BackHeader("Training") } content: {
            if let l = store.load {
                PageTitle(l.title + ".", l.line)
                LoadChart(l: l, tall: 220).padding(.top, 24)
                Text(l.advice).font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 22)
                Section2("How to read it")
                Row("The line", "How much you did in the last 7 days. Recent days count most", first: true)
                Row("The grey area", "80 to 130% of your usual load over six weeks")
                Row("Above it", "More than you’re used to, so injuries and bad recovery get likelier")
                Row("Below it", "Less than you’re used to, so you rest but lose a little fitness over time")
            } else { PageTitle("Not enough days yet.", "This needs about three weeks with your strap.") }
        }
    }
}

struct LoadChart: View {
    let l: Load
    var tall: CGFloat = 96
    @State private var at: Int?
    var body: some View {
        let s = Array(l.spots.suffix(84)), top = s.map { max($0.week, $0.usual * 1.3) }.max() ?? 1, n = CGFloat(max(1, s.count - 1))
        let sel = at.flatMap { s.indices.contains($0) ? s[$0] : nil }
        VStack(alignment: .leading, spacing: 0) {
            if tall > 100 {
                Text(sel.map { "\($0.day.short): \(Int(($0.week / max(1, $0.usual) * 100).rounded()))% of your usual load" } ?? "Last \(s.count / 7) weeks").font(.g(15)).monospacedDigit().foregroundStyle(sel == nil ? C.grey : .white).padding(.bottom, 14)
            }
            GeometryReader { g in
                let w = g.size.width - 8, h = g.size.height, y = { (v: Double) in h - CGFloat(v / top) * h }
                Canvas { c, _ in
                    var p = Path()
                    for (i, x) in s.enumerated() { let q = CGPoint(x: CGFloat(i) / n * w, y: y(x.usual * 1.3)); i == 0 ? p.move(to: q) : p.addLine(to: q) }
                    for (i, x) in s.enumerated().reversed() { p.addLine(to: CGPoint(x: CGFloat(i) / n * w, y: y(x.usual * 0.8))) }
                    p.closeSubpath(); c.fill(p, with: .color(Color(hex: 0x1A1E25)))
                }
                Dots(s.map { Int($0.week) }) { z in
                    s.enumerated().map { i, x in let last = i == s.count - 1
                        return Dot(x: CGFloat(i) / n * (z.width - 8), y: z.height - CGFloat(x.week / top) * z.height, r: last ? 6 : 2.3, c: last ? .pure : x.week > x.usual * 1.3 ? .amber : .slate, delay: Double(i) * 0.005) }
                }
                if let a = at, s.indices.contains(a) { Circle().stroke(.white, lineWidth: 2).frame(width: 16, height: 16).position(x: CGFloat(a) / n * w, y: y(s[a].week)) }
                if tall > 100 { Scrub { f in let k = f.map { min(s.count - 1, max(0, Int(($0 * n).rounded()))) }; if k != at { if k != nil { Haptic.tick() }; at = k } } }
            }
            .frame(height: tall)
        }
        .accessibilityElement().accessibilityLabel("Training load. \(l.title). \(l.line)")
    }
}
