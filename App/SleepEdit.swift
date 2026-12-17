import StrandAnalytics
import SwiftUI
import WhoopStore

/// A night or nap whose times are being changed, or sleep that's missing.
struct SleepDraft: Identifiable {
    let old: Night?, nap: Bool
    var start: Date, end: Date
    var id: Int { old?.start ?? 0 }
    init(_ n: Night, nap: Bool) { old = n; self.nap = nap; start = Date(timeIntervalSince1970: Double(n.start)); end = Date(timeIntervalSince1970: Double(n.end)) }
    init(from: Date, to: Date) { old = nil; nap = false; start = from; end = to }
}

extension Night {
    /// Times someone has set by hand.
    var edited: Bool { sessions.contains(where: \.userEdited) }
    /// Added by hand: there's nothing the strap found to go back to.
    var added: Bool { sessions.count == 1 && sessions[0].userEdited && (sessions[0].startTsAdjusted == nil || Night.own.contains(sessions[0].startTs)) }
    private static let key = "sleep.added"
    /// Starts of sleep that was added by hand, so it's still known once its times were changed.
    static var own: [Int] { get { UserDefaults.standard.array(forKey: key) as? [Int] ?? [] } set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: key) } }
    /// Stretches someone said they weren't asleep in. Taking a night back to the strap's times leaves them out.
    static var never: [String] { get { UserDefaults.standard.stringArray(forKey: "sleep.never") ?? [] } set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "sleep.never") } }
}

@MainActor extension DayStore {
    /// How far back the scores are worked out again after a change.
    static let editable = 20
    /// Only sleep the strap recorded itself. Nights from an import keep the numbers they came with.
    func canEdit(_ n: Night, _ d: Day) -> Bool { d.offset < Self.editable && !n.sessions.isEmpty && n.sessions.allSatisfy { $0.deviceId?.hasSuffix("-noop") ?? true } }

    func change(_ n: Night, start: Date, end: Date) async {
        let a = Int(start.timeIntervalSince1970), b = Int(end.timeIntervalSince1970), all = n.sessions.sorted { $0.effectiveStartTs < $1.effectiveStartTs }
        // A night can be in several pieces. The first takes the new start, the last the new end, and one that's outside goes.
        var keep = all.filter { $0.effectiveStartTs < b && $0.endTs > a }
        if keep.isEmpty, let l = all.max(by: { $0.endTs - $0.effectiveStartTs < $1.endTs - $1.effectiveStartTs }) { keep = [l] }
        for s in all where !keep.contains(where: { $0.startTs == s.startTs }) { await model.repo.deleteSleepSession(detectedStartTs: s.startTs, endTs: s.endTs) }
        for (i, s) in keep.enumerated() {
            let from = i == 0 ? a : s.effectiveStartTs, to = i == keep.count - 1 ? b : s.endTs
            if from != s.effectiveStartTs || to != s.endTs { await model.repo.editSleepTimes(detectedStartTs: s.startTs, oldEndTs: s.endTs, storedStagesJSON: s.stagesJSON, newStartTs: from, newEndTs: to) }
        }
        settle()
    }
    func addSleep(start: Date, end: Date) async { Night.own.append(Int(start.timeIntervalSince1970)); await model.repo.addManualNap(startTs: Int(start.timeIntervalSince1970), endTs: Int(end.timeIntervalSince1970)); settle() }
    /// Sleep that wasn't: it's gone and won't be found again.
    func removeSleep(_ n: Night) async {
        for s in n.sessions {
            if !n.added {
                // The engine marks the stretch itself, but not for a piece whose times were changed: the strap's own version would be found again.
                let from = s.userEdited ? min(s.startTs, s.effectiveStartTs) : s.startTs, to = s.userEdited ? max(s.endTs, s.startTs + 600) : s.endTs
                if s.userEdited { let u = UserDefaults.standard, k = Repository.dismissedSleepDefaultsKey; u.set(DismissedSleepSpans.adding(startTs: from, endTs: to, to: u.stringArray(forKey: k) ?? []), forKey: k) }
                Night.never.append(DismissedSleepSpans.token(startTs: from, endTs: to))
            }
            await model.repo.deleteSleepSession(detectedStartTs: s.startTs, endTs: s.endTs)
        }
        settle()
    }
    /// Back to what the strap found.
    func resetSleep(_ n: Night) async {
        for s in n.sessions where s.userEdited { await model.repo.deleteSleepSession(detectedStartTs: s.startTs, endTs: s.endTs) }
        // Pieces that were cut off may come back too.
        for w in model.repo.dismissedSleepManagementWindows() where w.start < n.end + 7200 && w.end > n.start - 7200 && !Night.never.contains(DismissedSleepSpans.token(startTs: w.start, endTs: w.end)) {
            await model.repo.allowSleepReDetection(startTs: w.start, endTs: w.end)
        }
        settle()
    }
    private func settle() {
        rescoring = true
        Task {
            await model.intelligence.analyzeRecent()
            while model.intelligence.computing { try? await Task.sleep(for: .milliseconds(300)) }
            await model.repo.refresh(); rescoring = false
        }
    }
    /// Other sleep the new times would run into.
    func clash(_ d: SleepDraft) -> Bool {
        let a = Int(d.start.timeIntervalSince1970), b = Int(d.end.timeIntervalSince1970)
        return days.prefix(Self.editable + 3).flatMap { [$0.night].compactMap { $0 } + $0.naps }.contains { $0.start != d.old?.start && $0.start < b && $0.end > a }
    }
}

