import StrandAnalytics
import SwiftUI
import WhoopStore

/// The things worth noting about a day. Stored with the same questions as Noop, so old answers still count.
enum Habit: String, CaseIterable, Identifiable {
    case alcohol, coffee, late, stress, sauna, ill
    var id: String { rawValue }
    var name: String {
        switch self { case .alcohol: "Alcohol"; case .coffee: "Late coffee"; case .late: "Ate late"; case .stress: "Stressful day"; case .sauna: "Sauna"; case .ill: "Feeling ill" }
    }
    var question: String {
        switch self {
        case .alcohol: "Did you drink any alcohol?"
        case .coffee: "Did you have caffeine late in the day?"
        case .late: "Did you eat close to bedtime?"
        case .stress: "Did you feel stressed?"
        case .sauna: "Did you use a sauna?"
        case .ill: "Did you feel sick or ill?"
        }
    }
    /// "Have any alcoholic drinks?" from a WHOOP export reads "Have any alcoholic drinks".
    static func label(_ q: String) -> String {
        if let h = allCases.first(where: { $0.question == q }) { return h.name }
        var t = q.trimmingCharacters(in: CharacterSet(charactersIn: "? "))
        for p in ["Did you ", "Were you ", "Was your ", "Do you "] where t.hasPrefix(p) { t.removeFirst(p.count) }
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

/// "Anything different yesterday?" A tap answers the whole list: what isn't picked counts as no.
struct JournalChips: View {
    let d: Day
    let open: () -> Void
    @EnvironmentObject private var model: AppModel
    @State private var on: Set<Habit> = []
    @State private var answered = false

    var body: some View {
        Section2("Anything different yesterday?")
        Text(answered ? "Saved. What you didn’t pick counts as no." : "Over time you’ll see what it does to your recovery.").font(.g(15)).foregroundStyle(C.grey)
        Wrap(spacing: 8) {
            ForEach(Habit.allCases) { h in chip(h.name, on.contains(h)) { if on.contains(h) { on.remove(h) } else { on.insert(h) }; save() } }
            chip("Nothing", answered && on.isEmpty) { on = []; save() }
        }
        .padding(.top, 12)
        Row("What it does to you", "Recovery with and without each of these", action: open).padding(.top, 16)
            .task(id: d.key) {
                let a = await model.repo.nativeJournalAnswers(day: d.key)
                on = Set(Habit.allCases.filter { a[$0.question] == true }); answered = Habit.allCases.contains { a[$0.question] != nil }
            }
    }
    private func chip(_ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { go() } } label: {
            Text(t).font(.g(15, .medium)).padding(.horizontal, 16).frame(height: 44).background(on ? .white : C.card, in: Capsule()).foregroundStyle(on ? .black : .white)
        }
        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Filed under the morning after, which is the recovery it can change.
    private func save() {
        answered = true
        let now = on, key = d.key
        Task { for h in Habit.allCases { await model.repo.saveJournalAnswer(day: key, question: h.question, answeredYes: now.contains(h)) } }
    }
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
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    private struct Line: Identifiable { let name: String, yes: Int, no: Int; let e: BehaviorEffect?; var id: String { name } }
    @State private var lines: [Line]?

    var body: some View {
        Page { BackHeader("Today") } content: {
            PageTitle("What it does to you", "Your average recovery the morning after, with and without it.").padding(.bottom, 14)
            if let l = lines {
                let known = l.filter { $0.e != nil }, open = l.filter { $0.e == nil }
                ForEach(Array(known.enumerated()), id: \.element.id) { i, x in EffectRow(name: x.name, e: x.e!, first: i == 0) }
                if !open.isEmpty {
                    if !known.isEmpty { Section2("Not enough days yet") }
                    ForEach(Array(open.enumerated()), id: \.element.id) { i, x in Row(x.name, "Needs five days with it and five without", value: "\(x.yes) and \(x.no)", first: i == 0) }
                }
                if l.isEmpty { Text("Nothing noted yet. Answer the question at the bottom of Today, and it builds up here.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) }
            }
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
                Text(!e.significant ? "No clear difference" : d == 0 ? "Same" : "\(abs(d)) \(d < 0 ? "lower" : "higher")").font(.g(17, .medium))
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
