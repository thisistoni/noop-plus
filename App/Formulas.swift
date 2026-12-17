import StrandAnalytics
import SwiftUI

private typealias R = AnalyticsEngine.Rest

/// The formula behind a score, filled in with that day's numbers.
enum How: Identifiable {
    case recovery(Day), sleep(Day), strain(Day), workout(Workout, WorkoutDetail), first(Int), range(Signal), need, debt
    var id: String {
        switch self {
        case .recovery(let d): "r\(d.key)"
        case .sleep(let d): "s\(d.key)"
        case .strain(let d): "l\(d.key)"
        case .workout(let w, _): "w\(w.id)"
        case .first: "f"
        case .range(let s): "n\(s.id)"
        case .need: "t"
        case .debt: "d"
        }
    }
}

extension View {
    func formulaSheet(_ how: Binding<How?>) -> some View { sheet(item: how) { h in Sheet { FormulaView(how: h) } } }
}

/// Our bottom sheet: as tall as what's in it.
struct Sheet<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var h: CGFloat = 400
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 20)
                .background(GeometryReader { g in Color.clear.onAppear { h = g.size.height }.onChange(of: g.size.height) { h = $1 } })
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).foregroundStyle(.white)
        .presentationDetents([.height(min(h, 720))]).presentationDragIndicator(.visible)
        .presentationCornerRadius(32).presentationBackground(C.card)
    }
}

private struct FormulaView: View {
    let how: How
    @EnvironmentObject private var store: DayStore

    var body: some View {
        switch how {
        case .recovery(let d): recovery(d)
        case .sleep(let d): sleep(d)
        case .workout(let w, let x): strain("How this workout’s strain is calculated", x.zones, x.resting, x.highest, w.row.strain)
        case .strain(let d): strain("How strain is calculated", store.details[d.key]?.zones ?? [], store.details[d.key]?.resting ?? 60, store.details[d.key]?.highest ?? 190, store.strain(d)).task { if store.details[d.key] == nil { await store.loadDetail(d.offset) } }
        case .range(let s): range(s)
        case .need: if let n = store.tonight { need(n) }
        case .debt: debt
        case .first(let n):
            title("Why there’s no recovery yet")
            note("Recovery compares each night with your own normal, so Noop+ has to learn that first. It takes four nights, and \(n == 0 ? "none" : "\(n)") \(n == 1 ? "is" : "are") in so far.")
            note("Used Noop before? Import your backup in Settings and recovery is there right away.").padding(.top, 14)
        }
    }

    @ViewBuilder private func need(_ n: SleepNeed) -> some View {
        let sum = n.baseMin + n.debtMin - n.napMin
        title("How tonight’s sleep is worked out")
        note("Your usual need, plus sleep you still owe, minus naps since last night.")
        result([("Usual need", Fmt.hours(n.baseMin)), ("Still owed from the last two weeks", "+ \(Fmt.hours(n.debtMin))"), ("Naps", "− \(Fmt.hours(n.napMin))")]
               + (abs(sum - n.totalMin) > 1 ? [("All added up", Fmt.hours(max(0, sum)))] : []) + [("Tonight", Fmt.hours(n.totalMin))])
        if sum < SleepNeed.lowest { note("A nap doesn’t replace a night, so it never goes below 6 hours.").padding(.bottom, 10) }
        if sum > SleepNeed.highest { note("More than 9:30 h in one night isn’t realistic, so it stops there.").padding(.bottom, 10) }
        note("A little over half of what you miss one night carries over to the next.")
    }

    @ViewBuilder private var debt: some View {
        title("How sleep debt is worked out")
        note("Each night, what you needed and still owed is set against what you slept. A bit more than half of what’s missing carries over.")
        if let b = store.debt(1), let s = store.credited(0), let now = store.debt() {
            let left = max(0, DayStore.need + b - s)
            result([("Needed last night", Fmt.hours(DayStore.need)), ("Owed before", "+ \(Fmt.hours(b))"), ("Slept, with naps", "− \(Fmt.hours(s))"), ("Missing", Fmt.hours(left)), ("× 0.55, owed now", Fmt.hours(now))])
        }
        note("It only looks at the last 14 nights, less than 10 minutes counts as nothing, and extra sleep can’t be saved up for later.")
    }

