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
        periodEnds = await model.repo.periodEnds().compactMap { f.date(from: $0).map(Self.number) }.sorted()
    }
    func addPeriod(_ d: Date) async { await model.repo.logPeriodStart(day: Repository.localDayKey(d)); await loadPeriods() }
    func removePeriod(_ n: Int) async { await model.repo.deletePeriodStart(day: Repository.localDayKey(Self.date(n))); await loadPeriods() }
    func addPeriodEnd(_ d: Date) async { await model.repo.logPeriodEnd(day: Repository.localDayKey(d)); await loadPeriods() }
    func removePeriodEnd(_ n: Int) async { await model.repo.deletePeriodEnd(day: Repository.localDayKey(Self.date(n))); await loadPeriods() }

    /// Skin temperature by day, for the last `n` days.
    func warmth(_ n: Int) -> [Int: Double] { Dictionary(days.prefix(n).compactMap { d in value(Signal.temp, d).map { (Self.number(d.date), $0) } }, uniquingKeysWith: { a, _ in a }) }
    var cycle: CycleForecast? { CycleForecast(starts: periods, today: Self.number(Date()), temperature: warmth(60)) }
    /// Every logged cycle as days, newest first.
    var cycles: [CycleDays] { CycleDays.history(starts: periods, ends: periodEnds, today: Self.number(Date()), temperature: warmth(240)) }
    /// "Day 18, period in 9 to 11 days", for the row on Body.
    var cycleLine: String? {
        guard let c = cycle, !c.stale else { return nil }
        let t = Self.number(Date()), a = c.next.lowerBound - t, b = c.next.upperBound - t
        return "Day \(c.day), " + (c.late ? "period \(t - c.next.upperBound == 1 ? "1 day" : "\(t - c.next.upperBound) days") late" : a > 0 ? "period in \(a) to \(b) days" : "period due any day")
    }
    /// Where a day falls in its cycle: the cycle day, and its colour on a strip (period, warmer second half, or neither).
    func cycleDay(_ d: Date) -> (day: Int, col: RGB)? {
        let n = Self.number(d)
        guard let c = cycles.first(where: { $0.start <= n }), !c.gap, n - c.start < (c.length ?? 60) else { return nil }
        let k = n - c.start + 1
        return (k, k <= c.period ? .red : c.rise.map { k >= $0 } == true ? .amber : .slate.times(0.55))
    }
}

/// Where someone is in their cycle, when the next period is likely, every cycle before as a row of days,
/// and the skin temperature that tells the two halves apart.
struct CycleView: View {
    @EnvironmentObject private var store: DayStore
    @State private var sheet = false
    @State private var pick: DayPick.Kind?
    @State private var at: Int?
    @State private var edit: CycleDays?
    private var today: Int { DayStore.number(Date()) }

