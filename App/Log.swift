import StrandAnalytics
import SwiftUI

/// The things someone logs, in their order. A log entry is a moment with one of these as its note,
/// so a double tap on the strap, a Shortcut and a tap on Today all end up in the same list.
/// Two groups (`LogList`): the usual ones, and the lasting ones that stay on until they're tapped again (`SpellStore`).
@MainActor final class Tags: ObservableObject {
    static let shared = Tags()
    @Published private(set) var all = LogList.load()
    var list: [String] { all.list }
    /// The ones that stay on until they're tapped again: Ill, Night shift and one's own. They come after the others on Today.
    var lasting: [String] { all.lasting }
    /// What came with Noop+ or was lasting, and was taken off, to put it back.
    var off: [String] { all.off }
    func isLasting(_ t: String) -> Bool { all.isLasting(t) }
    /// Everything with an effect card's order: the usual ones, then the lasting ones.
    var order: [String] { all.list + all.lasting + all.lastingOff }
    private func change(_ f: (inout LogList) -> Void) { var a = all; f(&a); a.save(); all = a }

    func back(_ t: String) { change { $0.back(t) } }
    static func clean(_ t: String) -> String { LogList.clean(t) }
    /// Returns the name as it's kept, also when it was there already in other letters. Typed into the other group's
    /// field it moves there; a lasting one that becomes a usual one ends its stretch, so nothing stays on unseen.
    @discardableResult func add(_ t: String, lasting: Bool = false) -> String? {
        var r: LogList.Added?
        change { r = $0.add(t, lasting: lasting) }
        if let r, r.wasLasting, !all.isLasting(r.name) { SpellStore.shared.end(named: r.name) }
        return r?.name
    }
    /// A lasting one of their own that was never on goes for good; one with stretches waits under "Not on Today".
    func remove(_ t: String) {
        let never = all.isLasting(t) && !LogList.isBuiltIn(t) && Spells.load(named: t).isEmpty
        change { $0.remove(t); if never { $0.forget(t) } }
    }
    func move(_ from: Int, _ to: Int, lasting: Bool = false) { change { $0.move(from, to, lasting: lasting) } }
    /// "coffee" and "Coffee" are one thing.
    func tag(_ note: String) -> String { all.tag(note) }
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
    @ObservedObject private var door = Door.shared
    @Environment(\.jump) private var jump

    var body: some View {
        let today = notes.entries(model).filter { Calendar.current.isDate($0.at, inSameDayAs: d.date) }
        // What was just logged shows at the end of the title's line, so nothing below moves when it comes and goes.
        HStack(alignment: .lastTextBaseline, spacing: 10) {
            Section2(d.offset == 0 ? "Add to your log" : "Add to that day").fixedSize()
            Spacer(minLength: 0)
            if let l = last, model.moments.contains(l) {
                Text("\(notes.note(l)) \(Calendar.current.isDateInToday(l) ? "at" : Fmt.string(l, "EEE d MMM") + ",") \(Fmt.string(l, "HH:mm"))").foregroundStyle(C.sub)
                Button("Undo") { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { notes.delete(l, model); last = nil } }.foregroundStyle(.white).buttonStyle(Press())
            }
        }
        .font(.g(15)).lineLimit(1).minimumScaleFactor(0.7).id("log")
        // One line in the person's own order, to swipe through. The plus stays put.
        HStack(spacing: 8) {
            ScrollView(.horizontal) { HStack(spacing: 8) {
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
            SpellChips(day: d.offset == 0 ? nil : d)
            }.padding(.leading, 24).padding(.trailing, 20) }
            .scrollIndicators(.hidden)
            .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24) } }
            Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { adding = .init(tag: "", day: d.offset == 0 ? nil : d.date) } } label: { AddPlace() }
                .buttonStyle(Press()).accessibilityLabel("Log something else")
        }
        .padding(.leading, -24).padding(.top, 8)
        Row("Your log", first: true, opens: true) { path.append(.journal) }.padding(.top, 8)
            .sheet(item: $adding) { s in Sheet { AddLog(start: s, edit: { adding = nil; path.append(.habits) }) { last = $0 } } }
            // From the evening reminder: to the log, and for "Log it" the question when.
            .onChange(of: door.log, initial: true) {
                guard d.offset == 0, let l = door.log else { return }
                door.log = nil
                Task { try? await Task.sleep(for: .milliseconds(450)); jump("log"); if !l.tag.isEmpty { adding = .init(tag: l.tag, at: l.at) } }
            }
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
        var at: Date? = nil                         // where the time starts, as the usual time of it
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
                if let a = start.at { at = a } else if let day = start.day {
                    let c = Calendar.current, now = c.dateComponents([.hour, .minute], from: Date())
                    at = c.date(bySettingHour: now.hour ?? 12, minute: (now.minute ?? 0) / 5 * 5, second: 0, of: day) ?? day
                } else if !start.tag.isEmpty { at = Date().addingTimeInterval(-3600) }
            }
        if start.tag.isEmpty, let edit { Row("Change the list", first: true) { edit() }.padding(.top, 6) }
    }
    private func save() {
        // A lasting one typed here starts at that time, and stays lasting.
        if tags.isLasting(Tags.clean(text)) {
            let n = tags.tag(Tags.clean(text))
            if SpellStore.shared.current(named: n) == nil { SpellStore.shared.toggle(named: n, at: at) }
            Haptic.tick(); dismiss(); return
        }
        guard let t = tags.add(text) else { return }
        Haptic.tick(); Moments.shared.log(t, at: at, model)
        done(model.moments.filter { Moments.shared.note($0) == t }.min { abs($0.timeIntervalSince(at)) < abs($1.timeIntervalSince(at)) } ?? at)
        dismiss()
    }
}

