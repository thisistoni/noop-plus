import StrandAnalytics
import SwiftUI

@MainActor extension DayStore {
    /// Sleep still owed after the night `o` days ago; today, less the naps since (`SleepBook.owed`). Nothing to say
    /// without a night in the two weeks up to it.
    func debt(_ o: Int = 0) -> Double? {
        guard days.prefix(o + 14).dropFirst(o).contains(where: { $0.sleepMin != nil }), let e = day(o)?.book else { return nil }
        return o == 0 ? tonight?.owed ?? e.debtAfter : e.debtAfter
    }
    /// The night and the naps since the one before, in minutes. Naps pay back too. A night awake with the strap on is the naps alone.
    func credited(_ o: Int) -> Double? { day(o)?.book?.slept }
    /// At the most it counts: one night's need (`SleepBook.ceiling`).
    func debtFull(_ o: Int = 0) -> Bool { guard let d = debt(o), let e = day(o)?.book else { return false }; return d >= SleepBook.ceiling(need: e.need.minutes) - 1 }
    /// The need as it stands now.
    var need: SleepBook.Need? { tonight?.need }
}

/// How much sleep is missing, where it comes from, how it goes away, and the need it's measured against.
struct DebtView: View {
    @EnvironmentObject private var store: DayStore
    @State private var sheet: How?
    @State private var at: Int?
    private static let nights = 14, quarter = 15.0

