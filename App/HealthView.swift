import SwiftUI

/// Apple Health, both ways. Nothing is read or written before someone connects it here.
struct HealthView: View {
    @EnvironmentObject private var health: HealthKitBridge
    @EnvironmentObject private var model: AppModel
    @State private var year = false

    var body: some View {
        Page { BackHeader("Back") } content: {
            PageTitle("Apple Health", health.auth == .authorized ? "Connected." : "Connect it to share your readings in both directions.").padding(.bottom, 14)
            Row("What goes to Health", "Sleep, heart rate, HRV, breathing rate, blood oxygen and workouts from your strap", first: true)
            Row("What comes from Health", "Steps, weight, and nights and workouts other apps recorded")
            if health.auth == .authorized {
                Row("Last synced", health.syncing ? "Working on it now" : "Every time you open Noop+", value: health.lastSync.map { Fmt.string($0, "HH:mm") } ?? "–")
                Row("Read the last 12 months", year ? "Working on it, this can take a minute" : "Once, for everything before today") { run(365) }.disabled(health.syncing || year)
                Text("To change what’s shared, open Health, tap your picture, then Apps.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            } else {
                Text(note).font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).frame(minHeight: 42, alignment: .topLeading).padding(.top, 12)
                Button("Connect Apple Health") { Haptic.tick(); Task { await HealthLink.connect(health, model) } }.buttonStyle(Big())
                    .disabled(health.auth == .unavailable || health.auth == .entitlementMissing).padding(.top, 10)
            }
            if let e = health.lastError { Text(e).font(.g(15)).foregroundStyle(C.amber).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
        }
    }
    private var note: String {
        switch health.auth {
        case .unavailable: "Apple Health isn’t available on this device."
        case .entitlementMissing: "This copy of Noop+ was signed without Health access."
        case .denied: "Access is off. Turn it on in the Health app: tap your picture, then Apps, then Noop+."
        default: "iOS asks what you want to share. You can pick only some of it."
        }
    }
    private func run(_ days: Int) { year = true; Task { await HealthLink.sync(health, model, days: days); year = false } }
}

@MainActor enum HealthLink {
    static func connect(_ h: HealthKitBridge, _ m: AppModel) async {
        await h.requestAuthorization()
        HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: h.auth == .authorized)
        if h.auth == .authorized { await sync(h, m, days: 30) }
    }
    /// On every opening, once connected. Does nothing before that.
    static func resume(_ h: HealthKitBridge, _ m: AppModel) async {
        h.refreshAuthIfPreviouslyGranted()
        HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: h.auth == .authorized)
        if h.auth == .authorized { await sync(h, m, days: 30) }
    }
    static func sync(_ h: HealthKitBridge, _ m: AppModel, days: Int) async {
        await HealthSyncRefreshCoordinator.run(sync: { await h.sync(days: days) }, refresh: { await m.refreshAfterAppleHealthSync(authorized: h.auth == .authorized) })
    }
}