/// What each logged thing does to one reading, in one list: the night after, or the hours right after. The title is the
/// reading, and a tap on it picks another. Each thing opens its own page (`LoggedView`).
struct LogView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    @ObservedObject private var notes = Moments.shared
    @ObservedObject private var tags = Tags.shared
    @ObservedObject private var spells = SpellStore.shared
    @AppStorage("log.reading") private var reading = LogCard.Reading.sleep
    @State private var cards: [LogCard]? = LogCard.shown
    @State private var answers = false

    var body: some View {
        let list = cards.map { rows($0) }
        Page {
            HStack(spacing: 0) {
                BackButton("Back"); Spacer()
                Button { Haptic.tick(); path.append(.habits) } label: {
                    HStack(spacing: 6) { Image(systemName: "list.bullet").font(.system(size: 14, weight: .medium)); Text("Things to log").font(.g(15, .medium)).lineLimit(1) }
                        .padding(.horizontal, 14).frame(height: 36).background(C.card, in: Capsule()).frame(height: 44)
                }
                .buttonStyle(Press())
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        } content: {
            if cards?.isEmpty == true {
                PageTitle("Your log")
                Text("Nothing logged yet. Tap Coffee or anything else on Today when it happens, and it builds up here.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            } else {
                picker
                Text(reading.against).font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 18)
                if let list {
                    // The side says more or less, so the colour's meaning is named, and only where there is one.
                    if reading.better != nil { key.padding(.bottom, 14) }
                    ForEach(list) { c in
                        Button { Haptic.tick(); path.append(.logged(c.tag)) } label: { LogLine(c: c, reading: reading, top: top(list)) }.buttonStyle(Press())
                    }
                    if list.isEmpty { Text("Nothing you log has a time of day for this.").font(.g(17)).foregroundStyle(C.grey) }
                }
            }
            Section2("More")
            Row("All entries", "Also the moments you marked on the strap", first: true, opens: true) { path.append(.moments) }
            if answers { Row("Your daily answers", "From earlier answers and imports", opens: true) { path.append(.answers) } }
        }
        #if DEBUG
        .onAppear { if let r = Debug.arg("--reading").flatMap(LogCard.Reading.init) { reading = r } }
        #endif
        .task(id: "\(store.version) \(model.moments.count) \(spells.version) \(tags.order.count)") {
            guard store.loaded else { return }
            answers = !(await model.repo.journalEntries()).isEmpty
            await LogCard.load(store, model, first: cards == nil, show)
        }
    }

    private var picker: some View {
        Menu {
            Picker("Reading", selection: $reading) { ForEach(LogCard.Reading.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
        } label: {
            HStack(spacing: 10) {
                Text(reading.rawValue).font(.g(30, .medium)).tracking(-0.45).lineLimit(1).minimumScaleFactor(0.7)
                Chevron(size: 16).rotationEffect(.degrees(-90)).foregroundStyle(C.grey)
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .padding(.top, 2).onChange(of: reading) { Haptic.tick() }
        .accessibilityLabel(reading.rawValue).accessibilityHint("Picks another reading").accessibilityAddTraits(.isHeader)
    }
    private var key: some View {
        HStack(spacing: 16) {
            ForEach([("Better", LogLine.better), ("Worse", LogLine.worse)], id: \.0) { t, c in HStack(spacing: 6) { Circle().fill(c.color).frame(width: 9, height: 9); Text(t) } }
        }
        .font(.g(15)).foregroundStyle(C.grey).accessibilityHidden(true)
    }
    /// The clear ones first, the biggest at the top, then the ones without a pattern, then those still to come.
    private func rows(_ c: [LogCard]) -> [LogCard] {
        func rank(_ s: LogEffects.Standing?) -> (Int, Double) {
            switch s { case .clear(let d): (0, -abs(d)); case .unclear: (1, 0); case .needsWithout(let n): (2, Double(n)); case .needs(let n): (3, Double(n)); case .unread, nil: (4, 0) }
        }
        return c.filter { $0.standing[reading] != nil }.enumerated().sorted { a, b in
            let x = rank(a.element.standing[reading]), y = rank(b.element.standing[reading])
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }
    /// What a whole side stands for: the same for every thing on the page, and never so little that a small effect looks big.
    private func top(_ c: [LogCard]) -> Double {
        c.compactMap { if case .clear(let d) = $0.standing[reading] { abs(d) } else { nil } }.reduce(reading.scale, max)
    }
    private func show(_ c: [LogCard]) { if cards == nil { cards = c } else { withAnimation(.snappy) { cards = c } } }
}

/// One thing in the list: its name, on how many nights, the difference, and the same as dots to the left or right of a middle.
private struct LogLine: View {
    let c: LogCard, reading: LogCard.Reading, top: Double
    static let better = RGB.white, worse = RGB.red
    private static let side = 20
    var body: some View {
        let s = c.standing[reading] ?? .unread, d: Double? = if case .clear(let d) = s { d } else { nil }
        let n = c.times[reading] ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.tag).font(.g(17)).lineLimit(1)
                if n > 0 { Text(reading.count(n)).font(.g(15)).foregroundStyle(C.grey).lineLimit(1).fixedSize() }
                Spacer(minLength: 8)
                Text(words(s)).font(.g(17, d == nil ? .regular : .medium)).foregroundStyle(d == nil ? C.grey : .white).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            }
            .monospacedDigit()
            Dots("\(reading)\(d ?? 0)\(top)") { z in
                let step = z.width / CGFloat(Self.side * 2), lit = d.map { max(1, Int((abs($0) / top * Double(Self.side)).rounded())) } ?? 0
                let col = d.flatMap { d in reading.better.map { (d > 0) == $0 ? Self.better : Self.worse } } ?? .white
                return [Dot(x: z.width / 2, y: z.height / 2, r: 2, c: RGB(0x939AA5))] + (1...Self.side).flatMap { i in
                    [-1, 1].map { way in
                        let on = i <= lit && (d ?? 0) * Double(way) > 0
                        return Dot(x: z.width / 2 + (CGFloat(i * way)) * step * 0.98, y: z.height / 2, r: on ? 3 : 1.2, c: on ? col : .dim, delay: Double(i) * 0.012)
                    }
                }
            }
            .frame(height: 8)
        }
        .padding(.vertical, 12).contentShape(Rectangle()).dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
    private func words(_ s: LogEffects.Standing) -> String {
        switch s {
        case .clear(let d): LogCard.amount(d, reading)
        case .unclear: "No clear pattern"
        case .needs(let n): "\(n) more \(reading.one)\(n == 1 ? "" : "s") to go"
        case .needsWithout(let n): "\(n) more without it"
        case .unread: "Too few readings"
        }
    }
}

/// Everything about one logged thing: the days it was on, and what it does to each reading.
struct LoggedView: View {
    let tag: String
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    @State private var c: LogCard?
    init(tag: String) { self.tag = tag; _c = State(initialValue: LogCard.shown?.first { $0.tag == tag }) }
    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle(tag)
            if let c {
                LogCardView(c: c)
                Text("An effect shows once it’s clearly bigger than your everyday ups and downs. Heart rate is compared with the 20 minutes before, the rest with similar days without it. Days while ill are left out.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 24)
            }
        }
        .task(id: "\(store.version) \(model.moments.count)") {
            guard store.loaded else { return }
            await LogCard.load(store, model, first: c == nil) { all in c = all.first { $0.tag == tag } ?? c }
        }
    }
}

/// One thing someone logs, and what's known about it so far.
struct LogCard: Identifiable {
    struct Line { let name: String, short: String, text: String, sure: Bool, good: Bool? }
    let tag: String, count: Int, last: Date
    var at: [Date] = []           // every time it was logged, for the map of days
    var lines: [Line] = []        // only the measures with a clear effect
    var quiet: String?            // the others, folded into one line
    var missing = 0               // days with it still needed before the morning after says anything
    var days: Set<String> = []    // a lasting one: the days it was on (`yyyy-MM-dd`)
    var onNow = false
    /// For each reading, where it stands and on how many nights, days or times that rests. None: it can't have one.
    var standing: [Reading: LogEffects.Standing] = [:], times: [Reading: Int] = [:]
    var id: String { tag }

    /// What the log can be read by. The names are the tests' (`LogEffects.Result.outcome`).
    enum Reading: String, CaseIterable, Sendable {
        case sleep = "Sleep score", recovery = "Recovery", hrv = "Heart rate variability", rhr = "Resting heart rate", stress = "Stress", heart = "Heart rate"
        /// Whether higher is better. Neither for the pulse right after.
        var better: Bool? { switch self { case .sleep, .recovery, .hrv: true; case .rhr, .stress: false; case .heart: nil } }
        var against: String {
            switch self {
            case .stress: "In the four hours after, against days without it"
            case .heart: "In the hour after, against the 20 minutes before"
            default: "Nights after it, against nights without it"
            }
        }
        var one: String { switch self { case .stress: "day"; case .heart: "time"; default: "night" } }
        func count(_ n: Int) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
        var digits: Int { self == .stress ? 1 : 0 }
        func unit(_ shown: String) -> String {
            switch self { case .sleep, .recovery: shown.dropFirst() == "1" ? " point" : " points"; case .hrv: " ms"; case .rhr, .heart: " bpm"; case .stress: " of 3" }
        }
        /// The least a whole side of the dots stands for.
        var scale: Double { switch self { case .sleep, .recovery, .hrv: 10; case .rhr: 5; case .stress: 1; case .heart: 15 } }
    }

    /// A lasting one's days, when it was last on, and whether it's on now.
    struct Stretch: Sendable { let days: Set<String>, last: Date, on: Bool }

    static let need = BehaviorInsights.minGroupForSignificance
    /// How far back stress is read for the log: years of days would take too long, and old days say little about now.
    static let stressDays = 120

    /// The earlier days whose stress the log needs: since the first thing was logged, at most `stressDays` back.
    @MainActor static func stressKeys(_ all: [Entry], _ store: DayStore) -> Set<String> {
        guard let first = all.map(\.at).min() else { return [] }
        let from = Calendar.current.startOfDay(for: first)
        return Set(store.days.dropFirst().prefix(stressDays).filter { $0.date >= from }.map(\.key))
    }

    /// What the page showed last, so it opens with it while it's worked out again.
    @MainActor static var shown: [LogCard]?
    /// Heart rate in the hour after each entry against the 20 minutes before, by entry, once it's there.
    @MainActor private static var kept: [Double: Double] = [:]

    /// Works the cards out and hands them on. Heart rate around each entry is read once. Stress needs each earlier day worked
    /// out once: a few new ones are read before the page shows, so on most days it shows once and stays. After an update the
    /// rest follow in the background, and the page changes once, when they're all in.
    @MainActor static func load(_ store: DayStore, _ model: AppModel, first: Bool, _ show: ([LogCard]) -> Void) async {
        let all = Moments.shared.entries(model), t0 = Date(), keys = stressKeys(all, store), heart = await hearts(all, model.repo)
        var s = await store.stressLevels(keys, most: 3)
        let stretches = SpellStore.shared.stretches(ill: false)
        func done(_ c: [LogCard]) { guard !Task.isCancelled else { return }; shown = c; show(c) }
        if first || s.owed == 0 { done(await make(all, store, heart: heart, stress: s.days, stretches: stretches)) }
        #if DEBUG
        print("LOG shown in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s, \(s.days.count) days of stress, \(s.owed) to read")
        #endif
        guard s.owed > 0 else { return }
        while s.owed > 0, !Task.isCancelled { s = await store.stressLevels(keys, most: 20) }
        guard !Task.isCancelled else { return }
        done(await make(all, store, heart: heart, stress: s.days, stretches: stretches))
        #if DEBUG
        print("LOG done in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s, \(s.days.count) days of stress")
        #endif
    }

    /// Right after: the hour after against the 20 minutes before, each time a change of its own. The last 30 of each.
    @MainActor static func hearts(_ all: [Entry], _ repo: Repository) async -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        let now = Date()
        for (tag, e) in Dictionary(grouping: all, by: \.tag) {
            for x in e.sorted(by: { $0.at < $1.at }).suffix(30) {
                if let v = kept[x.id] { out[tag, default: []].append(v); continue }
                let t = Int(x.at.timeIntervalSince1970), h = await repo.hrSamples(from: t - 1200, to: t + 3600, limit: 6000)
                let b = h.filter { $0.ts < t }.map { Double($0.bpm) }, a = h.filter { $0.ts >= t }.map { Double($0.bpm) }
                guard b.count >= 10, a.count >= 30 else { continue }
                let v = a.reduce(0, +) / Double(a.count) - b.reduce(0, +) / Double(b.count)
                if now.timeIntervalSince(x.at) > 7200 { kept[x.id] = v }        // the hour is over and in
                out[tag, default: []].append(v)
            }
        }
        return out
    }

    /// What's needed is gathered here; the tests and the words are worked out off the main thread (`build`).
    /// `stretches`: the lasting ones other than Ill, whose days count as days with them.
    @MainActor static func make(_ all: [Entry], _ store: DayStore, heart: [String: [Double]], stress: [String: [Double?]], stretches: [(name: String, spells: [Spell])] = []) async -> [LogCard] {
        // Each entry belongs to the next night that starts within 18 hours, and so to the morning that night ends in.
        let nights = store.days.compactMap { d in d.night.map { (start: Double($0.start), key: d.key) } }.sorted { $0.start < $1.start }
        // Like with like: each morning by the day before it, weekend or not and how hard (`LogEffects.groups`).
        // Mornings while ill are left out on both sides: they say nothing about the thing logged.
        var before: [String: Double] = [:], weekend: [String: Bool] = [:]
        for d in store.days.prefix(400) {
            if let p = store.day(d.offset + 1), let s = p.strain { before[d.key] = s }
            let w = Calendar.current.component(.weekday, from: d.date); weekend[d.key] = w == 1 || w == 7
        }
        let values = outcomes.map { o in Dictionary(store.days.compactMap { d in o.1(d).map { (d.key, $0) } }, uniquingKeysWith: { a, _ in a }) }
        let days = store.days.map { (key: $0.key, date: $0.date) }, ill = store.illDays, order = Tags.shared.order, now = Date()
        let lasting = Dictionary(stretches.map { s in
            (s.name, Stretch(days: Spells.days(s.spells, now: now), last: s.spells.contains(where: \.open) ? now : Date(timeIntervalSince1970: s.spells.compactMap(\.end).max() ?? now.timeIntervalSince1970), on: s.spells.contains(where: \.open)))
        }, uniquingKeysWith: { a, _ in a })
        return await Task.detached(priority: .userInitiated) {
            build(all, nights: nights, days: days, values: values, groups: LogEffects.groups(previousStrain: before, weekend: weekend), ill: ill, heart: heart, stress: stress, order: order, lasting: lasting)
        }.value
    }

    private static let outcomes: [(String, (Day) -> Double?, Bool, String)] = [
        ("Recovery", { $0.recovery.map(Double.init) }, true, ""),
        ("Sleep score", { $0.sleepScore }, true, ""),
        ("Heart rate variability", { $0.metric?.avgHrv }, true, " ms"),
        ("Resting heart rate", { $0.metric?.restingHr.map(Double.init) }, false, " bpm"),
    ]

    nonisolated private static func build(_ all: [Entry], nights: [(start: Double, key: String)], days: [(key: String, date: Date)], values: [[String: Double]],
                                          groups: [String: String], ill: Set<String>, heart: [String: [Double]], stress: [String: [Double?]], order: [String],
                                          lasting: [String: Stretch] = [:]) -> [LogCard] {
        func morning(_ t: Date) -> String? {
            let s = t.timeIntervalSince1970
            return nights.first { $0.start > s && $0.start - s < 18 * 3600 }?.key
        }
        var tests: [LogEffects.Test] = [], changes: [LogEffects.Changes] = [], cards: [LogCard] = []
        // A lasting one counts each day it was on as a day with it, also when it was once tapped as a usual one.
        let grouped = Dictionary(grouping: all, by: \.tag)
        for tag in Set(grouped.keys).union(lasting.keys) {
            let e = (grouped[tag] ?? []).sorted { $0.at < $1.at }, on = lasting[tag]?.days ?? []
            guard !e.isEmpty || !on.isEmpty else { continue }
            var c = LogCard(tag: tag, count: e.count, last: max(e.last?.at ?? .distantPast, lasting[tag]?.last ?? .distantPast))
            c.at = e.map(\.at); c.days = on; c.onNow = lasting[tag]?.on ?? false
            if !e.isEmpty { c.times[.heart] = heart[tag]?.count ?? 0 }
            if let d = heart[tag], d.count >= 3 { changes.append(.init(tag: tag, outcome: "Heart rate", values: d, worth: 3)) }
            // The hours after: from the first time each day, against the same hours on days without it (`LogStress`).
            var at: [String: Int] = [:]
            for x in e { let k = Repository.localDayKey(x.at); if at[k] == nil, stress[k] != nil, !ill.contains(k) { at[k] = LogStress.slot(x.at) } }
            if !e.isEmpty {
                c.times[.stress] = at.count
                let tapped = Set(e.map { Repository.localDayKey($0.at) }).union(on), from = Repository.localDayKey(e[0].at)
                let free = Set(stress.keys.filter { $0 >= from && !tapped.contains($0) && !ill.contains($0) })
                if let s = LogStress.changes(tag: tag, at: at, days: stress, without: free, group: groups) { changes.append(s) }
            }
            // The morning after, against mornings without it since it was first logged. A lasting one: the days it was on.
            let with = Set(e.compactMap { morning($0.at) }).union(on).subtracting(ill)
            let first = ([e.first.map { Repository.localDayKey($0.at) }].compactMap { $0 } + [on.min()].compactMap { $0 }).min() ?? ""
            let since = Set(days.filter { $0.key >= first && !with.contains($0.key) && !ill.contains($0.key) }.map(\.key))
            for q in [Reading.sleep, .recovery, .hrv, .rhr] { c.times[q] = with.count }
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
            for (q, n) in c.times {
                let r = results.first { $0.tag == c.tag && $0.outcome == q.rawValue }
                c.standing[q] = LogEffects.standing(r, with: n)
                if let r, r.nWith >= LogEffects.minDays { c.times[q] = r.nWith }
            }
            for r in results where r.tag == c.tag && r.shown {
                let up = r.delta > 0, how = up ? "Higher" : "Lower"
                switch r.outcome {
                case "Heart rate":
                    c.lines.append(.init(name: "Heart rate", short: amount(r.delta, .heart), text: "\(how) in the hour after. \(r.nWith) times.", sure: true, good: nil))
                case "Stress":
                    c.lines.append(.init(name: "Stress", short: amount(r.delta, .stress), text: "\(how) in the four hours after. \(r.nWith) days with, \(r.nWithout) without.", sure: true, good: !up))
                default:
                    let better = outcomes.first { $0.0 == r.outcome }?.2 ?? true
                    c.lines.append(.init(name: r.outcome, short: Reading(rawValue: r.outcome).map { amount(r.delta, $0) } ?? amount(r.delta, 0), text: "\(how) the night after. \(r.nWith) nights with, \(r.nWithout) without.", sure: true, good: up == better))
                }
            }
            func rank(_ n: String) -> Int { n == "Heart rate" ? -2 : n == "Stress" ? -1 : outcomes.firstIndex { $0.0 == n } ?? 9 }
            c.lines.sort { rank($0.name) < rank($1.name) }
            // The rest in one short line: what nothing is clear for yet. Recovery and its two readings are one word when none is clear.
            var unclear = results.filter { $0.tag == c.tag && !$0.shown }.map(\.outcome)
            if !unclear.isEmpty {
                let parts = ["Recovery", "Heart rate variability", "Resting heart rate"]
                if parts.allSatisfy(unclear.contains) { unclear.removeAll { parts.dropFirst().contains($0) } }
                let words = ["Heart rate", "Stress", "Sleep score", "Recovery", "Heart rate variability", "Resting heart rate"].filter(unclear.contains)
                    .map { $0 == "Sleep score" ? "sleep" : $0.lowercased() }
                c.quiet = "Nothing clear yet for \(words.count == 1 ? words[0] : words.dropLast().joined(separator: ", ") + " or " + words.last!)."
            }
            out.append(c)
        }
        return out.sorted { a, b in
            let i = order.firstIndex(of: a.tag) ?? .max, j = order.firstIndex(of: b.tag) ?? .max
            return i != j ? i < j : a.last > b.last
        }
    }

    /// "+5 points", "−3 bpm".
    nonisolated static func amount(_ v: Double, _ r: Reading) -> String { let a = amount(v, r.digits); return a + r.unit(a) }
    /// "+0.3", "−4": to `digits`, and one or two more when that would read as nothing.
    nonisolated static func amount(_ v: Double, _ digits: Int) -> String {
        var k = digits
        while k < digits + 2, (abs(v) * pow(10, Double(k))).rounded() == 0 { k += 1 }
        return (v > 0 ? "+" : "−") + String(format: "%.\(k)f", abs(v))
    }
}

private struct LogCardView: View {
    let c: LogCard
    @State private var pick: String?
    var body: some View {
        let days = Dictionary(grouping: c.at) { Repository.localDayKey($0) }
        let levels = days.mapValues { min(4, $0.count) }.merging(c.days.map { ($0, 1) }) { a, b in max(a, b) }
        VStack(alignment: .leading, spacing: 0) {
            // The same line reads a day while one is picked on the map, so nothing moves.
            Text(pick.map { said($0, days[$0] ?? []) } ?? summary)
                .font(.g(17)).foregroundStyle(pick == nil ? C.sub : .white).lineLimit(1).minimumScaleFactor(0.7)
            Squares(levels: levels, pick: $pick).padding(.top, 14).padding(.bottom, 6)
                .accessibilityElement(children: .ignore).accessibilityLabel("\(c.tag) by day, last 26 weeks: on \(levels.count) day\(levels.count == 1 ? "" : "s")")
            LogKey().padding(.top, 8).padding(.bottom, c.lines.isEmpty ? 8 : 14)
            ForEach(Array(c.lines.enumerated()), id: \.offset) { i, l in
                Row(title: l.name, sub: l.text, first: i == 0) {
                    Text(l.short).foregroundStyle(!l.sure ? C.grey : l.good == false ? C.runDownText : .white).fixedSize()
                }
            }
            if let q = c.quiet {
                Text(q).font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, c.lines.isEmpty ? 10 : 12)
            }
            if c.missing > 0 {
                Text(c.count == 0 ? "\(c.missing) more \(c.missing == 1 ? "day" : "days") with it to see what it does to your sleep and recovery."
                     : "Log it on \(c.missing) more \(c.missing == 1 ? "day" : "days") to see what it does to your sleep and recovery. Days you don’t log it count as days without it.")
                    .font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, c.lines.isEmpty ? 10 : 4)
            }
        }
        #if DEBUG
        .onAppear { if pick == nil { pick = Debug.squaresPick } }
        #endif
    }
}

