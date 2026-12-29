import StrandAnalytics
import SwiftUI
import UniformTypeIdentifiers

/// The first to the last of a month, next to the month before.
struct Month {
    let first: Date, days: [Day?]                        // the 1st first, nil where nothing is known
    let workouts: [Workout]
    var name: String { Fmt.string(first, Calendar.current.component(.year, from: first) == Calendar.current.component(.year, from: Date()) ? "MMMM" : "MMMM yyyy") }
    var known: [Day] { days.compactMap { $0 }.filter { !$0.isEmpty } }
    /// Workouts by kind, the one with the most time first.
    var sports: [(name: String, times: Int, minutes: Double)] {
        Dictionary(grouping: workouts, by: \.name).map { ($0.key, $0.value.count, $0.value.reduce(0) { $0 + $1.minutes }) }.sorted { ($0.2, $1.0) > ($1.2, $0.0) }
    }
}

/// What a month is made of. Each has a column of dots for every day.
enum Measure: CaseIterable {
    case recovery, sleep, strain, steps
    var name: String { switch self { case .recovery: "Recovery"; case .sleep: "Sleep"; case .strain: "Strain"; case .steps: "Steps" } }
    /// Worth of one dot. Ten of them fill a column.
    var dot: Double { switch self { case .recovery, .strain: 10; case .sleep: 60; case .steps: 2000 } }
    var key: String { switch self { case .recovery, .strain: "A dot is 10 points"; case .sleep: "A dot is an hour"; case .steps: "A dot is 2,000 steps" } }
    func text(_ v: Double) -> String { switch self { case .recovery, .strain: "\(Int(v.rounded()))"; case .sleep: Fmt.hours(v); case .steps: Signal.steps.text(v) } }
    func gap(_ v: Double) -> String { switch self { case .sleep: Fmt.span(v); case .steps: Signal.steps.text((v / 10).rounded() * 10); default: "\(Int(v.rounded()))" } }
}

@MainActor extension DayStore {
    /// `back` months ago, 0 is the running one.
    func month(_ back: Int) -> Month? {
        let c = Calendar.current
        guard let t = today, let this = c.date(from: c.dateComponents([.year, .month], from: t.date)), let first = c.date(byAdding: .month, value: -back, to: this),
              let end = c.date(byAdding: .month, value: 1, to: first), let n = c.range(of: .day, in: .month, for: first)?.count,
              let o = c.dateComponents([.day], from: first, to: c.startOfDay(for: t.date)).day else { return nil }
        return Month(first: first, days: (0..<n).map { o - $0 >= 0 ? day(o - $0) : nil }, workouts: workouts.filter { $0.start >= first && $0.start < end })
    }
    func amount(_ m: Measure, _ d: Day) -> Double? {
        switch m { case .recovery: d.recovery.map(Double.init); case .sleep: d.sleepMin; case .strain: strain(d); case .steps: value(.steps, d) }
    }
    /// Strain and steps still grow today, so today only counts once it's over.
    func mean(_ m: Measure, _ x: Month) -> Double? { mean(x.days.compactMap { $0 }.filter { $0.offset > 0 || m == .recovery || m == .sleep }.compactMap { amount(m, $0) }) }
    func mean(_ s: Signal, _ x: Month) -> Double? { mean(x.days.compactMap { $0.flatMap { value(s, $0) } }) }
    private func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    /// When someone usually fell asleep and woke up that month, in minutes of the day.
    func hours(_ x: Month) -> (from: Int, to: Int)? {
        let n = x.days.compactMap { $0?.night }; guard n.count >= 4 else { return nil }
        func at(_ ts: Int, _ shift: Double) -> Double { let t = Date(timeIntervalSince1970: Double(ts)); return t.timeIntervalSince(Calendar.current.startOfDay(for: t.addingTimeInterval(shift))) / 60 }
        return (Int(mean(n.map { at($0.start, 43_200) })!), Int(mean(n.map { at($0.end, 0) })!))
    }
    func facts(_ x: Month) -> [(title: String, sub: String, dot: Color, day: Day?)] {
        var out: [(String, String, Color, Day?)] = []
        func top(_ m: Measure, _ t: String, _ c: Color) {
            let l = x.known.filter { amount(m, $0) != nil }; guard l.count > 2, let b = l.max(by: { amount(m, $0)! < amount(m, $1)! }) else { return }
            out.append(("\(t): \(m.text(amount(m, b)!))", Fmt.string(b.date, "EEEE d MMMM"), c, b))
        }
        top(.recovery, "Best recovery", C.recovered); top(.sleep, "Longest night", C.blue); top(.strain, "Highest strain", C.amber); top(.steps, "Most steps", Signal.steps.tint.color)
        if let h = hours(x) { out.append(("Asleep from \(Fmt.clock(minutes: h.from)) to \(Fmt.clock(minutes: h.to))", "On average", C.blue, nil)) }
        return out
    }
    /// Between the numbers as they're shown, so the difference matches them. `step` is what the number is rounded to.
    static func diff(_ a: Double?, _ b: Double?, _ than: String, step: Double = 1, _ f: (Double) -> String) -> String {
        guard let a, let b else { return "" }
        let t = f(abs((a / step).rounded() - (b / step).rounded()) * step); return t == f(0) ? "Like \(than)" : "\(t) \(a > b ? "more" : "less") than \(than)"
    }
}

