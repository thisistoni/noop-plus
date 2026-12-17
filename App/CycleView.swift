import StrandAnalytics
import SwiftUI

@MainActor extension DayStore {
    static let cycleKey = "cycle.on"
    /// Calendar days as numbers, so they can be counted.
    static func number(_ d: Date) -> Int { let c = Calendar.current; return c.dateComponents([.day], from: c.startOfDay(for: Date(timeIntervalSince1970: 0)), to: c.startOfDay(for: d)).day ?? 0 }
    static func date(_ n: Int) -> Date { let c = Calendar.current; return c.date(byAdding: .day, value: n, to: c.startOfDay(for: Date(timeIntervalSince1970: 0)))! }
    func loadPeriods() async {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        periods = await model.repo.periodStarts().compactMap { f.date(from: $0).map(Self.number) }.sorted()
    }
    func addPeriod(_ d: Date) async { await model.repo.logPeriodStart(day: Repository.localDayKey(d)); await loadPeriods() }
    func removePeriod(_ n: Int) async { await model.repo.deletePeriodStart(day: Repository.localDayKey(Self.date(n))); await loadPeriods() }

    /// Skin temperature by day, for the last `n` days.
    func warmth(_ n: Int) -> [Int: Double] { Dictionary(days.prefix(n).compactMap { d in value(Signal.temp, d).map { (Self.number(d.date), $0) } }, uniquingKeysWith: { a, _ in a }) }
    var cycle: CycleForecast? { CycleForecast(starts: periods, today: Self.number(Date()), temperature: warmth(60)) }
}

/// Where someone is in their cycle, and when the next period is likely.
struct CycleView: View {
    @EnvironmentObject private var store: DayStore
    @State private var sheet = false
    @State private var adding = false
    @State private var at: Int?
    @State private var fix: PeriodFix?
    private struct PeriodFix: Identifiable { let id: Int }
    private var today: Int { DayStore.number(Date()) }

    var body: some View {
        Page { BackHeader("Body") } content: {
            if let c = store.cycle, !c.stale { now(c) } else {
                PageTitle(store.periods.isEmpty ? "Track your cycle." : "Is a start missing?", store.periods.isEmpty ? "Log the first day of each period. Noop+ learns how long your cycles are, and sees when your skin gets warmer in the second half." : "The last one logged is \(today - store.periods.last!) days ago. Add the newest one and it goes on from there.")
                CycleRing(c: nil).frame(height: 250).padding(.vertical, 26)
            }
            if store.periods.last != today { Button("My period started today") { Haptic.tick(); Task { await store.addPeriod(Date()) } }.buttonStyle(Big()).padding(.top, 26) }
            Button("It started on another day") { Haptic.tick(); adding = true }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
            if let c = store.cycle, !c.stale { warm(c) }
            if store.periods.count > 0 { list }
            Text("An estimate. Don’t use it for contraception. The dates stay on this iPhone and in your backups.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 24)
        }
        .task { await store.loadPeriods() }
        .sheet(isPresented: $sheet) { Sheet { if let c = store.cycle { how(c) } } }
        .sheet(isPresented: $adding) { Sheet { DayPick { d in Task { await store.addPeriod(d) } } } }
        .sheet(item: $fix) { f in Sheet { DayPick(old: DayStore.date(f.id), remove: { Task { await store.removePeriod(f.id) } }) { d in Task { await store.removePeriod(f.id); await store.addPeriod(d) } } } }
    }

    @ViewBuilder private func now(_ c: CycleForecast) -> some View {
        ZStack {
            CycleRing(c: c).frame(height: 300)
            VStack(spacing: 0) {
                Text(tight: "\(c.day)", -4).font(.fixed(88)).monospacedDigit().contentTransition(.numericText())
                Text("Day of your cycle").font(.g(17)).foregroundStyle(C.sub)
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 10).dynamicTypeSize(...DynamicTypeSize.large).accessibilityElement(children: .ignore).accessibilityLabel("Day \(c.day) of your cycle")
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                Text(title(c)).font(.g(24, .medium)).tracking(-0.36).fixedSize(horizontal: false, vertical: true)
                Button { sheet = true } label: { InfoGlyph().frame(width: 44, height: 44) }.buttonStyle(Press()).accessibilityLabel("How this is calculated").padding(.vertical, -10)
            }
            Text(line(c)).font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 22)
        HStack(spacing: 7) {
            if c.rise != nil { Circle().fill(C.amber).frame(width: 8, height: 8); Text("Warmer nights").padding(.trailing, 12) }
            Circle().fill(Color(hex: 0x8A2A18)).frame(width: 8, height: 8); Text("Period likely")
        }
        .font(.g(13)).foregroundStyle(C.grey).padding(.top, 12).accessibilityHidden(true)
    }
    private func title(_ c: CycleForecast) -> String {
        let a = c.next.lowerBound - today, b = c.next.upperBound - today, n = { (n: Int) in n == 1 ? "1 day" : "\(n) days" }
        if c.late { return "\(n(today - c.next.upperBound)) later than expected" }
        return a > 0 ? "Next period in \(a) to \(n(b))" : b == 0 ? "Your period is due today" : "Your period is due any day"
    }
    private func line(_ c: CycleForecast) -> String {
        let when = "\(Fmt.string(DayStore.date(c.next.lowerBound), "d MMM")) to \(Fmt.string(DayStore.date(c.next.upperBound), "d MMM"))"
        if c.late { return "It was likely from \(when)." }
        return "Likely \(when)." + (c.learned == 0 ? " This uses the average of everyone until it knows yours." : "")
    }