extension LogCardView {
    /// "12 times, last on Tue 3 Dec at 08:10"; a lasting one "9 days, on now" or "9 days, last on Tue 3 Dec".
    fileprivate var summary: String {
        guard c.count == 0 else { return "\(c.count) time\(c.count == 1 ? "" : "s"), last on \(Fmt.string(c.last, "EEE d MMM 'at' HH:mm"))" }
        return "\(c.days.count) day\(c.days.count == 1 ? "" : "s"), " + (c.onNow ? "on now" : "last on \(Fmt.string(c.last, "EEE d MMM"))")
    }
    /// "Tue 3 Dec · twice, at 08:10 and 14:30"
    fileprivate func said(_ key: String, _ at: [Date]) -> String {
        let day = DayStore.date(key).map { Fmt.string($0, "EEE d MMM") } ?? key, t = at.sorted().map { Fmt.string($0, "HH:mm") }
        switch t.count {
        case 0: return c.days.contains(key) ? "\(day) · on" : "\(day) · not logged"
        case 1: return "\(day) · once, at \(t[0])"
        case 2: return "\(day) · twice, at \(t[0]) and \(t[1])"
        default: return "\(day) · \(t.count) times, from \(t[0]) to \(t[t.count - 1])"
        }
    }
}

/// What the brightness of a square means on the log's maps, said once for the page.
private struct LogKey: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(["Once a day", "Twice", "3 times", "More"].enumerated()), id: \.offset) { i, t in
                if i > 0 { Spacer(minLength: 8) }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Squares.fills[i + 1]).frame(width: 10, height: 10)
                    Text(t).font(.g(13)).foregroundStyle(C.grey).lineLimit(1).fixedSize()
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityElement(children: .combine)
    }
}

