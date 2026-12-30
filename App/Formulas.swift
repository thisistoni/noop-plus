import StrandAnalytics
import SwiftUI

private typealias R = AnalyticsEngine.Rest

/// The formula behind a score, filled in with that day's numbers.
enum How: Identifiable {
    case recovery(Day), sleep(Day), night(Day), strain(Day), workout(Workout, WorkoutDetail), first(Int), range(Signal), need, debt, learned, fitness, stress(calm: Double?)
    var id: String {
        switch self {
        case .recovery(let d): "r\(d.key)"
        case .sleep(let d): "s\(d.key)"
        case .night(let d): "a\(d.key)"
        case .strain(let d): "l\(d.key)"
        case .workout(let w, _): "w\(w.id)"
        case .first: "f"
        case .range(let s): "n\(s.id)"
        case .need: "t"
        case .debt: "d"
        case .learned: "u"
        case .fitness: "fa"
        case .stress: "st"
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
        case .night(let d): if let e = d.book { night(e, d) }
        case .workout(let w, let x): strain("How this workout’s strain is calculated", x.zones, x.resting, x.highest, w.row.strain)
        case .strain(let d):
            strain("How strain is calculated", store.details[d.key]?.zones ?? [], store.details[d.key]?.resting ?? 60, store.details[d.key]?.highest ?? 190, store.strain(d)).task { if store.details[d.key] == nil { await store.loadDetail(d.offset) } }
            if let t = store.target(d) { target(t, d) } else if store.isIll(d) { note("You marked yourself ill, so there’s no target until you end it.").padding(.top, 14) }
        case .fitness: if let f = store.fitness() { fitness(f) }
        case .range(let s): range(s)
        case .stress(let c): stress(c)
        case .need: if let n = store.tonight { need(n) }
        case .debt: debt
        case .learned: if let n = store.tonight?.need { learned(n) }
        case .first(let n):
            title("Why there’s no recovery yet")
            note("Recovery compares each night with your own normal, so Noop+ has to learn that first. It takes four nights, and \(n == 0 ? "none" : "\(n)") \(n == 1 ? "is" : "are") in so far.")
            note("Used Noop before? Import your backup in Settings and recovery is there right away.").padding(.top, 14)
        }
    }

    @ViewBuilder private func need(_ n: SleepBook.Plan) -> some View {
        // From the minutes on screen, so the rows add up to what's written under them.
        let sum = n.need.minutes.rounded() + n.catchUp.rounded() - n.naps.rounded()
        title("How tonight’s sleep is worked out")
        // The catch-up comes from this morning's debt, before the naps, so the naps come off once, on their own line.
        note("What you need usually, plus part of this morning’s debt, minus naps since last night.")
        result([("Your need", Fmt.hours(n.need.minutes)), ("Half of the \(Fmt.hours(n.debt)) owed this morning, 1 h at most", "+ \(Fmt.hours(n.catchUp))"), ("Naps", "− \(Fmt.hours(n.naps))")]
               + (sum != n.aim.rounded() ? [("All added up", Fmt.hours(max(0, sum)))] : []) + [("Tonight", Fmt.hours(n.aim))])
        if sum < SleepBook.shortestAimMin, n.aim >= SleepBook.shortestAimMin { note("A nap doesn’t replace a night, so it never goes below 6 hours.").padding(.bottom, 10) }
        if sum > n.aim + 1 { note("More than 9:30 h in one night isn’t realistic, so it stops there.").padding(.bottom, 10) }
        note("Catching up a little each night works better than all at once. The Sleep page shows each past night’s own aim, worked out the same way that evening.")
    }

    @ViewBuilder private func night(_ e: SleepBook.Entry, _ d: Day) -> some View {
        title("What this night should have been")
        note("Worked out the evening before, the same way as tonight’s: your need then, plus part of what you owed, minus naps since the night before.")
        result([("Your need then", Fmt.hours(e.need.minutes)), ("Half of the \(Fmt.hours(e.debtBefore)) owed, 1 h at most", "+ \(Fmt.hours(e.catchUp))"),
                ("Naps", "− \(Fmt.hours(e.naps))")] + (sum(e) != e.aim.rounded() ? [("All added up", Fmt.hours(max(0, sum(e))))] : []) + [("The night’s aim", Fmt.hours(e.aim))])
        note("The sleep score measures the night against your need, \(Fmt.hours(e.need.minutes)). The aim is what would also have paid back some of the debt.")
    }

