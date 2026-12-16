#if os(iOS)
import Foundation

extension AppModel {
    /// Waits for a strap that can take commands. Shortcuts can start the app in the background, where the link is still coming up.
    static func readyStrap(_ seconds: Int = 20) async -> AppModel? {
        for _ in 0..<seconds * 2 {
            if let m = shared, m.live.connected, m.live.encryptedBond { return m }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }
}
#endif