/// Rows that are put in order by dragging the handle on the right. The others make room as the finger passes them.
/// VoiceOver gets "Move up" and "Move down" instead.
private struct InOrder<Trail: View>: View {
    var lasting = false
    @ViewBuilder let trail: (String) -> Trail
    @ObservedObject private var tags = Tags.shared
    @State private var held: String?
    @State private var y: CGFloat = 0            // how far the held row is from its place
    @State private var passed: CGFloat = 0       // what the rows already passed took off the finger's way
    @State private var high: CGFloat = 60
    /// Read afresh each time: several moves can come in before the view is drawn again.
    private var items: [String] { lasting ? tags.lasting : tags.list }
    private func move(_ a: Int, _ b: Int) { tags.move(a, b, lasting: lasting) }
    @GestureState private var down = false       // goes back by itself, also when a call or a swipe home takes the drag away
    var body: some View {
        ForEach(items, id: \.self) { t in
            Row(title: t, first: t == items.first) {
                HStack(spacing: 14) { trail(t).foregroundStyle(C.sub).buttonStyle(Press()); handle(t) }
            }
            .background { if held == t { RoundedRectangle(cornerRadius: 14).fill(C.card).padding(.horizontal, -14) } }
            .background { GeometryReader { g in Color.clear.onAppear { high = g.size.height }.onChange(of: g.size.height) { high = g.size.height } } }
            .offset(y: held == t ? y : 0).zIndex(held == t ? 1 : 0)
        }
    }
    private func pull(_ t: String, _ way: CGFloat) {
        if held != t { Haptic.tick(); held = t; passed = 0 }
        y = way - passed
        guard let i = items.firstIndex(of: t) else { return }
        // Several at once when the finger is fast.
        let by = max(-i, min(items.count - 1 - i, Int((y / high).rounded())))
        // Past either end the row stays with the list.
        defer { if let i = items.firstIndex(of: t) { y = max(CGFloat(-i) * high - 16, min(CGFloat(items.count - 1 - i) * high + 16, y)) } }
        guard by != 0 else { return }
        Haptic.tick(); passed += CGFloat(by) * high; y -= CGFloat(by) * high
        withAnimation(.snappy(duration: 0.2)) { move(i, i + by) }
    }
    private func letGo() { withAnimation(.snappy(duration: 0.2)) { y = 0; held = nil } }
    private func handle(_ t: String) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 17)).foregroundStyle(C.grey).frame(width: 40, height: 44).contentShape(Rectangle()).padding(.trailing, -8)
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($down) { _, d, _ in d = true }
                .onChanged { g in pull(t, g.translation.height) }
                .onEnded { _ in letGo() })
            .onChange(of: down) { if !down, held == t { letGo() } }
            .accessibilityElement().accessibilityLabel("Put \(t) in order")
            .accessibilityAction(named: "Move up") { if let i = items.firstIndex(of: t), i > 0 { withAnimation { move(i, i - 1) } } }
            .accessibilityAction(named: "Move down") { if let i = items.firstIndex(of: t), i < items.count - 1 { withAnimation { move(i, i + 1) } } }
    }
}