struct MonthView: View {
    @State var back: Int
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    var body: some View {
        Page {
            HStack(spacing: 0) {
                BackButton("Back"); Spacer()
                if let m = store.month(back) { ShareLink(item: MonthFile { [back] in MonthPaper.pdf(store, back) }, preview: SharePreview("\(Fmt.string(m.first, "MMMM yyyy")), Noop+")) { chip }.buttonStyle(Press()).accessibilityLabel("Share as PDF").padding(.trailing, 6) }
                arrow(1, "Month before", false); arrow(-1, "Month after", true)
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
        } content: {
            if let m = store.month(back) {
                let b = store.month(back + 1), than = b?.name ?? ""
                PageTitle(m.name, back == 0 ? "So far, with \(m.known.count) day\(m.known.count == 1 ? "" : "s") recorded" : "\(m.known.count) of \(m.days.count) days recorded").contentTransition(.numericText()).padding(.bottom, 8)
                ForEach(Measure.allCases, id: \.self) { x in
                    if x != .steps || store.mean(Measure.steps, m) != nil { MonthChart(x: x, m: m, mean: store.mean(x, m), sub: DayStore.diff(store.mean(x, m), b.flatMap { store.mean(x, $0) }, than, x.gap)) }
                }
                Section2("Your body")
                ForEach(Array([Signal.hrv, .rhr, .resp, .ox].filter { store.mean($0, m) != nil }.enumerated()), id: \.element) { i, s in
                    Row(s.name, DayStore.diff(store.mean(s, m), b.flatMap { store.mean(s, $0) }, than, step: s == .resp ? 0.1 : 1, s.text), value: "\(s.text(store.mean(s, m)!)) \(s.unit)", first: i == 0, opens: true) { path.append(.signal(s)) }
                }
                Section2("Training")
                ForEach(Array(m.sports.prefix(6).enumerated()), id: \.element.name) { i, s in Row(s.name, s.times == 1 ? "Once" : "\(s.times) times", value: Fmt.hours(s.minutes), first: i == 0) }
                if m.sports.isEmpty { Text("No workouts.").font(.g(17)).foregroundStyle(C.sub) }
                let f = store.facts(m)
                if !f.isEmpty { Section2("What stood out") }
                ForEach(Array(f.enumerated()), id: \.offset) { i, x in Row(x.title, x.sub, dot: x.dot, first: i == 0, action: x.day.map { d in { open(d) } }) }
            }
        }
        #if DEBUG
        .task { if CommandLine.arguments.contains("--pdf") { try? await Task.sleep(for: .seconds(4)); print("PDF", MonthPaper.pdf(store, back) as Any) } }
        #endif
    }
    private var chip: some View {
        HStack(spacing: 6) { Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .medium)); Text("PDF").font(.g(15, .medium)) }
            .padding(.horizontal, 14).frame(height: 36).background(C.card, in: Capsule()).frame(height: 44)
    }
    private func open(_ d: Day) { if d.offset == 0 { path = [] } else { path.append(.day(d.offset)) } }
    private func arrow(_ by: Int, _ l: String, _ flip: Bool) -> some View {
        // Months without any data are skipped.
        let oldest = (store.days.last { !$0.isEmpty }?.offset ?? 0) / 28 + 1, to = stride(from: back + by, through: by > 0 ? oldest : 0, by: by).first { $0 >= 0 && store.month($0).map { !$0.known.isEmpty } ?? false }
        return Button { Haptic.tick(); if let to { withAnimation(.snappy) { back = to } } } label: { Chevron(flip: flip).frame(width: 40, height: 44) }.buttonStyle(Press()).foregroundStyle(to != nil ? .white : Color(hex: 0x3B4049)).disabled(to == nil).accessibilityLabel(l)
    }
}

