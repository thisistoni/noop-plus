import SwiftUI
import WhoopProtocol

/// The running workout: one number you can read from arm's length.
struct LiveView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var session: Session

    var body: some View {
        // Kept on screen while the page closes, after the engine has let go of it.
        Group { if let w = model.activeWorkout { page(w) } else { Color.black } }
            .background(Color.black.ignoresSafeArea()).foregroundStyle(.white)
            .onAppear { model.startRealtimeHR() }.onDisappear { model.stopRealtimeHR() }
    }

    private func page(_ w: AppModel.ActiveWorkout) -> some View {
        let bpm = model.bpm, h = HeartLine(resting: store.resting(store.today), highest: store.highest, low: store.resting(store.today) + (store.highest - store.resting(store.today)) * 0.3, high: store.highest)
        let z = bpm.map { h.zone(Double($0)) } ?? 0
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { Haptic.tick(); session.live = false } label: { Chevron(size: 20).rotationEffect(.degrees(-90)).frame(width: 30, height: 44, alignment: .leading).contentShape(Rectangle()) }
                    .buttonStyle(Press()).accessibilityLabel("Keep it running and go back")
                Text(Say.sport(w.sport)).font(.g(17, .semi))
                Spacer()
                Clock(w: w).font(.g(22, .medium))
            }
            .frame(height: 52)
            Spacer(minLength: 0)
            Text(bpm.map(String.init) ?? "–").font(.custom("Anton-Regular", fixedSize: 236)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(w.isPaused ? C.faint : C.zones[max(1, z)]).contentTransition(.numericText()).animation(.easeOut(duration: 0.5), value: z)
                .animation(.snappy(duration: 0.3), value: bpm)
                .frame(maxWidth: .infinity, maxHeight: 260).accessibilityLabel("Heart rate \(bpm.map(String.init) ?? "not available")")
            Text(w.isPaused ? "Paused" : bpm != nil ? Say.zones[z] : live.connected ? "Waiting for your heart rate" : "Your strap isn’t connected")
                .font(.g(28, .medium)).tracking(-0.7).frame(height: 36)
            LiveLine(w: w, h: h).frame(height: 130).padding(.top, 22)
            Three([(String(Int(w.liveStrain.rounded())), "Strain"), (w.peakHr > 0 ? String(w.peakHr) : "–", "Highest"), (w.avgHr > 0 ? String(w.avgHr) : "–", "Average")]).padding(.top, 24)
            if WorkoutCatalog.sport(named: w.sport)?.isDistanceSport == true {
                Distance(gps: model.gpsRecorder, onFoot: WorkoutCatalog.isOnFoot(w.sport), w: w).padding(.top, 14)
            }
            Spacer(minLength: 16)
            HStack(spacing: 10) {
                Button(w.isPaused ? "Go on" : "Pause") { Haptic.tick(); withAnimation(.easeOut(duration: 0.25)) { model.toggleWorkoutPause() } }
                    .buttonStyle(Big(quiet: true)).frame(width: 120)
                TimelineView(.periodic(from: w.start, by: 1)) { t in
                    Hold(title: w.elapsed(at: t.date) < AppModel.minimumWorkoutSeconds ? "Hold to cancel" : "Hold to finish") { session.finish(model) }
                }
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 24).dynamicTypeSize(...DynamicTypeSize.large)
    }
}

struct Clock: View {
    let w: AppModel.ActiveWorkout
    var body: some View {
        TimelineView(.periodic(from: w.start, by: 1)) { t in
            Text(ActiveWorkoutClock.clock(Int(max(0, w.elapsed(at: t.date))))).monospacedDigit()
        }
    }
}

private struct Distance: View {
    @ObservedObject var gps: GpsWorkoutRecorder
    let onFoot: Bool
    let w: AppModel.ActiveWorkout
    var body: some View {
        let on = gps.pointCount > 1, t = w.elapsed()
        Three([(on ? Three.km(gps.distanceM) : "–", "Kilometres"),
               onFoot ? (on ? Three.pace(gps.paceSecPerKm) : "–", "Per kilometre") : (on && t > 0 ? String(format: "%.1f", gps.distanceM / t * 3.6) : "–", "Km per hour"),
               ("", "")])
    }
}

