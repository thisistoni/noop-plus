import StrandAnalytics
import SwiftUI
import WhoopProtocol
import WhoopStore

struct SettingsView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var ai: AISettings
    @EnvironmentObject private var health: HealthKitBridge
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var server: ServerLink
    @ObservedObject private var alerts = Alerts.shared
    @State private var busy: String?
    @State private var alert: Note?
    @State private var confirmImport = false

    private struct Note: Identifiable { let title: String, text: String; var restart = false; var retry = false; var id: String { title + text } }

    var body: some View {
        Page { BackHeader("Today") } content: {
            PageTitle("Settings").padding(.bottom, 14)
            Row("Strap", live.connected ? "\(live.advertisingName ?? "WHOOP"), connected" : "Not connected",
                value: (live.batteryPct ?? store.savedBattery).map { "\(Int($0.rounded()))%" } ?? "", opens: true) { path.append(.strap) }
            Row("Profile", "\(profile.age) years, \(UnitText.height(profile.heightCm)), \(UnitText.weight(profile.weightKg))", opens: true) { path.append(.profile) }
            Row("AI", ai.ready ? "\(ai.brain.name), \(ai.model?.name ?? "")" : "Not connected", opens: true) { path.append(.ai) }
            Row("Notifications", alerts.allowed == true ? Alert.allCases.filter(alerts.on).count.formatted() + " of \(Alert.allCases.count) on" : "Off", opens: true) { path.append(.alerts) }
            Section2("Your data")
            Row("Bring your history", "From WHOOP, Apple Health, Oura, Fitbit, Garmin", first: true, opens: true) { path.append(.bring) }
            Row("Apple Health", health.auth == .authorized ? "Connected" : "Not connected", opens: true) { path.append(.health) }
            Row("Your server", server.linked ? "Syncing to \(server.host)" : "Sync a copy to your own machine", opens: true) { path.append(.server) }
            Section2("Backups and exports")
            Row("Save a backup", first: true) {
                run { await DataBackup.runExport(checkpoint: { await model.repo.checkpointForBackup() }) }
            }
            Row("Restore a backup", busy ?? "Also from the original Noop") {
                if store.oldest > 0 || store.today?.isEmpty == false { confirmImport = true } else { run { await DataBackup.runImport() } }
            }
            Row("Monthly report as a PDF", opens: true) { path.append(.month(0)) }
            Row("Spreadsheet of your days and workouts") {
                busy = "Working…"
                Task {
                    let r = await CsvExport.run(repo: model.repo); busy = nil
                    switch r { case .exported: alert = Note(title: "Exported.", text: "Numbers, Excel and Google Sheets can open it."); case .failure(let m): alert = Note(title: "That didn’t work.", text: m); case .cancelled: break }
                }
            }
            Text(server.linked ? "Stored on this iPhone, with a copy on your server." : "Stored on this iPhone.").font(.g(15)).foregroundStyle(C.grey).padding(.top, 10)
            Section2("About")
            // The build is the day and time it was made, to tell which test build is on the phone.
            Row("Version", "Built on Noop by ryanbr, for non-commercial use. Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")",
                value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", first: true)
                // Held down: the last week of connects, syncs and alarm messages, for when a night went wrong.
                .contextMenu { ShareLink(item: NightLog.url, preview: SharePreview("Noop+ night log")) { Label("Share the night log", systemImage: "moon.zzz") } }
        }
        .disabled(busy != nil)
        .alert("Replace what’s here?", isPresented: $confirmImport) {
            Button("Choose a backup") { run { await DataBackup.runImport() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The backup takes the place of the history in this app. A copy of the current one is kept.") }
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }), presenting: alert) { n in
            if n.restart { Button("Close Noop+") { exit(0) } }
            if n.retry { Button("Import anyway") { run { await DataBackup.runImport(allowOversize: true) } }; Button("Cancel", role: .cancel) {} }
            if !n.restart && !n.retry { Button("OK") {} }
        } message: { Text($0.text) }
    }

    private func run(_ job: @escaping () async -> DataBackup.BackupResult) {
        busy = "Working…"
        Task {
            let r = await job()
            busy = nil
            switch r {
            case .imported: alert = Note(title: "Your history is in.", text: "Close Noop+ and open it again to see it.", restart: true)
            case .exported: alert = Note(title: "Backup saved.", text: "It was checked after writing and can be restored.")
            case .exportedOversize: alert = Note(title: "Backup saved.", text: "It’s unusually large. Noop+ will ask before importing it.")
            case .restoreTooLarge: alert = Note(title: "This backup is very large.", text: "Importing it can take a few minutes.", retry: true)
            case .failure(let m): alert = Note(title: "That didn’t work.", text: m)
            case .cancelled: break
            }
        }
    }
}