/// One column of dots a day. Run a finger over it to read a day.
private struct MonthChart: View {
    let x: Measure, m: Month, mean: Double?, sub: String
    @EnvironmentObject private var store: DayStore
    @State private var at: Int?
    var body: some View {
        let v = m.days.map { $0.flatMap { store.amount(x, $0) } }, n = m.days.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(at.map { Fmt.string(Calendar.current.date(byAdding: .day, value: $0, to: m.first)!, "EEEE d") } ?? "\(x.name), average").font(.g(15)).foregroundStyle(C.grey)
                    Text(tight: at.map { v[$0].map(x.text) ?? "–" } ?? mean.map(x.text) ?? "–", -0.8).font(.g(34, .medium)).monospacedDigit()
                }
                Spacer()
                Text(at == nil ? sub : "").font(.g(13)).foregroundStyle(C.grey)
            }
            GeometryReader { g in
                let w = g.size.width / CGFloat(n)
                Dots(v.map { $0 ?? -1 }) { s in
                    (0..<31).flatMap { i in
                        (0..<10).map { k in
                            let a = i < n ? v[i] : nil, on = a.map { k < max(1, Int(($0 / x.dot).rounded())) } ?? false
                            return Dot(x: (CGFloat(min(i, n - 1)) + 0.5) * w, y: s.height - (CGFloat(k) + 0.5) * s.height / 10, r: on ? 3.5 : k == 0 && i < n ? 1.3 : 0,
                                       c: on ? Self.colour(x, a!) : .dim, delay: Double(k) * 0.02 + Double(i) * 0.008)
                        }
                    }
                }
                if let at { RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.1)).frame(width: w + 2).position(x: (CGFloat(at) + 0.5) * w, y: g.size.height / 2) }
                Scrub { f in let k = f.map { min(n - 1, max(0, Int($0 * CGFloat(n)))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }
            }
            .frame(height: 94).padding(.top, 10)
            HStack { Text("1"); Spacer(); Text(x.key); Spacer(); Text("\(n)") }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 8)
        }
        .padding(.vertical, 18).overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1) }
        .dynamicTypeSize(...DynamicTypeSize.large).accessibilityElement(children: .ignore).accessibilityLabel("\(x.name), \(mean.map(x.text) ?? "no data") on average. \(sub)")
    }
    static func colour(_ x: Measure, _ v: Double) -> RGB { switch x { case .recovery: .recovery(Int(v)); case .sleep: .blue; case .strain: .amber; case .steps: Signal.steps.tint.base } }
}

/// Made the moment it's shared, so it always has the newest numbers.
struct MonthFile: Transferable {
    let make: @MainActor @Sendable () -> URL?
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { f in guard let u = await f.make() else { throw CocoaError(.fileWriteUnknown) }; return SentTransferredFile(u) }
    }
}

/// The month on two white A4 pages: the overview, and every day in a table.
enum MonthPaper {
    static let size = CGSize(width: 595, height: 842)
    @MainActor static func pdf(_ store: DayStore, _ back: Int) -> URL? {
        guard let m = store.month(back), !m.known.isEmpty else { return nil }
        let to = URL.temporaryDirectory.appending(path: "Noop+ \(Fmt.string(m.first, "yyyy-MM")).pdf")
        var box = CGRect(origin: .zero, size: size)
        guard let c = CGContext(to as CFURL, mediaBox: &box, [kCGPDFContextTitle: "Noop+ \(Fmt.string(m.first, "MMMM yyyy"))"] as CFDictionary) else { return nil }
        for p in 0..<2 {
            let r = ImageRenderer(content: PaperPage(p: p, m: m, b: store.month(back + 1), store: store).frame(width: size.width, height: size.height).background(.white).environment(\.colorScheme, .light).dynamicTypeSize(.large))
            r.render { _, draw in c.beginPDFPage(nil); draw(c); c.endPDFPage() }
        }
        c.closePDF(); return to
    }
}

