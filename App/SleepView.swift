import StrandAnalytics
import SwiftUI

/// The Sleep tab, and the same page for any past night.
struct SleepView: View {
    @State var offset: Int
    var back: String?
    var openAlarm: () -> Void = {}, openDebt: () -> Void = {}
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var live: LiveState
    @State private var sheet: How?
    @State private var small = false
    @State private var draft: SleepDraft?
    @State private var poster: Poster?
    @ObservedObject private var insights = Insights.shared

    init(offset: Int = 0, back: String? = nil, openAlarm: @escaping () -> Void = {}, openDebt: @escaping () -> Void = {}) { _offset = State(initialValue: offset); self.back = back; self.openAlarm = openAlarm; self.openDebt = openDebt }

    var body: some View {
        Page(onScroll: { y in if (y > 8) != small { withAnimation(.easeOut(duration: 0.2)) { small = y > 8 } } },
             bar: small ? Color(hex: 0x070C28) : .clear) { header } content: {
            if let d = store.day(offset) {
                VStack(alignment: .leading, spacing: 0) { if let m = d.sleepMin { night(d, m) } else { empty(d) }; naps(d) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alignment: .top) { sky(d).padding(.horizontal, -24).offset(y: -Self.above) }
                if offset == 0 { tonight }
                SleepHours(offset: offset)
                TrendSection(score: .sleep, offset: offset)
                if d.sleepMin != nil { week(d) }
                if offset < DayStore.editable, store.oldest > 0 { Row("Add missing sleep") { draft = blank(d) }.padding(.top, 24) }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .formulaSheet($sheet)
        .sheet(item: $draft) { d in Sheet { SleepSheet(d: d) } }
        .posterSheet($poster)
        .task(id: "\(offset) \(store.version)") { if let d = store.day(offset) { await store.lookWhy(d) } }
        #if DEBUG
        .task {
            // `--sleep 1:night` goes back a day and opens its times. `nap` and `add` work too.
            guard let a = Debug.arg("--sleep")?.split(separator: ":"), let o = a.first.flatMap({ Int($0) }) else { return }
            while !store.loaded { try? await Task.sleep(for: .milliseconds(200)) }
            offset = o; try? await Task.sleep(for: .seconds(1.5))
            guard a.count == 2, let d = store.day(o) else { return }
            draft = a[1] == "night" ? d.night.map { SleepDraft($0, nap: false) } : a[1] == "nap" ? d.naps.first.map { SleepDraft($0, nap: true) } : blank(d)
        }
        .task { if Debug.arg("--poster-sheet") == "night" { while !store.loaded { try? await Task.sleep(for: .milliseconds(200)) }; try? await Task.sleep(for: .seconds(3)); if let d = store.day(offset), d.night?.stages.isEmpty == false { poster = .night(d) } } }
        #endif
    }

    private var header: some View {
        HStack(spacing: 0) {
            if let back { BackButton(back) } else { Text(store.day(offset).map { $0.offset == 0 ? "Last night" : $0.short } ?? "Last night").font(.g(17, .semi)).contentTransition(.numericText()) }
            Spacer(minLength: 0)
            if back == nil { AlarmChip(open: openAlarm).padding(.trailing, 4); step(1, "Night before", false); step(-1, "Night after", true) }
            if let d = store.day(offset), d.sleepMin != nil, d.night?.stages.isEmpty == false { ShareIcon { poster = .night(d) }.padding(.leading, back == nil ? -8 : 0) }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
    private func step(_ by: Int, _ l: String, _ flip: Bool) -> some View {
        let to = offset + by, ok = to >= 0 && to <= store.oldest
        return Button { Haptic.tick(); withAnimation(.snappy(duration: 0.35)) { offset = to } } label: { Chevron(flip: flip).frame(width: 40, height: 44) }
            .buttonStyle(Press()).foregroundStyle(ok ? .white : Color(hex: 0x3B4760)).disabled(!ok).accessibilityLabel(l)
    }

    /// Night sky with the moon as it really stood that day.
    private static let above: CGFloat = 520          // reaches past the header, and past a pull down
    private func sky(_ d: Day) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(stops: [.init(color: Color(hex: 0x111C52), location: 0), .init(color: Color(hex: 0x0A1238), location: 0.24),
                                   .init(color: Color(hex: 0x050920), location: 0.53), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 680).padding(.top, Self.above - 120).background(alignment: .top) { Color(hex: 0x111C52).frame(height: Self.above - 119) }
            Dots(d.key) { s in Self.stars(s, d.date) }
                .frame(height: 390).padding(.horizontal, 12).padding(.top, Self.above - 120)
        }
        .frame(height: 560 + Self.above, alignment: .top).allowsHitTesting(false)
    }
    static func stars(_ s: CGSize, _ date: Date) -> [Dot] {
        var seed: UInt64 = 8
        func r() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        let mr: CGFloat = 38, mx = s.width - mr - 22, my: CGFloat = 178
        var out: [Dot] = []
        for _ in 0..<90 {
            let x = r() * s.width, y = r() * s.height, b = r()
            if hypot(x - mx, y - my) < mr + 12 || (y > 68 && y < 112) || (y > 120 && x < s.width * 0.72) { continue }   // clear of the moon and the figures
            let f = Double(0.45 + 0.55 * (1 - y / s.height))
            var c = RGB(0); c.r = 170 * f; c.g = 190 * f; c.b = 255 * f
            out.append(Dot(x: x, y: y, r: 0.5 + b * b * 1.1, c: c, delay: Double(r()) * 0.3))
        }
        let moon = Moon(date)
        for a in -6...6 { for b in -6...6 {
            let u = Double(a) / 6.2, v = Double(b) / 6.2
            if u * u + v * v > 1 { continue }
            let lit = moon.lit(u, v)
            out.append(Dot(x: mx + CGFloat(u) * mr, y: my + CGFloat(v) * mr, r: lit ? 2.7 : 1.1, c: lit ? RGB(0xFFF6DE) : RGB(0x465696), delay: 0.12 + Double(a + 6) * 0.018))
        } }
        return out
    }

    // MARK: The night

    @ViewBuilder private func night(_ d: Day, _ min: Double) -> some View {
        let aim = d.book?.aim ?? SleepBook.prior(age: nil), short = aim.rounded() - min.rounded()          // from the minutes on screen, so 7:04 h less 6:49 h is 15 min
        Headline(value: d.sleepScore.map { String(Int($0.rounded())) } ?? "–", name: "Sleep score",
                 line: store.rescoring ? "Working out your scores again." : (d.night?.stages.isEmpty == false ? insights.line(.sleep, d) : nil) ?? d.night.map { "Asleep from \(Fmt.clock($0.start)) to \(Fmt.clock($0.end))" } ?? "Asleep for \(Fmt.span(min))",
                 info: { sheet = .sleep(d) })
        if let n = d.night, !n.stages.isEmpty { DepthChart(n: n, change: store.canEdit(n, d) ? { draft = SleepDraft(n, nap: false) } : nil) }
        // Minutes with no readings at all count as neither, so they're said once, quietly, when there are some.
        if let u = d.night?.unrecordedMin, u >= 1 {
            Text("\(Fmt.span(u)) not recorded, not counted as sleep.").font(.g(15)).foregroundStyle(C.grey).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        }
        // Awake is the waking the stages hold: a stretch not recorded and the gap between two pieces of a night are
        // neither. Efficiency is over the same recorded time, so the three numbers on screen agree.
        let awake = d.night.map { n in n.stages.isEmpty ? Swift.max(0, (Double(n.end - n.start) / 60).rounded() - min.rounded() - n.unrecordedMin.rounded())
            : (Double(n.stages.filter { $0.stage == "wake" }.reduce(0) { $0 + $1.end - $1.start }) / 60).rounded() }
        let efficiency = awake.map { a in min.rounded() / Swift.max(1, min.rounded() + a) } ?? d.metric?.efficiency
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 0) {
                fact(Fmt.hours(min), "Asleep")
                Button { sheet = .night(d) } label: { fact(Fmt.hours(aim), "The night’s aim") }.buttonStyle(Press()).disabled(d.book == nil)
                if short > 0 { fact(length(short), "Too short") } else { fact(length(-short), "Extra") }
            }
            HStack(alignment: .top, spacing: 0) {
                fact(awake.map(length), "Awake in bed")
                fact(efficiency.map { "\(Int(($0 * 100).rounded()))%" }, "Efficiency")
                fact(d.metric?.restingHr.map(String.init), "Resting bpm")
            }
        }
        .padding(.top, 30).dynamicTypeSize(...DynamicTypeSize.xLarge)
        if let w = why(d, min, aim, awake) {
            Text(w).font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
        }
        if let m = d.metric, let l = m.lightMin, let r = m.remMin, let p = m.deepMin, l + r + p > 0 {
            Section2("What it was made of")
            let top = max(l + r + p, 1), before = (1...30).compactMap { store.day(d.offset + $0)?.metric }
            part("Light", l, 0, top, .blue, 0, Usual.range(before.compactMap(\.lightMin)))
            part("REM", r, l, top, RGB(0xB9CEFF), 1, Usual.range(before.compactMap(\.remMin)))
            part("Deep", p, l + r, top, .deep, 2, Usual.range(before.compactMap(\.deepMin)))
        }
    }
    @ViewBuilder private func naps(_ d: Day) -> some View {
        if !d.naps.isEmpty {
            Section2(d.sleepMin != nil ? "Also asleep" : d.naps.count == 1 ? "Nap" : "Naps")
            ForEach(d.naps, id: \.start) { n in
                HStack { Text("\(Fmt.clock(n.start)) to \(Fmt.clock(n.end))"); Spacer(); Text(length(n.asleepMin)) }
                    .font(.g(17, .medium)).monospacedDigit().padding(.top, 12).accessibilityElement(children: .combine)
                let change = store.canEdit(n, d) ? { draft = SleepDraft(n, nap: true) } : nil
                // Too short for the depth to say anything: one line of dots, coloured as in the night.
                if n.end - n.start < 5400 { NapLine(n: n, change: change) } else { DepthChart(n: n, change: change) }
            }
            if let min = d.sleepMin { Text("\(Fmt.hours(min + d.naps.reduce(0) { $0 + $1.asleepMin })) asleep in total. The score above is for the night only.")
                .font(.g(15)).foregroundStyle(C.grey).monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
        }
    }
    /// A likely start for sleep that's added: the usual night if there's none, or an hour in the afternoon.
    private func blank(_ d: Day) -> SleepDraft {
        let day = Calendar.current.startOfDay(for: d.date), up = day.addingTimeInterval(Double(store.usualWake ?? 420) * 60)
        if d.night == nil, up < Date() { return SleepDraft(from: up.addingTimeInterval(-8 * 3600), to: up) }
        // The last hour before now or 15:00. In the morning that's still the night, so then the evening before it.
        let end = min(Date(), day.addingTimeInterval(15 * 3600)), d1 = SleepDraft(from: end.addingTimeInterval(-3600), to: end)
        guard store.clash(d1), let n = d.night else { return d1 }
        let eve = Date(timeIntervalSince1970: Double(n.start - 3 * 3600)); return SleepDraft(from: eve.addingTimeInterval(-3600), to: eve)
    }
    private func length(_ m: Double) -> String { m < 59.5 ? "\(Int(m.rounded())) min" : Fmt.hours(m) }
    private func fact(_ v: String?, _ n: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tight: v ?? "–", -0.75).font(.g(28, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText())
            Text(n).lineLimit(1).minimumScaleFactor(0.8).font(.g(15)).foregroundStyle(C.grey)
        }
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading).accessibilityElement(children: .combine)
    }
    /// Each stage lit over its share of the night, one after the other, so the three rows add up to the whole.
    /// Your usual range for it is a quiet stretch on the same dots.
    private func part(_ n: String, _ v: Double, _ from: Double, _ top: Double, _ c: RGB, _ i: Int, _ u: (low: Double, mid: Double, high: Double)?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(n).font(.g(17, .medium))
                if let u { Text("usually \(Fmt.hm(u.low)) to \(Fmt.hours(u.high))").font(.g(15)).foregroundStyle(C.grey).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
                Spacer(); Text(Fmt.hours(v)).font(.g(17, .medium)).monospacedDigit().contentTransition(.numericText())
            }
            DotBar(from: from / top, to: (from + v) / top, col: c, order: i, usual: u.map { (from + $0.low) / top...(from + $0.high) / top })
        }
        .padding(.vertical, 9).accessibilityElement(children: .combine)
    }

    private func empty(_ d: Day) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let why = store.oldest == 0 ? .unknown : store.noScore(.sleep, d), known = why != .unknown && why != .syncing
            Text(d.offset == 0 ? (store.oldest == 0 ? "Your first night shows up here." : known ? "No sleep recorded last night." : "Last night isn’t in yet.") : "No sleep recorded that night.")
                .font(.g(30, .medium)).tracking(-0.45)
            Text(known || d.offset > 0 ? why.line(.sleep, d) : "It appears once your strap has synced.").font(.g(17)).foregroundStyle(C.sub)
        }
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 270, alignment: .leading).padding(.top, 64).frame(minHeight: 190, alignment: .top)
    }

    @ViewBuilder private var tonight: some View {
        if let w = store.wake, let b = store.bedtime, let n = store.tonight {
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                Section2("Tonight").fixedSize()
                Button { sheet = .need } label: { InfoGlyph().frame(width: 44, height: 44) }
                    .buttonStyle(Press()).padding(.vertical, -12).accessibilityLabel("How tonight’s sleep is worked out")
            }
            HStack(spacing: 12) {
                end(.moon, Color(hex: 0xFFF6DE), Fmt.clock(minutes: b), "In bed")
                Line().stroke(C.blue, style: .init(lineWidth: 3.2, lineCap: .round, dash: [0.1, 9])).frame(height: 4)
                end(.sun, Color(hex: 0xFFC46B), Fmt.clock(minutes: w), store.wakeIsAlarm ? "Alarm" : store.wakeName)
            }
            .padding(.top, 8).dynamicTypeSize(...DynamicTypeSize.xLarge)
            Text("Gives you \(Fmt.span(Double(w - b - 10))), with 10 minutes to fall asleep: \(plan(n))").fixedSize(horizontal: false, vertical: true).font(.g(15)).foregroundStyle(C.grey).padding(.top, 12)
            if charge(b, w) { Text("Charge your strap before bed").font(.g(15, .medium)).foregroundStyle(C.runDownText).padding(.top, 8) }
            if let o = store.debt() { Row("Sleep debt", o < 1 ? (n.catchUp >= 5 && n.naps >= 5 ? "Your nap made up for it" : "Nothing owed") : store.debtFull() ? "A night’s worth, the most it counts" : "Built up over the last two weeks", value: Fmt.hours(o), opens: true, action: openDebt).padding(.top, 14) }
        }
    }
    /// Which numbers tonight's aim is made of, in the words the other pages use.
    private func plan(_ n: SleepBook.Plan) -> String {
        var t = "your need of \(Fmt.hours(n.need.minutes))"
        if n.catchUp >= 5 { t += ", plus \(length(n.catchUp)) to catch up" }
        if n.naps >= 5 { t += ", minus \(length(n.naps)) you napped" }
        return t + "."
    }
    /// What stood out about the night, from what's there: its times against the usual, heart rate, length, breaks, logs.
    private func why(_ d: Day, _ asleep: Double, _ aim: Double, _ awake: Double?) -> String? {
        guard let n = d.night, d.book != nil else { return nil }
        let noon = { (x: Day, t: Int) in (Double(t) - (Calendar.current.startOfDay(for: x.date).timeIntervalSince1970 - 43_200)) / 60 }
        let before = (1...14).compactMap { store.day(d.offset + $0) }
        let starts = before.compactMap { x in x.night.map { noon(x, $0.start) } }.sorted()
        let settles = before.compactMap { store.settled[$0.key] }.sorted()
        let mid = { (v: [Double]) in v.count < 5 ? nil : v[v.count / 2] }
        let evening = Moments.shared.entries(store.model).filter { Int($0.at.timeIntervalSince1970) >= n.start - 5 * 3600 && Int($0.at.timeIntervalSince1970) < n.start }
            .map { "\($0.tag) at \(Fmt.string($0.at, "HH:mm"))" }
        let f = NightNote.Facts(asleepMin: asleep, aimMin: aim, startMin: noon(d, n.start), usualStartMin: mid(starts), awakeMin: awake,
                                settleMin: store.settled[d.key], usualSettleMin: mid(settles), evening: evening)
        return NightNote.line(f) { length($0) }
    }
    /// The strap won't last until the wake-up after tonight at the rate it's going.
    private func charge(_ bed: Int, _ wake: Int) -> Bool {
        guard !live.isCharging, let pct = live.batteryPct ?? store.savedBattery else { return false }
        let day = Calendar.current.startOfDay(for: Date()), now = Date()
        guard let b = [bed, bed + 1440].map({ day.addingTimeInterval(Double($0) * 60) }).first(where: { $0 > now }) else { return false }
        let up = b.addingTimeInterval(Double((wake - bed + 1440) % 1440) * 60)
        // Until the strap stops near 10%, with a reserve, the same as the evening notification.
        return BatteryEstimator.short(usableHours: BatteryEstimator.usableHours(soc: pct, estimate: live.batteryEstimate, ratedHours: live.batteryRatedHours), hours: up.timeIntervalSince(now) / 3600, soc: pct)
    }
    private func end(_ i: Glyph, _ c: Color, _ t: String, _ n: String) -> some View {
        VStack(spacing: 3) {
            GlyphView(g: i, color: c, size: 24)
            Text(tight: t, -0.5).font(.g(24, .medium)).monospacedDigit(); Text(n).font(.g(14)).foregroundStyle(C.grey)
        }
        .fixedSize().accessibilityElement(children: .combine)
    }
    private struct Line: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: .init(x: 0, y: r.midY)); $0.addLine(to: .init(x: r.maxX, y: r.midY)) } } }

    // MARK: Seven nights

    @ViewBuilder private func week(_ d: Day) -> some View {
        let nights = (0...6).reversed().compactMap { store.day(d.offset + $0) }
        // Minutes after noon the day before, so a night never wraps.
        let span = { (x: Day) -> (Double, Double)? in
            x.night.map { n in
                let noon = Calendar.current.startOfDay(for: x.date).timeIntervalSince1970 - 43_200
                return ((Double(n.start) - noon) / 60, (Double(n.end) - noon) / 60)
            }
        }
        let all = nights.compactMap(span)
        if all.count > 1 {
            let a = floor(all.map(\.0).min()! / 60) * 60, b = ceil(all.map(\.1).max()! / 60) * 60
            let marks = Array(stride(from: a, to: b - 60, by: (b - a) > 780 ? 240 : 180))
            // Your usual bed and wake time, from the four weeks before.
            let earlier = (1...28).compactMap { store.day(d.offset + $0) }.compactMap(span)
            let usual = [Usual.range(earlier.map(\.0))?.mid, Usual.range(earlier.map(\.1))?.mid].map { $0.flatMap { (a...b).contains($0) ? $0 : nil } }
            Section2("Seven nights, to the hour")
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                ForEach(nights) { x in
                    HStack(spacing: 8) {
                        Text(Fmt.string(x.date, "EEE")).font(.g(13)).foregroundStyle(x.id == d.id ? .white : C.grey).frame(width: 34, alignment: .leading)
                        // In dots, lit from falling asleep to waking up, over the quiet track of the hours.
                        let s = span(x)
                        DotBar(from: s.map { ($0.0 - a) / (b - a) } ?? 0, to: s.map { ($0.1 - a) / (b - a) } ?? 0, col: x.id == d.id ? .white : .blue)
                            .frame(maxHeight: .infinity)
                        Text(x.sleepMin.map(Fmt.hours) ?? "–").font(.g(13, .medium)).monospacedDigit().lineLimit(1).frame(width: 48, alignment: .trailing)
                    }
                    .frame(height: 30).accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(x.name), \(x.sleepMin.map { "slept \(Fmt.span($0))" } ?? "no sleep recorded")")
                }
                }
                .background {
                    GeometryReader { g in
                        let w = g.size.width - 98
                        ForEach(usual.compactMap { $0 }, id: \.self) { u in
                            Path { $0.move(to: CGPoint(x: 42 + (u - a) / (b - a) * w, y: 2)); $0.addLine(to: CGPoint(x: 42 + (u - a) / (b - a) * w, y: g.size.height - 2)) }
                                .stroke(C.steady, style: .init(lineWidth: 1.6, lineCap: .round, dash: [0.01, 4.5]))
                        }
                    }
                }
                GeometryReader { g in
                    ForEach(marks, id: \.self) { m in Text(Fmt.clock(minutes: Int(m) + 720)).font(.g(13)).foregroundStyle(C.grey).offset(x: (m - a) / (b - a) * g.size.width) }
                }
                .frame(height: 18).padding(.leading, 42).padding(.trailing, 44).padding(.top, 6).accessibilityHidden(true)
                if let bed = usual[0], let up = usual[1] {
                    HStack(spacing: 8) {
                        Path { $0.move(to: CGPoint(x: 1, y: 6)); $0.addLine(to: CGPoint(x: 1, y: 18)) }.stroke(C.steady, style: .init(lineWidth: 1.6, lineCap: .round, dash: [0.01, 4.5])).frame(width: 2, height: 24)
                        Text("Usually in bed at \(Fmt.clock(minutes: Int(bed) + 720)), up at \(Fmt.clock(minutes: Int(up) + 720))").font(.g(13)).foregroundStyle(C.grey).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                }
            }
            .padding(.top, 8).dynamicTypeSize(...DynamicTypeSize.large)
        }
    }
}

