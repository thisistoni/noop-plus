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
        return abs(p) < 3 ? "This week is like your usual." : "The last 7 days were \(abs(p))% \(p > 0 ? "harder" : "easier") than your usual."
    }
    var advice: String {
        switch state {
        case .easy: "Good for a rest week. If it stays like this, fitness slowly goes."
        case .steady: "Enough to hold your fitness."
        case .building: "Fitness grows here. Keep an eye on your recovery."
        case .steep: "Faster than your body is used to. An easier day or two lets it catch up."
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
                Row("The line", "Your last 7 days against the last six weeks", first: true)
                Row("Between the dotted lines", "What you’re used to")
                Row("Amber", "More than you’re used to. Give your body time to adapt")
            } else { PageTitle("Not enough days yet.", "This needs about three weeks with your strap.") }
        }
    }
}

struct LoadChart: View {
    let l: Load
    var tall: CGFloat = 96
    @State private var at: Int?
    var body: some View {
        // Each day as a share of what was usual then, so the usual stays in one place.
        let s = Array(l.spots.suffix(84)), v = s.map { $0.week / max(1, $0.usual) }, n = CGFloat(max(1, s.count - 1))
        let lo = min(0.5, v.min() ?? 0), hi = max(1.5, v.max() ?? 2), y = { (r: Double) in CGFloat((r - lo) / (hi - lo)) }, big = tall > 100
        let sel = at.flatMap { s.indices.contains($0) ? s[$0] : nil }
        VStack(alignment: .leading, spacing: 0) {
            if big {
                Text(sel.map { "\($0.day.short): \(Int(($0.week / max(1, $0.usual) * 100).rounded()))% of your usual load" } ?? "Last \(s.count / 7) weeks").font(.g(15)).monospacedDigit().foregroundStyle(sel == nil ? C.grey : .white).padding(.bottom, 24)
            }
            GeometryReader { g in
                let w = g.size.width - (big ? 48 : 6), h = g.size.height
                ForEach([1.3, 0.8], id: \.self) { r in
                    Dotted(y: (1 - y(r)) * h).frame(width: w)
                    if big { Text("\(Int(r * 100))%").font(.g(13, .medium)).foregroundStyle(C.grey).fixedSize().frame(width: 60, alignment: .trailing).position(x: g.size.width - 30, y: (1 - y(r)) * h) }
                }
                Glow(token: v, at: v.enumerated().map { CGPoint(x: CGFloat($0) / n, y: y($1)) }, usual: -1...y(1.3), big: big, pick: at).frame(width: w)
                if big { Scrub { f in let k = f.map { min(s.count - 1, max(0, Int(($0 * g.size.width / w * n).rounded()))) }; if k != at { if k != nil { Haptic.tick() }; at = k } } }
            }
            .frame(height: tall)
            if big {
                // A date every three weeks back from today, under its place on the line.
                GeometryReader { g in
                    ForEach(Array(stride(from: s.count - 1, through: 8, by: -21)), id: \.self) { i in
                        let w = g.size.width - 48, today = i == s.count - 1
                        Text(today ? "Today" : Fmt.string(s[i].day.date, "d MMM")).font(.g(13)).foregroundStyle(C.grey).fixedSize()
                            .position(x: min(CGFloat(i) / n * w, w - 10), y: 8)
                    }
                }
                .frame(height: 16).padding(.top, 14).dynamicTypeSize(...DynamicTypeSize.large)
            }
        }
        .accessibilityElement().accessibilityLabel("Training load. \(l.title). \(l.line)")
    }
}
