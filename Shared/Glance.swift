import ActivityKit
import AppIntents
import SwiftUI

/// What the widgets show. The app writes it, the widgets only read it.
struct Glance: Codable, Equatable {
    var day = ""                        // the day it is about, "2026-12-16"
    var recovery: Int?, sleep: Int?, strain: Int?
    var aim: Int?, aimTo: Int?          // the strain that suits today, from and to
    var asleep: Double?                 // minutes
    var head = ""                       // "Recovered. Go hard today."
    var battery: Int?
    var bed: Int?                       // minutes after midnight
    var heart: [Int] = []               // average per hour over the last 24 hours, 0 where there is none
    var low: Int?, high: Int?
    var until = 0                       // when the last of those hours ends
    var slept: Slept?                   // the newest night, kept when the day turns so the sleep widget can show it as old
    var log: [Logged]?                  // the first things on the list, and how often each was logged on `logDay`
    var logDay: String?

    struct Logged: Codable, Equatable { let tag: String; var n = 0 }

    struct Slept: Codable, Equatable {
        var day = ""                    // the day the night belongs to
        var score: Int?
        var asleep = 0.0                // minutes
        var from = 0, to = 0            // in bed, as seconds since 1970
        var stages = ""                 // the night in 44 slices: W awake, R REM, L light, D deep
        /// About last night, as the app would show it at that time.
        func fresh(_ d: Date) -> Bool { day == Glance.key(d) || day == Glance.key(d.addingTimeInterval(-4 * 3600)) }
    }

    // Kept in a keychain group instead of an app group: it needs no registration, so it works for everyone who signs the app themselves.
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "glance", kSecAttrAccount: "glance",
                                                kSecAttrAccessGroup: Bundle.main.object(forInfoDictionaryKey: "SharedKeychain") as? String ?? ""]
    static func load() -> Glance? {
        #if targetEnvironment(simulator)
        return (try? Data(contentsOf: URL(filePath: "/tmp/noopplus-glance.json"))).flatMap { try? JSONDecoder().decode(Glance.self, from: $0) }
        #else
        var out: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess else { return nil }
        return (out as? Data).flatMap { try? JSONDecoder().decode(Glance.self, from: $0) }
        #endif
    }
    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        #if targetEnvironment(simulator)
        try? d.write(to: URL(filePath: "/tmp/noopplus-glance.json"))
        #else
        // Readable while the phone is locked, which is when the lock screen asks.
        let v: [CFString: Any] = [kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(Self.item as CFDictionary, v as CFDictionary) == errSecItemNotFound { SecItemAdd(Self.item.merging(v) { $1 } as CFDictionary, nil) }
        #endif
    }

    /// What there is to show at a time. Late in the night yesterday still counts, and in the morning it waits for the new day.
    func at(_ d: Date) -> Glance {
        if day == Self.key(d) || day == Self.key(d.addingTimeInterval(-4 * 3600)) { return self }
        var g = Glance(); g.battery = battery; g.bed = bed; g.head = "Your night isn’t in yet."; g.slept = slept; g.log = log; g.logDay = logDay
        if Double(until) > d.timeIntervalSince1970 - 12 * 3600 { g.heart = heart; g.low = low; g.high = high; g.until = until }
        return g
    }
    /// The log at a time: the counts of that calendar day, with what the app hasn't taken in yet.
    func log(at d: Date, _ waiting: [LogQueue]) -> [Logged] {
        let k = Self.key(d), more = waiting.filter { Self.key(Date(timeIntervalSince1970: $0.at)) == k }
        return (log ?? []).map { l in Logged(tag: l.tag, n: (logDay == k ? l.n : 0) + more.filter { $0.tag == l.tag }.count) }
    }
    static func key(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static let sample = Glance(day: key(Date()), recovery: 72, sleep: 84, strain: 31, aim: 67, aimTo: 86, asleep: 462, head: "Recovered. Go hard today.", battery: 80, bed: 23 * 60,
                               heart: [58, 55, 54, 53, 55, 57, 62, 74, 81, 78, 76, 80, 88, 84, 79, 77, 92, 128, 96, 82, 78, 74, 70, 66], low: 49, high: 152, until: Int(Date().timeIntervalSince1970),
                               slept: Slept(day: key(Date()), score: 84, asleep: 409, from: Int(Date().timeIntervalSince1970) - 37_000, to: Int(Date().timeIntervalSince1970) - 11_000,
                                            stages: "LLDDDDDLLLRRLLDDDLLLRRRLLLDLLLWRRRLLLLRRRLLW"),
                               log: [.init(tag: "Coffee", n: 2), .init(tag: "Alcohol"), .init(tag: "Big meal", n: 1), .init(tag: "Sauna"), .init(tag: "Cold shower"), .init(tag: "Stress")], logDay: key(Date()))
}

/// The running workout, on the lock screen and in the Dynamic Island.
struct WorkoutAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var bpm: Int?
        var zone = 0
        var strain = 0
        var since = Date()              // start, moved on by every pause, so the clock can run by itself
        var paused: Double?             // seconds done when it was paused
        var far: String?                // "3.42 km"
    }
    var sport: String
}

/// Pause and go on, right from the lock screen. Runs inside the app.
struct PauseWorkout: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or continue the workout"
    static let isDiscoverable = false
    @MainActor static var act: () -> Void = {}
    @MainActor func perform() async throws -> some IntentResult { Self.act(); return .result() }
}

/// Opens the app at a page. Used by the buttons in Control Center.
struct OpenPlace: AppIntent {
    static let title: LocalizedStringResource = "Open Noop+"
    static let isDiscoverable = false
    static let openAppWhenRun = true
    @Parameter(title: "Page") var place: String
    init() {}
    init(_ p: Place) { place = p.rawValue }
    @MainActor static var act: (Place) -> Void = { _ in }
    @MainActor func perform() async throws -> some IntentResult { if let p = Place(rawValue: place) { Self.act(p) }; return .result() }
}

/// Where a widget, a notification or a shortcut leads.
enum Place: String {
    case today, sleep, training, body, ask, recovery, workout, detected, week, strap, ecg, breathe, moments, notifications, log
    var url: URL { URL(string: "noopplus://\(rawValue)")! }
}
