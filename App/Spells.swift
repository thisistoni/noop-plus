import StrandAnalytics
import SwiftUI
import WhoopStore

/// Ill and night shift: started with one tap on the Log chips, ended with another (`Spells`).
@MainActor final class SpellStore: ObservableObject {
    static let shared = SpellStore()
    @Published private(set) var ill: Spell? = Spells.current(.ill)
    @Published private(set) var shift: Spell? = Spells.current(.shift)
    /// Called after a change, with the day it reaches back to: the store rebuilds, and ill nights leave the normal.
    var changed: ((Spells.Kind, Date) -> Void)?

    func current(_ k: Spells.Kind) -> Spell? { k == .ill ? ill : shift }
    /// Starts it now, or ends the one that's going.
    /// Starts a spell by name ("ill", "shift") unless one is already on. For testing.
    func start(named n: String) { if let k = Spells.Kind(rawValue: n), Spells.current(k) == nil { toggle(k) } }
    func toggle(_ k: Spells.Kind, at now: Date = Date()) {
        var all = Spells.load(k), from = now
        if let i = all.lastIndex(where: \.open) { from = Date(timeIntervalSince1970: all[i].start); all[i].end = now.timeIntervalSince1970 }
        else { all.append(Spell(start: now.timeIntervalSince1970)) }
        Spells.save(all, k)
        ill = Spells.current(.ill); shift = Spells.current(.shift)
        changed?(k, from)
    }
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

/// The two chips after the things to log: one tap starts it, another ends it.
struct SpellChips: View {
    @ObservedObject private var spells = SpellStore.shared
    @ObservedObject private var tags = Tags.shared
    var body: some View {
        // One that's on stays here, also when it was taken off the list, so it can be ended.
        ForEach([(Spells.Kind.ill, "Ill"), (.shift, "Night shift")].filter { !tags.noSpells.contains($0.1) || spells.current($0.0) != nil }, id: \.1) { k, name in
            let s = spells.current(k)
            Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { spells.toggle(k) } } label: {
                Text(s.map { "\(name) since \(since($0.start))" } ?? name).font(.g(15, .medium)).lineLimit(1).padding(.horizontal, 16).frame(minWidth: 44).frame(height: 44)
                    .background(s != nil ? .white : C.card, in: Capsule()).foregroundStyle(s != nil ? .black : .white).contentTransition(.opacity)
            }
            .buttonStyle(Press())
            .contextMenu { if s == nil { Button("Take \(name) off the list", systemImage: "trash", role: .destructive) { Haptic.tick(); withAnimation(.snappy) { tags.remove(name) } } } }
            .accessibilityLabel(s == nil ? name : "\(name), since \(since(s!.start))").accessibilityHint(s == nil ? "Starts it now" : "Ends it now")
        }
    }
    private func since(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        return Calendar.current.isDateInToday(d) ? Fmt.string(d, "HH:mm") : Fmt.string(d, "EEE")
    }
}