/// The last five minutes, moving on as you do.
private struct LiveLine: View {
    let w: AppModel.ActiveWorkout
    let h: HeartLine
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        TimelineView(.animation(minimumInterval: calm ? 1 : 1 / 30, paused: w.isPaused)) { t in
            Canvas { c, s in
                h.rules(c, s)
                let now = (w.pausedAt ?? t.date).timeIntervalSince1970, wide = s.width - 44
                let from = max(w.start.timeIntervalSince1970, now - 300)
                let all = Array(w.samples.suffix(340))
                guard all.count > 1 else { return }
                let p = all.indices.compactMap { i -> CGPoint? in
                    guard Double(all[i].ts) >= from - 8 else { return nil }
                    let near = all[max(0, i - 4)...min(all.count - 1, i + 4)]
                    return CGPoint(x: (Double(all[i].ts) - from) / 300 * wide, y: h.y(Double(near.map(\.bpm).reduce(0, +)) / Double(near.count), s.height))
                }
                guard p.count > 1, let e = p.last else { return }
                var k = c; k.clip(to: Path(CGRect(x: 0, y: -20, width: s.width, height: s.height + 40)))
                h.draw(k, p, s.height)
                let r = 10 + 2 * sin(now * 3)
                c.fill(Path(ellipseIn: CGRect(x: e.x - r, y: e.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.18)))
                c.fill(Path(ellipseIn: CGRect(x: e.x - 5, y: e.y - 5, width: 10, height: 10)), with: .color(.white))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Fills up while it's held, so a sweaty thumb can't end a workout.
private struct Hold: View {
    let title: String
    let done: () -> Void
    @State private var held = false
    @State private var wait: Task<Void, Never>?
    var body: some View {
        Text(title).font(.g(17, .semi)).foregroundStyle(held ? .white : .black).frame(maxWidth: .infinity).frame(height: 56)
            .background {
                ZStack(alignment: .leading) {
                    Color.white
                    GeometryReader { g in C.runDown.frame(width: held ? g.size.width : 0) }
                }
            }
            .clipShape(Capsule()).contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                guard wait == nil else { return }
                Haptic.tick(); withAnimation(.linear(duration: 0.8)) { held = true }
                wait = Task { try? await Task.sleep(for: .seconds(0.82)); if !Task.isCancelled { UINotificationFeedbackGenerator().notificationOccurred(.success); done() } }
            }.onEnded { _ in wait?.cancel(); wait = nil; withAnimation(.easeOut(duration: 0.2)) { held = false } })
            .accessibilityElement().accessibilityLabel(title).accessibilityAddTraits(.isButton).accessibilityAction { done() }
    }
}

/// Sits above the tab bar while a workout runs in the background.
struct LivePill: View {
    let w: AppModel.ActiveWorkout
    var glass = false   // inside the system's own glass
    let open: () -> Void
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Button { Haptic.tick(); open() } label: {
            HStack(spacing: 10) {
                Circle().fill(C.amber).frame(width: 9, height: 9)
                Text(Say.sport(w.sport)).lineLimit(1)
                Spacer()
                Text(w.isPaused ? "Paused" : model.bpm.map { "\($0) bpm" } ?? "").foregroundStyle(C.grey).monospacedDigit()
                Clock(w: w)
            }
            .font(.g(17, .medium)).padding(.horizontal, 20).frame(maxHeight: .infinity).frame(height: glass ? nil : 52)
            .background { if !glass { Capsule().fill(C.pill) } }.contentShape(Capsule())
        }
        .buttonStyle(Press()).foregroundStyle(.white).padding(.horizontal, glass ? 0 : 14).dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHint("Opens your workout")
    }
}
