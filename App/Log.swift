import StrandAnalytics
import SwiftUI

/// The things someone logs, in their order. A log entry is a moment with one of these as its note,
/// so a double tap on the strap, a Shortcut and a tap on Today all end up in the same list.
@MainActor final class Tags: ObservableObject {
    static let shared = Tags()
    static let start = ["Coffee", "Alcohol", "Big meal", "Sauna", "Cold shower", "Stress"]
    @Published private(set) var list: [String] = UserDefaults.standard.stringArray(forKey: "log.tags") ?? Tags.start
    /// The ones that stay on until they're tapped again. They come after the others, and can be taken off too.
    static let spells = ["Ill", "Night shift"]
    @Published private(set) var noSpells: [String] = UserDefaults.standard.stringArray(forKey: "log.spells.off") ?? []
    private func keep() { UserDefaults.standard.set(list, forKey: "log.tags"); UserDefaults.standard.set(noSpells, forKey: "log.spells.off") }
    /// What came with Noop+ and was taken off, to put it back.
    var off: [String] { Self.start.filter { s in !list.contains { $0.lowercased() == s.lowercased() } } + noSpells }
    func back(_ t: String) { if Self.spells.contains(t) { noSpells.removeAll { $0 == t }; keep() } else { add(t) } }
    static func clean(_ t: String) -> String { String(t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
    /// Returns the name as it's kept, also when it was there already in other letters.
    @discardableResult func add(_ t: String) -> String? {
        let t = Self.clean(t); guard !t.isEmpty else { return nil }
        if let e = list.first(where: { $0.lowercased() == t.lowercased() }) { return e }
        list.append(t); keep(); return t
    }
    func remove(_ t: String) { if Self.spells.contains(t) { noSpells.append(t) } else { list.removeAll { $0 == t } }; keep() }
    func move(_ from: IndexSet, _ to: Int) { list.move(fromOffsets: from, toOffset: to); keep() }
    /// "coffee" and "Coffee" are one thing.
    func tag(_ note: String) -> String { list.first { $0.lowercased() == note.lowercased() } ?? note }
}

struct Entry: Identifiable { let at: Date, tag: String; var id: Double { at.timeIntervalSince1970 } }

extension Moments {
    /// Everything with a name. Unnamed marks stay moments until someone names them.
    func entries(_ m: AppModel) -> [Entry] {
        m.moments.compactMap { d in let n = note(d); return n.isEmpty ? nil : Entry(at: d, tag: Tags.shared.tag(n)) }
    }
    /// No buzz: the phone is in the hand. Two in the same second move one on, so each keeps its own name.
    func log(_ tag: String, at d: Date, _ m: AppModel) {
        var d = Date(timeIntervalSince1970: d.timeIntervalSince1970.rounded(.down))
        while m.moments.contains(d) { d += 1 }
        note(d, tag); save(m.moments + [d], m)
    }
}

/// "Log" on Today: one tap when it happens. On an earlier day a tap asks for the time on that day.
struct LogChips: View {
    let d: Day
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var tags = Tags.shared
    @ObservedObject private var notes = Moments.shared
    @State private var last: Date?
    @State private var adding: AddLog.Start?

    var body: some View {
        let today = notes.entries(model).filter { Calendar.current.isDate($0.at, inSameDayAs: d.date) }
        Section2("Log")
        // One line that's always there, so nothing below moves when it changes.
        HStack(spacing: 10) {
            if let l = last, model.moments.contains(l) {
                Text("\(notes.note(l)) \(Calendar.current.isDateInToday(l) ? "at" : Fmt.string(l, "EEE d MMM") + ",") \(Fmt.string(l, "HH:mm"))").foregroundStyle(C.sub)
                Button("Undo") { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { notes.delete(l, model); last = nil } }.foregroundStyle(.white).buttonStyle(Press())
            } else {
                Text(d.offset == 0 ? "Tap it when it happens. Over time you’ll see what it does." : "Forgot something? Tap it to add it to \(d.offset == 1 ? "yesterday" : d.name).").foregroundStyle(C.grey)
            }
        }
        .font(.g(15)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        Wrap(spacing: 8) {
            ForEach(tags.list, id: \.self) { t in
                let n = today.filter { $0.tag == t }.count
                chip(n == 0 ? t : n == 1 ? "\(t) ✓" : "\(t) \(n)×", on: n > 0) { if d.offset == 0 { log(t) } else { adding = .init(tag: t, day: d.date) } }
                    .contextMenu {
                        if d.offset == 0 { Button("Earlier today or yesterday", systemImage: "clock") { adding = .init(tag: t) } }
                        if let e = today.last(where: { $0.tag == t }) { Button("Remove the one at \(Fmt.string(e.at, "HH:mm"))", systemImage: "minus.circle", role: .destructive) { notes.delete(e.at, model) } }
                        Button("Change the list", systemImage: "list.bullet") { path.append(.habits) }
                        Button("Take \(t) off the list", systemImage: "trash", role: .destructive) { Haptic.tick(); withAnimation(.snappy) { tags.remove(t) } }
                    }
            }
            if d.offset == 0 { SpellChips() }
            Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { adding = .init(tag: "", day: d.offset == 0 ? nil : d.date) } } label: { AddPlace() }
                .buttonStyle(Press()).accessibilityLabel("Log something else")
        }
        .padding(.top, 12)
        Row("What it does", "To your heart, your sleep and your recovery") { path.append(.journal) }.padding(.top, 16)
            .sheet(item: $adding) { s in Sheet { AddLog(start: s, edit: { adding = nil; path.append(.habits) }) { last = $0 } } }
            #if DEBUG
            .onAppear { if d.offset == 0, CommandLine.arguments.contains("--log-more") { adding = .init(tag: "") } }
            #endif
    }
    private func log(_ t: String) {
        let now = Date(); notes.log(t, at: now, model)
        withAnimation(.snappy(duration: 0.2)) { last = model.moments.last { notes.note($0) == t && abs($0.timeIntervalSince(now)) < 5 } }
    }
    private func chip(_ t: String, on: Bool, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { go() } } label: {
            Text(t).font(.g(15, .medium)).lineLimit(1).monospacedDigit().padding(.horizontal, 16).frame(minWidth: 44).frame(height: 44)
                .background(on ? .white : C.card, in: Capsule()).foregroundStyle(on ? .black : .white).contentTransition(.numericText())
        }
        .buttonStyle(Press())
    }
}

/// The last place in the log: a ring of small dots waiting to be filled, with a thin plus in it.
struct AddPlace: View {
    var body: some View {
        Canvas { c, size in
            let m = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 1.5, n = 28
            var ring = Path()
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2 * .pi
                ring.addEllipse(in: CGRect(x: m.x + cos(a) * r - 1.1, y: m.y + sin(a) * r - 1.1, width: 2.2, height: 2.2))
            }
            c.fill(ring, with: .color(RGB.mid.color(0.8)))
            var plus = Path(), k: CGFloat = 7
            plus.move(to: CGPoint(x: m.x - k, y: m.y)); plus.addLine(to: CGPoint(x: m.x + k, y: m.y))
            plus.move(to: CGPoint(x: m.x, y: m.y - k)); plus.addLine(to: CGPoint(x: m.x, y: m.y + k))
            c.stroke(plus, with: .color(.white), style: .init(lineWidth: 1.6, lineCap: .round))
        }
        .frame(width: 44, height: 44).contentShape(Circle())
    }
}

