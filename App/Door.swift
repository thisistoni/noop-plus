import SwiftUI
import UIKit

/// Brings someone to the right page, from a widget, a notification, a shortcut or the menu on the app's icon.
@MainActor final class Door: ObservableObject {
    static let shared = Door()
    @Published var open: Place?
    var sport: String?           // for a workout that should start right away
    var question: String?        // for Ask
    /// Today's log, from the evening reminder: the thing to ask the time of ("" only shows the log), from its usual time.
    struct LogAsk: Equatable { let tag: String; let at: Date? }
    @Published var log: LogAsk?
    func go(_ p: Place) { open = nil; open = p }
    func go(_ u: URL) { if u.scheme == "noopplus", let p = u.host().flatMap(Place.init) { go(p) } }
}

/// Only here because iOS still hands the icon's menu to a scene delegate, and says why the app was started.
final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let why = o?[.bluetoothCentrals] != nil ? " by Bluetooth" : o?[.location] != nil ? " by location" : ""
        NightLog.note("app launch\(a.applicationState == .background ? " in the background" : "")\(why)")
        return true
    }
    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let i = options.shortcutItem { Task { @MainActor in SceneDelegate.open(i) } }
        let c = UISceneConfiguration(name: nil, sessionRole: s.role); c.delegateClass = SceneDelegate.self
        return c
    }
}
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    @MainActor static func open(_ i: UIApplicationShortcutItem) { if let p = Place(rawValue: i.type) { if p == .moments { AppModel.shared?.markMoment() }; Door.shared.go(p) } }
    func windowScene(_ s: UIWindowScene, performActionFor i: UIApplicationShortcutItem) async -> Bool { await Self.open(i); return true }
}