struct SleepSheet: View {
    @State var d: SleepDraft
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var line: [HeartPoint] = []
    @State private var busy = false
    @State private var covered: Double?                  // how much of the stretch has a heart rate

    private var minutes: Double { d.end.timeIntervalSince(d.start) / 60 }
    private var same: Bool { d.old.map { Int(d.start.timeIntervalSince1970) == $0.start && Int(d.end.timeIntervalSince1970) == $0.end } ?? false }
    private var problem: String? {
        if minutes < 10 { return "It has to end at least 10 minutes after it starts." }
        if minutes > 16 * 60 { return "That’s more than 16 hours." }
        if d.end > Date() { return "The end is still ahead." }
        if store.clash(d) { return "That runs into other sleep already there." }
        return d.old == nil && covered.map { $0 < 0.5 } ?? false ? "Your strap recorded too little then to find sleep in it." : nil
    }
    private var ready: Bool { problem == nil && !same && !busy && (d.old != nil || covered != nil) }
    var body: some View {
        Text(d.old == nil ? "Add sleep" : d.nap ? "Change this nap" : "Change this night").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
        Text("Noop+ reads the stages again from what your strap recorded, and works out your scores anew.").font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        // Asleep, the heart beats slower, so the right edges are easy to see.
        LitStretch(line: line, from: d.start, to: max(d.end, d.start.addingTimeInterval(60)), around: 5400, tint: C.blue).frame(height: 96).padding(.top, 16)
        HStack { Text("Your heart rate"); Spacer(); Text(problem == nil ? "\(Fmt.hours(minutes)) in bed" : "").monospacedDigit().contentTransition(.numericText()) }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 8).padding(.bottom, 6)
        Row(title: "Asleep from", first: true) { DatePicker("", selection: $d.start, in: ...Date()).labelsHidden().tint(C.blue) }
        Row(title: "Awake at") { DatePicker("", selection: $d.end, in: ...Date()).labelsHidden().tint(C.blue) }
        Text(problem ?? " ").font(.g(15)).foregroundStyle(C.amber).fixedSize(horizontal: false, vertical: true).frame(minHeight: 22)
        Button(busy ? "Saving" : "Save") { go { if let o = d.old { await store.change(o, start: d.start, end: d.end) } else { await store.addSleep(start: d.start, end: d.end) } } }
            .buttonStyle(Big()).disabled(!ready).opacity(ready || busy ? 1 : 0.4).padding(.top, 8)
        if let o = d.old {
            // Sitting still in the dark looks like sleep to a strap, so any sleep it found can be said not to be one.
            if o.added { quiet("Remove it") { await store.removeSleep(o) } } else {
                if o.edited { quiet("Use the strap’s times again") { await store.resetSleep(o) } }
                quiet("I wasn’t asleep") { await store.removeSleep(o) }
            }
        }
        Color.clear.frame(height: 0).task(id: [d.start, d.end]) {
            guard d.end > d.start else { return }
            let a = Int(d.start.timeIntervalSince1970) - 5400, b = Int(d.end.timeIntervalSince1970) + 5400
            let q = await model.repo.hrBuckets(from: a, to: b, bucketSeconds: max(60, (b - a) / 140)), wide = Double(max(60, (b - a) / 140))
            covered = Double(q.filter { $0.ts >= a + 5400 && $0.ts < b - 5400 }.count) * wide / Double(b - a - 10_800)
            line = q.indices.map { i in let n = q[max(0, i - 1)...min(q.count - 1, i + 1)]; return HeartPoint(ts: q[i].ts, bpm: n.map(\.bpm).reduce(0, +) / Double(n.count)) }
        }
    }
    private func go(_ job: @escaping () async -> Void) { Haptic.tick(); busy = true; Task { await job(); UINotificationFeedbackGenerator().notificationOccurred(.success); dismiss() } }
    private func quiet(_ t: String, _ job: @escaping () async -> Void) -> some View {
        Button(t) { go(job) }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press()).disabled(busy)
    }
}

/// Heart rate with the chosen stretch lit. What's around it stays in the dark.
struct LitStretch: View {
    let line: [HeartPoint], from: Date, to: Date, around: Double, tint: Color
    var body: some View {
        let lo = (line.map(\.bpm).min() ?? 45) - 4, hi = max(lo + 30, (line.map(\.bpm).max() ?? 90) + 4)
        Canvas { c, s in
            let a = from.timeIntervalSince1970 - around, b = to.timeIntervalSince1970 + around
            let x = { (t: Double) in CGFloat((t - a) / (b - a)) * s.width }
            let sel = CGRect(x: x(a + around), y: 0, width: x(b - around) - x(a + around), height: s.height)
            c.fill(Path(roundedRect: sel, cornerRadius: 10), with: .color(Color(hex: 0x1E232B)))
            var l = Path(); l.addLines(line.map { CGPoint(x: x(Double($0.ts)), y: s.height - 8 - CGFloat(($0.bpm - lo) / (hi - lo)) * (s.height - 16)) })
            let st = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
            c.stroke(l, with: .color(C.faint), style: st)
            var lit = c; lit.clip(to: Path(sel)); lit.stroke(l, with: .color(tint), style: st)
        }
        .overlay { if line.isEmpty { Text("No heart rate recorded then").font(.g(15)).foregroundStyle(C.grey) } }.accessibilityHidden(true)
    }
}
