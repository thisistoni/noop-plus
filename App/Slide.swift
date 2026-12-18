import SwiftUI

/// Ask comes in from the right like a page that's pushed, and goes back out the same way.
/// The system's tab bar changes pages at once, so the page that was there is kept as a picture while it moves.
@MainActor
final class Slide: ObservableObject {
    static let shared = Slide()
    struct Move: Identifiable { let id = UUID(); let opening: Bool, shot: UIView }
    @Published private(set) var move: Move?
    /// The time of the move, from 0 to 1 at an even pace. Where things are at each moment is `ease`.
    @Published private(set) var t: CGFloat = 1
    /// A spring without bounce (0.42 s), followed for `time` seconds: by then a third of a point is left, and it's stretched by that
    /// little so the move ends exactly in place. SwiftUI's own spring reports its end with six points still to go, which showed as a jerk.
    static let time = 0.6
    static func ease(_ t: CGFloat) -> CGFloat {
        func spring(_ x: Double) -> Double { 1 - (1 + x) * exp(-x) }
        let k = 2 * Double.pi / 0.42 * time
        return t <= 0 ? 0 : t >= 1 ? 1 : spring(k * t) / spring(k)
    }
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
        withTransaction(t) { move = m; self.t = 0 }
        // The start has to be on screen for one frame, or there's nothing to move from.
        DispatchQueue.main.async {
            withAnimation(.linear(duration: Self.time)) { self.t = 1 } completion: { if self.move?.id == m.id { self.move = nil } }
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
        let leaving = slide.move.map { !$0.opening } ?? false, w = Slide.width
        content.modifier(Along(t: slide.t, x: { leaving ? -Slide.aside * w * (1 - $0) : 0 }, dim: { leaving ? Slide.dim * (1 - $0) : 0 }))
    }
}
/// Puts a page where the move is at this moment, and darkens it. Animatable, so it follows `ease` in every frame and not only from end to end.
private struct Along: ViewModifier, Animatable {
    var t: CGFloat
    let x: (CGFloat) -> CGFloat, dim: (CGFloat) -> CGFloat
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func body(content: Content) -> some View {
        let p = Slide.ease(t)
        content.offset(x: x(p)).overlay { Color.black.opacity(dim(p)).ignoresSafeArea().allowsHitTesting(false) }
    }
}

/// What moves, over everything. `ask` is the page as it will stand there: the real one is underneath, where the tab bar is still on its way out.
struct SlideOver<Ask: View>: View {
    @ObservedObject private var slide = Slide.shared
    @ViewBuilder var ask: Ask
    var body: some View {
        ZStack {
            if let m = slide.move {
                let w = Slide.width, t = slide.t
                if m.opening {
                    Shot(view: m.shot).modifier(Along(t: t, x: { -Slide.aside * w * $0 }, dim: { Slide.dim * $0 })).ignoresSafeArea()
                    ask.modifier(Along(t: t, x: { w * (1 - $0) }, dim: { _ in 0 }))
                } else {
                    Shot(view: m.shot).modifier(Along(t: t, x: { w * $0 }, dim: { _ in 0 })).ignoresSafeArea()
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