struct ProfileView: View {
    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Profile", "Sets your heart rate zones, and with them your strain.").padding(.bottom, 14)
            ProfileFields()
        }
    }
}

struct ProfileFields: View {
    /// On the first pages: nothing is chosen for the birth date until the person chooses it.
    var ask = false
    @AppStorage("profile.dobChosen") private var chosen = false
    @State private var picking = false
    @EnvironmentObject private var p: ProfileStore
    @AppStorage(UnitPrefs.systemKey) private var system = ""
    @AppStorage(DayStore.cycleKey) private var cycles = true
    private var imperial: Bool { UnitText.imperial }
    var body: some View {
        VStack(spacing: 0) {
            if ask, !chosen {
                Row(title: "Date of birth", sub: "Not chosen yet", first: true) {
                    Button("Choose") { Haptic.tick(); picking = true }.font(.g(15, .semi)).padding(.horizontal, 16).frame(height: 36).background(.white, in: Capsule()).foregroundStyle(.black).buttonStyle(Press())
                }
                .sheet(isPresented: $picking) {
                    Sheet {
                        Text("When were you born?").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
                        DatePicker("Date of birth", selection: $p.dateOfBirth, in: ProfileStore.dateOfBirthRange, displayedComponents: .date).datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                        Button("Done") { Haptic.tick(); chosen = true; picking = false }.buttonStyle(Big()).padding(.top, 10)
                    }
                }
            } else {
                Row(title: "Date of birth", first: true) {
                    DatePicker("", selection: Binding(get: { p.dateOfBirth }, set: { p.dateOfBirth = $0; chosen = true }), in: ProfileStore.dateOfBirthRange, displayedComponents: .date).labelsHidden().tint(C.blue)
                }
            }
            Row(title: "Units") {
                Picker("Units", selection: Binding(get: { UnitText.imperial }, set: { system = $0 ? "imperial" : "metric" })) { Text("Metric").tag(false); Text("Imperial").tag(true) }.tint(.white)
            }
            step("Height", UnitText.height(p.heightCm)) { p.heightCm = min(230, max(120, p.heightCm + $0 * (imperial ? 2.54 : 1))) }
            step("Weight", UnitText.weight(p.weightKg)) { p.weightKg = min(250, max(30, p.weightKg + $0 * (imperial ? 0.45359 : 1))) }
            Row(title: "Sex") {
                Picker("Sex", selection: $p.sex) { Text("Male").tag("male"); Text("Female").tag("female"); Text("Nonbinary").tag("nonbinary") }.tint(.white)
            }
            if p.cycleAwarenessApplies { Row(title: "Cycle tracking", sub: "On the Body page") { Toggle("", isOn: $cycles).labelsHidden().tint(C.ok) } }
            step("Highest heart rate", "\(p.hrMax) bpm", p.hrMaxOverride > 0 ? "Set by you" : ask && !chosen ? "Follows your birth date" : "208 − 0.7 × your age") { p.hrMaxOverride = min(230, max(130, p.hrMax + Int($0))) }
            if p.hrMaxOverride > 0 { Row("Use the formula again") { p.hrMaxOverride = 0 } }
        }
    }
    private func step(_ t: String, _ v: String, _ sub: String = "", _ by: @escaping (Double) -> Void) -> some View {
        Row(title: t, sub: sub) {
            HStack(spacing: 8) {
                round("minus", "Less") { by(-1) }
                Text(v).frame(minWidth: 84).multilineTextAlignment(.center).contentTransition(.numericText())
                round("plus", "More") { by(1) }
            }
        }
    }
    private func round(_ icon: String, _ l: String, _ go: @escaping () -> Void) -> some View {
        Button { Haptic.tick(); withAnimation(.snappy(duration: 0.2)) { go() } } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).background(C.card, in: Circle())
        }
        .buttonStyle(Press()).buttonRepeatBehavior(.enabled).accessibilityLabel(l)
    }
}

// MARK: - Strap

