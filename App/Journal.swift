import StrandAnalytics
import SwiftUI
import WhoopStore

/// Something worth noting about a day. Stored as the same question Noop and WHOOP ask, so old answers still count.
struct Habit: Identifiable, Hashable, Codable {
    let name: String, question: String
    var id: String { question }
    static let all = [Habit(name: "Alcohol", question: "Did you drink any alcohol?"), .init(name: "Late coffee", question: "Did you have caffeine late in the day?"),
                      .init(name: "Ate late", question: "Did you eat close to bedtime?"), .init(name: "Stressful day", question: "Did you feel stressed?"),
                      .init(name: "Sauna", question: "Did you use a sauna?"), .init(name: "Feeling ill", question: "Did you feel sick or ill?"),
                      .init(name: "Screen in bed", question: "Did you view a screen in bed?"), .init(name: "Read in bed", question: "Did you read before bed?"),
                      .init(name: "Shared the bed", question: "Did you share your bed?"), .init(name: "Magnesium", question: "Did you take magnesium?"),
                      .init(name: "Creatine", question: "Did you take creatine?"), .init(name: "Melatonin", question: "Did you take melatonin?"),
                      .init(name: "Cold shower", question: "Did you take a cold shower?"), .init(name: "Stretching", question: "Did you stretch?"),
                      .init(name: "Travelled", question: "Did you travel?"), .init(name: "Slept elsewhere", question: "Did you sleep somewhere else?")]
    /// "Have any alcoholic drinks?" from a WHOOP export reads "Have any alcoholic drinks".
    static func label(_ q: String) -> String {
        if let h = all.first(where: { $0.question == q }) { return h.name }
        var t = q.trimmingCharacters(in: CharacterSet(charactersIn: "? "))
        for p in ["Did you ", "Were you ", "Was your ", "Do you "] where t.hasPrefix(p) { t.removeFirst(p.count) }
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

/// Which habits are asked about, and the ones someone added.
@MainActor final class Habits: ObservableObject {
    static let shared = Habits()
    private let d = UserDefaults.standard
    @Published private(set) var own: [Habit]
    @Published private(set) var picked: [Habit]
    private var last: Task<Void, Never>?
    init() {
        own = (d.stringArray(forKey: "journal.own") ?? []).map { Habit(name: $0, question: $0) }
        let q = d.stringArray(forKey: "journal.asked")
        picked = q.map { $0.map { Habit(name: Habit.label($0), question: $0) } } ?? Array(Habit.all.prefix(6))
    }
    private func keep() { d.set(own.map(\.name), forKey: "journal.own"); d.set(picked.map(\.question), forKey: "journal.asked") }
    func pick(_ h: Habit, _ on: Bool) { picked.removeAll { $0 == h }; if on { picked.append(h) }; keep() }
    func add(_ t: String) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty, !(Habit.all + own).contains(where: { $0.name.lowercased() == t.lowercased() }) else { return }
        let h = Habit(name: String(t.prefix(40)), question: String(t.prefix(40))); own.append(h); picked.append(h); keep()
    }
    func forget(_ h: Habit) { own.removeAll { $0 == h }; picked.removeAll { $0 == h }; keep() }
    /// One after the other, so two quick taps can't overtake each other.
    func save(_ yes: Set<Habit>, before known: Set<Habit>, _ day: String, _ m: AppModel) {
        let all = Set(picked).union(yes).union(known), before = last
        last = Task { await before?.value; for h in all { await m.repo.saveJournalAnswer(day: day, question: h.question, answeredYes: yes.contains(h)) } }
    }
}

/// "Anything different yesterday?" A tap answers the whole list: what isn't picked counts as no.
struct JournalChips: View {
    let d: Day
    let open: () -> Void
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var habits = Habits.shared
    @State private var on: Set<Habit> = []
    @State private var answered = false
    @State private var known: Set<Habit> = []     // answers from an import or a habit that's no longer asked about can be taken back too

