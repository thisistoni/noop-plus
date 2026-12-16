import StrandAnalytics
import SwiftUI

/// Where today's heart rate was higher than it should be while sitting still.
struct StressView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    @Environment(\.scenePhase) private var phase
    @State private var r: DaytimeStress.Result?
    @State private var at: Int?
    @State private var past = false          // early in the day there's nothing yet, so it shows yesterday

    var body: some View {
        Page { BackHeader("Back") } content: {
            if let r, let now = r.timeline.last(where: { $0.level != nil })?.level {
                PageTitle(title(r, now), line(r))
                chart(r).padding(.top, 26)
                Section2(past ? "Yesterday" : "Today")
                if !past { Row("Right now", value: word(now), first: true) }
                Row("Time tense", value: r.highStressMinutes == 0 ? "None" : Fmt.hours(Double(r.highStressMinutes)), first: past)
                if let p = r.peak, let l = p.level, l >= 1.5 { Row("Most tense at", value: Fmt.clock(p.startTs)) }
                Row("Breathe", "A few slow minutes to calm down") { path.append(.breathe) }
                Text("Your heart beats faster than normal while you hardly move. Coffee, excitement and illness count too. Exercise doesn’t.")
                    .font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            } else if r != nil { PageTitle("Nothing yet today.", "Wear your strap for an hour or two while you’re awake.") }
        }
        .task(id: "\(store.version)\(phase)") {
            guard phase == .active else { return }
            let x = await StressDayCurve.today(repo: model.repo, personalBaseline: true)?.result
            if let x, !x.scored.isEmpty { r = x; past = false; return }
            let end = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-1)
            let y = await StressDayCurve.today(repo: model.repo, now: end, personalBaseline: true)?.result
            past = y?.scored.isEmpty == false; r = y ?? .empty
        }
    }
    private func word(_ l: Double) -> String { l < 1 ? "Low" : l < 2 ? "Medium" : "High" }
    private func title(_ r: DaytimeStress.Result, _ now: Double) -> String { past ? (r.highStressMinutes >= 120 ? "Yesterday was tense." : "Yesterday was calm.") : r.sustainedHigh ? "Tense for hours now." : now >= 2 ? "Tense right now." : r.highStressMinutes >= 120 ? "A tense day." : "A calm day so far." }
    private func line(_ r: DaytimeStress.Result) -> String { past ? "Today’s stress shows after an hour or two awake." : r.sustainedHigh || r.highStressMinutes >= 60 ? "A few slow breaths can help." : "Your heart is doing what it should at rest." }

    private func chart(_ r: DaytimeStress.Result) -> some View {
        let p = r.timeline, rows = 14, sel = at.flatMap { p.indices.contains($0) ? p[$0] : nil }
        return VStack(alignment: .leading, spacing: 14) {
            Text(sel.map { "\(Fmt.clock($0.startTs)): " + ($0.level.map { word($0) } ?? ($0.maskedForActivity ? "you were moving" : "no data")) } ?? "Since \(p.first.map { Fmt.clock($0.startTs) } ?? "this morning")")
                .font(.g(15)).monospacedDigit().foregroundStyle(sel == nil ? C.grey : .white)
            GeometryReader { g in
                Dots(p.map { Int(($0.level ?? -1) * 10) }) { s in
                    let w = s.width / CGFloat(max(14, p.count)), h = s.height / CGFloat(rows)
                    return p.enumerated().flatMap { i, x in
                        (0..<rows).map { k in
                            let n = x.level.map { max(1, Int(($0 / 3 * Double(rows)).rounded())) } ?? 0, on = k < n
                            let c: RGB = !on ? .dim : k >= rows * 2 / 3 ? .red : k >= rows / 3 ? .amber : .white
                            return Dot(x: (CGFloat(i) + 0.5) * w, y: s.height - (CGFloat(k) + 0.5) * h, r: on ? min(w, h) * 0.36 : k == 0 ? 1.4 : 0, c: c, delay: Double(i) * 0.012 + Double(k) * 0.01)
                        }
                    }
                }
                ForEach([(1.0, "High"), (2, "Medium"), (3, "Low")], id: \.0) { i, t in
                    Text(t).font(.g(12)).foregroundStyle(C.grey).frame(width: g.size.width, alignment: .trailing).offset(x: 44, y: g.size.height * ((i - 0.5) / 3) - 8)
                }
                Scrub { f in let k = f.map { min(p.count - 1, max(0, Int($0 * CGFloat(max(14, p.count))))) }; if k != at { if k != nil { Haptic.tick() }; at = k } }
            }
            .frame(height: 170).padding(.trailing, 50)
            HStack { Text(p.first.map { Fmt.clock($0.startTs) } ?? ""); Spacer(); if p.count >= 14 { Text(p.last.map { Fmt.clock($0.startTs + 3600) } ?? "") } }.font(.g(13)).monospacedDigit().foregroundStyle(C.grey).padding(.trailing, 50)
        }
        .accessibilityElement().accessibilityLabel("Stress today: \(r.highStressMinutes) minutes high")
    }
}