    private func sum(_ e: SleepBook.Entry) -> Double { e.need.minutes.rounded() + e.catchUp.rounded() - e.naps.rounded() }

    @ViewBuilder private func learned(_ n: SleepBook.Need) -> some View {
        title("How your need is learned")
        if n.source == .own {
            note("You set it yourself, so Noop+ uses that and learns nothing. Switch it off on this page to go back to what your nights say.")
            result([("Your need", Fmt.hours(n.minutes))])
        } else {
            note("It starts at what’s usual for your age and learns from nights you woke on your own: no Noop+ alarm, or up 20 minutes before it could have buzzed, and the night before not short. Naps since the night before count with it.")
            result(learnRows(n))
            note("It moves 15 minutes a week at most and stays between 7:00 and 9:30 h, or 6:30 h after 20 such nights without signs of missing sleep.").padding(.bottom, 10)
            if n.rebound { note("Your longer nights are much longer than your usual ones. That’s a sign of missing sleep, so your need doesn’t go lower for now.").padding(.bottom, 10) }
            if let b = n.body {
                note(b.costs ? "After nights shorter than \(Fmt.hours(max(n.minutes, n.prior))), your HRV was \(String(format: "%.1f", -b.difference)) spreads lower than after nights that reached it (\(b.shortNights) and \(b.enoughNights) mornings). So your need stays at least that."
                             : "After shorter nights your HRV was no lower than after longer ones (\(b.shortNights) and \(b.enoughNights) mornings), so it doesn’t hold your need up.").padding(.bottom, 10)
            }
            note("Sure to within: 1.86 × the spread of the middle half of those nights ÷ √nights.")
        }
    }

    private func learnRows(_ n: SleepBook.Need) -> [(String, String)] {
        let w: Double = n.nights < SleepBook.startNights ? 0 : min(1, Double(n.nights) / Double(SleepBook.fullNights))
        var r: [(String, String)] = [("Starting value", Fmt.hours(n.prior)), ("Nights you woke on your own, last 6 weeks", "\(n.nights)")]
        if let u = n.usual { r.append(("Their middle", Fmt.hours(u))) }
        r.append(("Weight: nights ÷ 21, 0 below 7", String(format: "%.2f", w)))
        r.append(("Start + weight × (middle − start)", Fmt.hours(n.target)))
        if let m = n.margin { r.append(("Sure to within", "± \(Int((m / 5).rounded()) * 5) min")) }
        r.append(("Your need now", Fmt.hours(n.minutes)))
        return r
    }

    @ViewBuilder private var debt: some View {
        title("How sleep debt is worked out")
        note("Each night adds what it fell short of your need and takes off what it went over. On top, what’s owed halves every three nights on its own.")
        if let b = store.debt(1), let s = store.credited(0), let now = store.debt(), let e = store.today?.book {
            // Added up from the rounded minutes shown, so 0:16 + 6:54 − 6:49 reads 0:21. Under 10 minutes the engine says nothing is owed.
            let sum = (SleepBook.keep * b).rounded() + e.need.minutes.rounded() - s.rounded()
            // `now` is less the naps since the night (`SleepBook.owed`); the night's own figure is `debtAfter`.
            let capped = sum > e.debtAfter + 3 && e.debtAfter >= SleepBook.ceiling(need: e.need.minutes) - 1
            let naps = (store.tonight?.naps ?? 0).rounded(), left = (capped ? e.debtAfter.rounded() : sum) - naps
            result([("Owed before", Fmt.hours(b)), ("× 0.794, what three nights halve", Fmt.hours(SleepBook.keep * b)), ("Your need then", "+ \(Fmt.hours(e.need.minutes))"),
                    ("Slept, with naps", "− \(Fmt.hours(s))")]
                   + (capped ? [("All added up", Fmt.hours(sum)), ("At most one night’s need", Fmt.hours(e.debtAfter))] : [])
                   + (naps >= 1 ? [("Naps since the night", "− \(Fmt.hours(naps))")] : [])
                   + [("Owed now", Fmt.hours(now < 1 || abs(left - now) > 3 ? now : max(0, left)))])
        }
        note("Less than 10 minutes counts as nothing, and extra sleep can’t be saved up for later. A night without readings only lets it fade; a night awake with the strap on counts as no sleep.")
        note("It stops at one night’s need. Lost sleep isn’t paid back hour for hour: after a night awake, people sleep back only part of it and are themselves again within a night or two, and two weeks of 6-hour nights impaired people about as much as one or two nights awake (Van Dongen 2003). More hours on the counter would only look alarming.").padding(.top, 10)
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
        if d.terms.isEmpty {
            note(d.recovery == nil ? store.noScore(.recovery, d).line(.recovery, d) : "This day’s \(d.recovery!) wasn’t worked out by Noop+ from your own normal, for example because it came with an import, so its parts can’t be shown.").padding(.top, 12)
        } else {
        table("Reading", "Weight", "Adds", d.terms.map { (Tint.of($0.name).color, $0.name, $0.detail, "\(Int(($0.weight * 100).rounded()))%", Fmt.signed($0.adds, 2)) })
        result([("All added up", Fmt.signed(z, 2)), ("100 ÷ (1 + e^(−1.6 × (sum + 0.2)))", "\(s)")])
        }
        note("A night exactly at your normal gives 58. From 67 you’re recovered, below 34 you’re run down. Your normal comes from the three weeks before that morning only, gives recent nights more weight, and needs four nights to start. Breathing and skin temperature count when they’re off in either direction.")
    }

