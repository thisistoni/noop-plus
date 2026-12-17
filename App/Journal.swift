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

/// Yes or no answers from earlier versions and from a WHOOP export.
struct JournalView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    private struct Line: Identifiable { let name: String, yes: Int, no: Int; let e: BehaviorEffect?; var id: String { name } }
    @State private var lines: [Line]?

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Your daily answers", "Your recovery the morning after, with and without each.").padding(.bottom, 14)
            if let l = lines {
                let known = l.filter { $0.e != nil }, open = l.filter { $0.e == nil }
                ForEach(Array(known.enumerated()), id: \.element.id) { i, x in EffectRow(name: x.name, e: x.e!, first: i == 0) }
                if !open.isEmpty {
                    if !known.isEmpty { Section2("Not enough days yet") }
                    ForEach(Array(open.enumerated()), id: \.element.id) { i, x in Row(x.name, "Needs five days with it and five without", value: "\(x.yes) and \(x.no)", first: i == 0) }
                }
                if l.isEmpty { Text("No answers yet.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) }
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
