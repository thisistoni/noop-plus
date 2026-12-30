import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Keeps long work under iOS's processor limit for apps in the background: after each stretch of work it rests as long as
/// the stretch took, so half a core at most. In front of the user it doesn't rest at all.
final class BackgroundPace {
    private var since = ProcessInfo.processInfo.systemUptime
    private let hidden: () -> Bool, sleep: (TimeInterval) -> Void

    init(hidden: @escaping () -> Bool = BackgroundPace.isHidden, sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.hidden = hidden; self.sleep = sleep
    }
    func rest() {
        // Not longer than half a minute: the time an app was suspended counts as work here.
        let took = min(30, ProcessInfo.processInfo.systemUptime - since)
        if took > 0, hidden() { sleep(took) }
        since = ProcessInfo.processInfo.systemUptime
    }
    static func isHidden() -> Bool {
        #if canImport(UIKit)
        // Never waits for the main thread from itself.
        let ask = { MainActor.assumeIsolated { UIApplication.shared.applicationState == .background } }
        return Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask)
        #else
        return false
        #endif
    }
}