    @ViewBuilder private func range(_ s: Signal) -> some View {
        title("How your normal is worked out")
        if let n = store.normal(s), let c = n.change {
            note(s == .temp ? "Skin temperature is shown as the difference from your own average, so 0 is a normal night for you."
                 : s == .hrv ? "An average of the three weeks of nights before today, taken in proportion. A night a week ago counts half as much as last night, and freak readings are capped."
                 : "An average of your nights. A night two weeks ago counts half as much as last night, and freak readings are capped.")
            result([(s == .temp ? "Your average" : "Your normal", "\(s == .temp ? "0" : s.text(n.middle)) \(s.unit)"),
                    ("Usual change from night to night", "± " + String(format: s == .hrv || s == .rhr ? "%.0f" : "%.1f", c)),
                    ("Range: normal ± 2 × that change", "\(s.text(n.low)) to \(s.text(n.high))")])
            note("About 19 of 20 nights fall in this range. It starts with four nights and is settled after 14.")
        } else if s == .ox {
            note("95 to 100% is the usual range for adults, so this one isn’t personal.")
        } else if let n = store.normal(s) {
            note("The span most of your last 30 days fall in. The lowest and the highest tenth are left out, and so is today.")
            result([("Middle day", s.text(n.middle)), ("Range", "\(s.text(n.low)) to \(s.text(n.high))")])
        } else {
            note("It takes four \(s == .steps ? "days" : "nights") of readings to start.")
        }
    }

    @ViewBuilder private func recovery(_ d: Day) -> some View {
        let z = d.terms.reduce(0) { $0 + $1.adds }, s = Int(DayStore.score(z).rounded())
        title("How recovery is calculated")
        note("Last night’s readings are compared with your own normal. The bigger the difference, the more it counts.")
        table("Reading", "Weight", "Adds", d.terms.map { (.white, $0.name, $0.detail, "\(Int(($0.weight * 100).rounded()))%", Fmt.signed($0.adds, 2)) })
        result([("All added up", Fmt.signed(z, 2)), ("100 ÷ (1 + e^(−1.6 × (sum + 0.2)))", "\(s)")])
        note("A night exactly at your normal gives 58. From 67 you’re recovered, below 34 you’re run down. Your normal comes from the three weeks before that morning only, gives recent nights more weight, and needs four nights to start. Breathing and skin temperature count when they’re off in either direction.")
    }

    @ViewBuilder private func sleep(_ d: Day) -> some View {
        if let m = d.metric, let t = d.sleepMin, let e = m.efficiency, let score = d.sleepScore {
            let deep = m.deepMin ?? 0, good = (deep + (m.remMin ?? 0)) / t
            let p = [min(1, t / DayStore.need), min(1, e),
                     min(1, good / R.restorativeTarget) * (R.deepFloorFactor + (1 - R.deepFloorFactor) * min(1, deep / t / R.deepShareTarget)),
                     d.regularity ?? R.neutralConsistency]
            let w = [R.wDuration, R.wEfficiency, R.wRestorative, R.wConsistency]
            let n = [("Time asleep", "\(Fmt.hours(t)) of 8 h"), ("Efficiency", "Asleep for \(pct(e)) of your time in bed"),
                     ("Deep and REM", "\(pct(good)) of the night, goal is 50%. Deep alone is \(pct(deep / t)), goal is 13%"),
                     ("Regular hours", d.regularity.map { "\(Int(($0 * 100).rounded())) of 100: how often you were asleep or awake at the same clock time a day later, over the last week" } ?? "Needs four nights close together, so it counts half")]
            title("How the sleep score is calculated")
            note("Four parts, with sleeping long enough counting most.")
            table("Part", "Weight", "Adds", n.indices.map { (.white, n[$0].0, n[$0].1, pct(w[$0]), String(format: "%.1f", p[$0] * w[$0] * 100)) })
            result([("Sleep score", "\(Int(score.rounded()))")])
            note("The score rates the night against 8 hours, and the hours against the week before. Naps don’t change it. Little deep sleep lowers the deep and REM part. Recovery uses the night without the regular hours part.")
        }
    }