/// Something new, or something from earlier.
struct AddLog: View {
    struct Start: Identifiable {
        let tag: String; var day: Date? = nil       // an earlier day: the time starts at this time of day on it
        var id: String { tag + (day.map { "\($0.timeIntervalSince1970)" } ?? "") }
    }
    let start: Start
    var edit: (() -> Void)?                     // to the list of things, from the plus
    let done: (Date) -> Void
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var tags = Tags.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var at = Date()
    @FocusState private var focus: Bool

    var body: some View {
        Text(start.tag.isEmpty ? "Log something" : start.tag).font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
        Text(start.tag.isEmpty ? "It stays in your list for next time." : start.day.map { "When was it on \(Fmt.string($0, "EEEE d MMMM"))?" } ?? "When was it?").font(.g(15)).foregroundStyle(C.sub).padding(.top, 4)
        if start.tag.isEmpty {
            TextField("Coffee, nap, argument, late screen", text: $text).font(.g(17)).focused($focus).submitLabel(.done).onSubmit(save)
                .padding(.horizontal, 18).frame(height: 56).background(Color(hex: 0x0B0D11), in: RoundedRectangle(cornerRadius: 18)).padding(.top, 14)
        }
        Row(title: "When", first: true) { DatePicker("", selection: $at, in: Date().addingTimeInterval(-31 * 86_400)...Date()).labelsHidden().tint(C.blue) }.padding(.top, 6)
        Button("Save", action: save).buttonStyle(Big()).padding(.top, 14).disabled(start.tag.isEmpty && Tags.clean(text).isEmpty)
            .onAppear {
                text = start.tag; focus = start.tag.isEmpty
                if let day = start.day {
                    let c = Calendar.current, now = c.dateComponents([.hour, .minute], from: Date())
                    at = c.date(bySettingHour: now.hour ?? 12, minute: (now.minute ?? 0) / 5 * 5, second: 0, of: day) ?? day
                } else if !start.tag.isEmpty { at = Date().addingTimeInterval(-3600) }
            }
        if start.tag.isEmpty, let edit { Row("Change the list", "Put it in order, or take things off", first: true) { edit() }.padding(.top, 6) }
    }
    private func save() {
        guard let t = tags.add(text) else { return }
        Haptic.tick(); Moments.shared.log(t, at: at, model)
        done(model.moments.filter { Moments.shared.note($0) == t }.min { abs($0.timeIntervalSince(at)) < abs($1.timeIntervalSince(at)) } ?? at)
        dismiss()
    }
}

