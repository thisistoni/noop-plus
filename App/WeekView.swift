import StrandAnalytics
import SwiftUI

/// Monday to Sunday, next to the week before.
struct Week {
    let first: Date, list: [Day?]                        // Monday first, nil where nothing is known yet
    let recovery: Double?, sleep: Double?, strain: Double?
    let before: (recovery: Double?, sleep: Double?, strain: Double?)
    /// What `before` is compared with: this week's own average, or for the running week the average over the days both have.
    let same: (recovery: Double?, sleep: Double?, strain: Double?)
    let workouts: [Workout]
    var days: Int { list.filter { $0?.recovery != nil || $0?.sleepMin != nil }.count }
    var name: String { "\(Fmt.string(first, "d MMM")) to \(Fmt.string(Calendar.current.date(byAdding: .day, value: 6, to: first)!, "d MMM"))" }
    /// One sentence for the card and the notification.
    var line: String {
        var p: [String] = []
        if let r = recovery { p.append("Recovery averaged \(Int(r.rounded()))" + (before.recovery.map { abs(r - $0) < 1.5 ? ", like the week before" : ", \(Int(abs(r - $0).rounded())) \(r > $0 ? "more" : "less") than the week before" } ?? "")) }
        if let s = sleep { p.append("you slept \(Fmt.hours(s)) a night") }
        let t = p.joined(separator: ", and "); return t.prefix(1).uppercased() + t.dropFirst() + "."
    }
}

@MainActor extension DayStore {
    /// `back` weeks ago, 0 is the running one.
    func week(_ back: Int) -> Week? {
        guard let t = today else { return nil }
        var mon = (Calendar.current.component(.weekday, from: t.date) + 5) % 7 + back * 7       // days since that week's Monday
        #if DEBUG
        if let d = Debug.arg("--week-days").flatMap(Int.init) { mon = d - 1 + back * 7 }          // `--week-days 4`: as if today were the fourth day
        #endif
        func part(_ m: Int) -> [Day?] { (0..<7).map { m - $0 >= 0 ? day(m - $0) : nil } }
        func mean(_ v: [Double?]) -> Double? { let x = v.compactMap { $0 }; return x.isEmpty ? nil : x.reduce(0, +) / Double(x.count) }
        func of(_ l: some Sequence<Day?>) -> (Double?, Double?, Double?) { (mean(l.map { $0?.recovery.map(Double.init) }), mean(l.map { $0?.sleepMin }), mean(l.map { $0.flatMap { self.strain($0) } })) }
        let l = part(mon), then = part(mon + 7)
        var a = of(l), b = of(then), c: (Double?, Double?, Double?) = (a.0, a.1, a.2)
        if back == 0 {
            // The running week goes against the same weekdays of the last one, each reading over the weekdays both
            // weeks have it, from three on: a Monday next to seven days says nothing. Strain leaves today out, as
            // the day isn't over.
            func pairs(_ f: (Day) -> Double?, _ n: Int) -> (Double?, Double?) {
                let p = (0..<n).compactMap { i in l[i].flatMap(f).flatMap { x in then[i].flatMap(f).map { (x, $0) } } }
                return p.count < 3 ? (nil, nil) : (mean(p.map(\.0)), mean(p.map(\.1)))
            }
            (c.0, b.0) = pairs({ $0.recovery.map(Double.init) }, mon + 1)
            (c.1, b.1) = pairs(\.sleepMin, mon + 1)
            (c.2, b.2) = pairs({ self.strain($0) }, mon)
            if mon > 0 { a.2 = of(l.prefix(mon)).2 }
        }
        guard let first = Calendar.current.date(byAdding: .day, value: -mon, to: Calendar.current.startOfDay(for: t.date)), let end = Calendar.current.date(byAdding: .day, value: 7, to: first) else { return nil }
        return Week(first: first, list: l, recovery: a.0, sleep: a.1, strain: a.2, before: (b.0, b.1, b.2), same: (c.0, c.1, c.2), workouts: workouts.filter { $0.start >= first && $0.start < end })
    }
}