    var body: some View {
        Page { BackHeader("Sleep") } content: {
            let owed = store.debt() ?? 0
            Headline(value: Fmt.hm(owed), name: "Sleep debt", line: line(owed), unit: "h", info: { sheet = .debt })
            chart.padding(.top, 30)
            // With nothing owed and nothing building up, there's nothing to say about it going away.
            if owed >= 1 || usual.map({ m in store.need.map { settled(owed, m, $0.minutes) >= 1 } ?? false }) ?? false {
            Section2(owed < 1 ? "What comes next" : "How it goes away")
            if let n = store.tonight, let b = store.bedtime, let w = store.wake {
                // The same minutes as on Sleep and Today: from that bedtime to the wake-up, less ten to fall asleep.
                Row("Sleep as planned tonight", "In bed by \(Fmt.clock(minutes: b)), for \(Fmt.hours(Double(((w - b - 10) % 1440 + 1440) % 1440)))", value: owed < 1 ? "Stays at 0" : word(after(owed, n)), first: true)
            }
            if let m = usual, let n = store.need {
                let end = settled(owed, m, n.minutes)
                Row("Go on like lately", "\(Fmt.hours(m)) a night on average", value: owed < 1 && end < 1 ? "Stays at 0" : abs(end - owed) < 10 ? "Stays the same" : end < 0.5 ? "Gone in two weeks" : "\(end < owed ? "Falls" : "Grows") to \(Fmt.hours(end))")
            }
            Text("Going to bed earlier works better than sleeping in, because your rhythm stays the same.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            }
            if let n = store.need { NeedSection(need: n) { sheet = .learned } }
        }
        .formulaSheet($sheet)
    }
    private func line(_ o: Double) -> String {
        let was = store.debt(7)
        if store.debt() == nil { return "No nights in the last two weeks yet." }
        if o < 1 { return "Nothing owed. You slept what you need." }
        if store.debtFull() { return "A night’s worth, the most it counts. Lost sleep isn’t paid back hour for hour, so a few good nights matter more than the number." }
        guard let was, abs(was - o) >= 20 else { return o < 45 ? "A little behind. One good night clears it." : "About the same as a week ago." }
        return was > o ? "Down from \(Fmt.hours(was)) a week ago." : was < 0.5 ? "Up from nothing a week ago." : "Up from \(Fmt.hours(was)) a week ago."
    }
    private var usual: Double? { let v = (0..<Self.nights).compactMap { store.credited($0) }; return v.count < 4 ? nil : v.reduce(0, +) / Double(v.count) }
    /// Nights until nothing is owed, sleeping what each night asks for.
    private func after(_ o: Double, _ p: SleepBook.Plan) -> Int {
        var d = o, n = 0
        while d > 0, n < 14 { d = SleepBook.debt(after: d, need: p.need.minutes, slept: SleepBook.aim(need: p.need.minutes, debt: d, naps: 0).aim); n += 1 }
        return n
    }
    private func settled(_ o: Double, _ slept: Double, _ need: Double) -> Double { (0..<14).reduce(o) { d, _ in SleepBook.debt(after: d, need: need, slept: slept) } }
    private func word(_ n: Int) -> String { n <= 1 ? "Gone tomorrow" : n >= 14 ? "Takes two weeks" : "Gone in \(n) nights" }

    /// Each night against the need known before it. A dot is a quarter of an hour: above the line is extra, below is missing.
    private var chart: some View {
        let v = (0..<Self.nights).reversed().map { o in store.credited(o).flatMap { s in store.day(o)?.book.map { s.rounded() - $0.need.minutes.rounded() } } }
        let rows = { (m: Double) -> Int in (Int((max(0, m) / Self.quarter).rounded()) + 1) / 2 }
        let most = v.compactMap { $0 }.max() ?? 0, least = v.compactMap { $0 }.min() ?? 0
        let up = max(2, min(8, rows(most))), down = max(4, min(14, rows(-least)))
        let step: CGFloat = 9.5, mid = CGFloat(up) * step + 8, h = mid + CGFloat(down) * step + 8
        return VStack(alignment: .leading, spacing: 0) {
            Text(at.map { i in read(Self.nights - 1 - i, v[i]) } ?? "Each night against your need").font(.g(15)).foregroundStyle(at == nil ? C.grey : .white).monospacedDigit().padding(.bottom, 16)
            GeometryReader { g in
                let w = g.size.width / CGFloat(Self.nights)
                Rectangle().fill(C.pill).frame(height: 1).offset(y: mid)
                Dots(v.map { Int($0 ?? 9999) }) { _ in v.indices.flatMap { column($0, v[$0] ?? 0, w, mid, step, up, down) } }
                if let at { RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)).frame(width: w).position(x: (CGFloat(at) + 0.5) * w, y: h / 2) }
                Scrub { f in let k = f.map { min(Self.nights - 1, max(0, Int($0 * CGFloat(Self.nights)))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }
            }
            .frame(height: h).accessibilityElement().accessibilityLabel("The last 14 nights: " + v.indices.map { read(Self.nights - 1 - $0, v[$0]) }.joined(separator: ". "))
            HStack(spacing: 0) { ForEach(0..<Self.nights, id: \.self) { i in Text(store.day(Self.nights - 1 - i).map { String(Fmt.string($0.date, "EEEEE")) } ?? "").foregroundStyle(v[i] == nil ? Color(hex: 0x3B4049) : C.grey).frame(maxWidth: .infinity) } }
                .font(.g(13)).foregroundStyle(C.grey).padding(.top, 8).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
            HStack(spacing: 7) { Circle().fill(C.blue).frame(width: 8, height: 8); Text("Extra"); Circle().fill(C.amber).frame(width: 8, height: 8).padding(.leading, 12); Text("Missing"); Spacer(); Text("A dot is 15 minutes") }
                .font(.g(13)).foregroundStyle(C.grey).padding(.top, 14)
        }
    }
    private func column(_ i: Int, _ v: Double, _ w: CGFloat, _ mid: CGFloat, _ step: CGFloat, _ up: Int, _ down: Int) -> [Dot] {
        let n = Int((abs(v) / Self.quarter).rounded()), more = v > 0, x = (CGFloat(i) + 0.5) * w
        return (0..<28).map { k in
            let off = 8 + CGFloat(k / 2) * step, on = k < n && k / 2 < (more ? up : down)
            return Dot(x: x + (k % 2 == 0 ? -step : step) / 2, y: more ? mid - off : mid + off, r: on ? 3.5 : 0, c: more ? .blue : .amber, delay: Double(i + k / 2) * 0.02)
        }
    }
    private func read(_ o: Int, _ v: Double?) -> String {
        let n = store.day(o)?.short ?? ""
        guard let v else { return "\(n), no sleep recorded" }
        return abs(v) < 8 ? "\(n), just right" : "\(n), \(Fmt.span(abs(v))) \(v > 0 ? "extra" : "missing")"
    }
}

/// What someone usually needs, how sure that is, where it comes from, and setting it by hand.
private struct NeedSection: View {
    let need: SleepBook.Need
    let info: () -> Void
    @EnvironmentObject private var store: DayStore
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        Section2("Your need")
        Button { Haptic.tick(); info() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(tight: Fmt.hm(need.minutes), -1.2).font(.g(40, .medium)).monospacedDigit().contentTransition(.numericText())
                Text("h").font(.g(20)).foregroundStyle(C.grey)
                if let m = need.margin, need.source != .own { Text("± \(Int((m / 5).rounded()) * 5) min").font(.g(17)).foregroundStyle(C.grey).monospacedDigit() }
                Spacer(minLength: 0)
                InfoGlyph().frame(width: 44, height: 44).padding(.vertical, -12)
            }
        }
        .buttonStyle(Press()).accessibilityLabel("Your need, \(Fmt.span(need.minutes)). How it is worked out")
        Text(Self.from(need)).font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        Toggle2("Set it yourself", store.ownNeed == nil ? "Noop+ learns it from your nights" : "Instead of what Noop+ learns", on: store.ownNeed != nil, first: false) { on in
            withAnimation(calm ? nil : .snappy(duration: 0.25)) { store.ownNeed = on ? (need.minutes / 5).rounded() * 5 : nil }
        }
        .padding(.top, 14)
        if let own = store.ownNeed {
            HStack(spacing: 12) {
                step("minus", "Less", own - 15, own > 300)
                Text(Fmt.hours(own)).font(.g(20, .medium)).monospacedDigit().frame(maxWidth: .infinity).contentTransition(.numericText())
                step("plus", "More", own + 15, own < 660)
            }
            .padding(.vertical, 6)
            Text(own < SleepBook.lowOwnMin ? "Most adults need 7 hours or more. Noop+ goes by yours." : "Need, debt and the alarm all go by this.")
                .font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func step(_ icon: String, _ label: String, _ to: Double, _ ok: Bool) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { store.ownNeed = to } } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(width: 56, height: 44).background(C.card, in: Capsule())
        }
        .buttonStyle(Press()).disabled(!ok).opacity(ok ? 1 : 0.35).accessibilityLabel(label)
    }
    /// "From 11 nights you woke on your own", or what it starts from.
    static func from(_ n: SleepBook.Need) -> String {
        switch n.source {
        case .own: return "You set this yourself."
        case .start: return "A starting value for your age. It learns from nights you wake without an alarm: \(n.nights) of \(SleepBook.startNights) so far."
        case .learning, .learned:
            let what = "From \(n.nights) nights you woke on your own" + (n.body != nil ? " and how your HRV answered" : "")
            let state = abs(n.minutes - n.target) > 1 ? ", moving slowly toward \(Fmt.hours(n.target))." : "."
            return what + state + (n.held ? " It doesn’t go lower while your nights show signs of missing sleep." : "")
        }
    }
}