    var body: some View {
        Section2(d.offset == 0 ? "Anything different yesterday?" : "What was different the day before?")
        Text(answered ? "Saved. What you didn’t pick counts as no." : "Over time you’ll see what it does to your recovery.").font(.g(15)).foregroundStyle(C.grey)
        Wrap(spacing: 8) {
            ForEach(habits.picked + on.filter { !habits.picked.contains($0) }.sorted { $0.name < $1.name }) { h in chip(h.name, on.contains(h)) { if on.contains(h) { on.remove(h) } else { on.insert(h) }; save() } }
            chip("Nothing", answered && on.isEmpty) { on = []; save() }
        }
        .padding(.top, 12)
        Row("Your habits", "What each one does to your recovery", action: open).padding(.top, 16)
            .task(id: "\(d.key)\(habits.picked.count)") {
                let a = await model.repo.nativeJournalAnswers(day: d.key)
                on = Set(a.filter(\.value).keys.map { Habit(name: Habit.label($0), question: $0) }); known = on; answered = !a.isEmpty
            }
    }
    private func chip(_ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { go() } } label: {
            Text(t).font(.g(15, .medium)).lineLimit(1).padding(.horizontal, 16).frame(height: 44).background(on ? .white : C.card, in: Capsule()).foregroundStyle(on ? .black : .white)
        }
        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Filed under the morning after, which is the recovery it can change.
    private func save() { answered = true; known.formUnion(on); habits.save(on, before: known, d.key, model) }
}

/// What's asked each day.
struct HabitsView: View {
    @ObservedObject private var h = Habits.shared
    @State private var text = ""
    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Habits you track", "Pick the few that matter to you.").padding(.bottom, 14)
            HStack(spacing: 10) {
                TextField("Add your own", text: $text).font(.g(17)).submitLabel(.done).onSubmit(add).padding(.horizontal, 18).frame(height: 56).background(C.card, in: RoundedRectangle(cornerRadius: 18))
                if !text.isEmpty { Button("Add", action: add).font(.g(17, .semi)).frame(height: 56).padding(.horizontal, 8).buttonStyle(Press()) }
            }
            .padding(.bottom, 8)
            ForEach(h.own) { x in
                Toggle2(x.name, "Added by you. Hold to remove", on: h.picked.contains(x)) { h.pick(x, $0) }.contextMenu { Button("Remove", role: .destructive) { h.forget(x) } }
            }
            ForEach(Array(Habit.all.enumerated()), id: \.element.id) { i, x in Toggle2(x.name, on: h.picked.contains(x), first: i == 0 && h.own.isEmpty) { h.pick(x, $0) } }
        }
    }
    private func add() { Haptic.tick(); withAnimation(.snappy) { h.add(text); text = "" } }
}

