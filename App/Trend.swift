import StrandAnalytics
import SwiftUI

/// Week, month or year, under a chart.
struct RangePicker: View {
    @Binding var days: Int
    var body: some View {
        HStack(spacing: 0) {
            ForEach([(7, "Week"), (30, "Month"), (365, "Year")], id: \.0) { n, t in
                Button { Haptic.tick(); days = n } label: {
                    Text(t).font(.g(15, .semi)).frame(maxWidth: .infinity).frame(height: 44)
                        .background(days == n ? .white : .clear, in: Capsule()).foregroundStyle(days == n ? .black : C.grey)
                }
                .buttonStyle(Press()).accessibilityAddTraits(days == n ? .isSelected : [])
            }
        }
        .animation(.snappy(duration: 0.25), value: days)
    }
}

/// One of the three scores over a week, a month or a year up to the day on the page: a column of dots a day, from 0 to 100.
/// The year has a column a week.
struct TrendSection: View {
    enum Score { case recovery, sleep, strain }
    let score: Score
    var offset = 0
    @EnvironmentObject private var store: DayStore
    @State private var days = 30
    @State private var at: Int?
    private struct Spot { let i: Int, v: Double, day: Day }

    private var name: String { switch score { case .recovery: "Recovery"; case .sleep: "Sleep score"; case .strain: "Strain" } }
    private func value(_ d: Day) -> Double? {
        switch score { case .recovery: d.recovery.map(Double.init); case .sleep: d.sleepScore; case .strain: store.strain(d) }
    }
    /// Counted in the averages. Today's strain is still building up, so it's drawn but not counted.
    private func counted(_ back: Int) -> Double? {
        store.day(offset + back).flatMap { d in score == .strain && d.offset == 0 ? nil : value(d) }
    }
    private var places: Int { days == 365 ? min(52, max(8, (store.oldest - offset) / 7 + 1)) : days }
    private var spots: [Spot] {
        let n = places
        if days < 365 { return (0..<n).compactMap { i in store.day(offset + n - 1 - i).flatMap { d in value(d).map { Spot(i: i, v: $0, day: d) } } } }
        return (0..<n).compactMap { i in
            let from = (n - 1 - i) * 7, v = (from..<from + 7).compactMap(counted)
            guard !v.isEmpty, let d = store.day(min(store.oldest, offset + from + 6)) else { return nil }
            return Spot(i: i, v: v.reduce(0, +) / Double(v.count), day: d)
        }
    }
    private func said(_ s: Spot) -> String {
        let when = days == 365 ? "Week of \(Fmt.string(s.day.date, "d MMM"))" : s.day.short
        return "\(when), \(Int(s.v.rounded()))\(score == .strain && days < 365 && s.day.offset == 0 ? " so far" : "")"
    }
    private func summary(_ t: ScoreTrend) -> String {
        let a = "Average \(Int(t.average.rounded()))"
        guard let c = t.change else { return a }
        let span = days == 7 ? "week" : days == 30 ? "month" : "year"
        return a + (c == 0 ? ", the same as the \(span) before" : ", \(abs(c)) \(c > 0 ? "more" : "less") than the \(span) before")
    }
    private func tint(_ v: Double) -> RGB {
        switch score { case .recovery: .recovery(Int(v.rounded())); case .sleep: .blue; case .strain: .amber }
    }
    /// Where in time a few of the columns are, the newest always among them.
    private var ticks: [(i: Int, t: String)] {
        let n = places, f = days == 365 ? "MMM" : days == 7 ? "EEE" : "d MMM"
        return stride(from: n - 1, through: 0, by: -(days == 7 ? 1 : max(1, (n + 2) / 4))).map { i in
            let back = offset + (n - 1 - i) * (days == 365 ? 7 : 1)
            return (i, back == 0 ? (days == 365 ? "Now" : "Today") : Fmt.string(Calendar.current.date(byAdding: .day, value: -back, to: Date())!, f))
        }
    }

    var body: some View {
        let p = spots, n = places, sel = at.flatMap { a in p.first { $0.i == a } }
        if store.oldest >= 6, let t = ScoreTrend(now: (0..<days).map(counted), before: (days..<2 * days).map(counted)) {
            Section2("\(name) over time")
            Text(sel.map(said) ?? summary(t)).font(.g(15)).foregroundStyle(sel == nil ? C.grey : .white).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8).dynamicTypeSize(...DynamicTypeSize.large)
            GeometryReader { g in
                let w = g.size.width - ReadingChart.gutter, h = g.size.height, col = w / CGFloat(n), x = { (i: Int) in (CGFloat(i) + 0.5) * col }
                let rows = 20, pitch = h / CGFloat(rows), y = { (v: Double) in h - CGFloat(v) / 100 * h }, avg = y(t.average)
                Dotted(y: y(100)).frame(width: w)
                Dots("\(score)\(offset)\(n)\(p.map { "\($0.i):\(Int($0.v))" })\(at ?? -1)\(Int(w))") { _ in
                    p.flatMap { s -> [Dot] in
                        let c = tint(s.v), lit = max(1, Int((s.v / 100 * Double(rows)).rounded())), k = at.map { $0 == s.i ? 1 : 0.4 } ?? 1.0
                        return (0..<lit).map { j in
                            let up = Double(j + 1) / Double(lit)
                            return Dot(x: x(s.i), y: h - (CGFloat(j) + 0.5) * pitch, r: min(3.2, col * 0.36), c: c.times((0.25 + 0.75 * up * up) * k), delay: Double(s.i) * 0.4 / Double(n) + Double(j) * 0.015)
                        }
                    }
                }
                .frame(width: w)
                Path { $0.move(to: CGPoint(x: 0, y: avg)); $0.addLine(to: CGPoint(x: w, y: avg)) }
                    .stroke(.white.opacity(0.75), style: .init(lineWidth: 1.8, lineCap: .round, dash: [0.01, 6])).allowsHitTesting(false)
                Group {
                    if avg > 18 { Text("100").position(x: g.size.width - ReadingChart.gutter / 2 + 4, y: 0) }
                    Text("\(Int(t.average.rounded()))").foregroundStyle(.white).position(x: g.size.width - ReadingChart.gutter / 2 + 4, y: avg)
                    if avg < h - 18 { Text("0").position(x: g.size.width - ReadingChart.gutter / 2 + 4, y: h) }
                }
                .font(.g(13, .medium)).foregroundStyle(C.grey)
                ForEach(ticks, id: \.i) { t in
                    let half = CGFloat(t.t.count) * 4
                    Text(t.t).font(.g(13)).foregroundStyle(t.i == n - 1 ? .white : C.grey).fixedSize().position(x: min(max(half, x(t.i)), w - half + 8), y: h + 22)
                }
                Scrub { f in
                    let k = f.flatMap { f in p.min { abs(x($0.i) - f * w) < abs(x($1.i) - f * w) }?.i }
                    if k != at { if k != nil { Haptic.tick() }; at = k }
                }
                .frame(width: w)
            }
            .frame(height: 160).padding(.top, 22).padding(.bottom, 34).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityElement().accessibilityLabel("\(name) over time. \(summary(t)).")
            .onChange(of: days) { at = nil }.onChange(of: offset) { at = nil }
            RangePicker(days: $days).padding(.top, 14)
            #if DEBUG
                .onAppear { if let r = Debug.arg("--range").flatMap({ Int($0) }) { days = r }; if let k = Debug.arg("--pick").flatMap({ Int($0) }) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { at = k } } }
            #endif
        }
    }
}
