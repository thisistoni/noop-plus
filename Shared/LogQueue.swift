import AppIntents
import Foundation

/// What was logged outside of the app (the widget, Siri, Shortcuts), until the app takes it in: it may not be running then.
/// One keychain item each, like `Glance`, so two taps at the same time can't overwrite each other.
struct LogQueue: Codable, Equatable {
    var id = UUID().uuidString
    let tag: String
    let at: Double                      // seconds since 1970

    static let note = "noopplus.logged"
    private static let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "log-queue",
                                                kSecAttrAccessGroup: Bundle.main.object(forInfoDictionaryKey: "SharedKeychain") as? String ?? ""]
    #if targetEnvironment(simulator)
    private static let dir = URL(filePath: "/tmp/noopplus-log")
    #endif

    /// Keeps it and tells the app, should it be running. False when it couldn't be kept.
    @discardableResult static func add(_ tag: String, at: Date = Date()) -> Bool {
        let q = LogQueue(tag: tag, at: at.timeIntervalSince1970)
        guard let d = try? JSONEncoder().encode(q) else { return false }
        #if targetEnvironment(simulator)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard (try? d.write(to: dir.appending(path: q.id))) != nil else { return false }
        #else
        // Can be written while the phone is locked, once it has been unlocked since it was started.
        let v: [CFString: Any] = [kSecAttrAccount: q.id, kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        guard SecItemAdd(base.merging(v) { $1 } as CFDictionary, nil) == errSecSuccess else { return false }
        #endif
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(note as CFString), nil, nil, true)
        return true
    }
    static func all() -> [LogQueue] {
        #if targetEnvironment(simulator)
        let d = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).compactMap { try? Data(contentsOf: $0) }
        #else
        var out: CFTypeRef?
        guard SecItemCopyMatching(base.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 } as CFDictionary, &out) == errSecSuccess else { return [] }
        let d = out as? [Data] ?? []
        #endif
        return d.compactMap { try? JSONDecoder().decode(LogQueue.self, from: $0) }.sorted { $0.at < $1.at }
    }
    static func remove(_ q: LogQueue) {
        #if targetEnvironment(simulator)
        if UUID(uuidString: q.id) != nil { try? FileManager.default.removeItem(at: dir.appending(path: q.id)) }
        #else
        SecItemDelete(base.merging([kSecAttrAccount: q.id]) { $1 } as CFDictionary)
        #endif
    }
}

/// A tap in the widget. iOS runs it next to the widget and draws the widget again after it.
struct LogThing: AppIntent {
    static let title: LocalizedStringResource = "Log it"
    static let isDiscoverable = false
    @Parameter(title: "What") var tag: String
    init() {}
    init(_ t: String) { tag = t }
    func perform() async throws -> some IntentResult { LogQueue.add(tag); return .result() }
}
