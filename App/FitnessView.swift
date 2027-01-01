import StrandAnalytics
import SwiftUI

struct Fitness { let age: Double, vo2: Double?, rough: Bool, resting: AwakeResting.Result, active: Int, strain: Double, pai: Double }

@MainActor extension DayStore {
    /// From the seven days up to `o` days ago: resting heart rate while awake (`AwakeResting`) and how active they were.
    func fitness(_ o: Int = 0) -> Fitness? {
        let span = Array(days.dropFirst(o).prefix(60)), d = span.prefix(7).compactMap(\.metric), p = model.profile
        guard p.age >= 18, let rest = AwakeResting.resolve(awake: span.map { awakeRest[$0.key] }, asleep: span.map { $0.metric?.restingHr.map(Double.init) }) else { return nil }
        let s = d.compactMap(\.strain).filter { $0 >= 30 }, mean = s.isEmpty ? 0 : s.reduce(0, +) / Double(s.count)
        let pai = FitnessAgeEngine.physicalActivityIndexFromStrain(activeDaysPerWeek: s.count, meanActiveStrain: mean)
        guard let x = FitnessAgeEngine.compute(age: Double(p.age), sex: p.sex, restingHR: rest.bpm, paIndex: pai, waistCm: p.waistCm > 0 ? p.waistCm : nil) else { return nil }
        return Fitness(age: x.fitnessAge, vo2: x.vo2max ?? Calories.vo2maxFor(hrmax: highest, restingHR: rest.bpm), rough: x.vo2max == nil, resting: rest, active: s.count, strain: mean, pai: pai)
    }
}

struct FitnessView: View {
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var p: ProfileStore
    @State private var sheet: How?
    private var weeks: [(i: Int, age: Double)] { (0..<26).compactMap { w in store.fitness(w * 7).map { (25 - w, $0.age) } } }
    var body: some View {
        Page { BackHeader("Body") } content: {
            if let f = store.fitness() {
                let diff = Int((Double(p.age) - f.age).rounded())
                Headline(value: "\(Int(f.age.rounded()))", name: "Fitness age", line: diff == 0 ? "Right at your real age." : "\(abs(diff)) year\(abs(diff) == 1 ? "" : "s") \(diff > 0 ? "younger" : "older") than you are.",
                         info: { sheet = .fitness })
                let w = weeks
                if w.count > 3 { chart(w).padding(.top, 26) }
                Section2("What it’s made of")
                Row("Resting heart rate, awake", f.resting.source == .measured ? "From quiet waking minutes, last 7 days. Lower is fitter" : "Your lowest asleep, plus the usual gap to awake", value: "\(Int(f.resting.bpm.rounded())) bpm", first: true)
                Row("Active days", "With a strain of 30 or more, in the last 7 days", value: "\(f.active)")
                Text("Compared with a typical \(p.age)-year-old: 65 bpm at rest, and a few workouts a week.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                Section2("VO₂ max")
                Row("Oxygen you can use", f.rough ? "Roughly, from heart rate" : "From waist, heart rate and activity", value: f.vo2.map { "\(Int($0.rounded())) ml/kg/min" } ?? "–", first: true)
                Row(title: "Waist", sub: p.waistCm > 0 ? "" : "Makes the estimate better") {
                    if p.waistCm == 0 {
                        Button("Add") { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { p.waistCm = 85 } }.font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 36).background(C.pill, in: Capsule()).frame(height: 44).buttonStyle(Press())
                    } else { HStack(spacing: 8) {
                        round("minus", "Less") { p.waistCm = p.waistCm == 0 ? 85 : max(50, p.waistCm - 1) }
                        Text(p.waistCm > 0 ? UnitText.length(p.waistCm) : "–").frame(minWidth: 70).contentTransition(.numericText())
                        round("plus", "More") { p.waistCm = p.waistCm == 0 ? 85 : min(180, p.waistCm + 1) }
                    } }
                }
            } else { PageTitle("Not enough nights yet.", "Your fitness age needs three nights within a week.") }
        }
        .formulaSheet($sheet)
    }
    private func round(_ icon: String, _ l: String, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { go() } } label: { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).background(C.card, in: Circle()) }.buttonStyle(Press()).buttonRepeatBehavior(.enabled).accessibilityLabel(l)
    }
    private func chart(_ w: [(i: Int, age: Double)]) -> some View {
        let first = w.map(\.i).min()!, real = Double(p.age), lo = min(real, w.map(\.age).min()!) - 1.5, hi = max(real, w.map(\.age).max()!) + 1.5, n = CGFloat(max(1, 25 - first))
        return VStack(spacing: 10) {
            GeometryReader { g in
                let r = CGFloat((real - lo) / (hi - lo)), y = (1 - r) * g.size.height, p = w.sorted { $0.i < $1.i }
                Dotted(y: y)
                Text("\(self.p.age), your age").font(.g(13)).foregroundStyle(C.grey).fixedSize().position(x: 40, y: y + (y > g.size.height / 2 ? 14 : -14))
                // Amber where you were older than your years.
                Glow(token: p.map(\.age), at: p.map { CGPoint(x: CGFloat($0.i - first) / n, y: CGFloat(($0.age - lo) / (hi - lo))) }, usual: -1...r)
                    .padding(.trailing, 6)
            }
            .frame(height: 180).padding(.bottom, 8)
            HStack { Text("\(25 - first) weeks ago"); Spacer(); Text("Now") }.font(.g(13)).foregroundStyle(C.grey)
        }
        .accessibilityElement().accessibilityLabel("Fitness age over the last \(25 - first) weeks, from \(Int(w.last!.age)) to \(Int(w.first!.age))")
    }
}