    var body: some View {
        let all = store.cycles, now = all.first
        Page { BackHeader("Body") } content: {
            if let c = store.cycle, !c.stale, let now { ring(c, now) } else {
                PageTitle(store.periods.isEmpty ? "Track your cycle." : "Is a start missing?", store.periods.isEmpty ? "Log the first day of each period, and the last if you like. Noop+ learns how long your cycles are, and sees when your skin gets warmer in the second half." : "The last one logged is \(today - store.periods.last!) days ago. Add the newest one and it goes on from there.")
                CycleRing(c: nil, now: nil).frame(height: 250).padding(.vertical, 26)
            }
            buttons(now)
            if all.contains(where: { $0.length != nil }) || now != nil { rows(all) }
            if let c = store.cycle, !c.stale, let now { warm(c, now) }
            Text("An estimate. Don’t use it for contraception. The dates stay on this iPhone and in your backups.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 28)
        }
        .task { await store.loadPeriods() }
        #if DEBUG
        .onAppear { if let p = Debug.arg("--pick").flatMap(Int.init) { at = p } }
        #endif
        .sheet(isPresented: $sheet) { Sheet { if let c = store.cycle { how(c) } } }
        .sheet(item: $pick) { k in Sheet { DayPick(kind: k, from: k == .end ? now?.start : nil) { d in Task { k == .end ? await store.addPeriodEnd(d) : await store.addPeriod(d) } } } }
        .sheet(item: $edit) { c in Sheet { CycleEdit(c: c) } }
    }

    // MARK: Now

    @ViewBuilder private func ring(_ c: CycleForecast, _ now: CycleDays) -> some View {
        let t = store.warmth(c.day + 1), stage = now.stage(c.day, nights: (0..<c.day).filter { t[today - $0] != nil }.count)
        ZStack {
            CycleRing(c: c, now: now).frame(height: 300)
            VStack(spacing: 0) {
                Text(tight: "\(c.day)", -4).font(.fixed(88)).monospacedDigit().contentTransition(.numericText())
                Text(stage.map { "Day \(c.day), \($0.lowercased())" } ?? "Day \(c.day) of your cycle").font(.g(17)).foregroundStyle(C.sub).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 10).dynamicTypeSize(...DynamicTypeSize.large).accessibilityElement(children: .ignore)
        .accessibilityLabel("Day \(c.day) of your cycle" + (stage.map { ", \($0.lowercased())" } ?? ""))
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                Text(title(c)).font(.g(24, .medium)).tracking(-0.36).fixedSize(horizontal: false, vertical: true)
                Button { sheet = true } label: { InfoGlyph().frame(width: 44, height: 44) }.buttonStyle(Press()).accessibilityLabel("How this is calculated").padding(.vertical, -10)
            }
            Text(line(c)).font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 22)
        HStack(spacing: 7) {
            Circle().fill(C.runDown).frame(width: 8, height: 8); Text("Period").padding(.trailing, 10)
            if all(c) { Circle().fill(C.amber).frame(width: 8, height: 8); Text("Warmer nights").padding(.trailing, 10) }
            Circle().strokeBorder(C.runDown, lineWidth: 1.6).frame(width: 9, height: 9); Text("Expected")
        }
        .font(.g(13)).foregroundStyle(C.grey).padding(.top, 12).accessibilityHidden(true).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private func all(_ c: CycleForecast) -> Bool { c.rise != nil || store.cycles.contains { $0.rise != nil } }
    private func title(_ c: CycleForecast) -> String {
        let a = c.next.lowerBound - today, b = c.next.upperBound - today, n = { (n: Int) in n == 1 ? "1 day" : "\(n) days" }
        if c.late { return "\(n(today - c.next.upperBound)) later than expected" }
        return a > 0 ? "Next period in \(a) to \(n(b))" : b == 0 ? "Your period is due today" : "Your period is due any day"
    }
    private func line(_ c: CycleForecast) -> String {
        let when = "\(Fmt.string(DayStore.date(c.next.lowerBound), "d MMMM")) to \(Fmt.string(DayStore.date(c.next.upperBound), "d MMMM"))"
        if c.late { return "It was likely from \(when)." }
        return "Likely \(when)." + (c.learned == 0 ? " This uses the average of everyone until it knows yours." : "")
    }

    /// Logging: the start, or the end while a period is going on and its end isn't in yet.
    @ViewBuilder private func buttons(_ now: CycleDays?) -> some View {
        let open = now.map { !$0.known && today - $0.start >= 1 && today - $0.start < CycleDays.longestPeriod } ?? false
        if open {
            Button("My period ended today") { Haptic.tick(); Task { await store.addPeriodEnd(Date()) } }.buttonStyle(Big()).padding(.top, 26)
            Button("It ended on another day") { Haptic.tick(); pick = .end }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
        } else {
            if store.periods.last != today { Button("My period started today") { Haptic.tick(); Task { await store.addPeriod(Date()) } }.buttonStyle(Big()).padding(.top, 26) }
            Button("It started on another day") { Haptic.tick(); pick = .start }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
        }
    }

    // MARK: Every cycle

    @ViewBuilder private func rows(_ all: [CycleDays]) -> some View {
        let shown = Array(all.prefix(8)), lengths = all.compactMap(\.length), c = store.cycle
        let cols = min(45, max(31, (shown.compactMap(\.length).max() ?? 0) + 1, (c.map { $0.length + $0.spread } ?? 0) + 1))
        Section2("Your cycles")
        Text(CycleDays.regular(lengths) && c != nil ? "Regular, \(c!.length) days, give or take \(c!.spread)." : c.map { $0.learned > 0 ? "\($0.length) days on average, give or take \($0.spread)." : "Your usual length shows after the next start." } ?? "")
            .font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 0) {
            ForEach(shown, id: \.start) { x in
                Button { Haptic.tick(); edit = x } label: {
                    HStack(spacing: 8) {
                        Text(Fmt.string(DayStore.date(x.start), "d MMM")).font(.g(13)).foregroundStyle(C.grey).frame(width: 50, alignment: .leading)
                        CycleRow(x: x, cols: cols, c: x.length == nil ? c : nil)
                        Text(x.length.map { x.gap ? "–" : "\($0) days" } ?? "Day \(today - x.start + 1)").font(.g(13, x.length == nil ? .medium : .regular)).foregroundStyle(x.length == nil ? .white : C.sub)
                            .monospacedDigit().lineLimit(1).frame(width: 58, alignment: .trailing)
                    }
                    .frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(Press())
                .accessibilityLabel("Started \(Fmt.string(DayStore.date(x.start), "d MMMM")), " + (x.length.map { x.gap ? "a start may be missing after it" : "\($0) days" } ?? "day \(today - x.start + 1) now") + ", period \(x.period) days\(x.known ? "" : ", end not logged")")
                .accessibilityHint("Change or remove it")
            }
            GeometryReader { g in
                let w = g.size.width - 116
                ForEach([1, 14, 28], id: \.self) { d in
                    Text("\(d)").font(.g(12)).foregroundStyle(C.grey).monospacedDigit().fixedSize().position(x: 58 + (CGFloat(d) - 0.5) / CGFloat(cols) * w, y: 8)
                }
            }
            .frame(height: 18).padding(.top, 4).accessibilityHidden(true)
        }
        .padding(.top, 14).dynamicTypeSize(...DynamicTypeSize.large)
    }

    // MARK: Skin temperature

    /// Skin temperature by cycle day, with the cycle before it in the dark.
    @ViewBuilder private func warm(_ c: CycleForecast, _ now: CycleDays) -> some View {
        let t = store.warmth(120), last = now.start, before = store.cycles.dropFirst().first.flatMap { $0.gap ? nil : $0.start }
        let n = max(c.length + c.spread, c.day, before.map { last - $0 } ?? 0), run = { (from: Int, count: Int) in (0..<count).compactMap { i in t[from + i].map { (i, $0) } } }
        let a = run(last, c.day), b = before.map { run($0, last - $0) } ?? []
        if a.count + b.count >= 5 {
            let all = (a + b).map(\.1), lo = min(-0.4, all.min()!), hi = max(0.6, all.max()!)
            let deg = { (v: Double) in (v > 0.005 ? "+" : v < -0.005 ? "−" : "") + String(format: "%.1f", abs(UnitText.temperature(v))) }
            Section2("Skin temperature")
            Text(c.rise.map { "Warmer since day \($0), so you’re likely in the second half. A higher resting heart rate, a lower heart rate variability and less recovery are normal now." } ?? "It goes up by a few tenths of a degree in the second half, and falls again with your period.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
            Text(at.map { i in
                var s = AttributedString("Day \(i + 1)"); s.foregroundColor = .white; s.font = .g(17, .medium)
                let mine = a.first { $0.0 == i }.map { "\(deg($0.1)) \(UnitText.temperatureName)" } ?? (i + 1 > c.day ? "not yet" : "no reading")
                return s + AttributedString(", \(mine)") + AttributedString(b.first { $0.0 == i }.map { ",  \(deg($0.1)) the cycle before" } ?? "")
            } ?? AttributedString("Against what’s usual for you, in \(UnitText.temperatureName)"))
                .font(.g(17)).monospacedDigit().foregroundStyle(at == nil ? C.grey : C.sub).lineLimit(1).minimumScaleFactor(0.7).frame(height: 24, alignment: .leading).padding(.top, 16)
            GeometryReader { g in
                let w = g.size.width - 6, h = g.size.height, x = { (i: Int) in CGFloat(i) / CGFloat(max(1, n - 1)) }, y = { (v: Double) in CGFloat((v - lo) / (hi - lo)) }
                // Each night with the one before and after it, because a single night says little.
                let way = { (p: [(Int, Double)]) in p.indices.map { k in let m = p[max(0, k - 1)...min(p.count - 1, k + 1)]; return CGPoint(x: x(p[k].0), y: y(m.map(\.1).reduce(0, +) / Double(m.count))) } }
                Curve(way(b).map { CGPoint(x: $0.x * w, y: (1 - $0.y) * h) }).path.stroke(C.faint, style: .init(lineWidth: 2, lineCap: .round, dash: [0.01, 5]))
                if let r = c.rise { Rectangle().fill(LinearGradient(colors: [.clear, C.faint, .clear], startPoint: .top, endPoint: .bottom)).frame(width: 1, height: h).position(x: x(r - 1) * w, y: h / 2) }
                // The period's days, along the floor.
                ForEach(0..<min(now.period, n), id: \.self) { i in Circle().fill(C.runDown.opacity(now.known || i == 0 ? 0.9 : 0.45)).frame(width: 4, height: 4).position(x: x(i) * w, y: h + 6) }
                Glow(token: "\(c.day)\(a.count)\(b.count)", at: way(a), tint: Signal.temp.tint, pick: at.flatMap { i in a.firstIndex { $0.0 == i } }).frame(width: w)
                Scrub { f in let k = f.map { min(n - 1, max(0, Int(($0 * g.size.width / w * CGFloat(n - 1)).rounded()))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }
            }
            .frame(height: 170)
            .padding(.top, 18).accessibilityElement().accessibilityLabel("Skin temperature this cycle" + (c.rise.map { ", warmer since day \($0)" } ?? ""))
            HStack { Text("Day 1"); Spacer(); Text("Day \(n)") }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 16)
            HStack(spacing: 7) {
                Circle().fill(Signal.temp.tint.color).frame(width: 8, height: 8); Text("This cycle")
                if !b.isEmpty { Circle().fill(C.faint).frame(width: 8, height: 8).padding(.leading, 12); Text("The one before") }
            }
            .font(.g(13)).foregroundStyle(C.grey).padding(.top, 10)
        }
    }
    @ViewBuilder private func how(_ c: CycleForecast) -> some View {
        Text("How this is worked out").font(.g(20, .medium)).tracking(-0.2)
        Group {
            Text(c.learned == 0 ? "Your own length isn’t known yet, so it starts with the average of everyone: \(c.length) days, give or take \(c.spread)." : "From the starts you logged. The middle one of your last \(c.learned == 1 ? "cycle" : "\(c.learned) cycles") counts, so one odd cycle changes little.")
            Text("Your usual length is \(c.length) days, give or take \(c.spread). Cycles that differ by seven days or less count as regular.").foregroundStyle(.white)
            Text(c.rise.map { "Your skin got warmer on day \($0), which usually happens after ovulation. From there it’s about 12 days to the next period, whatever the length of the first half." } ?? "After ovulation, your skin gets warmer. Once Noop+ sees that in your nights, it counts about 12 days on from there.")
            Text("Period days come from the ends you log. Where none is logged, the usual length is drawn, fainter.")
        }
        .font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
    }
}

extension CycleDays: @retroactive Identifiable { public var id: Int { start } }

/// A dot for every day of the cycle, clockwise from the top: the period red, warmer nights amber, the expected period as rings.
private struct CycleRing: View {
    let c: CycleForecast?, now: CycleDays?
    var body: some View {
        let n = c.map { max($0.length + $0.spread + 1, $0.day) } ?? 28, today = DayStore.number(Date())
        let due = c.map { c in let d = today - c.day + 1; return (c.next.lowerBound - d + 1)...(c.next.upperBound - d + 1) }
        Dots([c?.day ?? 0, n, c?.rise ?? 0, due?.lowerBound ?? 0, now?.period ?? 0]) { s in
            (0..<90).map { i in
                let a = Double(min(i, n - 1)) / Double(n) * 2 * .pi - .pi / 2, R = min(s.width, s.height) / 2 - 14, d = i + 1
                let past = c.map { d < $0.day } ?? false, isNow = d == c?.day, soon = !past && !isNow && (due?.contains(d) ?? false), warm = c?.rise.map { d >= $0 } ?? false
                let bleed = past && d <= (now?.period ?? 0), guess = bleed && !(now?.known ?? false) && d > 1
                let col: RGB = isNow ? .pure : soon ? .red : bleed ? (guess ? .red.times(0.6) : .red) : past ? warm ? .amber : .slate : .dim
                return Dot(x: s.width / 2 + cos(a) * R, y: s.height / 2 + sin(a) * R, r: i >= n ? 0 : isNow ? 11 : soon ? 6.5 : past ? 7 : 4, c: col, delay: Double(i) * 0.015, ring: soon)
            }
        }
    }
}

/// One cycle as a row of days: the period red, warmer nights amber, the rest quiet. The one now also shows today and what's expected.
private struct CycleRow: View {
    let x: CycleDays, cols: Int
    var c: CycleForecast?
    var body: some View {
        let today = DayStore.number(Date()), len = x.length ?? (c.map { max($0.length + $0.spread, today - x.start + 1) } ?? today - x.start + 1)
        let due = c.map { (($0.next.lowerBound - x.start + 1)...($0.next.upperBound - x.start + 1)) }, day = today - x.start + 1
        Dots("\(x.start) \(x.length ?? -day) \(x.period) \(x.known) \(x.rise ?? 0) \(cols)") { s in
            let p = s.width / CGFloat(cols)
            return (1...cols).map { d in
                var c: RGB = .dim, r: CGFloat = 0, ring = false
                if d <= min(len, cols) {
                    if x.length == nil, d > day { if due?.contains(d) == true { c = .red; r = 3.1; ring = true } else { r = 1.3 } }
                    else if x.length == nil, d == day { c = .pure; r = 3.4 }
                    else { c = d <= x.period ? (x.known || d == 1 ? .red : .red.times(0.6)) : x.rise.map { d >= $0 } == true ? .amber.times(0.88) : .slate.times(0.55); r = 2.6 }
                }
                return Dot(x: (CGFloat(d) - 0.5) * p, y: s.height / 2, r: r, c: c, delay: Double(d) * 0.01, ring: ring)
            }
        }
        .frame(height: 12)
    }
}

/// Changes one cycle: its first day, the last day of its period, or takes it out.
private struct CycleEdit: View {
    let c: CycleDays
    @EnvironmentObject private var store: DayStore
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date()
    @State private var end = Date()
    @State private var ends = false
    private var old: Int? { CycleDays.end(of: c.start, next: c.length.map { c.start + $0 }, ends: store.periodEnds) }
    var body: some View {
        let today = Date(), s = Calendar.current.startOfDay(for: start)
        Text("The cycle from \(Fmt.string(DayStore.date(c.start), "d MMMM"))").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
            .onAppear { start = DayStore.date(c.start); end = DayStore.date(old ?? c.start + c.period - 1); ends = old != nil }
        Row(title: "First day", first: true) { DatePicker("First day", selection: $start, in: ...today, displayedComponents: .date).labelsHidden().tint(C.blue) }.padding(.top, 8)
        Row(title: "Last day of the period", sub: ends ? "" : "Not logged") {
            if ends { DatePicker("Last day", selection: $end, in: s...min(today, s.addingTimeInterval(13 * 86_400)), displayedComponents: .date).labelsHidden().tint(C.blue) }
            else { Button("Add") { Haptic.tick(); end = min(today, s.addingTimeInterval(Double(c.period - 1) * 86_400)); ends = true }.font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 36).background(C.card, in: Capsule()).buttonStyle(Press()) }
        }
        Button("Save") { Haptic.tick(); save(); dismiss() }.buttonStyle(Big()).padding(.top, 14)
        if old != nil { Button("Forget the last day") { Haptic.tick(); Task { if let o = old { await store.removePeriodEnd(o) } }; dismiss() }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press()) }
        Button("Remove this cycle") { Haptic.tick(); Task { if let o = old { await store.removePeriodEnd(o) }; await store.removePeriod(c.start) }; dismiss() }
            .font(.g(17, .medium)).foregroundStyle(C.runDownText).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
    }
    private func save() {
        let n = DayStore.number(start), e = DayStore.number(end), o = old
        Task {
            if n != c.start { await store.removePeriod(c.start); await store.addPeriod(start) }
            if ends, e != o, e >= n { if let o { await store.removePeriodEnd(o) }; await store.addPeriodEnd(end) }
        }
    }
}

/// Picks the first or the last day of a period.
private struct DayPick: View {
    enum Kind: Identifiable { case start, end; var id: Self { self } }
    let kind: Kind
    var from: Int?
    let done: (Date) -> Void
    @State private var d = Date()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let lo = from.map(DayStore.date) ?? .distantPast
        Text(kind == .start ? "When did it start?" : "When did it end?").font(.g(20, .medium)).tracking(-0.2)
        DatePicker("", selection: $d, in: lo...Date(), displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(C.blue).padding(.top, 8)
        Button("Add") { Haptic.tick(); done(d); dismiss() }.buttonStyle(Big()).padding(.top, 10)
    }
}