    @ViewBuilder private func strain(_ name: String, _ zones: [Double], _ resting: Double, _ highest: Double, _ saved: Double?) -> some View {
        title(name)
        note("Every minute your heart works hard counts. Harder zones count for more.")
        if zones.count == 6 {
            let pts = (1...5).reduce(0.0) { $0 + zones[$1] * Double($1) }, s = StrainScorer.trimpToStrain(pts)
            let edge = { (i: Int) in Int((resting + (highest - resting) * Double(40 + i * 10) / 100).rounded(.up)) }
            table("Zone", "Counts", "Points", (1...5).map { i in
                (C.zones[i], Say.zones[i], "\(edge(i))\(i < 5 ? " to \(edge(i + 1) - 1)" : " and up") bpm, \(Fmt.span(zones[i]).replacingOccurrences(of: " minutes", with: " min"))",
                 "× \(i)", String(Int((zones[i] * Double(i)).rounded())))
            })
            result([("Points", "\(Int(pts.rounded()))"), ("100 × ln(points + 1) ÷ ln(7201)", "\(Int(s.rounded()))")])
            if let shown = saved, abs(shown - s) >= 1.5 {
                note("The saved score is \(Int(shown.rounded())), worked out with the resting or highest heart rate known at that time.").padding(.bottom, 10)
            }
            note("Each extra point of strain takes more work than the last, so 100 is almost out of reach. Zones come from your resting heart rate, \(Int(resting)), and your highest, \(Int(highest.rounded())).")
        }
    }

    // MARK: Pieces

    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    private func title(_ t: String) -> some View { Text(t).font(.g(20, .medium)).tracking(-0.2).padding(.bottom, 6).accessibilityAddTraits(.isHeader) }
    private func note(_ t: String) -> some View { Text(t).font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) }
    private func table(_ a: String, _ b: String, _ c: String, _ rows: [(Color, String, String, String, String)]) -> some View {
        VStack(spacing: 0) {
            line(Text(a), Text(b), Text(c)).font(.g(14)).foregroundStyle(C.grey).padding(.bottom, 6)
            ForEach(rows.indices, id: \.self) { i in
                let r = rows[i]
                line(VStack(alignment: .leading, spacing: 1) {
                    Text(r.1).foregroundStyle(r.0); Text(r.2).font(.g(14)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true)
                }, Text(r.3), Text(r.4).font(.g(17, .medium)))
                    .padding(.vertical, 10).overlay(alignment: .top) { if i > 0 { Rectangle().fill(C.sheetLine).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
            }
        }
        .font(.g(17)).monospacedDigit().padding(.top, 14)
    }
    private func line(_ a: some View, _ b: some View, _ c: some View) -> some View {
        HStack(spacing: 8) {
            a.frame(maxWidth: .infinity, alignment: .leading); b.frame(width: 58, alignment: .trailing); c.frame(width: 62, alignment: .trailing)
        }
    }
    private func result(_ r: [(String, String)]) -> some View {
        VStack(spacing: 6) {
            ForEach(r.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(r[i].0).frame(maxWidth: .infinity, alignment: .leading); Text(r[i].1).font(.g(17, .semi))
                }
                .font(.g(i == r.count - 1 ? 17 : 15))
            }
        }
        .monospacedDigit().padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color(hex: 0x0B0D11), in: RoundedRectangle(cornerRadius: 18)).padding(.top, 10).padding(.bottom, 14)
    }
}
