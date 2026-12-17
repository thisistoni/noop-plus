import StrandAnalytics
import SwiftUI

@MainActor extension DayStore {
    /// Sleep still owed after the night `o` days ago.
    func debt(_ o: Int = 0) -> Double? { needs.indices.contains(o) && days.prefix(o + 14).dropFirst(o).contains { $0.sleepMin != nil } ? needs[o].debtMin : nil }
    /// The night and the naps since the one before, in minutes. Naps pay back too.
    func credited(_ o: Int) -> Double? {
        guard let d = day(o), let n = d.sleepMin else { return nil }
        let start = d.night?.start ?? 0
        return n + d.naps.filter { $0.start < start }.reduce(0) { $0 + $1.asleepMin } + (day(o + 1).map { y in y.naps.filter { $0.start >= y.night?.start ?? 0 }.reduce(0) { $0 + $1.asleepMin } } ?? 0)
    }
}

/// How much sleep is missing, where it comes from, and how it goes away.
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
            Section2("How it goes away")
            if let n = store.tonight, let b = store.bedtime {
                Row("Sleep as planned tonight", "In bed by \(Fmt.clock(minutes: b)), for \(Fmt.hours(n.totalMin))", value: owed < 1 ? "Stays at 0" : word(after(owed)), first: true)
            }
            if let m = usual {
                let end = settled(owed, m)
                Row("Go on like lately", "\(Fmt.hours(m)) a night on average", value: abs(end - owed) < 10 ? "Stays the same" : "\(end < owed ? "Falls" : "Grows") to \(Fmt.hours(end))")
            }
            Text("Going to bed earlier works better than sleeping in, because your rhythm stays the same.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        }
        .formulaSheet($sheet)
    }
    private func line(_ o: Double) -> String {
        let was = store.debt(7)
        if o < 1 { return "Nothing owed. You slept what you needed." }
        guard let was, abs(was - o) >= 20 else { return o < 45 ? "A little behind. One good night clears it." : "About the same as a week ago." }
        return was > o ? "Down from \(Fmt.hours(was)) a week ago." : "Up from \(Fmt.hours(was)) a week ago."
    }
    private var usual: Double? { let v = (0..<Self.nights).compactMap { store.credited($0) }; return v.count < 4 ? nil : v.reduce(0, +) / Double(v.count) }
    private func next(_ debt: Double, _ slept: Double) -> Double { let x = SleepDebt.debtCarryFactor * max(0, DayStore.need + debt - slept); return x < SleepDebt.minimumDebtMin ? 0 : x }
    /// Nights until nothing is owed, sleeping what each night asks for.
    private func after(_ o: Double) -> Int { var d = o, n = 0; while d > 0, n < 14 { d = next(d, min(SleepNeed.highest, DayStore.need + d)); n += 1 }; return n }
    private func settled(_ o: Double, _ slept: Double) -> Double { (0..<14).reduce(o) { d, _ in next(d, slept) } }
    private func word(_ n: Int) -> String { n <= 1 ? "Gone tomorrow" : "Gone in \(n) nights" }

    /// Each night against what you need. A dot is a quarter of an hour: above the line is extra, below is missing.
    private var chart: some View {
        let v = (0..<Self.nights).reversed().map { store.credited($0).map { $0 - DayStore.need } }
        let rows = { (m: Double) -> Int in (Int((max(0, m) / Self.quarter).rounded()) + 1) / 2 }
        let most = v.compactMap { $0 }.max() ?? 0, least = v.compactMap { $0 }.min() ?? 0
        let up = max(2, min(8, rows(most))), down = max(4, min(14, rows(-least)))
        let step: CGFloat = 9.5, mid = CGFloat(up) * step + 8, h = mid + CGFloat(down) * step + 8
        return VStack(alignment: .leading, spacing: 0) {
            Text(at.map { i in read(Self.nights - 1 - i, v[i]) } ?? "Each night against the \(Int(DayStore.need / 60)) hours you need").font(.g(15)).foregroundStyle(at == nil ? C.grey : .white).monospacedDigit().padding(.bottom, 16)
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
