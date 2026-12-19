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

/// Puts views next to each other and starts a new line when one is full. None is wider than a line: a long name is cut short.
struct Wrap: Layout {
    var spacing: CGFloat
    private func lay(_ w: CGFloat, _ s: Subviews) -> ([CGPoint], CGSize) {
        var p: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0
        for v in s {
            let z = v.sizeThatFits(.init(width: w, height: nil))
            if x > 0, x + z.width > w { x = 0; y += h + spacing; h = 0 }
            p.append(.init(x: x, y: y)); x += z.width + spacing; h = max(h, z.height)
        }
        return (p, CGSize(width: w, height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { lay(proposal.width ?? 340, subviews).1 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, lay(b.width, subviews).0) { v.place(at: .init(x: b.minX + p.x, y: b.minY + p.y), proposal: .init(width: b.width, height: nil)) }
    }
}

/// Yes or no answers from earlier versions and from a WHOOP export.
struct JournalView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: DayStore
    private struct Line: Identifiable { let name: String, yes: Int, no: Int; let e: LogEffects.Result?; let with: Double, without: Double; var id: String { name } }
    @State private var lines: [Line]?

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Your daily answers", "Your recovery the morning after, with and without each.").padding(.bottom, 14)
            if let l = lines {
                let known = l.filter { $0.e != nil }, open = l.filter { $0.e == nil }
                ForEach(Array(known.enumerated()), id: \.element.id) { i, x in EffectRow(name: x.name, e: x.e!, with: x.with, without: x.without, first: i == 0) }
                if !open.isEmpty {
                    if !known.isEmpty { Section2("Not enough days yet") }
                    ForEach(Array(open.enumerated()), id: \.element.id) { i, x in Row(x.name, "Needs five days with it and five without", value: "\(x.yes) and \(x.no)", first: i == 0) }
                }
                if l.isEmpty { Text("No answers yet.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) }
                if !known.isEmpty {
                    Text("A difference shows once it’s bigger than everyday ups and downs and unlikely to be chance, with all answers tested together. Mornings after a similar kind of day are compared where there are enough.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                }
            }
        }
        .task(id: store.version) {
            guard store.loaded else { return }
            let all = await model.repo.journalEntries(), ill = store.illDays
            let rec = Dictionary(store.days.compactMap { d in d.recovery.map { (d.key, Double($0)) } }, uniquingKeysWith: { a, _ in a })
            var before: [String: Double] = [:], weekend: [String: Bool] = [:]
            for d in store.days.prefix(400) {
                if let p = store.day(d.offset + 1), let s = p.strain { before[d.key] = s }
                let w = Calendar.current.component(.weekday, from: d.date); weekend[d.key] = w == 1 || w == 7
            }
            let groups = LogEffects.groups(previousStrain: before, weekend: weekend)
            let sets = Dictionary(grouping: all, by: \.question).map { q, e in
                (q, Set(e.filter(\.answeredYes).map(\.day)).filter { rec[$0] != nil && !ill.contains($0) }, Set(e.filter { !$0.answeredYes }.map(\.day)).filter { rec[$0] != nil && !ill.contains($0) })
            }
            let enough = sets.filter { min($0.1.count, $0.2.count) >= LogEffects.minDays }
            let results = LogEffects.run(enough.map { .init(tag: $0.0, outcome: "Recovery", with: $0.1, without: $0.2, values: rec, group: groups) })
            let mean = { (s: Set<String>) in s.compactMap { rec[$0] }.reduce(0, +) / Double(max(1, s.count)) }
            lines = sets.map { q, yes, no in
                Line(name: Habit.label(q), yes: yes.count, no: no.count, e: results.first { $0.tag == q }, with: mean(yes), without: mean(no))
            }
            .filter { $0.yes > 0 }
            .sorted { a, b in
                if (a.e?.shown ?? false) != (b.e?.shown ?? false) { return a.e?.shown ?? false }
                let x = abs(a.e?.delta ?? 0), y = abs(b.e?.delta ?? 0); return x == y ? a.name < b.name : x > y
            }
        }
    }
}

/// Recovery after it and without it, as two rows of dots on the same scale.
private struct EffectRow: View {
    let name: String, e: LogEffects.Result, with: Double, without: Double, first: Bool
    var body: some View {
        let d = Int(e.delta.rounded())
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.g(17, .medium)); Spacer()
                Text(!e.shown ? "No clear effect yet" : "\(abs(d)) \(d < 0 ? "lower" : "higher")").font(.g(17, .medium))
                    .foregroundStyle(!e.shown ? C.grey : d < 0 ? C.runDownText : .white)
            }
            bar("With", with, e.nWith, e.shown && d < 0 ? .red : .white, 0)
            bar("Without", without, e.nWithout, .slate, 1)
        }
        .monospacedDigit().padding(.vertical, 16).overlay(alignment: .top) { if !first { Rectangle().fill(C.line).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }
    private func bar(_ t: String, _ v: Double, _ n: Int, _ c: RGB, _ i: Int) -> some View {
        HStack(spacing: 10) {
            Text(t).foregroundStyle(C.grey).frame(width: 58, alignment: .leading)
            DotBar(from: 0, to: v / 100, col: c, order: i)
            Text("\(Int(v.rounded()))").frame(width: 26, alignment: .trailing)
            Text("\(n) days").foregroundStyle(C.grey).frame(width: 62, alignment: .trailing)
        }
        .font(.g(14, .medium)).lineLimit(1).minimumScaleFactor(0.8).dynamicTypeSize(...DynamicTypeSize.large)
    }
}
