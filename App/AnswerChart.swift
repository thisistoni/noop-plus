import SwiftUI

/// The picture under an answer, always drawn from what's stored on this phone.
struct AnswerChart: View {
    let c: ChartSpec
    @EnvironmentObject private var store: DayStore
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        switch c.kind {
        case .days: daily
        case .weeks: weekly
        case .split: split
        case .pair: pair
        case .night: if let d = day, let n = d.night, !n.stages.isEmpty { VStack(alignment: .leading, spacing: 0) { head(d.offset == 0 ? "Last night" : "Night to \(d.name.lowercasedDay)", Fmt.hours(n.asleepMin)); DepthChart(n: n) } }
        case .heart: if let d = day { HeartDay(d: d) }
        case .workout: if let w = workout { WorkoutPicture(w: w) }
        }
    }
    /// After midnight the app's day can still be the one before.
    private var day: Day? { store.days.first { $0.key == c.from } ?? store.today.flatMap { c.from > $0.key ? $0 : nil } }
    private var workout: Workout? {
        let w = store.workouts.filter { Glance.key($0.start) == c.from }
        guard let m = minutes(c.time) else { return w.first }
        return w.min { abs(clock($0) - m) < abs(clock($1) - m) }
    }
    private func minutes(_ t: String) -> Int? { let p = t.split(separator: ":").compactMap { Int($0) }; return p.count == 2 ? p[0] * 60 + p[1] : nil }
    private func clock(_ w: Workout) -> Int { let x = Calendar.current.dateComponents([.hour, .minute], from: w.start); return (x.hour ?? 0) * 60 + (x.minute ?? 0) }
    private func head(_ t: String, _ r: String) -> some View { HStack(alignment: .firstTextBaseline) { Text(t).font(.g(15, .semi)); Spacer(); Text(r).font(.g(15)).monospacedDigit().foregroundStyle(C.grey) } }
    private var span: [Day] { store.days.filter { $0.key >= c.from && $0.key <= c.to } }

    /// Averages of seven days each, newest on the right.
    @ViewBuilder private var weekly: some View {
        let all = span, w = stride(from: 0, to: min(all.count, 364), by: 7).compactMap { i -> (Day, Double)? in
            let v = all[i..<min(all.count, i + 7)].compactMap { c.value($0, store) }; return v.count < 2 ? nil : (all[i], v.reduce(0, +) / Double(v.count))
        }.reversed().map { $0 }
        if w.count > 2 {
            VStack(alignment: .leading, spacing: 0) { head(c.title, "Weekly average"); plot(w.map(\.0), w.map(\.1), w.map(\.1), long: true) }
        }
    }
    /// The days it's about against all the others.
    @ViewBuilder private var split: some View {
        let a = span.filter { c.marks.contains($0.key) }.compactMap { c.value($0, store) }, b = span.filter { !c.marks.contains($0.key) }.compactMap { c.value($0, store) }
        if a.count > 2, b.count > 2 {
            let x = a.reduce(0, +) / Double(a.count), y = b.reduce(0, +) / Double(b.count), top = [.recovery, .sleep_score, .strain].contains(c.metric) ? 100 : max(x, y) * 1.1
            VStack(alignment: .leading, spacing: 12) {
                head(c.title, "Average")
                side(c.name.isEmpty ? "Those days" : c.name, x, a.count, top, C.amber); side("Other days", y, b.count, top, C.steady)
            }
            .onAppear { on = true }
        }
    }
    private func side(_ t: String, _ v: Double, _ n: Int, _ top: Double, _ k: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) { Text(t).font(.g(17)); Text("\(n) days").font(.g(15)).foregroundStyle(C.grey); Spacer(); Text(c.text(v)).font(.g(21, .medium)).monospacedDigit() }
            GeometryReader { g in
                // Below zero there's nothing a bar could show.
                ZStack(alignment: .leading) { Rectangle().fill(C.card); Rectangle().fill(k).frame(width: on ? g.size.width * min(1, max(0, v / max(top, 0.01))) : 0) }
            }
            .frame(height: 20).animation(calm ? nil : .spring(duration: 0.6), value: on)
        }
        .accessibilityElement(children: .combine)
    }
    /// Two readings against each other, a dot for each day.
    @ViewBuilder private var pair: some View {
        let o = c.other ?? .strain, p = span.compactMap { d in c.value(d, store).flatMap { a in c.value(d, store, o).map { (a, $0) } } }
        if p.count > 5 {
            let xs = p.map(\.0), ys = p.map(\.1), x0 = xs.min()!, x1 = max(xs.max()!, x0 + 0.01), y0 = ys.min()!, y1 = max(ys.max()!, y0 + 0.01)
            VStack(alignment: .leading, spacing: 10) {
                head(ChartSpec.title(o), "\(p.count) days")
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .trailing) { Text(c.text(y1, o)); Spacer(); Text(c.text(y0, o)) }.frame(width: 50, alignment: .trailing)
                    Dots(p.count) { s in p.enumerated().map { i, q in Dot(x: CGFloat((q.0 - x0) / (x1 - x0)) * s.width, y: s.height - CGFloat((q.1 - y0) / (y1 - y0)) * s.height, r: 4.6, c: .slate, delay: Double(i) * 0.015) } }
                        .padding(8).overlay(alignment: .bottom) { Rectangle().fill(C.pill).frame(height: 1) }.overlay(alignment: .leading) { Rectangle().fill(C.pill).frame(width: 1) }
                }
                .frame(height: 200)
                HStack { Text(c.text(x0)); Spacer(); Text(c.title).foregroundStyle(.white); Spacer(); Text(c.text(x1)) }.padding(.leading, 58)
            }
            .font(.g(13)).monospacedDigit().foregroundStyle(C.grey).dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityElement().accessibilityLabel("\(ChartSpec.title(o)) against \(c.title) on \(p.count) days")
        }
    }
    @ViewBuilder private var daily: some View {
        let days = store.days.filter { $0.key >= c.from && $0.key <= c.to }.reversed().suffix(31).map { $0 }
        let v = days.map { c.value($0, store) }, known = v.compactMap { $0 }
        if !known.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
            head(c.title, scale)
            if days.count <= 10, c.metric != .skin_temp { bars(days, v, known) } else { plot(days, v, known) }
            }
        }
    }
    /// Red only where the reading itself is a bad one.
    private func bad(_ v: Double?) -> Bool { v.map { c.metric == .recovery ? $0 < 34 : c.metric == .sleep_hours ? $0 < 420 : false } ?? false }
    private var scale: String {
        switch c.metric { case .sleep_hours: "Full bar is 8 hours"; case .recovery, .sleep_score, .strain: "Out of 100"; default: "" }
    }
    private func bars(_ days: [Day], _ v: [Double?], _ known: [Double]) -> some View {
        let top: Double = switch c.metric { case .sleep_hours: 480; case .recovery, .sleep_score, .strain: 100; default: known.max()! }
        return VStack(spacing: 7) {
            ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                let m = c.marks.contains(d.key), red = bad(v[i])
                HStack(spacing: 12) {
                    Text(d.offset == 0 ? "Today" : Fmt.string(d.date, "EEE")).foregroundStyle(m ? (red ? C.runDownText : C.amber) : C.grey).frame(width: 46, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(C.card)
                            Rectangle().fill(m ? (red ? C.runDown : C.amber) : C.recovered).frame(width: on ? g.size.width * min(1, (v[i] ?? 0) / top) : 0)
                        }
                    }
                    .frame(height: 22)
                    Text(v[i].map { c.text($0) } ?? "–").foregroundStyle(m ? (red ? C.runDownText : C.amber) : .white).frame(width: 58, alignment: .trailing)
                }
                .animation(calm ? nil : .spring(duration: 0.6).delay(Double(i) * 0.05), value: on).accessibilityElement(children: .combine)
            }
        }
        .font(.g(15, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).padding(.top, 14).dynamicTypeSize(...DynamicTypeSize.large)
        .onAppear { on = true }
    }
    @ViewBuilder private func plot(_ days: [Day], _ v: [Double?], _ known: [Double], long: Bool = false) -> some View {
        let lo = known.min()!, hi = max(known.max()!, lo + 0.01), n = CGFloat(max(1, days.count - 1))
        let p = v.enumerated().compactMap { i, x in x.map { (i, $0) } }
        GeometryReader { g in
            Dots("\(c.from)\(c.to)\(c.metric)", under: { x, _, live in
                var l = Path(); l.addLines(live); x.stroke(l, with: .color(C.pill), style: .init(lineWidth: 2, lineJoin: .round))
            }) { s in
                p.map { i, x in
                    let m = c.marks.contains(days[i].key)
                    return Dot(x: CGFloat(i) * (s.width - 52) / n, y: s.height - CGFloat((x - lo) / (hi - lo)) * s.height, r: m ? 6 : 3.4, c: m ? (bad(x) ? .red : .amber) : .slate, delay: Double(i) * 0.02)
                }
            }
            ForEach([(hi, 0.0), (lo, 1.0)], id: \.1) { Text(c.text($0.0)).font(.g(13, .medium)).foregroundStyle(C.grey).fixedSize().position(x: g.size.width - 16, y: $0.1 * g.size.height) }
        }
        .frame(height: 160).padding(.top, 20).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement().accessibilityLabel("\(c.title), between \(c.text(lo)) and \(c.text(hi))")
        HStack { Text(long ? Fmt.string(days.first!.date, "d MMM") : days.first!.short); Spacer(); Text(days.last!.short).padding(.trailing, 40) }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 12)
    }
}

