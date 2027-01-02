import StrandAnalytics
import SwiftUI

/// One day's strain, as Recovery and Sleep have their day: the score, how it came together, and the weeks around it.
struct StrainView: View {
    let offset: Int
    var back: String?
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @State private var sheet: How?
    @State private var poster: Poster?

    var body: some View {
        let d = store.day(offset), pic = d.flatMap { Poster.day($0, store) }
        Page {
            HStack { BackButton(back ?? d?.short ?? "Back"); Spacer(); if let pic { ShareIcon { poster = pic } } }
        } content: {
            if let d {
                let s = store.strain(d)
                Hero(value: s.map { Int($0.rounded()) }, name: "Strain", line: store.strainWords(d), col: s == nil ? .slate : .amber,
                     aim: d.recovery == nil || store.isIll(d) ? nil : store.target(d)?.range, info: s == nil ? nil : { sheet = .strain(d) })
                // Only when it adds up to the score above: an imported one came from another app's readings.
                if let s, let x = store.details[d.key], let b = x.built, abs(b.total - s) < 1.5 || Self.anyway, b.total >= 1 {
                    Section2("How it built up")
                    BuiltUp(d: d, line: b.line, now: Self.anyway ? b.total : s, mark: store.target(d).map { d.recovery ?? 100 < 34 ? $0.range.upperBound : $0.range.lowerBound }, limit: d.recovery ?? 100 < 34)
                    Section2("Where it came from")
                    source(x, b)
                    ForEach(x.own, id: \.startTs) { w in
                        Row(title: Say.sport(w.sport), sub: "\(Fmt.clock(w.startTs)) to \(Fmt.clock(w.endTs))", glyph: (.sport(w.sport), C.amber), opens: true,
                            action: { path.append(.workout(Workout(row: w))) }) { StrainValue(v: w.strain) }
                    }
                    Section2("Time in each zone")
                    ZoneBars(zones: x.zones, resting: x.resting, highest: x.highest)
                }
                TrendSection(score: .strain, offset: offset)
            }
        }
        .formulaSheet($sheet).posterSheet($poster)
        .task(id: "\(offset) \(store.version)") {
            if let d = store.day(offset) { await store.lookWhy(d); if store.details[d.key] == nil { await store.loadDetail(offset, join: true) } }
        }
    }

    /// Made-up days have a score of their own; `--demo-built` shows what their heart rate comes to all the same.
    private static var anyway: Bool {
        #if DEBUG
        return CommandLine.arguments.contains("--demo-built")
        #else
        return false
        #endif
    }

    /// The minutes that count, in workouts and outside of them. Strain itself can't be split: each extra point takes more work.
    @ViewBuilder private func source(_ x: DayDetail, _ b: StrainThroughDay.Result) -> some View {
        let w = StrainThroughDay.Result.effort(b.workouts), r = StrainThroughDay.Result.effort(b.rest), all = max(1, w + r)
        let from = Int((x.resting + (x.highest - x.resting) * 0.5).rounded(.up))
        Text("Minutes with a heart rate of \(from) bpm or more").font(.g(15)).foregroundStyle(C.grey).monospacedDigit()
        if !x.own.isEmpty { part("Workouts", w, all, .amber, 0) }
        part(x.own.isEmpty ? "No workout, the day itself" : "Rest of the day", r, all, .white, 1).padding(.bottom, x.own.isEmpty ? 0 : 6)
    }
    private func part(_ n: String, _ m: Double, _ all: Double, _ c: RGB, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(n); Spacer(); Text(Fmt.span(m).replacingOccurrences(of: " minutes", with: " min")) }.font(.g(17, .medium)).monospacedDigit()
            DotBar(from: 0, to: m >= 0.5 ? m / all : 0, col: c, order: i)
        }
        .padding(.vertical, 9).accessibilityElement(children: .combine)
    }
}

/// The strain reached at each quarter hour, over the whole day as the steps are, with a dotted line where the target starts,
/// or on a run down day where it ends.
private struct BuiltUp: View {
    let d: Day, line: [Double], now: Double
    let mark: Int?, limit: Bool
    @EnvironmentObject private var store: DayStore
    @State private var at: Int?
    private static let axis: CGFloat = 34