private struct PaperPage: View {
    let p: Int, m: Month, b: Month?, store: DayStore
    private let ink = Color(hex: 0x14181E), soft = Color(hex: 0x5E6672), rule = Color(hex: 0xDDE1E7)
    private func f(_ s: CGFloat, _ w: Font.G = .regular) -> Font { .fixed(s, w) }
    /// "1 to 17 December", so a running month doesn't look full of holes.
    private var span: String { let n = m.days.lastIndex { $0 != nil } ?? 0; return "1 to \(Fmt.string(Calendar.current.date(byAdding: .day, value: n, to: m.first)!, "d MMMM"))" }
    private var walked: Bool { store.mean(Measure.steps, m) != nil }
    private var than: String { b.map { $0.known.isEmpty ? "" : $0.name } ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.string(m.first, "MMMM yyyy")).font(f(p == 0 ? 28 : 17, .medium)).tracking(-0.4)
                Spacer(); Text("Noop+").font(f(13, .semi))
            }
            Text(p == 0 ? "\(span), \(m.known.count) day\(m.known.count == 1 ? "" : "s") recorded" : "Every day").font(f(11)).foregroundStyle(soft).padding(.top, 2)
            if p == 0 { overview } else { table }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                Text(p == 0 ? "Recovery, sleep score and strain go from 0 to 100. Averages leave out days without data." : "Sleep is the score, asleep the time. HRV is heart rate variability in ms. Resting heart rate in bpm, breathing per minute, oxygen in %. Temperature in \(UnitText.temperatureName), against what’s usual for you.")
                Spacer(); Text("Page \(p + 1) of 2")
            }
            .font(f(8.5)).foregroundStyle(soft)
        }
        .foregroundStyle(ink).padding(.horizontal, 44).padding(.top, 44).padding(.bottom, 32)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Measure.allCases, id: \.self) { x in
                if x != .steps || store.mean(Measure.steps, m) != nil { chart(x) }
            }
            .padding(.top, 14)
            title("Your body").padding(.top, 18)
            line(["", "Average", b.map { $0.known.isEmpty ? "" : Fmt.string($0.first, "MMMM") } ?? "", "Lowest", "Highest", "Normal for you"], head: true)
            ForEach([Signal.hrv, .rhr, .resp, .temp, .ox]) { s in
                let v = m.days.compactMap { $0.flatMap { store.value(s, $0) } }
                if let a = store.mean(s, m), let lo = v.min(), let hi = v.max() {
                    let n = store.normal(s)
                    line(["\(s.name), \(s.unit)", s.text(a), b.flatMap { store.mean(s, $0) }.map(s.text) ?? "", s.text(lo), s.text(hi), n.map { "\(s.text($0.low)) to \(s.text($0.high))" } ?? "–"])
                }
            }
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    title("Training")
                    if m.sports.isEmpty { pair("No workouts", "") }
                    ForEach(m.sports.prefix(5), id: \.name) { s in pair(s.name, "\(s.times == 1 ? "once" : "\(s.times) times"), \(Fmt.hours(s.minutes))") }
                }
                VStack(alignment: .leading, spacing: 0) {
                    title("What stood out")
                    ForEach(Array(store.facts(m).enumerated()), id: \.offset) { _, x in pair(x.title, x.day.map { Fmt.string($0.date, "EEE d") } ?? "on average") }
                }
            }
            .padding(.top, 18)
        }
    }
    private func title(_ t: String) -> some View { Text(t).font(f(13, .medium)).padding(.bottom, 4) }
    private func pair(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(minLength: 6); Text(b).foregroundStyle(soft) }.font(f(10)).lineLimit(1).monospacedDigit().frame(height: 20).overlay(alignment: .top) { rule.frame(height: 0.5) }
    }
    private func line(_ c: [String], head: Bool = false) -> some View {
        HStack(spacing: 0) { ForEach(c.indices, id: \.self) { i in Text(c[i]).frame(width: i == 0 ? 167 : i == 5 ? 100 : 60, alignment: i == 0 ? .leading : .trailing) } }
            .font(f(head ? 9 : 10)).foregroundStyle(head ? soft : ink).lineLimit(1).monospacedDigit().frame(height: head ? 16 : 20).overlay(alignment: .top) { if !head { rule.frame(height: 0.5) } }
    }
    private func chart(_ x: Measure) -> some View {
        let v = m.days.map { $0.flatMap { store.amount(x, $0) } }, w = 390 / CGFloat(v.count), h: CGFloat = 6.6
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(x.name), average").font(f(10)).foregroundStyle(soft)
                Text(store.mean(x, m).map(x.text) ?? "–").font(f(22, .medium)).monospacedDigit().lineLimit(1)
                Text(DayStore.diff(store.mean(x, m), b.flatMap { store.mean(x, $0) }, than, x.gap)).font(f(8.5)).foregroundStyle(soft).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 117, alignment: .leading)
            VStack(spacing: 3) {
                ZStack {
                    // One shape for each colour, so the PDF stays sharp at any size.
                    ForEach([0, 1, 2, 3], id: \.self) { k in
                        Path { q in
                            for (i, a) in v.enumerated() {
                                guard kind(x, a) == k else { continue }
                                let r: CGFloat = k == 0 ? 0.7 : 2.6
                                for j in 0..<(a.map { min(10, max(1, Int(($0 / x.dot).rounded()))) } ?? 1) { q.addEllipse(in: CGRect(x: (CGFloat(i) + 0.5) * w - r, y: h * (10 - CGFloat(j) - 0.5) - r, width: 2 * r, height: 2 * r)) }
                            }
                        }
                        .fill(colour(x, k))
                    }
                }
                .frame(width: 390, height: h * 10)
                HStack(spacing: 0) { ForEach(v.indices, id: \.self) { i in Text(i == 0 || (i + 1) % 5 == 0 ? "\(i + 1)" : "").fixedSize().frame(width: w) } }.font(f(7.5)).foregroundStyle(soft)
            }
        }
    }
    private func kind(_ x: Measure, _ a: Double?) -> Int { guard let a else { return 0 }; return x != .recovery ? 1 : a >= 67 ? 1 : a >= 34 ? 2 : 3 }
    private func colour(_ x: Measure, _ k: Int) -> Color {
        if k == 0 { return Color(hex: 0xB8BEC8) }
        switch x { case .recovery: return [ink, Color(hex: 0x98A1AE), Color(hex: 0xE5401E)][k - 1]; case .sleep: return Color(hex: 0x3D6BE0); case .strain: return Color(hex: 0xE88A12); case .steps: return Color(hex: 0x2F9E62) }
    }

    private static let wide: [CGFloat] = [54, 46, 36, 40, 66, 34, 34, 42, 46, 36, 34, 39]
    private var table: some View {
        VStack(spacing: 0) {
            cells(["", "Recovery", "Sleep", "Asleep", "From and to", "Strain", "HRV", "Resting", "Breathing", "Temp.", "Oxygen", walked ? "Steps" : ""], soft)
            ForEach(0..<(m.days.lastIndex { $0 != nil } ?? -1) + 1, id: \.self) { i in
                let d = m.days[i], date = Calendar.current.date(byAdding: .day, value: i, to: m.first)!
                let s = { (x: Signal) -> String in d.flatMap { store.value(x, $0) }.map(x.text) ?? "" }
                cells([Fmt.string(date, "EEE d"), d?.recovery.map(String.init) ?? "", d?.sleepScore.map { "\(Int($0.rounded()))" } ?? "", d?.sleepMin.map(Fmt.hm) ?? "", d?.night.map { "\(Fmt.clock($0.start)) – \(Fmt.clock($0.end))" } ?? "",
                       d.flatMap { store.strain($0) }.map { "\(Int($0.rounded()))" } ?? "", s(.hrv), s(.rhr), s(.resp), s(.temp), s(.ox), s(.steps)], ink)
                    .overlay(alignment: .top) { rule.frame(height: 0.5) }
            }
        }
        .padding(.top, 14)
    }
    private func cells(_ c: [String], _ col: Color) -> some View {
        HStack(spacing: 0) { ForEach(c.indices, id: \.self) { i in Text(c[i]).frame(width: Self.wide[i], alignment: i == 0 ? .leading : .trailing) } }.font(f(8.5)).foregroundStyle(col).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(height: 21)
    }
}
