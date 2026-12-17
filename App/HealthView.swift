import SwiftUI

/// Apple Health, both ways. Nothing is read or written before someone connects it here.
struct HealthView: View {
    @EnvironmentObject private var health: HealthKitBridge
    @EnvironmentObject private var model: AppModel
    @State private var asking = false
    @State private var reading = false

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Apple Health", health.auth == .authorized ? "Connected." : "Connect it to share your readings in both directions.").padding(.bottom, 14)
            Row("What goes to Health", "Sleep, heart rate, HRV, breathing rate, blood oxygen and workouts from your strap", first: true)
            Row("What comes from Health", "Weight, nights and workouts other apps recorded, and steps on days without your strap")
            if health.auth == .authorized {
                Row("Last synced", health.syncing ? "Working on it now" : "Every time you open Noop+", value: health.lastSync.map { Fmt.string($0, "HH:mm") } ?? "–")
                if !Reach.further.isEmpty {
                    Row("Read further back", reading ? "Working on it, this can take a minute" : Reach.from.map { "So far from \(Fmt.string($0, "d MMMM yyyy"))" } ?? "Up to the last year") { asking = true }.disabled(reading)
                }
                Text("To change what’s shared, open Health, tap your picture, then Apps.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            } else {
                Text(note).font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).frame(minHeight: 42, alignment: .topLeading).padding(.top, 12)
                Button("Connect Apple Health") { Haptic.tick(); asking = true }.buttonStyle(Big())
                    .disabled(health.auth == .unavailable || health.auth == .entitlementMissing).padding(.top, 10)
            }
            if let e = health.lastError { Text(e).font(.g(15)).foregroundStyle(C.amber).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
        }
        .reachSheet($asking, further: health.auth == .authorized) { r in
            reading = true
            Task { if health.auth == .authorized { await HealthLink.read(health, model, r) } else { await HealthLink.connect(health, model, r) }; reading = false }
        }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--reach") { asking = true } }
        #endif
    }
    private var note: String {
        switch health.auth {
        case .unavailable: "Apple Health isn’t available on this device."
        case .entitlementMissing: "This copy of Noop+ was signed without Health access."
        case .denied: "Access is off. Turn it on in the Health app: tap your picture, then Apps, then Noop+."
        default: "iOS asks what you want to share. You can pick only some of it."
        }
    }
}

/// How much of what's already in Apple Health is read.
enum Reach: Int, CaseIterable, Identifiable {
    case none = 0, month = 30, quarter = 90, year = 365
    var id: Int { rawValue }
    var name: String { switch self { case .none: "Nothing from before"; case .month: "The last month"; case .quarter: "The last 3 months"; case .year: "The last year" } }
    var line: String { switch self { case .none: "Only from today on"; case .year: "Can take a minute"; default: "" } }
    var start: Date { Calendar.current.date(byAdding: .day, value: -rawValue, to: Calendar.current.startOfDay(for: Date()))! }

    /// The first day that's read. Not known for anyone who connected before there was a choice.
    static var from: Date? { (UserDefaults.standard.object(forKey: HealthKitBridge.readFromKey) as? Double).map { Date(timeIntervalSince1970: $0) } }
    /// What would bring in more than there is.
    static var further: [Reach] { let f = from ?? Reach.month.start; return allCases.filter { $0.start < f } }
}

extension View {
    func reachSheet(_ on: Binding<Bool>, further: Bool = false, _ go: @escaping (Reach) -> Void) -> some View { modifier(ReachSheet(on: on, further: further, go: go)) }
}
private struct ReachSheet: ViewModifier {
    @Binding var on: Bool
    let further: Bool, go: (Reach) -> Void
    @State private var picked: Reach?
    func body(content: Content) -> some View {
        // iOS shows its own question next, so ours has to be gone first.
        content.sheet(isPresented: $on, onDismiss: { if let p = picked { picked = nil; go(p) } }) {
            Sheet {
                Text(further ? "How far back?" : "How much of your history?").font(.g(20, .medium)).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                Text(further ? "What’s already here stays." : "New readings always come in. This is about what’s in Apple Health already.").font(.g(15)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                let all = further ? Reach.further : Reach.allCases
                ForEach(all) { r in Row(r.name, r.line, first: r == all.first) { picked = r; on = false } }
            }
        }
    }
}

@MainActor enum HealthLink {
    /// Set until the chosen history has been read completely, so closing the app halfway doesn't lose it.
    private static let owedKey = "health.owed"

    static func connect(_ h: HealthKitBridge, _ m: AppModel, _ r: Reach) async {
        // Before iOS asks: the first reading can start the moment access is given.
        want(r)
        await h.requestAuthorization()
        HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: h.auth == .authorized)
        if h.auth == .authorized { await catchUp(h, m) }
    }
    static func read(_ h: HealthKitBridge, _ m: AppModel, _ r: Reach) async { want(r); await catchUp(h, m) }
    /// On every opening, once connected. Does nothing before that.
    static func resume(_ h: HealthKitBridge, _ m: AppModel) async {
        h.refreshAuthIfPreviouslyGranted()
        HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: h.auth == .authorized)
        if h.auth == .authorized { await catchUp(h, m) }
    }
    private static func want(_ r: Reach) {
        UserDefaults.standard.set(r.start.timeIntervalSince1970, forKey: HealthKitBridge.readFromKey)
        UserDefaults.standard.set(r.rawValue, forKey: owedKey)
    }
    private static func catchUp(_ h: HealthKitBridge, _ m: AppModel) async {
        let owed = { UserDefaults.standard.object(forKey: owedKey) as? Int }
        // Only one reading runs at a time. The chosen history waits for its turn, or it would just be skipped.
        if owed() != nil { for _ in 0..<240 where h.syncing { try? await Task.sleep(for: .milliseconds(500)) } }
        await HealthSyncRefreshCoordinator.run(sync: {
            let days = owed()
            if await h.sync(days: max(30, days ?? 0)), days == owed() { UserDefaults.standard.removeObject(forKey: owedKey) }
        }, refresh: { await m.refreshAfterAppleHealthSync(authorized: h.auth == .authorized) })
    }
}
