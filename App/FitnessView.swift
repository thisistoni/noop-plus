import StrandAnalytics
import SwiftUI

struct Fitness { let age: Double, vo2: Double?, rough: Bool, resting: Double, active: Int }

@MainActor extension DayStore {
    /// From the seven days up to `o` days ago: the middle resting heart rate and how active they were.
    func fitness(_ o: Int = 0) -> Fitness? {
        let d = days.dropFirst(o).prefix(7).compactMap(\.metric), p = model.profile, r = d.compactMap(\.restingHr).sorted()
        guard r.count >= 4, p.age >= 18 else { return nil }
        let s = d.compactMap(\.strain).filter { $0 >= 30 }, rest = Double(r[r.count / 2])
        let x = FitnessAgeEngine.compute(age: Double(p.age), sex: p.sex, restingHR: rest, paIndex: FitnessAgeEngine.physicalActivityIndexFromStrain(activeDaysPerWeek: s.count, meanActiveStrain: s.isEmpty ? 0 : s.reduce(0, +) / Double(s.count)),
                                         waistCm: p.waistCm > 0 ? p.waistCm : nil)
        guard let x else { return nil }
        return Fitness(age: x.fitnessAge, vo2: x.vo2max ?? Calories.vo2maxFor(hrmax: highest, restingHR: rest), rough: x.vo2max == nil, resting: rest, active: s.count)
    }
}

struct FitnessView: View {
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var p: ProfileStore
    private var weeks: [(i: Int, age: Double)] { (0..<26).compactMap { w in store.fitness(w * 7).map { (25 - w, $0.age) } } }
    var body: some View {
        Page { BackHeader("Body") } content: {
            if let f = store.fitness() {
                let diff = Int((Double(p.age) - f.age).rounded())
                Headline(value: "\(Int(f.age.rounded()))", name: "Fitness age", line: diff == 0 ? "Right at your real age." : "\(abs(diff)) year\(abs(diff) == 1 ? "" : "s") \(diff > 0 ? "younger" : "older") than you are.")
                let w = weeks
                if w.count > 3 { chart(w).padding(.top, 26) }
                Section2("What it’s made of")
                Row("Resting heart rate", "The middle of your last 7 nights. Lower is fitter", value: "\(Int(f.resting)) bpm", first: true)
                Row("Active days", "With a strain of 30 or more, in the last 7 days", value: "\(f.active)")
                Text("Compared with an average person your age, who has a resting heart rate of 65 and trains a few times a week. Give it a few weeks to move.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                Section2("VO₂ max")
                Row("Oxygen your body can use", f.rough ? "A rough estimate from your heart rate" : "Estimated from waist, resting heart rate and activity", value: f.vo2.map { "\(Int($0.rounded()))" } ?? "–", first: true)
                Row(title: "Waist", sub: p.waistCm > 0 ? "" : "Makes the estimate better") {
                    HStack(spacing: 8) {
                        round("minus", "Less") { p.waistCm = p.waistCm == 0 ? 85 : max(50, p.waistCm - 1) }
                        Text(p.waistCm > 0 ? UnitText.length(p.waistCm) : "–").frame(minWidth: 70).contentTransition(.numericText())
                        round("plus", "More") { p.waistCm = p.waistCm == 0 ? 85 : min(180, p.waistCm + 1) }
                    }
                }
            } else { PageTitle("Not enough nights yet.", "Your fitness age needs four nights within a week.") }
        }
    }
    private func round(_ icon: String, _ l: String, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { go() } } label: { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).background(C.card, in: Circle()) }.buttonStyle(Press()).buttonRepeatBehavior(.enabled).accessibilityLabel(l)
    }
    private func chart(_ w: [(i: Int, age: Double)]) -> some View {
        let first = w.map(\.i).min()!, real = Double(p.age), lo = min(real, w.map(\.age).min()!) - 1.5, hi = max(real, w.map(\.age).max()!) + 1.5, n = CGFloat(max(1, 25 - first))
        return VStack(spacing: 10) {
            GeometryReader { g in
                let y = g.size.height - CGFloat((real - lo) / (hi - lo)) * g.size.height
                Rectangle().fill(C.faint).frame(height: 1).offset(y: y)
                Text("\(p.age), your age").font(.g(13)).foregroundStyle(C.grey).position(x: 40, y: y + (y > g.size.height / 2 ? 12 : -12))
                Dots(w.map { "\($0.i)\(Int($0.age * 10))" }, under: { c, _, l in var q = Path(); q.addLines(l); c.stroke(q, with: .color(C.pill), style: .init(lineWidth: 2, lineJoin: .round)) }) { s in
                    w.map { x in Dot(x: CGFloat(x.i - first) / n * (s.width - 8), y: s.height - CGFloat((x.age - lo) / (hi - lo)) * s.height, r: x.i == 25 ? 6 : 3.4, c: x.i == 25 ? .pure : .slate, delay: Double(25 - x.i) * 0.015) }
                }
            }
            .frame(height: 150)
            HStack { Text("\(25 - first) weeks ago"); Spacer(); Text("Now") }.font(.g(13)).foregroundStyle(C.grey)
        }
        .accessibilityElement().accessibilityLabel("Fitness age over the last \(25 - first) weeks, from \(Int(w.last!.age)) to \(Int(w.first!.age))")
    }
}