/// Heart rate hour by hour, in the same dots as the widget.
private struct HeartDay: View {
    let d: Day
    @EnvironmentObject private var store: DayStore
    var body: some View {
        let h = store.details[d.key]?.heart
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Heart rate, \(d.name.lowercasedDay)").font(.g(15, .semi)); Spacer(); if let a = h?.low, let b = h?.high { Text("\(a) to \(b) bpm").font(.g(15)).foregroundStyle(C.grey) } }
            let v = h?.columns ?? [], top = max(100, v.map(\.top).max() ?? 100), rows = 16
            Dots(v.map(\.bpm)) { s in
                let w = s.width / 24, k = s.height / CGFloat(rows)
                func row(_ b: Int) -> Int { max(0, min(rows - 1, (b - 40) * rows / max(1, top - 40))) }
                return v.enumerated().flatMap { i, x -> [Dot] in
                    (0..<rows).map { r in
                        let on = x.bpm > 0 && r <= row(x.bpm), peak = x.bpm > 0 && !on && r <= row(x.top)
                        return Dot(x: (CGFloat(i) + 0.5) * w, y: s.height - (CGFloat(r) + 0.5) * k, r: on ? min(w, k) * 0.38 : peak ? 1.6 : 0, c: !on ? .mid : x.kind == .workout ? .amber : x.kind == .sleep || x.kind == .deep ? .blue : .slate, delay: Double(i) * 0.015)
                    }
                }
            }
            .frame(height: 150)
            if let h { HStack { ForEach(0..<4, id: \.self) { i in Text(Fmt.clock(h.from + i * 6 * 3600)); if i < 3 { Spacer() } }; Spacer(); Text(Fmt.clock(h.to)) }.font(.g(13)).foregroundStyle(C.grey) }
        }
        .monospacedDigit().task { await store.loadDetail(d.offset) }
        .accessibilityElement().accessibilityLabel("Heart rate \(h?.low ?? 0) to \(h?.high ?? 0)")
    }
}
private struct WorkoutPicture: View {
    let w: Workout
    @EnvironmentObject private var store: DayStore
    @State private var x: WorkoutDetail?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("\(w.name), \(w.when.lowercasedDay)").font(.g(15, .semi)); Spacer(); Text("Strain \(Int((w.row.strain ?? 0).rounded()))").font(.g(15)).foregroundStyle(C.grey) }
            if let x, x.line.count > 2 { WorkoutChart(x: x, from: w.row.startTs, to: w.row.endTs) }
        }
        .task { x = await store.workoutDetail(w) }
    }
}