struct WeekView: View {
    @State var back: Int
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    var body: some View {
        Page {
            HStack(spacing: 0) {
                BackButton("Back"); Spacer()
                arrow(1, "Week before", false); arrow(-1, "Week after", true)
            }
        } content: {
            if let w = store.week(back) {
                PageTitle(back == 0 ? "This week" : back == 1 ? "Last week" : w.name, back < 2 ? w.name : "").contentTransition(.numericText())
                part("Recovery", w.recovery.map { "\(Int($0.rounded()))" }, diff(w.recovery, w.same.recovery, w.before.recovery) { "\(Int($0.rounded()))" }, w.list.map { $0?.recovery.map(Double.init) }, 100) { RGB.recovery(Int($0)) }
                part("Sleep", w.sleep.map { Fmt.hours($0) }, diff(w.sleep, w.same.sleep, w.before.sleep) { Fmt.span($0) }, w.list.map { $0?.sleepMin.map { $0 / 60 } }, 10) { _ in .blue }
                part("Strain", w.strain.map { "\(Int($0.rounded()))" }, diff(w.strain, w.same.strain, w.before.strain) { "\(Int($0.rounded()))" }, w.list.map { $0.flatMap { store.strain($0) } }, 100) { _ in .amber }
                HStack(spacing: 0) { ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { Text($0.element).frame(maxWidth: .infinity) } }
                    .font(.g(13)).foregroundStyle(C.grey).padding(.leading, 118).padding(.top, 10).accessibilityHidden(true)
                Section2("What stood out")
                let f = facts(w)
                ForEach(Array(f.enumerated()), id: \.offset) { i, x in Row(x.0, x.1, dot: x.2, first: i == 0, opens: x.3 != nil, action: x.3) }
                if f.isEmpty { Text("Not enough days yet.").font(.g(17)).foregroundStyle(C.sub) }
            }
        }
    }
    private func arrow(_ by: Int, _ l: String, _ flip: Bool) -> some View {
        let oldest = (store.days.last { !$0.isEmpty }?.offset ?? 0) / 7 + 1, to = stride(from: back + by, through: by > 0 ? oldest : 0, by: by).first { $0 >= 0 && store.week($0).map { $0.days > 0 } ?? false }
        return Button { Haptic.tick(); if let to { withAnimation(.snappy) { back = to } } } label: { Chevron(flip: flip).frame(width: 40, height: 44) }.buttonStyle(Press()).foregroundStyle(to != nil ? .white : Color(hex: 0x3B4049)).disabled(to == nil).accessibilityLabel(l)
    }
    private func diff(_ own: Double?, _ a: Double?, _ b: Double?, _ f: (Double) -> String) -> String {
        guard let a, let b else { return own == nil ? "no data" : back == 0 ? "so far" : "" }
        // Between the numbers on screen.
        let t = f(abs(a.rounded() - b.rounded())); return t == f(0) ? "same as before" : "\(a > b ? "up" : "down") \(t.replacingOccurrences(of: " minutes", with: " min"))\(back == 0 ? " on the same days" : "")"
    }
    private func part(_ n: String, _ v: String?, _ sub: String, _ days: [Double?], _ top: Double, _ c: @escaping (Double) -> RGB) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(n).font(.g(15)).foregroundStyle(C.grey)
                Text(tight: v ?? "–", -0.6).font(.g(26, .medium)).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                Text(sub).font(.g(13)).foregroundStyle(C.grey).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 118, alignment: .leading)
            // A column a day, brighter towards its top, as on the month.
            Dots(days.map { $0 ?? -1 }) { s in
                let w = s.width / 7, gap = s.height / 10, r = min(w * 0.3, gap * 0.4)
                return days.indices.flatMap { i in
                    (0..<10).map { k in
                        let n = days[i].map { max(1, Int(($0 / top * 10).rounded())) } ?? 0, on = k < n
                        return Dot(x: (CGFloat(i) + 0.5) * w, y: s.height - (CGFloat(k) + 0.5) * gap, r: on ? r : k == 0 ? 1.3 : 0,
                                   c: on ? c(days[i]!).times(0.45 + 0.55 * Double(k + 1) / Double(n)) : .dim, delay: Double(k) * 0.02 + Double(i) * 0.03)
                    }
                }
            }
            .frame(height: 88)
        }
        .monospacedDigit().padding(.vertical, 16).overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1) }.accessibilityElement(children: .combine).dynamicTypeSize(...DynamicTypeSize.large)
    }
    private func facts(_ w: Week) -> [(String, String, Color, (() -> Void)?)] {
        var out: [(String, String, Color, (() -> Void)?)] = []
        let d = w.list.compactMap { $0 }, name = { (x: Day) in x.offset < 2 ? x.name : Fmt.string(x.date, "EEEE") }
        if let b = d.filter({ $0.recovery != nil }).max(by: { $0.recovery! < $1.recovery! }), d.count > 1 { out.append(("Best recovery: \(b.recovery!)", name(b), C.recovered, { path.append(.recovery(b.offset)) })) }
        if let b = d.filter({ $0.sleepMin != nil }).max(by: { $0.sleepMin! < $1.sleepMin! }), d.count > 1 { out.append(("Longest night: \(Fmt.hours(b.sleepMin!))", name(b), C.blue, { path.append(.sleep(b.offset)) })) }
        if !w.workouts.isEmpty {
            let m = w.workouts.reduce(0) { $0 + $1.minutes }
            out.append(("\(w.workouts.count) workout\(w.workouts.count == 1 ? "" : "s")", "\(Fmt.span(m)) in all", C.amber, w.workouts.count == 1 ? { path.append(.workout(w.workouts[0])) } : { path.append(.workoutsWeek(back)) }))
        }
        let n = d.compactMap { $0.night }.map { n -> Double in let t = Date(timeIntervalSince1970: Double(n.start)); return t.timeIntervalSince(Calendar.current.startOfDay(for: t.addingTimeInterval(43_200))) / 60 }
        if n.count >= 4, let a = n.min(), let b = n.max() { out.append(("Asleep between \(Fmt.clock(minutes: Int(a))) and \(Fmt.clock(minutes: Int(b)))", b - a <= 60 ? "Very regular, that helps recovery" : "\(Fmt.span(b - a)) apart. Regular hours help recovery", C.blue, nil)) }
        return out
    }
}