/// Puts views next to each other and starts a new line when one is full.
struct Wrap: Layout {
    var spacing: CGFloat
    private func lay(_ w: CGFloat, _ s: Subviews) -> ([CGPoint], CGSize) {
        var p: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0
        for v in s {
            let z = v.sizeThatFits(.unspecified)
            if x > 0, x + z.width > w { x = 0; y += h + spacing; h = 0 }
            p.append(.init(x: x, y: y)); x += z.width + spacing; h = max(h, z.height)
        }
        return (p, CGSize(width: w, height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { lay(proposal.width ?? 340, subviews).1 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, lay(b.width, subviews).0) { v.place(at: .init(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}

struct JournalView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    private struct Line: Identifiable { let name: String, yes: Int, no: Int; let e: BehaviorEffect?; var id: String { name } }
    @State private var lines: [Line]?

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Your habits", "Your recovery the morning after, with and without each.").padding(.bottom, 14)
            if let l = lines {
                let known = l.filter { $0.e != nil }, open = l.filter { $0.e == nil }
                ForEach(Array(known.enumerated()), id: \.element.id) { i, x in EffectRow(name: x.name, e: x.e!, first: i == 0) }
                if !open.isEmpty {
                    if !known.isEmpty { Section2("Not enough days yet") }
                    ForEach(Array(open.enumerated()), id: \.element.id) { i, x in Row(x.name, "Needs five days with it and five without", value: "\(x.yes) and \(x.no)", first: i == 0) }
                }
                if l.isEmpty { Text("Nothing noted yet. Answer the question at the bottom of Today, and it builds up here.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) }
            }
            Section2("Change the list")
            Row("Habits you track", Habits.shared.picked.map(\.name).prefix(3).joined(separator: ", ") + (Habits.shared.picked.count > 3 ? " and \(Habits.shared.picked.count - 3) more" : ""), first: true) { path.append(.habits) }
        }
        .task(id: store.version) {
            guard store.loaded else { return }
            let all = await model.repo.journalEntries()
            let rec = Dictionary(store.days.compactMap { d in d.recovery.map { (d.key, Double($0)) } }, uniquingKeysWith: { a, _ in a })
            lines = Dictionary(grouping: all, by: \.question).map { q, e in
                let yes = Set(e.filter(\.answeredYes).map(\.day)).filter { rec[$0] != nil }, no = Set(e.filter { !$0.answeredYes }.map(\.day)).filter { rec[$0] != nil }
                let n = min(yes.count, no.count) >= BehaviorInsights.minGroupForSignificance
                return Line(name: Habit.label(q), yes: yes.count, no: no.count,
                            e: n ? BehaviorInsights.effect(behaviorDays: yes, controlDays: no, outcomeByDay: rec, behavior: q, outcome: "Recovery") : nil)
            }
            .filter { $0.yes > 0 }
            .sorted { a, b in
                if (a.e?.significant ?? false) != (b.e?.significant ?? false) { return a.e?.significant ?? false }
                let x = abs(a.e?.delta ?? 0), y = abs(b.e?.delta ?? 0); return x == y ? a.name < b.name : x > y
            }
        }
    }
}

/// Two bars on the same scale: recovery after it, and without it.
private struct EffectRow: View {
    let name: String, e: BehaviorEffect, first: Bool
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        let d = Int(e.meanWith.rounded()) - Int(e.meanWithout.rounded())
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.g(17, .medium)); Spacer()
                Text(!e.significant ? d == 0 ? "Same" : "\(abs(d)) \(d < 0 ? "lower" : "higher"), could be chance" : d == 0 ? "Same" : "\(abs(d)) \(d < 0 ? "lower" : "higher")").font(.g(17, .medium))
                    .foregroundStyle(!e.significant ? C.grey : d < 0 ? C.runDownText : .white)
            }
            bar("With", e.meanWith, e.nWith, e.significant && d < 0 ? C.runDown : C.recovered)
            bar("Without", e.meanWithout, e.nWithout, C.steady)
        }
        .monospacedDigit().padding(.vertical, 16).overlay(alignment: .top) { if !first { Rectangle().fill(C.line).frame(height: 1) } }
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(calm ? nil : .spring(duration: 0.6)) { on = true } }
    }
    private func bar(_ t: String, _ v: Double, _ n: Int, _ c: Color) -> some View {
        HStack(spacing: 10) {
            Text(t).foregroundStyle(C.grey).frame(width: 58, alignment: .leading)
            GeometryReader { g in ZStack(alignment: .leading) { Rectangle().fill(C.card); Rectangle().fill(c).frame(width: on ? g.size.width * v / 100 : 0) } }.frame(height: 14)
            Text("\(Int(v.rounded()))").frame(width: 26, alignment: .trailing)
            Text("\(n) days").foregroundStyle(C.grey).frame(width: 62, alignment: .trailing)
        }
        .font(.g(14, .medium)).lineLimit(1).minimumScaleFactor(0.8).dynamicTypeSize(...DynamicTypeSize.large)
    }
}