/// A short nap as one line of dots, each in its stage's colour.
private struct NapLine: View {
    let n: Night
    let change: (() -> Void)?
    var body: some View {
        let st = DepthChart.slices(n)
        HStack(spacing: 14) {
            Dots("\(n.start)\(n.end)\(st.joined())") { s in
                st.enumerated().map { i, q in
                    Dot(x: (CGFloat(i) + 0.5) * s.width / CGFloat(st.count), y: s.height / 2, r: q == "wake" ? 1.4 : 2.9,
                        c: q == "wake" ? .dim : q == "rem" ? RGB(0xB9CEFF) : q == "deep" ? .deep : .blue, delay: Double(i) * 0.009)
                }
            }
            .frame(height: 12).accessibilityHidden(true)
            if let change { Button { Haptic.tick(); change() } label: { Text("Not right?").font(.g(13, .semi)).foregroundStyle(C.sub).frame(height: 44) }.buttonStyle(Press()) }
        }
    }
}

/// How deep the night went: the deeper the sleep, the longer the column hangs.
struct DepthChart: View {
    let n: Night
    var change: (() -> Void)?
    @EnvironmentObject private var model: AppModel
    @State private var at: Int?
    @State private var pulse: NightPulse?        // nil while it's being read, so the page doesn't move when it's in
    private static let cols = 44
    private var stages: [String] { Self.slices(n) }
    /// The stage that fills most of each slice of the night. The sleep widget shows the same.
    static func slices(_ n: Night) -> [String] {
        let w = Double(n.end - n.start) / Double(cols)
        return (0..<cols).map { c in
            let a = Double(n.start) + Double(c) * w, b = a + w
            var t: [String: Double] = [:]
            for s in n.stages { let o = min(b, Double(s.end)) - max(a, Double(s.start)); if o > 0 { t[s.stage, default: 0] += o } }
            return t.max { $0.value < $1.value }?.key ?? "wake"
        }
    }
    private var woke: [(start: Int, end: Int)] { Self.woke(n) }
    /// Each time you woke up in the night, a minute or longer, the pieces of one waking taken together. The picture of a night shows the same.
    static func woke(_ n: Night) -> [(start: Int, end: Int)] {
        let s = n.stages
        guard let f = s.firstIndex(where: { $0.stage != "wake" }), let l = s.lastIndex(where: { $0.stage != "wake" }) else { return [] }
        var out: [(start: Int, end: Int)] = []
        for x in s[f...l] where x.stage == "wake" { if let p = out.last, x.start - p.end < 60 { out[out.count - 1].end = x.end } else { out.append((x.start, x.end)) } }
        return out.filter { $0.end - $0.start >= 60 }
    }
    var body: some View {
        let st = stages, wk = woke, w = Double(n.end - n.start) / Double(Self.cols)
        Text(at.map { c in
            let t = n.start + Int(Double(c) * w), up = wk.first { $0.end > t && $0.start < t + Int(w) }
            return "\(Fmt.clock(n.start + Int((Double(c) + 0.5) * w)))  " + (up.map { "Awake for \(max(1, ($0.end - $0.start + 30) / 60)) min" } ?? name(st[c])) + (pulse?.near(n.start + Int((Double(c) + 0.5) * w)).map { "  \($0) bpm" } ?? "")
        } ?? (wk.isEmpty ? "The lower, the deeper you slept" : "Woke up \(wk.count == 1 ? "once" : "\(wk.count) times"). The lower, the deeper you slept"))
            .font(.g(15)).foregroundStyle(at == nil ? C.grey : .white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).padding(.top, 24)
        Dots("\(n.start)\(n.end)\(st.joined())") { s in
            st.enumerated().flatMap { c, q in
                let m = q == "wake" ? 1 : q == "rem" ? 4 : q == "light" ? 7 : 12
                return (0..<12).map { j in
                    var k = RGB.blue
                    if q == "wake" { k = .pure } else if q == "rem" { k = RGB(0xB9CEFF) } else {
                        let f = Double(j) / 11; k.r = 150 - 89 * f; k.g = 188 - 81 * f; k.b = 255 - 23 * f
                    }
                    return Dot(x: (CGFloat(c) + 0.5) * s.width / 44, y: (CGFloat(j) + 0.5) * s.height / 12, r: j < m ? 2.9 : 0, c: k, delay: Double(c) * 0.009 + Double(j) * 0.012)
                }
            }
        }
        .frame(height: 142).padding(.top, 12)
        .overlay(alignment: .top) { GeometryReader { g in
            // Small marks where you woke up, above the columns.
            let len = CGFloat(max(1, n.end - n.start)), gw = g.size.width
            ForEach(Array(wk.enumerated()), id: \.offset) { _, x in
                let wide: CGFloat = max(5, CGFloat(x.end - x.start) / len * gw), mid: CGFloat = (CGFloat(x.start + x.end) / 2 - CGFloat(n.start)) / len * gw
                Capsule().fill(.white).frame(width: wide, height: 5).position(x: mid, y: 2.5)
            }
        } }
        .overlay { GeometryReader { g in
            if let at { Rectangle().fill(.white.opacity(0.35)).frame(width: 1).position(x: (CGFloat(at) + 0.5) * g.size.width / 44, y: g.size.height / 2) }
            scrub
        } }
        // The heart rate on the same line of time, so a column and the pulse under it are the same minutes.
        if pulse?.lines.isEmpty != true {
            GeometryReader { g in
                if let p = pulse {
                    let x = { (t: Int) in CGFloat(t - n.start) / CGFloat(max(1, n.end - n.start)) * g.size.width }
                    ForEach(Array(p.lines.enumerated()), id: \.offset) { i, l in
                        Glow(token: "\(n.start) \(i) \(l.count)", at: l.map { CGPoint(x: x($0.ts) / max(1, g.size.width), y: p.height($0.bpm)) }, tint: Signal.rhr.tint, end: false)
                    }
                    if let m = p.low {
                        let q = CGPoint(x: x(m.ts), y: (1 - p.height(m.bpm)) * g.size.height), half: CGFloat = 76
                        Circle().fill(.white).frame(width: 9, height: 9).shadow(color: Signal.rhr.tint.color.opacity(0.9), radius: 5).position(q)
                        Text("Lowest \(Int(m.bpm.rounded())) bpm at \(Fmt.clock(m.ts))").font(.g(13, .medium)).monospacedDigit().fixedSize()
                            .position(x: min(max(half, q.x), g.size.width - half), y: q.y + 20)
                    }
                }
                if let at { Rectangle().fill(.white.opacity(0.35)).frame(width: 1).position(x: (CGFloat(at) + 0.5) * g.size.width / 44, y: g.size.height / 2) }
                scrub
            }
            .frame(height: 74).padding(.top, 18).padding(.bottom, 28).dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityElement().accessibilityLabel(pulse?.low.map { "Heart rate in the night, lowest \(Int($0.bpm.rounded())) at \(Fmt.clock($0.ts))" } ?? "Heart rate in the night")
        }
        HStack {
            Text(Fmt.clock(n.start)); Spacer()
            if let change { Button { Haptic.tick(); change() } label: { Text("Not right?").font(.g(13, .semi)).foregroundStyle(C.sub).padding(.horizontal, 14).frame(height: 44) }.buttonStyle(Press()).padding(.vertical, -14) }
            Spacer(); Text(Fmt.clock(n.end))
        }
        .font(.g(13)).foregroundStyle(C.grey).padding(.top, 12)
            .onChange(of: n.start) { at = nil }
            .task(id: "\(n.start) \(n.end)") {
                let b = await model.repo.hrBuckets(from: n.start, to: n.end, bucketSeconds: 300).map { HeartPoint(ts: $0.ts + 150, bpm: $0.bpm) }
                if !Task.isCancelled { pulse = NightPulse(b.filter { $0.ts <= n.end }, from: n.start, to: n.end) }
            }
    }
    private var scrub: some View {
        Scrub { f in let v = f.map { min(Self.cols - 1, max(0, Int($0 * CGFloat(Self.cols)))) }; if v != at { if v != nil { Haptic.tick() }; at = v } }
    }
    private func name(_ s: String) -> String { s == "wake" ? "Awake" : s == "rem" ? "REM sleep" : s == "deep" ? "Deep sleep" : "Light sleep" }
}

/// A night's heart rate in averages of five minutes, in pieces where the strap has none, and its lowest one.
struct NightPulse {
    private(set) var lines: [[HeartPoint]] = [], low: HeartPoint?
    private var bottom = 0.0, top = 1.0

    /// Nothing when less than half of the night has readings.
    init(_ b: [HeartPoint], from: Int, to: Int) {
        guard b.count > 5, b.count * 600 >= to - from, let m = b.min(by: { $0.bpm < $1.bpm }), let h = b.max(by: { $0.bpm < $1.bpm }) else { return }
        for p in b { if let l = lines.last?.last, p.ts - l.ts <= 900 { lines[lines.count - 1].append(p) } else { lines.append([p]) } }
        lines.removeAll { $0.count < 2 }
        low = m; bottom = m.bpm; top = max(m.bpm + 12, h.bpm)
    }
    func height(_ v: Double) -> CGFloat { CGFloat((v - bottom) / (top - bottom)) }
    func near(_ t: Int) -> Int? { lines.joined().min { abs($0.ts - t) < abs($1.ts - t) }.flatMap { abs($0.ts - t) <= 450 ? Int($0.bpm.rounded()) : nil } }
}