/// Which things are on Today, in which order: the usual ones, then the ones that stay on until they're tapped again.
struct TagsView: View {
    @ObservedObject private var tags = Tags.shared
    @State private var text = ""
    @State private var lastingText = ""
    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Things to log", "They’re on Today, in this order. Take one off and what you logged stays.").padding(.bottom, 14)
            field($text, lasting: false)
            InOrder(trail: takeOff)
            // Its own field, so the field still shows when they're all taken off.
            Section2("Stays on until you tap it again")
            field($lastingText, lasting: true)
            InOrder(lasting: true, trail: takeOff)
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
    private func field(_ t: Binding<String>, lasting: Bool) -> some View {
        HStack(spacing: 10) {
            TextField("Add something", text: t).font(.g(17)).submitLabel(.done).onSubmit { add(t, lasting) }
                .padding(.horizontal, 18).frame(height: 56).background(C.card, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityLabel(lasting ? "Add something that stays on" : "Add something")
            if !t.wrappedValue.isEmpty { Button("Add") { add(t, lasting) }.font(.g(17, .semi)).frame(height: 56).padding(.horizontal, 8).buttonStyle(Press()) }
        }
        .padding(.bottom, 8)
    }
    private func takeOff(_ t: String) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy) { tags.remove(t) } } label: { Image(systemName: "xmark").frame(width: 32, height: 44).contentShape(Rectangle()) }
            .padding(.trailing, -8).accessibilityLabel("Take \(t) off the list")
    }
    /// Typed into the other group's field, a name moves to this group (`LogList.add`).
    private func add(_ t: Binding<String>, _ lasting: Bool) {
        Haptic.tick()
        withAnimation(.snappy) { tags.add(t.wrappedValue, lasting: lasting); t.wrappedValue = "" }
    }
}
