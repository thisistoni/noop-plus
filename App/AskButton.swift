import SwiftUI

/// Ask's button stands in the tab bar as the system's search button, but Ask is a page that's pushed and not a tab.
/// The tab bar asks before it changes tabs; for that button the answer is no, and Ask opens. Everything else goes on to SwiftUI.
@MainActor
final class AskButton: NSObject, UITabBarControllerDelegate {
    static let shared = AskButton()
    var open: () -> Void = {}
    private var real: (NSObject & UITabBarControllerDelegate)?      // SwiftUI's own, kept so that what's passed on always has somewhere to go

    /// Takes the place between the tab bar and SwiftUI, if it isn't there. False while there's no tab bar yet.
    @discardableResult func hold() -> Bool {
        func find(_ c: UIViewController?) -> UITabBarController? { (c as? UITabBarController) ?? c?.children.lazy.compactMap(find).first }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let t = find(window?.rootViewController) else { return false }
        if t.delegate !== self { real = t.delegate as? (NSObject & UITabBarControllerDelegate); t.delegate = self }
        return true
    }

    override func responds(to s: Selector!) -> Bool { super.responds(to: s) || (real?.responds(to: s) ?? false) }
    override func forwardingTarget(for s: Selector!) -> Any? { real }
    // SwiftUI builds the tab bar from one page per tab, and the search button's page is the last.
    func tabBarController(_ c: UITabBarController, shouldSelect v: UIViewController) -> Bool {
        if v === c.viewControllers?.last { open(); return false }
        return real?.tabBarController?(c, shouldSelect: v) ?? true
    }
    // In case it's ever built from tabs instead.
    @available(iOS 18.0, *)
    func tabBarController(_ c: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if tab is UISearchTab { open(); return false }
        return real?.tabBarController?(c, shouldSelectTab: tab) ?? true
    }
}