    var body: some View {
        let from = Int(Calendar.current.startOfDay(for: d.date).timeIntervalSince1970), to = from + 86_400
        let top = max(now, Double(mark ?? 0)) * 1.12
        // A day that isn't over ends on the score above, at this minute.
        let x = d.offset == 0 ? min(1, (Date().timeIntervalSince1970 - Double(from)) / 86_400) : 1
        let pts = line.enumerated().filter { Double($0.offset) / 96 < x }.map { CGPoint(x: Double($0.offset) / 96, y: $0.element / top) } + [CGPoint(x: x, y: now / top)]
        Text(at.map { i in "\(Fmt.clock(minutes: i * 15)), strain \(Int(line[min(i, line.count - 1)].rounded()))" } ?? (mark == nil ? "Strain through the day" : limit ? "Dotted line is the most that suited you" : "Dotted line is where the target starts"))
            .font(.g(15)).foregroundStyle(at == nil ? C.grey : .white).monospacedDigit().frame(height: 20).dynamicTypeSize(...DynamicTypeSize.large)
        HappenedLane(h: store.happened(from: from, to: to), from: from, to: to).padding(.trailing, Self.axis).padding(.top, 10)
        GeometryReader { g in
            let w = g.size.width - Self.axis, h = g.size.height
            if let mark {
                let y = h * (1 - Double(mark) / top)
                Dotted(y: y).frame(width: w)
                Text("\(mark)").font(.g(13, .medium)).monospacedDigit().foregroundStyle(C.grey).fixedSize().frame(width: Self.axis, alignment: .trailing).position(x: g.size.width - Self.axis / 2, y: y)
            }
            Glow(token: "\(d.key) \(line.count) \(Int(now))", at: pts, tint: Tint(base: .amber, deep: RGB(0xB3641A)), pick: at.flatMap { i in pts.indices.contains(i) ? i : nil }).frame(width: w)
            Scrub { f in
                let q = f.map { min(line.count - 1, max(0, Int(($0 * 96).rounded()))) }
                if q != at { if q != nil { Haptic.tick() }; at = q }
            }
            .frame(width: w)
        }
        .frame(height: 150).padding(.top, 4).dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("Strain through the day, \(Int(now.rounded())) at the end\(mark.map { limit ? ". Up to \($0) suited you" : ". The target starts at \($0)" } ?? "")")
        GeometryReader { g in
            ForEach([0, 6, 12, 18], id: \.self) { hr in
                Text(Fmt.clock(minutes: hr * 60)).font(.g(13)).monospacedDigit().foregroundStyle(C.grey).offset(x: CGFloat(hr) / 24 * (g.size.width - Self.axis))
            }
        }
        .frame(height: 18).padding(.top, 10).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
    }
}

@MainActor extension DayStore {
    /// What a day's strain means against what suited it, for the top of Strain and Training.
    func strainWords(_ d: Day) -> String {
        guard let s = strain(d) else { return noScore(.strain, d).line(.strain, d) }
        if isIll(d) { return d.offset == 0 ? "You’re ill, so there’s no target. Rest is training too." : "You were ill, so there was no target." }
        let v = Int(s.rounded())
        guard let r = d.recovery, let t = target(d)?.range else { return d.offset == 0 ? "It builds up as your heart works." : Say.load(s).prefix(1).uppercased() + Say.load(s).dropFirst() + "." }
        if d.offset > 0 {
            if r < 34 { return v > t.upperBound ? "You were run down. Under \(t.upperBound) would have suited you." : "You were run down and stayed under \(t.upperBound)." }
            return v < t.lowerBound ? "\(t.lowerBound - v) under the \(t.lowerBound) to \(t.upperBound) that suited that day." : v > t.upperBound ? "\(v - t.upperBound) past the \(t.lowerBound) to \(t.upperBound) that suited that day." : "Right in the \(t.lowerBound) to \(t.upperBound) that suited that day."
        }
        // Only while there's something left to do, and with the target of right now in it.
        if v < t.lowerBound, let l = Insights.shared.line(.training, d), l.contains("\(t.upperBound)") { return l }
        if r < 34 { return v > t.upperBound ? "That’s enough for today. Under \(t.upperBound) suits you." : "You’re run down. Stay under \(t.upperBound)." }
        if v > t.upperBound { return "\(v - t.upperBound) past the \(t.lowerBound) to \(t.upperBound) that suits today. Rest now." }
        if v >= t.lowerBound { return "Target reached. It was \(t.lowerBound) to \(t.upperBound)." }
        return v < 5 ? "Aim for \(t.lowerBound) to \(t.upperBound) today." : "\(t.lowerBound - v) more to reach your target of \(t.lowerBound) to \(t.upperBound)."
    }

    /// What would take today to its target, in one go: "About 45 min at 147 to 159 bpm".
    func session(_ d: Day) -> String? {
        guard let t = target(d)?.range, let s = StrainThroughDay.session(from: strain(d) ?? 0, to: Double(t.lowerBound)) else { return nil }
        let rest = resting(d), edge = { (z: Int) in Int((rest + (self.highest - rest) * Double(40 + z * 10) / 100).rounded(.up)) }
        return "About \(s.minutes) min at \(edge(s.zone)) to \(edge(s.zone + 1) - 1) bpm"
    }
}