/// What each logged thing does: to the heart right after, and to the night and morning after.
struct LogView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    @ObservedObject private var notes = Moments.shared
    @ObservedObject private var tags = Tags.shared
    @State private var cards: [LogCard]?
    @State private var answers = false

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Your log", "What each thing does to your heart, your sleep and your recovery.").padding(.bottom, 6)
            if let c = cards {
                if c.isEmpty { Text("Nothing logged yet. Tap Coffee or anything else on Today when it happens, and it builds up here.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }
                ForEach(c) { LogCardView(c: $0) }
                if !c.isEmpty {
                    Text("An effect shows once it’s bigger than everyday ups and downs and unlikely to be chance, with everything here tested together. Mornings are compared with mornings after a similar day, and mornings while ill are left out.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                }
            }
            Section2("More")
            Row("All entries", "Also the moments you marked on the strap", first: true) { path.append(.moments) }
            Row("Things to log", tags.list.prefix(3).joined(separator: ", ") + (tags.list.count > 3 ? " and \(tags.list.count - 3) more" : "")) { path.append(.habits) }
            if answers { Row("Your daily answers", "From earlier answers and imports") { path.append(.answers) } }
        }
        .task(id: "\(store.version) \(model.moments.count)") {
            guard store.loaded else { return }
            answers = !(await model.repo.journalEntries()).isEmpty
            cards = await LogCard.make(notes.entries(model), store, model)
        }
    }
}

/// One thing someone logs, and what's known about it so far.
struct LogCard: Identifiable {
    struct Line { let name: String, short: String, text: String, sure: Bool, good: Bool? }
    let tag: String, count: Int, last: Date
    var lines: [Line] = []        // only the measures with a clear effect
    var quiet: String?            // the others, folded into one line
    var missing = 0               // days with it still needed before the morning after says anything
    var id: String { tag }

    static let need = BehaviorInsights.minGroupForSignificance

    @MainActor static func make(_ all: [Entry], _ store: DayStore, _ model: AppModel) async -> [LogCard] {
        // Each entry belongs to the next night that starts within 18 hours, and so to the morning that night ends in.
        let nights = store.days.compactMap { d in d.night.map { (start: Double($0.start), key: d.key, date: d.date) } }.sorted { $0.start < $1.start }
        func morning(_ t: Date) -> String? {
            let s = t.timeIntervalSince1970
            return nights.first { $0.start > s && $0.start - s < 18 * 3600 }?.key
        }
        let outcomes: [(String, (Day) -> Double?, Bool, String)] = [
            ("Recovery", { $0.recovery.map(Double.init) }, true, ""),
            ("Sleep score", { $0.sleepScore }, true, ""),
            ("Heart rate variability", { $0.metric?.avgHrv }, true, " ms"),
            ("Resting heart rate", { $0.metric?.restingHr.map(Double.init) }, false, " bpm"),
        ]
        // Like with like: each morning by the day before it, weekend or not and how hard (`LogEffects.groups`).
        // Mornings while ill are left out on both sides: they say nothing about the thing logged.
        let ill = store.illDays
        var before: [String: Double] = [:], weekend: [String: Bool] = [:]
        for d in store.days.prefix(400) {
            if let p = store.day(d.offset + 1), let s = p.strain { before[d.key] = s }
            let w = Calendar.current.component(.weekday, from: d.date); weekend[d.key] = w == 1 || w == 7
        }
        let groups = LogEffects.groups(previousStrain: before, weekend: weekend)
        let values = outcomes.map { o in Dictionary(store.days.compactMap { d in o.1(d).map { (d.key, $0) } }, uniquingKeysWith: { a, _ in a }) }

        var tests: [LogEffects.Test] = [], changes: [LogEffects.Changes] = [], cards: [LogCard] = [], units: [String: (String, Bool)] = [:]
        for (name, _, up, unit) in outcomes { units[name] = (unit, up) }
        for (tag, e) in Dictionary(grouping: all, by: \.tag) {
            let e = e.sorted { $0.at < $1.at }
            var c = LogCard(tag: tag, count: e.count, last: e.last!.at)
            // Right after: the hour after against the 20 minutes before, each time a change of its own.
            var deltas: [Double] = []
            for x in e.suffix(30) {
                let t = Int(x.at.timeIntervalSince1970), h = await model.repo.hrSamples(from: t - 1200, to: t + 3600, limit: 6000)
                let b = h.filter { $0.ts < t }.map { Double($0.bpm) }, a = h.filter { $0.ts >= t }.map { Double($0.bpm) }
                if b.count >= 10, a.count >= 30 { deltas.append(a.reduce(0, +) / Double(a.count) - b.reduce(0, +) / Double(b.count)) }
            }
            if deltas.count >= 3 { changes.append(.init(tag: tag, outcome: "Heart rate", values: deltas, worth: 3)) }
            // The morning after, against mornings without it since it was first logged.
            let with = Set(e.compactMap { morning($0.at) }).subtracting(ill)
            let first = Calendar.current.startOfDay(for: e[0].at)
            let since = Set(store.days.filter { $0.date >= first && !with.contains($0.key) && !ill.contains($0.key) }.map(\.key))
            c.missing = max(0, need - with.count)
            if c.missing == 0 {
                for (i, o) in outcomes.enumerated() { tests.append(.init(tag: tag, outcome: o.0, with: with, without: since, values: values[i], group: groups)) }
            }
            cards.append(c)
        }
        // All of it tested together, so the more there is, the more each one has to show (`LogEffects`).
        let results = LogEffects.run(tests, changes: changes)
        var out: [LogCard] = []
        for var c in cards {
            for r in results where r.tag == c.tag {
                let shown = r.shown
                if r.outcome == "Heart rate" {
                    let m = Int(r.delta.rounded())
                    c.lines.append(.init(name: "Heart rate", short: shown ? (m == 0 ? "±0" : "\(m > 0 ? "+" : "−")\(abs(m))") : "–",
                                         text: shown ? "\(abs(m)) bpm \(m > 0 ? "higher" : "lower") in the hour after, over \(r.nWith) times" : "No clear change in the hour after yet, over \(r.nWith) times",
                                         sure: shown, good: nil))
                    continue
                }
                let (unit, up) = units[r.outcome] ?? ("", true), d = Int(r.delta.rounded())
                let how = r.matched ? "" : ", not matched by kind of day"
                let text = shown ? "\(abs(d))\(unit) \(d < 0 ? "lower" : "higher") the morning after, over \(r.nWith) mornings against \(r.nWithout)\(how)"
                    : "No clear effect yet, over \(r.nWith) mornings against \(r.nWithout)"
                c.lines.append(.init(name: r.outcome, short: shown ? "\(d > 0 ? "+" : "−")\(abs(d))" : "–", text: text, sure: shown, good: shown ? (d > 0) == up : nil))
            }
            c.lines.sort { a, b in a.name == "Heart rate" ? true : b.name == "Heart rate" ? false : outcomes.firstIndex { $0.0 == a.name }! < outcomes.firstIndex { $0.0 == b.name }! }
            // A row for each clear effect; the rest named in one quiet line, with how much it rests on.
            let unclear = c.lines.filter { !$0.sure }.map(\.name)
            c.lines.removeAll { !$0.sure }
            if !unclear.isEmpty {
                let mine = results.filter { $0.tag == c.tag && !$0.shown }
                let hr = mine.first { $0.outcome == "Heart rate" }, am = mine.filter { $0.outcome != "Heart rate" }
                func span(_ v: [Int]) -> String { let a = v.min() ?? 0, b = v.max() ?? 0; return a == b ? "\(a)" : "\(a) to \(b)" }
                var over: [String] = []
                if let hr { over.append("\(hr.nWith) times") }
                if !am.isEmpty { over.append("\(span(am.map(\.nWith))) mornings against \(span(am.map(\.nWithout)))") }
                let names = unclear.map { $0 == "Heart rate" ? "heart rate in the hour after" : $0.lowercased() }
                let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " or " + names.last!
                c.quiet = "No clear effect yet on \(list), over \(over.joined(separator: " and "))."
            }
            out.append(c)
        }
        let order = Tags.shared.list
        return out.sorted { a, b in
            let i = order.firstIndex(of: a.tag) ?? .max, j = order.firstIndex(of: b.tag) ?? .max
            return i != j ? i < j : a.last > b.last
        }
    }
}

private struct LogCardView: View {
    let c: LogCard
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Section2(c.tag)
            Text("\(c.count) time\(c.count == 1 ? "" : "s"), last on \(Fmt.string(c.last, "EEE d MMM 'at' HH:mm"))").font(.g(15)).foregroundStyle(C.grey)
            ForEach(Array(c.lines.enumerated()), id: \.offset) { i, l in
                Row(title: l.name, sub: l.text, first: i == 0) {
                    Text(l.short).foregroundStyle(!l.sure ? C.grey : l.good == false ? C.runDownText : .white).fixedSize()
                }
            }
            if let q = c.quiet {
                Text(q).font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, c.lines.isEmpty ? 10 : 12)
            }
            if c.missing > 0 {
                Text("Log it on \(c.missing) more \(c.missing == 1 ? "day" : "days") to see what it does to your sleep and recovery. Days you don’t log it count as days without it.")
                    .font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, c.lines.isEmpty ? 10 : 4)
            }
        }
    }
}

