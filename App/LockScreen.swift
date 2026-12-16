import ActivityKit
import Combine
import Foundation

/// Keeps the running workout on the lock screen and in the Dynamic Island.
@MainActor final class LockScreen {
    static let shared = LockScreen()
    private var bag = Set<AnyCancellable>(), activity: Activity<WorkoutAttributes>?, shown: WorkoutAttributes.ContentState?, last = Date.distantPast
    private var model: AppModel!, store: DayStore!
    private var chain: Task<Void, Never>?

    func attach(_ m: AppModel, _ s: DayStore) {
        model = m; store = s
        PauseWorkout.act = { [weak self] in self?.model.toggleWorkoutPause(); self?.update(now: true) }
        activity = Activity<WorkoutAttributes>.activities.first
        // Every second for the whole workout, also when its page is closed, the phone is locked, or iOS restarted the app in between.
        m.$activeWorkout.map { $0 != nil }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] on in
            guard let self, on != streaming else { return }
            streaming = on; on ? model.startRealtimeHR() : model.stopRealtimeHR()
        }.store(in: &bag)
        m.$activeWorkout.map { $0.map { "\($0.start)\($0.sport)\($0.isPaused)" } }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update(now: true) }.store(in: &bag)
        m.live.$heartRate.throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in self?.feel() }.store(in: &bag)
        m.live.$heartRate.throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in self?.update(now: false) }.store(in: &bag)
    }
    private var streaming = false
    private var zone = -1, next = -1, held = 0, buzzed = Date.distantPast
    /// Buzzes once in a harder zone and twice in an easier one. Only after a few seconds in it, so it's quiet at the border between two.
    private func feel() {
        guard UserDefaults.standard.bool(forKey: "workout.zoneBuzz"), let w = model.activeWorkout, !w.isPaused, let b = model.bpm else { zone = -1; next = -1; return }
        let z = max(1, HeartLine(resting: store.resting(store.today), highest: store.highest, low: 60, high: store.highest).zone(Double(b)))
        if z == next { held += 1 } else { next = z; held = 1 }
        guard z != zone, held >= 3, zone == -1 || Date().timeIntervalSince(buzzed) > 20 else { return }
        if zone != -1 { buzzed = Date(); model.buzz(loops: 1); if z < zone { Task { try? await Task.sleep(for: .milliseconds(900)); self.model.buzz(loops: 1) } } }
        zone = z
    }
    /// Local updates are free, but the lock screen looks calmer with one every few seconds.
    private func update(now: Bool) {
        guard let w = model.activeWorkout else {
            guard activity != nil || !Activity<WorkoutAttributes>.activities.isEmpty else { return }
            activity = nil; shown = nil
            then { for a in Activity<WorkoutAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        var s = WorkoutAttributes.ContentState(); let h = HeartLine(resting: store.resting(store.today), highest: store.highest, low: 60, high: store.highest)
        s.bpm = model.bpm; s.zone = model.bpm.map { h.zone(Double($0)) } ?? 0; s.strain = Int(w.liveStrain.rounded())
        s.since = w.start.addingTimeInterval(w.pausedDuration); s.paused = w.isPaused ? w.elapsed() : nil
        if model.gpsRecorder.pointCount > 1 { s.far = UnitText.far(model.gpsRecorder.distanceM) + (UnitText.imperial ? " mi" : " km") }
        guard s != shown, now || Date().timeIntervalSince(last) >= 3 else { return }
        shown = s; last = Date()
        let c = ActivityContent(state: s, staleDate: w.isPaused ? nil : Date().addingTimeInterval(120))
        if let a = activity, alive(a), a.attributes.sport == w.sport { then { await a.update(c) } }
        else if activity.map({ !alive($0) }) ?? true {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            activity = try? Activity.request(attributes: WorkoutAttributes(sport: w.sport), content: c)
        } else {
            let old = activity; activity = nil
            then { await old?.end(nil, dismissalPolicy: .immediate) }; shown = nil
            activity = try? Activity.request(attributes: WorkoutAttributes(sport: w.sport), content: c)
        }
    }
    /// Stale only means the strap was quiet for a while. A new one can't be started while the phone is locked.
    private func alive(_ a: Activity<WorkoutAttributes>) -> Bool { a.activityState == .active || a.activityState == .stale }
    /// One after the other, so an older heart rate can't arrive after a newer one.
    private func then(_ go: @escaping () async -> Void) { let b = chain; chain = Task { await b?.value; await go() } }
}
