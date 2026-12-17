import SwiftUI

/// Ask comes in from the right like a page that's pushed, and goes back out the same way.
/// The system's tab bar changes pages at once, so the page that was there is kept as a picture while it moves.
@MainActor
final class Slide: ObservableObject {
    static let shared = Slide()
    struct Move: Identifiable { let id = UUID(); let opening: Bool, shot: UIView }
    @Published private(set) var move: Move?
    /// From 0 to 1 while it moves.
    @Published private(set) var p: CGFloat = 1
    /// How far the page underneath is pushed aside, as a share of the width, and how much it darkens.
    static let aside: CGFloat = 0.3, dim = 0.45
    static var on: Bool { !UIAccessibility.isReduceMotionEnabled }
    static var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }
    static var width: CGFloat { window?.bounds.width ?? 402 }

    /// Called when the tab has changed but the screen still shows the page from before.
    func run(opening: Bool) {
        guard Self.on, let shot = Self.window?.snapshotView(afterScreenUpdates: false) else { move = nil; return }
        let m = Move(opening: opening, shot: shot)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { move = m; p = 0 }
        // The start has to be on screen for one frame, or there's nothing to move from.
        DispatchQueue.main.async {
            withAnimation(.smooth(duration: 0.42)) { self.p = 1 } completion: { if self.move?.id == m.id { self.move = nil } }
        }
    }
}

extension View {
    /// The pages under Ask: pushed a little to the left and darker while Ask lies over them.
    func slidesUnderAsk() -> some View { modifier(Under()) }
}
private struct Under: ViewModifier {
    @ObservedObject private var slide = Slide.shared
    func body(content: Content) -> some View {
        let leaving = slide.move.map { !$0.opening } ?? false, left = 1 - slide.p
        content.offset(x: leaving ? -Slide.aside * Slide.width * left : 0)
            .overlay { Color.black.opacity(leaving ? Slide.dim * left : 0).ignoresSafeArea().allowsHitTesting(false) }
    }
}

/// What moves, over everything. `ask` is the page as it will stand there: the real one is underneath, where the tab bar is still on its way out.
struct SlideOver<Ask: View>: View {
    @ObservedObject private var slide = Slide.shared
    @ViewBuilder var ask: Ask
    var body: some View {
        ZStack {
            if let m = slide.move {
                let w = Slide.width, p = slide.p
                if m.opening {
                    Shot(view: m.shot).offset(x: -Slide.aside * w * p).overlay { Color.black.opacity(Slide.dim * p) }.ignoresSafeArea()
                    ask.offset(x: w * (1 - p))
                } else {
                    Shot(view: m.shot).offset(x: w * p).ignoresSafeArea()
                }
            }
        }
        .id(slide.move?.id).allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct Shot: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.addSubview(view); return v }
    func updateUIView(_ v: UIView, context: Context) {}
}