    /// Skin temperature by cycle day, with the cycle before it in the dark.
    @ViewBuilder private func warm(_ c: CycleForecast) -> some View {
        let t = store.warmth(120), last = today - c.day + 1, before = store.periods.last { $0 < last && CycleForecast.possible.contains(last - $0) }
        let n = max(c.length + c.spread, c.day, before.map { last - $0 } ?? 0), run = { (from: Int, count: Int) in (0..<count).compactMap { i in t[from + i].map { (i, $0) } } }
        let a = run(last, c.day), b = before.map { run($0, last - $0) } ?? []
        if a.count + b.count >= 5 {
            let all = (a + b).map(\.1), lo = min(-0.4, all.min()!), hi = max(0.6, all.max()!)
            Section2("Skin temperature")
            Text(c.rise.map { "Warmer since day \($0), so you’re likely in the second half. A higher resting heart rate, a lower heart rate variability and less recovery are normal now." } ?? "It goes up by a few tenths of a degree in the second half, and falls again with your period.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
            Text(at.map { i in "Day \(i + 1): " + (a.first { $0.0 == i }.map { "\(Signal.temp.text($0.1)) \(Signal.temp.unit)" } ?? "no reading") + (b.first { $0.0 == i }.map { ", \(Signal.temp.text($0.1)) the cycle before" } ?? "") } ?? "Against what’s usual for you, in \(Signal.temp.unit)")
                .font(.g(15)).monospacedDigit().foregroundStyle(at == nil ? C.grey : .white).padding(.top, 16)
            Canvas { g, s in
                let x = { (i: Int) in 6 + CGFloat(i) / CGFloat(max(1, n - 1)) * (s.width - 12) }, y = { (v: Double) in s.height - 8 - CGFloat((v - lo) / (hi - lo)) * (s.height - 16) }
                func way(_ p: [(Int, Double)]) -> Path { var l = Path(); l.addLines(p.indices.map { k in let w = p[max(0, k - 1)...min(p.count - 1, k + 1)]; return CGPoint(x: x(p[k].0), y: y(w.map(\.1).reduce(0, +) / Double(w.count))) }); return l }
                let st = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                if let r = c.rise { var l = Path(); l.move(to: .init(x: x(r - 1), y: 0)); l.addLine(to: .init(x: x(r - 1), y: s.height)); g.stroke(l, with: .color(C.pill), lineWidth: 1) }
                g.stroke(way(b), with: .color(C.pill), style: st); g.stroke(way(a), with: .color(C.amber), style: st)
            }
            .frame(height: 120).overlay {
                GeometryReader { g in
                    if let at { Rectangle().fill(.white.opacity(0.35)).frame(width: 1).position(x: 6 + CGFloat(at) / CGFloat(max(1, n - 1)) * (g.size.width - 12), y: g.size.height / 2) }
                    Scrub { f in let k = f.map { min(n - 1, max(0, Int(($0 * CGFloat(n - 1)).rounded()))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }
                }
            }
            .padding(.top, 6).accessibilityHidden(true)
            HStack { Text("Day 1"); Spacer(); Text("\(n)") }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 6)
            HStack(spacing: 7) { Circle().fill(C.amber).frame(width: 8, height: 8); Text("This cycle"); if !b.isEmpty { Circle().fill(C.faint).frame(width: 8, height: 8).padding(.leading, 12); Text("The one before") } }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 10)
        }
    }
    @ViewBuilder private var list: some View {
        let p = Array(store.periods.reversed().prefix(12)), old = store.cycle?.stale ?? true
        Section2("Your cycles")
        ForEach(Array(p.enumerated()), id: \.element) { i, n in
            Row(Fmt.string(DayStore.date(n), "EEEE d MMMM"), i == 0 && !old ? "The one now" : "", value: i == 0 ? old ? "–" : "Day \(today - n + 1)" : CycleForecast.possible.contains(p[i - 1] - n) ? "\(p[i - 1] - n) days" : "–", first: i == 0) { fix = PeriodFix(id: n) }
        }
    }
    @ViewBuilder private func how(_ c: CycleForecast) -> some View {
        Text("How this is worked out").font(.g(20, .medium)).tracking(-0.2)
        Group {
            Text(c.learned == 0 ? "Your own length isn’t known yet, so it starts with the average of everyone: \(c.length) days, give or take \(c.spread)." : "From the starts you logged. The middle one of your last \(c.learned == 1 ? "cycle" : "\(c.learned) cycles") counts, so one odd cycle changes little.")
            Text("Your usual length is \(c.length) days, give or take \(c.spread).").foregroundStyle(.white)
            Text(c.rise.map { "Your skin got warmer on day \($0), which usually happens after ovulation. From there it’s about 12 days to the next period, whatever the length of the first half." } ?? "After ovulation, your skin gets warmer. Once Noop+ sees that in your nights, it counts about 12 days on from there.")
        }
        .font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
    }
}

/// A dot for every day of the cycle, clockwise from the top.
private struct CycleRing: View {
    let c: CycleForecast?
    var body: some View {
        let n = c.map { max($0.length + $0.spread + 1, $0.day) } ?? 28, today = DayStore.number(Date())
        let due = c.map { c in let d = today - c.day + 1; return (c.next.lowerBound - d + 1)...(c.next.upperBound - d + 1) }
        Dots([c?.day ?? 0, n, c?.rise ?? 0, due?.lowerBound ?? 0]) { s in
            (0..<90).map { i in
                let a = Double(min(i, n - 1)) / Double(n) * 2 * .pi - .pi / 2, R = min(s.width, s.height) / 2 - 14, d = i + 1
                let past = c.map { d < $0.day } ?? false, now = d == c?.day, soon = due?.contains(d) ?? false, warm = c?.rise.map { d >= $0 } ?? false
                let col: RGB = now ? .pure : d == 1 && c != nil || soon ? .red : past ? warm ? .amber : .slate : .dim
                return Dot(x: s.width / 2 + cos(a) * R, y: s.height / 2 + sin(a) * R, r: i >= n ? 0 : now ? 11 : soon && !past ? 5 : past || d == 1 && c != nil ? 7 : 4, c: soon && !now ? col.faded : col, delay: Double(i) * 0.015)
            }
        }
    }
}

/// Picks the first day of a period, or changes one.
private struct DayPick: View {
    var old: Date?, remove: () -> Void = {}
    let done: (Date) -> Void
    @State private var d = Date()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Text(old == nil ? "When did it start?" : "Change this start").font(.g(20, .medium)).tracking(-0.2).onAppear { if let old { d = old } }
        DatePicker("", selection: $d, in: ...Date(), displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(C.blue).padding(.top, 8)
        Button(old == nil ? "Add" : "Save") { Haptic.tick(); done(d); dismiss() }.buttonStyle(Big()).padding(.top, 10)
        if old != nil { Button("Remove it") { Haptic.tick(); remove(); dismiss() }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press()) }
    }
}
