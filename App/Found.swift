import StrandAnalytics
import SwiftUI
import WhoopProtocol
import WhoopStore

/// A workout that isn't saved yet: one that was recognised, one added by hand, or a saved one whose time changes.
struct Draft: Identifiable, Equatable {
    enum Kind { case found, new, edit }
    var kind: Kind, start: Date, end: Date, sport: String
    var old: WorkoutRow?
    var sure = true                          // whether the sport is more than a guess
    var id: String { "\(kind)\(old?.startTs ?? 0)" }
    var minutes: Double { end.timeIntervalSince(start) / 60 }
}

@MainActor
extension DayStore {
    private static let dismissedKey = "workouts.autoDetectDismissed"

    /// The newest stretch of the last two days that looks like a workout and isn't saved yet.
    /// Takes at least twelve minutes above 45% of the way from resting to highest, with movement, and eight of them in a heart rate zone.
    /// The engine's own limit is 30 bpm above resting. With a low resting rate that's any busy day, which then looked like a workout of ten hours.
    func findWorkout() async -> Draft? {
        let repo = model.repo, now = Int(Date().timeIntervalSince1970), from = now - 2 * 86_400
        let hr = await repo.hrSamples(from: from, to: now, limit: 200_000)
        guard hr.count > 100 else { return nil }
        let rest = resting(days.first { $0.metric?.restingHr != nil }), top = highest
        var taken = await repo.workoutRows().map { SavedWorkoutSpan(startSec: $0.startTs, endSec: $0.endTs) }
        taken += days.prefix(4).flatMap { [$0.night].compactMap { $0 } + $0.naps }.map { SavedWorkoutSpan(startSec: $0.start, endSec: $0.end) }
        if let w = model.activeWorkout { taken.append(SavedWorkoutSpan(startSec: Int(w.start.timeIntervalSince1970), endSec: now)) }
        let gravity = await repo.gravitySamplesUnion(from: from, to: now)
        let no = UserDefaults.standard.stringArray(forKey: Self.dismissedKey) ?? []
        let limit = Int(max(rest + Double(AutoWorkoutDetector.elevatedMarginBPM), rest + 0.45 * (top - rest)))
        let hit = await Task.detached(priority: .utility) { [taken] () -> DetectedWorkout? in
            let all = AutoWorkoutDetector.detect(hr: hr.map { ($0.ts, $0.bpm) }, restingBpm: limit - AutoWorkoutDetector.elevatedMarginBPM, motion: gravity.isEmpty ? nil : AutoWorkoutDetector.motionPoints(gravity), savedSpans: taken)
            return all.filter { w in
                let inZone = Self.zoneMinutes(hr.filter { $0.ts >= w.startSec && $0.ts <= w.endSec }, rest: rest, top: top).dropFirst().reduce(0, +)
                return w.endSec < now - 600 && inZone >= max(8, 0.4 * Double(w.endSec - w.startSec) / 60) && !no.contains { t in let p = t.split(separator: ":").compactMap { Int($0) }; return p.count == 2 && p[0] < w.endSec && p[1] > w.startSec }
            }.max { $0.startSec < $1.startSec }
        }.value
        guard let w = hit else { return nil }
        var steps: [StepSample] = []
        if let s = await repo.storeHandle() { steps = (try? await s.stepSamples(deviceId: repo.deviceId, from: w.startSec, to: w.endSec, limit: 50_000)) ?? [] }
        let g = WorkoutTypeFeatureExtractor.extract(hr: hr, gravity: gravity, steps: steps, start: w.startSec, end: w.endSec, restingHR: rest, maxHR: top).map(WorkoutTypeClassifier.classify)
        let name: String? = g.flatMap { p in
            guard p.confidence >= 0.4 else { return nil }
            switch p.predictedClass { case .walk: return "Walking"; case .run: return "Running"; case .strength: return "Strength"; case .cycle: return "Cycling"; case .ski: return "Skiing"; default: return nil }
        }
        // What was done last time at this hour is a better guess than none.
        let t = Date(timeIntervalSince1970: Double(w.startSec)), hour = Calendar.current.component(.hour, from: t)
        let usual = workouts.prefix(40).first { abs(Calendar.current.component(.hour, from: $0.start) - hour) <= 1 && WorkoutCatalog.sport(named: $0.row.sport) != nil }?.row.sport
        return Draft(kind: .found, start: t, end: Date(timeIntervalSince1970: Double(w.endSec)), sport: name ?? usual ?? "Other", sure: name != nil)
    }
    /// On unless it was switched off.
    static let detectKey = "workout.detect"
    private var detects: Bool { UserDefaults.standard.object(forKey: Self.detectKey) as? Bool ?? true }
    func lookForWorkout() async { let d = detects ? await findWorkout() : nil; if d != found { withAnimation(.snappy) { found = d } } }
    func notAWorkout(_ d: Draft) {
        var l = UserDefaults.standard.stringArray(forKey: Self.dismissedKey) ?? []
        l.append("\(Int(d.start.timeIntervalSince1970)):\(Int(d.end.timeIntervalSince1970))"); UserDefaults.standard.set(Array(l.suffix(200)), forKey: Self.dismissedKey)
        withAnimation(.snappy) { found = nil }
    }

