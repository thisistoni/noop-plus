import StrandAnalytics
import SwiftUI
import WhoopStore

/// The lasting things: started with one tap on the Log chips, ended with another (`Spells`). Ill and night shift
/// change how a day is worked out; one's own ("On holiday") are kept by name and only marked.
@MainActor final class SpellStore: ObservableObject {
    static let shared = SpellStore()
    @Published private(set) var ill: Spell? = Spells.current(.ill)
    @Published private(set) var shift: Spell? = Spells.current(.shift)
    /// One's own that are on now, by name in small letters.
    @Published private(set) var own: [String: Spell] = SpellStore.openOwn()
    /// Goes up with every change, for what reads the stretches (the log's cards).
    @Published private(set) var version = 0
    /// Called after a change to Ill or night shift, with the day it reaches back to: the store rebuilds, and ill nights leave the normal.
    var changed: ((Spells.Kind, Date) -> Void)?

    private static func openOwn() -> [String: Spell] { Spells.loadOwn().compactMapValues { $0.last(where: \.open) } }
    func current(_ k: Spells.Kind) -> Spell? { k == .ill ? ill : shift }
    func current(named n: String) -> Spell? {
        if let k = Spells.kind(n) { return current(k) }
        return own[n.lowercased()]
    }
    /// Starts a spell by name ("ill", "shift", or a name on the list) unless one is already on. For testing.
    func start(named n: String, at d: Date = Date()) {
        let name = Spells.Kind(rawValue: n).map { $0 == .ill ? "Ill" : "Night shift" } ?? Tags.shared.tag(n)
        if current(named: name) == nil { toggle(named: name, at: d) }
    }
    func toggle(_ k: Spells.Kind, at now: Date = Date()) { toggle(named: k == .ill ? "Ill" : "Night shift", at: now) }
    /// Starts it now, or ends the one that's going.
    func toggle(named n: String, at now: Date = Date()) {
        let from = Spells.toggle(named: n, at: now)
        reload()
        if let k = Spells.kind(n) { changed?(k, from) }
    }
    /// Ends it, if it's on: for a lasting one that became a usual one.
    func end(named n: String) { if current(named: n) != nil { toggle(named: n) } }
    /// An earlier day: takes it out of the stretches, or puts it in (`Spells.cut`, `Spells.add`).
    func flip(named n: String, day: Date) {
        let all = Spells.load(named: n), d = Calendar.current.startOfDay(for: day)
        save(all, Spells.days(all).contains(Repository.localDayKey(d)) ? Spells.cut(all, day: d) : Spells.add(all, day: d), named: n, from: d)
    }
    /// Takes one stretch away; one that's on ends with it.
    func remove(named n: String, _ s: Spell) { let all = Spells.load(named: n); save(all, all.filter { $0 != s }, named: n, from: Date(timeIntervalSince1970: s.start)) }
    private func save(_ old: [Spell], _ new: [Spell], named n: String, from: Date) {
        guard new != old else { return }
        Spells.save(new, named: n); reload()
        if let k = Spells.kind(n) { changed?(k, from) }
    }
    private func reload() { ill = Spells.current(.ill); shift = Spells.current(.shift); own = Self.openOwn(); version += 1 }

    /// The stretches of each lasting thing on the list or taken off, by its name on the list. Ill left out with `ill: false`.
    func stretches(ill: Bool = true) -> [(name: String, spells: [Spell])] {
        Tags.shared.order.filter { Tags.shared.isLasting($0) && (ill || Spells.kind($0) != .ill) }
            .map { ($0, Spells.load(named: $0)) }.filter { !$0.1.isEmpty }
    }
    /// The lasting things that covered a day (`yyyy-MM-dd`), in the list's order.
    func on(_ key: String) -> [String] { stretches().filter { Spells.days($0.spells).contains(key) }.map(\.name) }
}

@MainActor extension DayStore {
    var illDays: Set<String> { Spells.illDays() }
    func isIll(_ d: Day) -> Bool { d.offset == 0 ? SpellStore.shared.ill != nil : illDays.contains(d.key) }

    /// The strain that suits a day (`StrainTarget`): from the last four weeks of strain before it and its recovery.
    /// Nothing without recovery, and nothing while ill: the training advice pauses.
    func target(_ d: Day?) -> StrainTarget.Target? {
        guard let d, let r = d.recovery, !isIll(d) else { return nil }
        if let m = targetMemo[d.key], m.version == version { return m.t }
        let ill = illDays
        let recent = days.dropFirst(d.offset + 1).prefix(StrainTarget.windowDays).filter { !ill.contains($0.key) }.compactMap(\.strain)
        let ratio = d.offset == 0 ? load?.ratio : nil
        let t = StrainTarget.make(recovery: r, recent: recent, ratio: ratio)
        targetMemo[d.key] = (version, t)
        return t
    }

    /// While working nights: when the sleep after the shift usually ends (`Spells.shiftWake`).
    var shiftWake: Int? {
        guard SpellStore.shared.shift != nil else { return nil }
        let ends = days.prefix(30).flatMap { d in ([d.night].compactMap { $0 } + d.naps).map(\.end) }
        return Spells.shiftWake(sleepEnds: ends, spells: Spells.load(.shift))
    }
}

/// The lasting ones after the things to log. On Today one tap starts it and another ends it; on an earlier day they're
/// lit when they were on that day, and a tap takes the day out of it or puts it in, so a wrong one can be put right.
struct SpellChips: View {
    var day: Day?                           // an earlier day; nil for today
    @ObservedObject private var spells = SpellStore.shared
    @ObservedObject private var tags = Tags.shared
    var body: some View {
        if let day {
            let on = spells.on(day.key)
            // One taken off the list stays here on the days it was on, so they can be taken out.
            ForEach(tags.lasting + tags.off.filter { tags.isLasting($0) && on.contains($0) }, id: \.self) { name in
                let lit = on.contains(name)
                Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { spells.flip(named: name, day: day.date) } } label: {
                    Text(name).font(.g(15, .medium)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 16).frame(minWidth: 44).frame(height: 44)
                        .background(lit ? .white : C.card, in: Capsule()).foregroundStyle(lit ? .black : .white).contentTransition(.opacity)
                }
                .buttonStyle(Press())
                .accessibilityLabel(lit ? "\(name), on this day" : name).accessibilityHint(lit ? "Takes this day out of it" : "Puts this day in it")
            }
        } else {
            // One that's on stays here, also when it was taken off the list, so it can be ended.
            ForEach(tags.lasting + tags.off.filter { tags.isLasting($0) && spells.current(named: $0) != nil }, id: \.self) { name in
                let s = spells.current(named: name)
                Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { spells.toggle(named: name) } } label: {
                    Text(s.map { "\(name) since \(since($0.start))" } ?? name).font(.g(15, .medium)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 16).frame(minWidth: 44).frame(height: 44)
                        .background(s != nil ? .white : C.card, in: Capsule()).foregroundStyle(s != nil ? .black : .white).contentTransition(.opacity)
                }
                .buttonStyle(Press())
                .contextMenu { if s == nil { Button("Take \(name) off the list", systemImage: "trash", role: .destructive) { Haptic.tick(); withAnimation(.snappy) { tags.remove(name) } } } }
                .accessibilityLabel(s == nil ? name : "\(name), since \(since(s!.start))").accessibilityHint(s == nil ? "Starts it now" : "Ends it now")
            }
        }
    }
    private func since(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        return Calendar.current.isDateInToday(d) ? Fmt.string(d, "HH:mm") : Fmt.string(d, "EEE")
    }
}