    @ViewBuilder private func sleep(_ d: Day) -> some View {
        if let m = d.metric, let t = d.sleepMin, let e = m.efficiency, let score = d.sleepScore {
            let deep = m.deepMin ?? 0, good = (deep + (m.remMin ?? 0)) / t
            let need = d.book?.need.minutes ?? SleepBook.prior(age: nil)
            let p = R.parts(tstSeconds: t * 60, efficiency: e, restorativeSeconds: good * t * 60, needHours: need / 60, consistency: d.regularity, deepSeconds: deep * 60)
            let w = p.weights
            let n = [("Time asleep", "\(Fmt.hours(t)) of the \(Fmt.hours(need)) you needed then"), ("Efficiency", "Asleep for \(pct(e)) of the time recorded in bed"),
                     ("Deep and REM", p.staged ? "\(pct(good)) of the night, goal is 50%. Deep alone is \(pct(deep / t)), goal is 13%" : "Not known for this night, so the other parts count more"),
                     ("Regular hours", d.regularity.map { "\(Int(($0 * 100).rounded())) of 100: how often you were asleep or awake at the same clock time a day later, over the last week" } ?? "Needs four nights close together. Until then it counts 80 of 100, what’s usual for most people")]
            title("How the sleep score is calculated")
            note("Four parts, with sleeping long enough counting most.")
            table("Part", "Weight", "Adds", n.indices.map { (.white, n[$0].0, n[$0].1, pct(w[$0]), String(format: "%.1f", p.adds[$0] * 100)) })
            result([("Sleep score", "\(Int(score.rounded()))")])
            if p.duration < 0.995 { note("You slept \(pct(p.duration)) of your need, so the other parts count \(pct(p.duration)) too: a short night can’t make up for its length.").padding(.bottom, 10) }
            note("Time asleep is measured against your need as it was known that evening, not against the catch-up aim. Naps don’t change the score. Little deep sleep lowers the deep and REM part.\(d.terms.contains { $0.name == "Sleep score" } ? " Recovery uses this same score." : "")")
            note("Light, deep and REM sleep are an estimate from your heart rate and movement, not measured like in a sleep lab.").padding(.top, 14)
        } else {
            title("How the sleep score is calculated")
            note("Time asleep against your need, how much of the time in bed you slept, deep and REM sleep, and regular hours.")
            note(store.noScore(.sleep, d).line(.sleep, d)).padding(.top, 12)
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

    @ViewBuilder private func target(_ t: StrainTarget.Target, _ d: Day) -> some View {
        let q = StrainTarget.quantiles(t.level), sh = StrainTarget.shared(t.level)
        let which = t.level == .recovered ? "recovered" : t.level == .steady ? "steady" : "run down"
        title("The strain that suits today").padding(.top, 22)
        note("From your own days of the last four weeks, easiest to hardest, and how recovered you are.")
        result([("Recovery \(d.recovery ?? 0), so a \(which) day", "\(Int(q.0 * 100))th to \(Int(q.1 * 100))th")]
               + (t.own.map { [("Your days at those points, \(t.days) days", "\(Int($0.lowerBound.rounded())) to \(Int($0.upperBound.rounded()))")] } ?? [("Your days so far", "\(t.days)")])
               + (t.weight < 1 ? [("The same for everyone, while learning", "\(Int(sh.lowerBound)) to \(Int(sh.upperBound))"), ("Your own days count", pct(t.weight))] : [])
               + [("Today", "\(t.range.lowerBound) to \(t.range.upperBound)")])
        if t.braked, let r = t.ratio { note("Your last week was \(Int((r * 100).rounded()))% of your usual load, more than 130%, so a recovered day gets the steady band: your body is still catching up.").padding(.bottom, 10) }
        note("Your own days count fully from 21 days; until then it leans on the band that’s the same for everyone. The plan, the ring and the notification all use this one.")
    }

    @ViewBuilder private func stress(_ calm: Double?) -> some View {
        let low = DaytimeStress.baselineRelativeLowMarginBPM, high = DaytimeStress.baselineRelativeHighMarginBPM
        title("How stress is worked out")
        note("Your average heart rate over an hour, against your own calm heart rate while awake. Time asleep, walking or training is left out.")
        if let calm {
            result([("Your calm heart rate", "\(Int(calm.rounded())) bpm"), ("Low", "up to \(Int((calm + low).rounded())) bpm"),
                    ("Medium", "\(Int((calm + low).rounded())) to \(Int((calm + high).rounded())) bpm"), ("High", "over \(Int((calm + high).rounded())) bpm")])
        } else { note("Your calm heart rate isn’t known yet, so for the first days each hour is compared with the calmest hours of the same day.").padding(.top, 10) }
        note("It can’t tell why your heart beats faster. Coffee, excitement, heat and illness raise it too.").padding(.top, 10)
    }

    @ViewBuilder private func fitness(_ f: Fitness) -> some View {
        let p = store.model.profile, male = p.sex.lowercased() != "female"
        let rhrC = male ? 0.155 : 0.114, paiC = male ? 0.226 : 0.198, ageC = male ? 0.296 : 0.247
        title("How fitness age is worked out")
        note("The HUNT fitness study (Nes 2011) found how resting heart rate and activity go with fitness at each age. Fitness age is the age at which your numbers would be typical.")
        result([("Your age", "\(p.age)"), ("Resting heart rate, awake", "\(Int(f.resting.bpm.rounded())) bpm"),
                ("× \(String(format: "%.3f", rhrC)) × (that − 65) ÷ \(String(format: "%.3f", ageC))", Fmt.signed(rhrC * (f.resting.bpm - 65) / ageC, 1)),
                ("Activity index from \(f.active) active days", String(format: "%.1f", f.pai)),
                ("− \(String(format: "%.3f", paiC)) × (that − 5) ÷ \(String(format: "%.3f", ageC))", Fmt.signed(-paiC * (f.pai - 5) / ageC, 1)),
                ("Fitness age, between 20 and 80", "\(Int(f.age.rounded()))")])
        switch f.resting.source {
        case .measured: note("The study measured resting heart rate awake, sitting quietly. So it’s the low end (10th percentile) of your quiet waking five-minute stretches: outside sleep, not in or within an hour after a workout, heart rate steady within 12 bpm. The middle of \(f.resting.days) such days in the last week.")
        case .ownGap: note("Too few quiet waking hours this week, so it’s your lowest heart rate asleep, \(Int((f.resting.asleep ?? 0).rounded())), plus your own gap between asleep and awake, \(Int((f.resting.gap ?? 0).rounded())) bpm, from earlier days.")
        case .typicalGap: note("Too few quiet waking hours yet, so it’s your lowest heart rate asleep, \(Int((f.resting.asleep ?? 0).rounded())), plus 8 bpm, a middle value for the gap to a resting heart rate taken awake. It uses your own gap once there are three days with both.")
        }
        note("The heart rate asleep would make you look years younger: each beat is about half a year.").padding(.top, 10)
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