    /// The draft with strain, heart rate and calories from what the strap recorded in that time.
    func scored(_ d: Draft) async -> WorkoutRow? {
        guard let r = WorkoutSource.buildManualRowFromSpan(start: d.start, end: min(d.end, Date()), sport: d.sport, avgHr: nil, energyKcal: nil, distanceM: d.old?.distanceM) else { return nil }
        let p = model.profile, hr = await model.repo.hrSamples(from: r.startTs, to: r.endTs, limit: 200_000)
        let s = ManualWorkoutRescore.scored(windowSamples: hr, profile: UserProfile(weightKg: p.weightKg, heightCm: p.heightCm, age: Double(p.age), sex: p.sex), hrMax: highest,
                                            restingHR: resting(days.first { $0.key == Repository.localDayKey(d.start) }))
        let o = d.old
        return WorkoutRow(startTs: r.startTs, endTs: r.endTs, sport: r.sport, source: "manual", durationS: r.durationS, energyKcal: s?.kcal ?? o?.energyKcal, avgHr: s?.avgHr ?? o?.avgHr,
                          maxHr: s?.maxHr ?? o?.maxHr, strain: s?.strain ?? o?.strain, distanceM: o?.distanceM, zonesJSON: nil, notes: o?.notes, steps: o?.steps)
    }
    @discardableResult func save(_ d: Draft) async -> Workout? {
        guard let r = await scored(d) else { return nil }
        if let o = d.old, let way = RouteStore.load(startTs: o.startTs, sport: o.sport) { RouteStore.store(way, startTs: r.startTs, sport: r.sport) }
        await model.repo.saveManualWorkout(r, replacing: d.old)
        if d.kind == .found { found = nil }
        await workoutsChanged()
        return Workout(row: r)
    }
}

/// Check a recognised workout, add one, or change its time. The numbers follow along.
struct DraftSheet: View {
    @State var d: Draft
    var done: (Workout) -> Void = { _ in }
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var row: WorkoutRow?
    @State private var line: [HeartPoint] = []
    @State private var picking = false
    @State private var saving = false
    private var ok: Bool { d.minutes >= 1 && d.minutes <= 12 * 60 && d.end <= Date() }
    private var day: String { let w = Workout(row: WorkoutRow(startTs: Int(d.start.timeIntervalSince1970), endTs: 0, sport: "", source: "", durationS: nil, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)); return w.when }

