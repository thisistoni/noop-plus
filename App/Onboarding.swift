import SwiftUI
import WhoopProtocol
import WhoopStore

/// The first few minutes. Every step can be skipped, and everything in it is in Settings too.
struct Onboarding: View {
    let done: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var store: DayStore
    @State private var reach = false
    @EnvironmentObject private var health: HealthKitBridge
    @State private var step: Int
    @State private var forward = true
    @State private var kind = WhoopModel.whoop5mg
    @State private var sheet: ImportSource?
    @State private var other = false
    @State private var restart = false
    @State private var problem: String?
    private static let last = 5

    init(step: Int = 0, done: @escaping () -> Void) { _step = State(initialValue: step); self.done = done }

    /// No scores yet, and no strap that will bring them.
    static func needed(_ store: DayStore) -> Bool {
        let d = UserDefaults.standard
        return !d.bool(forKey: "noop.onboarded") && !d.bool(forKey: "noop.strapChosen") && store.loaded && store.oldest == 0 && store.today?.isEmpty != false
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 7) {
                    ForEach(1..<Self.last, id: \.self) { i in Circle().fill(i == step ? .white : i < step ? C.steady : C.pill).frame(width: i == step ? 9 : 7, height: i == step ? 9 : 7).frame(width: 9, height: 9) }
                }
                .accessibilityElement().accessibilityLabel("Step \(step) of \(Self.last - 1)")
                HStack {
                    Button { go(-1) } label: { HStack(spacing: 7) { Chevron(size: 18); Text("Back").font(.g(17, .semi)) }.frame(height: 44) }.buttonStyle(Press())
                    Spacer()
                    Button { go(1) } label: { Text("Skip").font(.g(17)).foregroundStyle(C.grey).frame(height: 44) }.buttonStyle(Press())
                }
            }
            .frame(height: 52).opacity((1..<Self.last).contains(step) ? 1 : 0).disabled(!(1..<Self.last).contains(step))
            ZStack(alignment: .top) {
                // The old page is gone before the new one comes in, so no two pages' words lie over each other.
                page.id(step).transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: forward ? 36 : -36)).animation(.snappy(duration: 0.4).delay(0.14)),
                                                     removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 24).background(Color.black.ignoresSafeArea()).foregroundStyle(.white).preferredColorScheme(.dark)
        .sheet(item: $sheet) { s in Sheet { ImportSteps(s: s) } }
        .sheet(isPresented: $other) {
            Sheet {
                Text("Which one?").font(.g(20, .medium)).tracking(-0.2).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                ForEach(Array([ImportSource.oura, .fitbit, .garmin].enumerated()), id: \.element) { i, s in
                    Row(s.name, s.steps.first ?? "", first: i == 0) { other = false; Task { try? await Task.sleep(for: .milliseconds(450)); sheet = s } }
                }
            }
        }
        .alert("Your history is in.", isPresented: $restart) { Button("Close Noop+") { finish(); exit(0) } } message: { Text("Close Noop+ and open it again to see it.") }
        .alert("That didn’t work.", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
    }

    private func go(_ by: Int) { Haptic.tick(); forward = by > 0; withAnimation(.snappy(duration: 0.4)) { step = min(Self.last, max(0, step + by)) } }
    private func finish() { UserDefaults.standard.set(true, forKey: "noop.onboarded") }
    private var ready: Bool { store.today?.recovery != nil || store.oldest > 3 }

    @ViewBuilder private var page: some View {
        switch step {
        case 0:
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Ring().frame(height: 300)
                Spacer(minLength: 20)
                Text("See what your body is ready for.").font(.g(38, .medium)).tracking(-0.9).fixedSize(horizontal: false, vertical: true)
                Text("Recovery, sleep and strain, straight from your strap. No subscription.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                Button("Get started") { go(1) }.buttonStyle(Big()).padding(.top, 28).padding(.bottom, 12)
            }
        case 1:
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("Which strap do you wear?", "Noop+ talks to it directly, without the WHOOP app.").padding(.bottom, 18)
                strap("WHOOP 5.0 or MG", "Sold since 2025", .whoop5mg)
                strap("WHOOP 4.0", "Sold from 2021 to 2025", .whoop4)
                Button { forward = true; Haptic.tick(); withAnimation(.snappy(duration: 0.4)) { step = 3 } } label: {
                    Text("I don’t have one yet").font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(Press()).padding(.top, 6)
            }
        case 2: Finding(kind: kind) { go(1) }
        case 3:
            VStack(spacing: 0) {
                ScrollView {
                    PageTitle("About you.", "This sets your heart rate zones.").padding(.bottom, 14)
                    ProfileFields(ask: true)
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                Button("Continue") { go(1) }.buttonStyle(Big()).padding(.vertical, 12)
            }
        case 4:
            VStack(spacing: 0) {
                ScrollView {
                    PageTitle("Bring your history.", "With it, your scores are there right away.").padding(.bottom, 14)
                    Row("WHOOP export", "Recovery, strain, sleep and workouts", first: true) { sheet = .whoop }
                    Row("Noop backup", "From the original Noop, with everything in it") {
                        Task { switch await DataBackup.runImport() { case .imported: restart = true; case .failure(let m): problem = m; case .restoreTooLarge: problem = "This backup is very large. Import it later, in Settings."; default: break } }
                    }
                    Row("Apple Health", health.auth == .authorized ? "Connected" : "Steps, sleep and workouts from other apps", value: health.auth == .authorized ? "✓" : "") {
                        if health.auth != .authorized { reach = true }
                    }
                    Row("Oura, Fitbit or Garmin", ImportSource.oura.brings) { other = true }
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                Button("Continue") { go(1) }.buttonStyle(Big()).padding(.vertical, 12)
            }
            .reachSheet($reach) { r in Task { await HealthLink.connect(health, model, r) } }
        default:
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                // The rings Today opens with: filled once there are scores, empty tracks before the first night.
                let r = store.today?.recovery ?? 72
                HStack(alignment: .top, spacing: 20) {
                    ForEach(Array([("Recovery", ready ? r : nil, RGB.recovery(r)), ("Sleep", ready ? Int((store.today?.sleepScore ?? 80).rounded()) : nil, .blue), ("Strain", ready ? Int((store.today.flatMap(store.strain) ?? 40).rounded()) : nil, .amber)].enumerated()), id: \.offset) { i, x in
                        VStack(spacing: 10) {
                            ScoreRing(value: x.1, col: x.2, order: i, waits: false).frame(maxWidth: 104)
                            Text(x.0).font(.g(16, .medium))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
                Spacer(minLength: 20)
                Text(ready ? "Your scores are ready." : "Wear it tonight.").font(.g(38, .medium)).tracking(-0.9)
                Text(ready ? "They get better with every night you wear your strap." : "Sleep appears tomorrow. Recovery needs four nights to learn your normal.")
                    .font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                Button("Open Noop+") { Haptic.tick(); finish(); done() }.buttonStyle(Big()).padding(.top, 28).padding(.bottom, 12)
            }
        }
    }
    private func strap(_ t: String, _ sub: String, _ k: WhoopModel) -> some View {
        Button { kind = k; go(1) } label: {
            HStack(spacing: 18) {
                StrapGlyph().scaleEffect(1.5).frame(width: 30, height: 40)
                VStack(alignment: .leading, spacing: 2) { Text(t).font(.g(20, .medium)); Text(sub).font(.g(15)).foregroundStyle(C.grey) }
                Spacer(); Chevron(flip: true, size: 14).foregroundStyle(C.grey)
            }
            .padding(.horizontal, 20).frame(height: 96).background(C.card, in: RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(Press()).padding(.bottom, 10)
    }
}

/// The strap that's being looked for: rings spread from it until it's found, then it stands there in full light.
/// The picture is the one the ECG shows, our own render.
private struct Sought: View {
    let found: Bool
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        ZStack {
            if !found && !calm {
                TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                    let s = t.date.timeIntervalSinceReferenceDate / 2.7
                    ZStack {
                        ForEach(0..<3, id: \.self) { i in
                            let p = (s + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                            Circle().stroke(.white.opacity(0.26 * (1 - p)), lineWidth: 1.5).frame(width: 150 + 110 * p, height: 150 + 110 * p)
                        }
                    }
                }
                .transition(.opacity)
            }
            // Darker while it's looked for, but never see-through: the rings pass behind it.
            Image("Band").resizable().scaledToFit().frame(height: 184).colorMultiply(Color(white: found ? 1 : 0.62))
        }
        .frame(height: 230).animation(.easeOut(duration: 0.5), value: found)
        .accessibilityElement().accessibilityLabel(found ? "Your strap, connected" : "Looking for your strap")
    }
}

private struct Finding: View {
    let kind: WhoopModel, next: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var live: LiveState
    @State private var picked = false
    @State private var long = false          // twenty seconds and nothing found
    @State private var round = 0
    private var none: Bool { !picked && !live.connected && ble.discoveredWhoops.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(live.connected ? "Connected." : picked ? "Connecting." : !ble.discoveredWhoops.isEmpty ? "Is this yours?" : long ? "Not found yet." : "Looking for your strap.",
                      live.connected ? "\(live.advertisingName ?? "Your strap") is linked to this iPhone." : long && none ? "These three things usually help." : "Keep it on your wrist, close to this iPhone.")
            Sought(found: live.connected).frame(maxWidth: .infinity).padding(.vertical, 22)
            if none {
                // What helps, there from the start, so the page isn't empty while it looks. After a while it's said louder.
                VStack(alignment: .leading, spacing: 14) {
                    tip(1, "Charged, and on your wrist")
                    tip(2, "Bluetooth on for Noop+, in iOS Settings")
                    tip(3, "The WHOOP app and the original Noop closed. The strap talks to one app at a time.")
                }
                .foregroundStyle(long ? .white : C.grey).animation(.easeOut(duration: 0.4), value: long)
            }
            if !picked {
                ForEach(Array(ble.discoveredWhoops.prefix(4).enumerated()), id: \.element.uuid) { i, s in
                    Row(title: s.name.isEmpty ? "WHOOP" : s.name, sub: s.rssi > -60 ? "Very close" : s.rssi > -80 ? "Nearby" : "Far away", first: i == 0, action: {
                        withAnimation(.snappy) { picked = true }; StrapLink.connect(model, s, kind)
                    }) { Text("Connect").font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 36).background(C.card, in: Capsule()) }
                }
            }
            if let h = live.pairingHint, picked { Text(h).font(.g(15)).foregroundStyle(C.amber).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
            if live.connected { Button("Continue", action: next).buttonStyle(Big()).padding(.vertical, 12) }
            else if long && none { Button("Try again") { Haptic.tick(); long = false; round += 1 }.buttonStyle(Big()).padding(.vertical, 12).transition(.opacity) }
        }
        .task(id: round) {
            model.stopWhoopScan()
            let began = Date()
            while !Task.isCancelled, !picked, ble.discoveredWhoops.isEmpty {
                model.presentWhoopScan(model: kind); try? await Task.sleep(for: .seconds(4))
                if Date().timeIntervalSince(began) >= 20, !long { withAnimation(.easeOut(duration: 0.3)) { long = true } }
            }
        }
        .onDisappear { if !picked { model.stopWhoopScan() } }
    }
}

private extension Finding {
    func tip(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.g(15, .semi)).monospacedDigit().frame(width: 26, height: 26).background(C.card, in: Circle())
            Text(t).font(.g(17)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

@MainActor enum StrapLink {
    static func connect(_ model: AppModel, _ s: (uuid: String, name: String, rssi: Int), _ kind: WhoopModel) {
        model.stopWhoopScan()
        UserDefaults.standard.set(true, forKey: "noop.strapChosen")
        UserDefaults.standard.set(kind.rawValue, forKey: "selectedWhoopModel")
        let m = kind == .whoop4 ? "4.0" : "5.0 MG", now = Int(Date().timeIntervalSince1970)
        model.registerDevice(PairedDevice(id: "whoop-\(s.uuid)", brand: "WHOOP", model: m, nickname: s.name, peripheralId: s.uuid, sourceKind: .liveBLE,
                                          capabilities: WhoopLiveCapabilities.metrics(forModel: m), status: .paired, addedAt: now, lastSeenAt: now), makeActive: true)
        model.scan(model: kind)
    }
}