/// Which things are on Today, in which order.
struct TagsView: View {
    @ObservedObject private var tags = Tags.shared
    @State private var text = ""
    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Things to log", "They’re on Today, in this order. Take one off and what you logged stays.").padding(.bottom, 14)
            HStack(spacing: 10) {
                TextField("Add something", text: $text).font(.g(17)).submitLabel(.done).onSubmit(add).padding(.horizontal, 18).frame(height: 56).background(C.card, in: RoundedRectangle(cornerRadius: 18))
                if !text.isEmpty { Button("Add", action: add).font(.g(17, .semi)).frame(height: 56).padding(.horizontal, 8).buttonStyle(Press()) }
            }
            .padding(.bottom, 8)
            ForEach(Array(tags.list.enumerated()), id: \.element) { i, t in
                Row(title: t, first: i == 0) {
                    HStack(spacing: 18) {
                        Button { Haptic.tick(); withAnimation(.snappy) { tags.move(IndexSet(integer: i), max(0, i - 1)) } } label: { Image(systemName: "chevron.up") }.disabled(i == 0).opacity(i == 0 ? 0.25 : 1)
                        Button { Haptic.tick(); withAnimation(.snappy) { tags.move(IndexSet(integer: i), min(tags.list.count, i + 2)) } } label: { Image(systemName: "chevron.down") }.disabled(i == tags.list.count - 1).opacity(i == tags.list.count - 1 ? 0.25 : 1)
                        takeOff(t)
                    }
                    .foregroundStyle(C.sub).buttonStyle(Press())
                }
            }
            ForEach(Tags.spells.filter { !tags.noSpells.contains($0) }, id: \.self) { t in
                Row(title: t, sub: "Stays on until you tap it again") { takeOff(t).foregroundStyle(C.sub).buttonStyle(Press()) }
            }
            if !tags.off.isEmpty {
                Section2("Not on Today")
                ForEach(Array(tags.off.enumerated()), id: \.element) { i, t in
                    Row(title: t, first: i == 0) {
                        Button { Haptic.tick(); withAnimation(.snappy) { tags.back(t) } } label: { Image(systemName: "plus").frame(width: 32, height: 44).contentShape(Rectangle()) }
                            .padding(.trailing, -8).accessibilityLabel("Put \(t) back").foregroundStyle(C.sub).buttonStyle(Press())
                    }
                }
            }
        }
    }
    private func takeOff(_ t: String) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy) { tags.remove(t) } } label: { Image(systemName: "xmark").frame(width: 32, height: 44).contentShape(Rectangle()) }
            .padding(.trailing, -8).accessibilityLabel("Take \(t) off the list")
    }
    private func add() {
        Haptic.tick()
        let t = Tags.clean(text), s = Tags.spells.first { $0.lowercased() == t.lowercased() }
        withAnimation(.snappy) { if let s { tags.back(s) } else { tags.add(t) }; text = "" }
    }
}