    var body: some View {
        if picking {
            SportPicker(title: "Which sport?") { s in d.sport = s; d.sure = true; withAnimation(.snappy) { picking = false } }
        } else {
            Text(d.kind == .found ? "Was this a workout?" : d.kind == .new ? "Add a workout" : "Change the time").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
            Text(d.kind == .found ? "Your heart rate was up for \(Fmt.span(d.minutes)) \(day.lowercasedDay == day ? "on \(day)" : day.lowercasedDay)." : "Everything is worked out from your strap’s heart rate.")
                .font(.g(15)).foregroundStyle(C.sub).padding(.top, 4)
            let h = HeartLine(resting: store.resting(store.today), highest: store.highest, low: max(40, (line.map(\.bpm).min() ?? 60) - 6), high: max(120, (line.map(\.bpm).max() ?? 140) + 8))
            let a = d.start.timeIntervalSince1970 - 600, b = d.end.timeIntervalSince1970 + 600
            Canvas { c, s in
                // The chosen stretch is lit, what was around it stays in the dark.
                let x = { (t: Double) in CGFloat((t - a) / max(1, b - a)) * s.width }
                let sel = CGRect(x: x(a + 600), y: 0, width: x(b - 600) - x(a + 600), height: s.height)
                c.fill(Path(roundedRect: sel, cornerRadius: 10), with: .color(Color(hex: 0x1E232B)))
                let p = line.map { CGPoint(x: x(Double($0.ts)), y: h.y($0.bpm, s.height - 16) + 8) }
                var dim = c; dim.opacity = 0.3; h.draw(dim, p, s.height, on: C.card)
                var lit = c; lit.clip(to: Path(sel)); h.draw(lit, p, s.height, on: Color(hex: 0x1E232B))
            }
            .frame(height: 96).padding(.top, 16).accessibilityHidden(true)
            .overlay { if line.isEmpty { Text("No heart rate recorded then").font(.g(15)).foregroundStyle(C.grey) } }
            Three([(row?.strain.map { String(Int($0.rounded())) } ?? "–", "Strain"), (row?.avgHr.map(String.init) ?? "–", "Average bpm"), (row?.maxHr.map(String.init) ?? "–", "Highest bpm")]).padding(.top, 14).padding(.bottom, 10)
            if d.kind != .edit { Row("Sport", d.kind == .found && !d.sure ? d.sport == "Other" ? "Tap to pick it" : "A guess, tap to change it" : "", value: d.sport == "Other" ? "" : d.sport) { withAnimation(.snappy) { picking = true } } }
            Row(title: "Start") { DatePicker("", selection: $d.start, in: ...Date()).labelsHidden().tint(C.blue) }
            Row(title: "End") { DatePicker("", selection: $d.end, in: ...Date()).labelsHidden().tint(C.blue) }
            Button(saving ? "Saving" : "Save") {
                saving = true
                Task { if let w = await store.save(d) { UINotificationFeedbackGenerator().notificationOccurred(.success); dismiss(); done(w) }; saving = false }
            }
            .buttonStyle(Big()).disabled(!ok || saving).opacity(ok ? 1 : 0.4).padding(.top, 14)
            if d.kind == .found {
                Button("Not a workout") { Haptic.tick(); store.notAWorkout(d); dismiss() }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
            }
            Color.clear.frame(height: 0)
                .onChange(of: d.start) { o, n in if d.kind == .new, d.end.timeIntervalSince(o) > 0 { d.end = min(Date(), n.addingTimeInterval(d.end.timeIntervalSince(o))) } }
                .task(id: [d.start, d.end]) {
                    guard ok else { row = nil; return }
                    let f = Int(d.start.timeIntervalSince1970) - 600, t = Int(d.end.timeIntervalSince1970) + 600
                    let b = await model.repo.hrBuckets(from: f, to: t, bucketSeconds: max(20, (t - f) / 120))
                    line = b.indices.map { i in let n = b[max(0, i - 2)...min(b.count - 1, i + 2)]; return HeartPoint(ts: b[i].ts, bpm: n.map(\.bpm).reduce(0, +) / Double(n.count)) }
                    row = await store.scored(d)
                }
        }
    }
}
