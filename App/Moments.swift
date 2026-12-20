import StrandAnalytics
import SwiftUI

/// Marks on the day. The engine keeps the times, this keeps what they were about.
@MainActor final class Moments: ObservableObject {
    static let shared = Moments()
    @Published private var notes = UserDefaults.standard.dictionary(forKey: "moments.notes") as? [String: String] ?? [:]
    private func key(_ d: Date) -> String { String(Int(d.timeIntervalSince1970)) }
    func note(_ d: Date) -> String { notes[key(d)] ?? "" }
    func note(_ d: Date, _ t: String) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[key(d)] = t.isEmpty ? nil : t; UserDefaults.standard.set(notes, forKey: "moments.notes")
    }
    func save(_ all: [Date], _ m: AppModel) { m.moments = all.sorted(); UserDefaults.standard.set(m.moments.map(\.timeIntervalSince1970), forKey: "moments") }
    func move(_ d: Date, to n: Date, _ m: AppModel) { let t = note(d); note(d, ""); save(m.moments.filter { $0 != d } + [n], m); note(n, t) }
    func delete(_ d: Date, _ m: AppModel) { note(d, ""); save(m.moments.filter { $0 != d }, m) }
}

struct Marked: Identifiable { let at: Date; var id: Double { at.timeIntervalSince1970 } }

/// One mark: what it was, when it was, and what your heart did around it.
struct MomentSheet: View {
    let mark: Marked
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var at = Date()
    @State private var around: (before: Int, after: Int)?
    @FocusState private var focus: Bool

    var body: some View {
        Text("Moment").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
        Text(around.map { "Your heart rate was \($0.before) before and \($0.after) after." } ?? "What happened?").font(.g(15)).monospacedDigit().foregroundStyle(C.sub).padding(.top, 4)
        TextField("Coffee, argument, cold shower", text: $text).font(.g(17)).focused($focus).submitLabel(.done).onSubmit(save)
            .padding(.horizontal, 18).frame(height: 56).background(Color(hex: 0x0B0D11), in: RoundedRectangle(cornerRadius: 18)).padding(.top, 14)
        Row(title: "When", first: true) { DatePicker("", selection: $at, in: ...Date()).labelsHidden().tint(C.blue) }.padding(.top, 6)
        Button("Save", action: save).buttonStyle(Big()).padding(.top, 14)
        Button("Delete") { Haptic.tick(); Moments.shared.delete(mark.at, model); dismiss() }.font(.g(17, .medium)).foregroundStyle(C.runDownText).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
            .onAppear { text = Moments.shared.note(mark.at); at = mark.at; focus = text.isEmpty }
            .task {
                let t = Int(mark.at.timeIntervalSince1970), h = await model.repo.hrSamples(from: t - 600, to: t + 900, limit: 4000)
                func mean(_ x: [Int]) -> Int? { x.count < 5 ? nil : x.reduce(0, +) / x.count }
                if let a = mean(h.filter { $0.ts < t }.map(\.bpm)), let b = mean(h.filter { $0.ts >= t }.map(\.bpm)) { around = (a, b) }
            }
    }
    private func save() {
        if abs(at.timeIntervalSince(mark.at)) >= 60 { Moments.shared.move(mark.at, to: at, model); Moments.shared.note(at, text) } else { Moments.shared.note(mark.at, text) }
        Haptic.tick(); dismiss()
    }
}

struct MomentsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var notes = Moments.shared
    @ObservedObject private var spells = SpellStore.shared
    @State private var open: Marked?
    @State private var lasting: Lasting?
    /// A moment, or a stretch of a lasting thing (in the month it started).
    private enum Item: Hashable { case moment(Date), stretch(String, Spell); var at: Date { switch self { case .moment(let d): d; case .stretch(_, let s): Date(timeIntervalSince1970: s.start) } } }
    var body: some View {
        let _ = spells.version
        let items = model.moments.map(Item.moment) + spells.stretches().flatMap { n, s in s.map { Item.stretch(n, $0) } }
        let months = Dictionary(grouping: items) { Fmt.string($0.at, "yyyy-MM") }.sorted { $0.key > $1.key }
        Page { BackHeader("Back") } content: {
            PageTitle("Everything you logged", "And the moments you marked. Tap one to name it or change its time.").padding(.bottom, 14)
            Button("Mark this moment") { Haptic.tick(); model.markMoment(); open = model.moments.last.map(Marked.init) }.buttonStyle(Big())
            Toggle2("Double tap your strap", "Marks a moment without your phone", on: model.behavior.doubleTapAction == .markMoment) { model.behavior.doubleTapAction = $0 ? .markMoment : .none; model.objectWillChange.send() }.padding(.top, 14)
            LazyVStack(spacing: 0) {
                ForEach(months, id: \.key) { m in
                    Section2(Fmt.string(m.value[0].at, "MMMM yyyy"))
                    ForEach(Array(m.value.sorted { $0.at > $1.at }.enumerated()), id: \.element) { i, x in
                        switch x {
                        case .moment(let d): MomentRow(at: d, day: true, first: i == 0) { open = Marked(at: d) }
                        case .stretch(let n, let s): Row(n, Lasting(name: n, s: s).span, first: i == 0) { lasting = Lasting(name: n, s: s) }
                        }
                    }
                }
            }
        }
        .sheet(item: $open) { m in Sheet { MomentSheet(mark: m) } }
        .sheet(item: $lasting) { l in Sheet { LastingSheet(l: l) } }
    }
}

/// One stretch of a lasting thing, from "All entries".
struct Lasting: Identifiable {
    let name: String, s: Spell
    var id: String { "\(name) \(s.start)" }
    var span: String {
        let f = { (t: Double) in Fmt.string(Date(timeIntervalSince1970: t), "EEE d MMM, HH:mm") }
        return s.end.map { "\(f(s.start)) to \(f($0))" } ?? "Since \(f(s.start))"
    }
}

/// A stretch logged by mistake goes from here; one that's on ends with it.
struct LastingSheet: View {
    let l: Lasting
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Text(l.name).font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
        Text(l.span).font(.g(15)).monospacedDigit().foregroundStyle(C.sub).padding(.top, 4)
        Button("Delete") { Haptic.tick(); SpellStore.shared.remove(named: l.name, l.s); dismiss() }.font(.g(17, .medium)).foregroundStyle(C.runDownText).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press()).padding(.top, 14)
    }
}

struct MomentRow: View {
    let at: Date
    var day = false, first = false
    let open: () -> Void
    @ObservedObject private var notes = Moments.shared
    var body: some View {
        let t = notes.note(at)
        Row(t.isEmpty ? "Moment" : t, Fmt.string(at, day ? "EEE d MMM, HH:mm" : "HH:mm"), glyph: day ? nil : (t.isEmpty ? .mark : .logged(t), C.sub), first: first, action: open)
    }
}

/// A line with a switch.
struct Toggle2: View {
    let t: String, sub: String, on: Bool, first: Bool, set: (Bool) -> Void
    init(_ t: String, _ sub: String = "", on: Bool, first: Bool = false, set: @escaping (Bool) -> Void) { self.t = t; self.sub = sub; self.on = on; self.first = first; self.set = set }
    var body: some View {
        Row(title: t, sub: sub, first: first) { Toggle("", isOn: Binding(get: { on }, set: { Haptic.tick(); set($0) })).labelsHidden().tint(C.ok).accessibilityLabel(t) }
    }
}