struct StrapView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var store: DayStore
    @State private var renaming = false
    @ObservedObject private var alerts = Alerts.shared
    @AppStorage(PuffinExperiment.broadcastHrKey) private var sharing = false

    private var pct: Double? { live.batteryPct ?? store.savedBattery }
    private var chosen: Bool { UserDefaults.standard.bool(forKey: "noop.strapChosen") }
    private var charging: Bool { live.connected && live.isCharging }
    private var status: String {
        if live.connected {
            if !live.encryptedBond { return "Connected, but not paired yet." }
            // The strap tells how full its battery pack is every couple of minutes while the pack is on it.
            // Kept to one line, so nothing below moves when the reading comes in.
            if case .slow(let r)? = alerts.slow { return "Charging slowly, \(Int(r.rounded()))% an hour." }
            if alerts.slow == .nothing { return "The battery pack is on, but nothing arrives." }
            if let p = live.packSocPct { return (live.isCharging ? "Charging." : "Connected.") + " Battery pack at \(Int(p.rounded()))%." }
            if live.isCharging { return "Connected and charging." }
            let d = live.batteryEstimate.map(\.daysRemaining)
            return "Connected." + (d.map { $0 < 1 ? " Less than a day left." : " About \(Int($0.rounded())) day\(Int($0.rounded()) == 1 ? "" : "s") left." } ?? "")
        }
        return chosen ? (live.lastSyncError ?? "Looking for your strap.") : pct == nil ? "No strap connected." : "Last known. No strap connected."
    }

    var body: some View {
        Page { BackHeader("Back") } content: {
            Headline(value: pct.map { String(Int($0.rounded())) } ?? "–", name: "Strap battery", line: status, unit: pct == nil ? "" : "%")
            // Green while it charges, the same green as the strap at the top of Today.
            Dots([Int(pct ?? 0), charging ? 1 : 0]) { s in
                (0..<288).map { i in
                    let on = Double(i / 8) < (pct ?? 0) * 0.36
                    return Dot(x: CGFloat(i / 8) * s.width / 35, y: CGFloat(i % 8) * s.height / 7, r: on ? 3.5 : 1.3, c: on ? (charging ? RGB(0x8FD9A8) : .white) : .mid, delay: Double(i / 8) * 0.007)
                }
            }
            .frame(height: 74).padding(.top, 22)
            if let hint = live.pairingHint ?? live.reconnectGuide ?? (live.connected && alerts.slow != nil ? "Check that the pack sits flat, with no metal in between. A metal band can be enough." : nil) {
                Text(hint).font(.g(15)).foregroundStyle(C.amber).fixedSize(horizontal: false, vertical: true).padding(.top, 22)
            }
            if live.connected {
                Section2("Strap")
                Row("Name", "Any phone nearby can see it", value: live.advertisingName ?? "–", first: true) { renaming = true }
                Row("Model", value: UserDefaults.standard.string(forKey: "selectedWhoopModel") ?? "WHOOP")
                Row("Last synced", live.backfilling ? "Reading its history now" : "", value: synced)
                Row("Find your strap", "Makes it buzz") { model.buzzStrapOnce() }
                Section2("What it can do")
                DoubleTap(b: model.behavior)
                Row("Share your heart rate", "With Strava, Hevy, gym machines and more", value: sharing ? "On" : "Off", opens: true) { path.append(.share) }
            }
            Button(chosen ? "Change strap" : "Connect a strap") { Haptic.tick(); path.append(.connect) }.buttonStyle(Big(quiet: chosen)).padding(.top, 26)
        }
        .onAppear { if live.connected { model.getBattery() } }
        .sheet(isPresented: $renaming) { Sheet { Rename() } }
    }
    private var synced: String {
        guard let t = live.lastSyncedAt else { return "Not yet" }
        let m = Int((Date().timeIntervalSince1970 - t) / 60)
        return m < 1 ? "Just now" : m < 60 ? "\(m) min ago" : Fmt.string(Date(timeIntervalSince1970: t), "EEE HH:mm")
    }
}

private struct DoubleTap: View {
    @ObservedObject var b: BehaviorStore
    var body: some View {
        Row(title: "Double tap", sub: "Tap the strap twice, firmly", first: true) {
            Picker("Double tap", selection: $b.doubleTapAction) { Text("Nothing").tag(MacActionKind.none); Text("Marks a moment").tag(MacActionKind.markMoment); Text("Buzzes the time").tag(MacActionKind.hapticClock) }.tint(.white)
        }
    }
}

/// The strap can send its heart rate like any chest strap, straight to other apps and machines.
struct ShareHeartView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @AppStorage(PuffinExperiment.broadcastHrKey) private var on = false
    /// How often it was switched while this page is open; what the strap said about an earlier time isn't shown.
    @State private var asked = 0
    @State private var late = false
    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Share your heart rate", "Your strap then works like a chest strap for other apps and machines, while Noop+ keeps recording.").padding(.bottom, 14)
            Toggle2("Share it", status, on: on, first: true) { v in on = v; live.sharing = nil; late = false; asked += 1; model.ble.setBroadcastHr(v) }.disabled(!live.connected).opacity(live.connected ? 1 : 0.4)
                .task(id: asked) { if asked > 0 { try? await Task.sleep(for: .seconds(12)); if !Task.isCancelled { late = true } } }
            Section2("In the other app")
            Text("Add a Bluetooth heart rate sensor and pick \(live.advertisingName.map { "“\($0)”" } ?? "your strap"). It comes straight from the strap, so it doesn’t matter whether the app knows Noop+ or WHOOP.").font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
            Section2("Where to find it")
            Row("Strava", "Record, slide the menu up, Add a Sensor", first: true)
            Row("Hevy", "Profile, Settings, Integrations, Wearable Sensor, Connect via Bluetooth")
            Row("Other apps", "In their settings, under sensors, devices or heart rate")
            Row("Gym machines and bike computers", "In their menu, under heart rate or sensors")
        }
    }
    private var status: String {
        if !live.connected { return "Connect your strap first" }
        guard asked > 0 else { return "Works with Noop+ closed too" }          // never empty, so the page stays still when it changes
        guard let sure = live.sharing else { return late ? "Your strap didn’t answer. Try once more" : "Telling your strap" }
        return sure ? "Your strap confirmed it’s \(on ? "on" : "off")" : "Your strap didn’t confirm it. Try once more"
    }
}

