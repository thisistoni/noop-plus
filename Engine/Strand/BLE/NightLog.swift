import Foundation
#if os(iOS)
import UIKit
#endif

/// Noop addition: a short log of what the strap link did, kept for a week, so a night can be checked the next morning.
///
/// One line for each connect, restore, history sync, alarm message and background launch. Never a reading: no heart
/// rate, no sleep, nothing about the body. The full strap log keeps everything, but rolls over within hours.
@MainActor enum NightLog {
    nonisolated static let keepDays = 7
    nonisolated static let url: URL = {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("NightLog", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(iOS)
        // Written at night with the iPhone locked.
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path)
        #endif
        return dir.appendingPathComponent("noop-night-log.txt")
    }()
    private static let queue = DispatchQueue(label: "noop.nightlog", qos: .utility)
    private static var tidied = false
    nonisolated private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"; return f
    }()

    static func note(_ s: String) {
        var place = "  "
        #if os(iOS)
        place = UIApplication.shared.applicationState == .active ? "fg" : "bg"
        #endif
        let line = "\(stamp.string(from: Date())) \(place) \(s)\n"
        let tidy = !tidied; tidied = true
        queue.async { if tidy { dropOld() }; append(line) }
    }

    nonisolated private static func append(_ line: String) {
        let fm = FileManager.default, data = Data(line.utf8)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: data); return }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd(); try? h.write(contentsOf: data)
    }

    /// Once a launch: lines older than a week go, and the file never grows past a megabyte.
    nonisolated private static func dropOld() {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let cutoff = Date().addingTimeInterval(-Double(keepDays) * 86_400)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).filter { l in
            stamp.date(from: String(l.prefix(26))).map { $0 >= cutoff } ?? false
        }
        while lines.reduce(0, { $0 + $1.utf8.count + 1 }) > 1_000_000 { lines.removeFirst(lines.count / 4 + 1) }
        try? (lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).write(to: url, atomically: true, encoding: .utf8)
    }

    /// A time the way a person reads it, for alarm lines.
    static func clock(_ epoch: Int) -> String { epoch == 0 ? "nothing" : day.string(from: Date(timeIntervalSince1970: TimeInterval(epoch))) }
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE HH:mm:ss"; return f
    }()
}
