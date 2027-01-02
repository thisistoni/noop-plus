import StrandAnalytics
import SwiftUI

/// Week, month or year, under a chart.
struct RangePicker: View {
    @Binding var days: Int
    var year = true
    var body: some View {
        HStack(spacing: 0) {
            ForEach([(7, "Week"), (30, "Month"), (365, "Year")].filter { year || $0.0 < 365 }, id: \.0) { n, t in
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

/// The days a chart over time stands for, up to the day on its page: a place a day, or a place a week over a year.
/// A year with less behind it starts where the history does.
struct Stretch {
    let days: Int, offset: Int, oldest: Int
    var weekly: Bool { days == 365 }
    var count: Int { weekly ? min(52, max(8, (oldest - offset) / 7 + 1)) : days }
    /// How many days before the page's day the days of place `i` are, newest first.
    func back(_ i: Int) -> Range<Int> { weekly ? (count - 1 - i) * 7..<(count - i) * 7 : (count - 1 - i)..<(count - i) }
    var word: String { days == 7 ? "week" : days == 30 ? "month" : "year" }
    private func date(_ i: Int) -> Date { Calendar.current.date(byAdding: .day, value: -(offset + back(i).lowerBound), to: Date())! }
    /// Every weekday, a date a week, or each month where it starts.
    var ticks: [(i: Int, t: String)] {
        if days == 7 { return (0..<count).map { ($0, Fmt.string(date($0), "EEE")) } }
        if !weekly { return stride(from: count - 1, through: 0, by: -7).map { ($0, Fmt.string(date($0), "d MMM")) } }
        let c = Calendar.current, starts = (1..<count).filter { c.component(.month, from: date($0)) != c.component(.month, from: date($0 - 1)) }
        let every = starts.count > 7 ? 2 : 1
        return starts.reversed().enumerated().filter { $0.offset % every == 0 }.map { ($0.element, Fmt.string(date($0.element), "MMM")) }
    }
    /// "Tue 3 Dec", or the week it was.
    func said(_ i: Int) -> String {
        if !weekly { return offset + back(i).lowerBound == 0 ? "Today" : Fmt.string(date(i), "EEE d MMM") }
        return "Week to \(Fmt.string(date(i), "d MMM"))"
    }
}

/// Plain columns over a scale with lines to read them by. A second, quiet column can stand behind each one, as what was needed
/// behind what was slept. Touch it to read one.
struct Columns: View {
    struct Bar: Equatable { let i: Int, v: Double, col: RGB; var behind: Double? }
    let bars: [Bar], count: Int, top: Double
    let grid: [(v: Double, t: String)], ticks: [(i: Int, t: String)]
    @Binding var at: Int?
    @State private var grow = 0.0
    @Environment(\.accessibilityReduceMotion) private var calm
    static let gutter: CGFloat = 38, behind = RGB(0x3A404B)

    var body: some View {
        GeometryReader { g in
            let w = g.size.width - Self.gutter, h = g.size.height, col = w / CGFloat(max(1, count)), x = { (i: Int) in (CGFloat(i) + 0.5) * col }
            ForEach(grid, id: \.v) { l in
                let y = h * (1 - l.v / top)
                Rectangle().fill(l.v == 0 ? RGB(0x3A404B).color : C.line).frame(width: w, height: 1).position(x: w / 2, y: y)
                Text(l.t).font(.g(13)).foregroundStyle(C.grey).fixedSize().frame(width: Self.gutter, alignment: .trailing).position(x: g.size.width - Self.gutter / 2, y: y)
            }
            Stand(bars: bars, count: count, top: top, at: at, grow: grow).frame(width: w, height: h)
            ForEach(ticks, id: \.i) { t in
                let half = CGFloat(t.t.count) * 3.8
                Text(t.t).font(.g(13)).foregroundStyle(t.i == at ? .white : C.grey).fixedSize().position(x: min(max(half, x(t.i)), w - half + 10), y: h + 20)
            }
            Scrub { f in
                let k = f.flatMap { f in bars.min { abs(x($0.i) - f * w) < abs(x($1.i) - f * w) }?.i }
                if k != at { if k != nil { Haptic.tick() }; at = k }
            }
            .frame(width: w)
        }
        .frame(height: 190).padding(.bottom, 32).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
        .onAppear { if calm { grow = 1 } else { withAnimation(.easeOut(duration: 0.7)) { grow = 1 } } }
        .onChange(of: count) { at = nil }
    }

    private struct Stand: View, Animatable {
        let bars: [Bar], count: Int, top: Double, at: Int?
        var grow: Double
        var animatableData: Double { get { grow } set { grow = newValue } }
        var body: some View {
            Canvas { c, s in
                let col = s.width / CGFloat(max(1, count)), wide = min(26, col * (count > 40 ? 0.72 : 0.66))
                func stand(_ b: Bar, _ v: Double) -> Path {
                    let h = max(3, s.height * CGFloat(min(1, v / top)) * CGFloat(grow)), r = min(wide / 2, 5, h)
                    return Path(roundedRect: CGRect(x: (CGFloat(b.i) + 0.5) * col - wide / 2, y: s.height - h, width: wide, height: h), cornerRadii: .init(topLeading: r, topTrailing: r))
                }
                for b in bars {
                    let k = at.map { $0 == b.i ? 1 : 0.42 } ?? 1.0
                    if let n = b.behind { c.fill(stand(b, n), with: .color(Columns.behind.times(k).color)) }
                    c.fill(stand(b, b.v), with: .linearGradient(Gradient(colors: [b.col.times(k).color, b.col.times(0.62 * k).color]),
                                                                startPoint: CGPoint(x: 0, y: s.height * (1 - min(1, b.v / top))), endPoint: CGPoint(x: 0, y: s.height)))
                }
            }
        }
    }
}

/// One of the three scores over a week, a month or a year up to the day on the page.
struct TrendSection: View {
    enum Score { case recovery, sleep, strain }
    let score: Score
    var offset = 0
    @EnvironmentObject private var store: DayStore
    @AppStorage("trend.days") private var days = 30          // one choice for every page
    @State private var at: Int?

    private var name: String { switch score { case .recovery: "Recovery"; case .sleep: "Sleep score"; case .strain: "Strain" } }
    private func value(_ d: Day) -> Double? {
        switch score { case .recovery: d.recovery.map(Double.init); case .sleep: d.sleepScore; case .strain: store.strain(d) }
    }
    /// Counted in the averages. Today's strain is still building up, so it's drawn but not counted.
    private func counted(_ back: Int) -> Double? {
        store.day(offset + back).flatMap { d in score == .strain && d.offset == 0 ? nil : value(d) }
    }
    private func tint(_ v: Double) -> RGB {
        switch score { case .recovery: .recovery(Int(v.rounded())); case .sleep: .blue; case .strain: .amber }
    }
    private func bars(_ s: Stretch) -> [Columns.Bar] {
        (0..<s.count).compactMap { i in
            let v = s.weekly ? s.back(i).compactMap(counted) : store.day(offset + s.back(i).lowerBound).flatMap(value).map { [$0] } ?? []
            return v.isEmpty ? nil : { Columns.Bar(i: i, v: $0, col: tint($0)) }(v.reduce(0, +) / Double(v.count))
        }
    }
    private func key(_ t: String, _ from: Int) -> some View { HStack(spacing: 6) { Circle().fill(RGB.recovery(from).color).frame(width: 9, height: 9); Text(t) } }
    /// What the chart shows, in words.
    private func title(_ t: ScoreTrend, _ s: Stretch) -> String {
        guard let c = t.change else { return "\(name) over time" }
        let when = offset == 0 ? "this \(s.word)" : "that \(s.word)"
        return abs(c) < 2 ? "\(name) is steady \(when)" : "\(name) is \(c > 0 ? "up" : "down") \(abs(c)) \(when)"
    }

    var body: some View {
        let s = Stretch(days: days, offset: offset, oldest: store.oldest), b = bars(s)
        if store.oldest >= 2, let t = ScoreTrend(now: (0..<days).map(counted), before: (days..<2 * days).map(counted)) {
            Section2(title(t, s))
            Group {
                if let x = at.flatMap({ a in b.first { $0.i == a } }) {
                    Text("\(s.said(x.i)), \(Int(x.v.rounded()))\(score == .strain && !s.weekly && offset + s.back(x.i).lowerBound == 0 ? " so far" : "")").foregroundStyle(.white)
                } else if score == .recovery {
                    HStack(spacing: 16) { key("Recovered", 67); key("Steady", 34); key("Run down", 0) }
                } else { Text(s.weekly ? "Average of each week" : "Out of 100, each day") }
            }
            .font(.g(15)).foregroundStyle(C.grey).monospacedDigit().lineLimit(1).frame(height: 20).dynamicTypeSize(...DynamicTypeSize.large)
            Columns(bars: b, count: s.count, top: 100, grid: [0, 25, 50, 75, 100].map { (Double($0), "\($0)") }, ticks: s.ticks, at: $at).padding(.top, 20)
                .accessibilityElement().accessibilityLabel("\(title(t, s)). Average \(Int(t.average.rounded())).")
                .onChange(of: offset) { at = nil }.onChange(of: days) { at = nil }
            RangePicker(days: $days).padding(.top, 12)
            Three([("\(Int(t.average.rounded()))", "Average"), (t.before.map { "\(Int($0.rounded()))" } ?? "–", "\(s.word.capitalized) before"), (b.map(\.v).max().map { "\(Int($0.rounded()))" } ?? "–", s.weekly ? "Best week" : "Highest")]).padding(.top, 20)
            #if DEBUG
                .onAppear { if let r = Debug.arg("--range").flatMap({ Int($0) }) { days = r }; if let k = Debug.arg("--pick").flatMap({ Int($0) }) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { at = k } } }
            #endif
        }
    }
}

/// Stress over a week or a month: each day's average, in the colours of the day chart. A year would take reading a year of
/// heart rate second by second. Today is drawn but not counted, as it isn't over.
struct StressOverTime: View {
    /// By days ago; what isn't read yet is missing. `done` once everything for two months is in.
    let days: [Int: StressTrend.Day], done: Bool
    @EnvironmentObject private var store: DayStore
    @AppStorage("trend.days") private var range = 30
    @State private var at: Int?
    private var count: Int { min(30, range) }

    static func tint(_ v: Double) -> RGB { v < 1 ? .slate : v < 2 ? .white : .red }
    private func title(_ t: StressTrend?, _ s: Stretch) -> String {
        guard let c = t?.change, let same = t?.isSteady, done else { return "Stress over time" }
        return same ? "Stress is steady this \(s.word)" : "Stress is \(c > 0 ? "up" : "down") \(String(format: "%.1f", abs(c))) this \(s.word)"
    }
    private func one(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "–" }

    var body: some View {
        let s = Stretch(days: count, offset: 0, oldest: store.oldest), t = StressTrend(now: (0..<count).map { $0 == 0 ? nil : days[$0] }, before: (count..<2 * count).map { days[$0] })
        let b = (0..<count).compactMap { i in days[s.back(i).lowerBound]?.average.map { Columns.Bar(i: i, v: $0, col: Self.tint($0)) } }
        Section2(title(t, s))
        Group {
            if let x = at.flatMap({ a in b.first { $0.i == a } }) { Text("\(s.said(x.i)), \(one(x.v))\(s.back(x.i).lowerBound == 0 ? " so far" : "")").foregroundStyle(.white) }
            else { HStack(spacing: 16) { ForEach([("Low", 0.0), ("Medium", 1), ("High", 2)], id: \.0) { n, v in HStack(spacing: 6) { Circle().fill(Self.tint(v).color).frame(width: 9, height: 9); Text(n) } } } }
        }
        .font(.g(15)).foregroundStyle(C.grey).monospacedDigit().lineLimit(1).frame(height: 20).dynamicTypeSize(...DynamicTypeSize.large)
        Columns(bars: b, count: s.count, top: 3, grid: [0, 1, 2, 3].map { (Double($0), "\($0)") }, ticks: s.ticks, at: $at).padding(.top, 20)
            .accessibilityElement().accessibilityLabel("\(title(t, s)). Average \(one(t?.average)) of 3.")
            .onChange(of: range) { at = nil }
        RangePicker(days: Binding(get: { count }, set: { range = $0 }), year: false).padding(.top, 12)
        Three([(done ? one(t?.average) : "–", "Average"), (done ? one(t?.before) : "–", "\(s.word.capitalized) before"), (done ? t.map { "\(Int(($0.measured * 100).rounded()))%" } ?? "–" : "–", "Of waking time measured")]).padding(.top, 20)
    }
}

/// Hours slept in front of the hours needed, night by night, or as weekly averages over a year.
struct SleepHours: View {
    var offset = 0
    @EnvironmentObject private var store: DayStore
    @AppStorage("trend.days") private var days = 30
    @State private var at: Int?

    /// Nights with both, so the two averages are over the same ones.
    private func night(_ back: Int) -> (slept: Double, need: Double)? {
        store.day(offset + back).flatMap { d in d.sleepMin.flatMap { m in d.book.map { (m, $0.aim) } } }
    }
    private func mean(_ n: [(slept: Double, need: Double)]) -> (slept: Double, need: Double)? {
        n.isEmpty ? nil : (n.reduce(0) { $0 + $1.slept } / Double(n.count), n.reduce(0) { $0 + $1.need } / Double(n.count))
    }
    private func title(_ m: (slept: Double, need: Double)) -> String {
        let short = m.need.rounded() - m.slept.rounded(), did = offset == 0 ? "You sleep" : "You slept"
        return short >= 10 ? "\(did) \(short < 60 ? "\(Int(short)) min" : Fmt.hours(short)) less than you need\(offset == 0 ? "" : "ed")" : offset == 0 ? "You get the sleep you need" : "You got the sleep you needed"
    }

    var body: some View {
        let s = Stretch(days: days, offset: offset, oldest: store.oldest)
        let b = (0..<s.count).compactMap { i in mean(s.back(i).compactMap(night)).map { Columns.Bar(i: i, v: $0.slept, col: .blue, behind: $0.need) } }
        if store.oldest >= 2, let m = mean((0..<days).compactMap(night)) {
            let most = b.map { max($0.v, $0.behind ?? 0) }.max() ?? 480, top = max(540, (most / 60).rounded(.up) * 60)
            Section2(title(m))
            Text(at.flatMap { a in b.first { $0.i == a } }.map { "\(s.said($0.i)), \(Fmt.hours($0.v)) of \(Fmt.hours($0.behind ?? 0))" } ?? (s.weekly ? "Average night of each week" : "Each night"))
                .font(.g(15)).foregroundStyle(at == nil ? C.grey : .white).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
            Columns(bars: b, count: s.count, top: top, grid: Array(stride(from: 0, through: top, by: 180)).map { ($0, "\(Int($0 / 60))\u{00A0}h") }, ticks: s.ticks, at: $at).padding(.top, 20)
                .accessibilityElement().accessibilityLabel("\(title(m)). Asleep \(Fmt.span(m.slept)) on average, \(Fmt.span(m.need)) needed.")
                .onChange(of: offset) { at = nil }.onChange(of: days) { at = nil }
            RangePicker(days: $days).padding(.top, 12)
            HStack(alignment: .top, spacing: 0) {
                number(m.slept, "Asleep on average", .blue)
                number(m.need, "Needed on average", Columns.behind.mix(.pure, 0.18))
            }
            .padding(.top, 20).dynamicTypeSize(...DynamicTypeSize.xLarge)
            #if DEBUG
            .onAppear { if let k = Debug.arg("--pick").flatMap({ Int($0) }) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { at = k } } }
            #endif
        }
    }
    /// The numbers name the two colours, so the chart needs no legend of its own.
    private func number(_ v: Double, _ n: String, _ c: RGB) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tight: Fmt.hours(v), -0.7).font(.g(28, .medium)).monospacedDigit().contentTransition(.numericText())
            HStack(spacing: 7) { Circle().fill(c.color).frame(width: 10, height: 10); Text(n).font(.g(15)).foregroundStyle(C.grey).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