private struct Rename: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var name = ""
    @FocusState private var focus: Bool
    private var waiting: Bool { live.renameStatus == "Renaming…" }
    var body: some View {
        Text("Strap name").font(.g(20, .medium)).padding(.bottom, 6)
        Text("What your phone shows when it looks for the strap.").font(.g(15)).foregroundStyle(C.sub)
        TextField("My WHOOP", text: $name).font(.g(20, .medium)).focused($focus).autocorrectionDisabled().submitLabel(.done)
            .padding(.horizontal, 18).frame(height: 56).background(Color(hex: 0x0B0D11), in: RoundedRectangle(cornerRadius: 18)).padding(.top, 14)
            .onChange(of: name) { while name.utf8.count > 15 { name.removeLast() } }
        Text(live.renameStatus ?? "Up to 15 characters. Letters with accents count double.").font(.g(15))
            .foregroundStyle(live.renameStatus?.hasPrefix("Renamed.") == true ? C.ok : C.grey).frame(minHeight: 62, alignment: .topLeading).padding(.top, 8)
        Button(waiting ? "Renaming…" : "Rename") { focus = false; model.ble.renameStrap(name) }
            .buttonStyle(Big()).disabled(waiting || name.trimmingCharacters(in: .whitespaces).isEmpty).padding(.top, 8)
            .onAppear { name = live.advertisingName ?? ""; live.renameStatus = nil; focus = true }
    }
}

struct ConnectView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var ble: BLEManager
    @State private var kind = WhoopModel(rawValue: UserDefaults.standard.string(forKey: "selectedWhoopModel") ?? "") ?? .whoop5mg
    @State private var picked: (uuid: String, name: String, rssi: Int)?

    var body: some View {
        Page { BackHeader("Strap") } content: {
            PageTitle("Pick your strap", "Keep it on your wrist or next to this iPhone.")
            HStack(spacing: 8) {
                ForEach(WhoopModel.allCases) { k in
                    Button(k == .whoop4 ? "WHOOP 4.0" : "WHOOP 5.0 or MG") { Haptic.tick(); kind = k }
                        .font(.g(15, .medium)).padding(.horizontal, 17).frame(height: 44)
                        .background(kind == k ? .white : C.card, in: Capsule()).foregroundStyle(kind == k ? .black : .white).buttonStyle(Press())
                        .accessibilityAddTraits(kind == k ? .isSelected : [])
                }
            }
            .padding(.top, 18).padding(.bottom, 14)
            ForEach(ble.discoveredWhoops, id: \.uuid) { s in
                Row(s.name.isEmpty ? "WHOOP" : s.name, s.rssi > -60 ? "Very close" : s.rssi > -80 ? "Nearby" : "Far away") { picked = s }
            }
            if ble.discoveredWhoops.isEmpty {
                HStack(spacing: 12) { ProgressView().tint(C.grey); Text("Looking for straps nearby").foregroundStyle(C.grey) }.font(.g(17)).frame(minHeight: 64)
            }
            Text("The strap talks to one app at a time. Close the WHOOP app and the original Noop first.")
                .font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
        }
        .task(id: kind) {
            model.presentWhoopScan(model: kind)
            // Bluetooth may still be waking up on the first try.
            while !Task.isCancelled, ble.discoveredWhoops.isEmpty {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled, picked == nil, ble.discoveredWhoops.isEmpty { model.presentWhoopScan(model: kind) }
            }
        }
        .onDisappear { model.stopWhoopScan() }
        .alert("Connect this strap here?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } })) {
            Button("Connect") { if let s = picked { connect(s) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nights still stored on the strap move into this app, and the app you used before won’t get them.")
        }
    }
    private func connect(_ s: (uuid: String, name: String, rssi: Int)) {
        StrapLink.connect(model, s, kind)
        path.removeLast()
    }
}
