import SwiftUI

/// One dot's place in a chart.
struct Dot: Equatable {
    var x: CGFloat, y: CGFloat, r: CGFloat, c: RGB
    var delay: Double = 0
    /// Drawn as a ring, for what's only expected.
    var ring = false
}
/// A chart made of dots. They appear where they belong, and travel when the values change.
/// Every dot has its own spring, so the clock only runs until they have all come to rest.
struct Dots: View {
    let token: AnyHashable
    let make: (CGSize) -> [Dot]
    var under: ((GraphicsContext, CGSize, [CGPoint]) -> Void)?
    @State private var sim = Sim()
    @State private var moving = true
    @State private var run = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    init<T: Hashable>(_ token: T, under: ((GraphicsContext, CGSize, [CGPoint]) -> Void)? = nil,
                      _ make: @escaping (CGSize) -> [Dot]) {
        self.token = AnyHashable(token); self.make = make; self.under = under
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: !moving)) { tl in
                Canvas { ctx, size in
                    sim.step(to: tl.date.timeIntervalSinceReferenceDate)
                    // Room around the edge, so a dot on the border isn't cut.
                    ctx.translateBy(x: 8, y: 8)
                    let s = CGSize(width: size.width - 16, height: size.height - 16)
                    under?(ctx, s, sim.p.map { CGPoint(x: $0.x, y: $0.y) })
                    for p in sim.p where p.r > 0.25 {
                        let o = CGRect(x: p.x - p.r, y: p.y - p.r, width: 2 * p.r, height: 2 * p.r), c = Color(.sRGB, red: p.c.r / 255, green: p.c.g / 255, blue: p.c.b / 255)
                        if p.to.ring { ctx.stroke(Path(ellipseIn: o.insetBy(dx: 0.8, dy: 0.8)), with: .color(c), lineWidth: min(1.7, p.r * 0.45)) } else { ctx.fill(Path(ellipseIn: o), with: .color(c)) }
                    }
                }
                .padding(-8)
            }
            .onAppear { go(geo.size, first: sim.p.isEmpty) }
            .onChange(of: token) { go(geo.size, first: false) }
            .onChange(of: geo.size) { go(geo.size, first: false) }
            .task(id: run) {
                try? await Task.sleep(for: .seconds(2.2))
                if !Task.isCancelled { sim.rest(); moving = false }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func go(_ size: CGSize, first: Bool) {
        guard size.width > 0 else { return }
        sim.set(make(size), first: first, calm: calm)
        moving = true; run += 1
    }

    final class Sim {
        struct P { var x, y, r, vx, vy: CGFloat; var c: RGB; var to: Dot; var wait: Double }
        var p: [P] = []
        private var start = 0.0, last = 0.0, owed = 0.0

        func set(_ dots: [Dot], first: Bool, calm: Bool) {
            start = 0; last = 0; owed = 0
            p = dots.enumerated().map { i, d in
                if calm { return P(x: d.x, y: d.y, r: d.r, vx: 0, vy: 0, c: d.c, to: d, wait: 0) }
                guard !first, i < p.count else { return P(x: d.x, y: d.y, r: 0, vx: 0, vy: 0, c: d.c, to: d, wait: first ? d.delay : 0) }
                var q = p[i]; q.to = d; q.wait = 0; return q
            }
        }
        func rest() { for i in p.indices { p[i].x = p[i].to.x; p[i].y = p[i].to.y; p[i].r = p[i].to.r; p[i].c = p[i].to.c } }

        func step(to now: Double) {
            if start == 0 { start = now; last = now }
            owed += min(0.05, now - last); last = now
            let t = now - start
            while owed >= 1 / 60 {
                owed -= 1 / 60
                for i in p.indices where t >= p[i].wait {
                    var q = p[i]
                    q.vx = (q.vx + (q.to.x - q.x) * 0.07) * 0.76; q.vy = (q.vy + (q.to.y - q.y) * 0.07) * 0.76
                    q.x += q.vx; q.y += q.vy; q.r += (q.to.r - q.r) * 0.17
                    q.c.r += (q.to.c.r - q.c.r) * 0.14; q.c.g += (q.to.c.g - q.c.g) * 0.14; q.c.b += (q.to.c.b - q.c.b) * 0.14
                    p[i] = q
                }
            }
        }
    }
}

/// Sideways drags read the chart, up and down still scrolls the page. A tap reads it too, or does `tap` when given.
/// `spot` gets the point itself, for a chart read in two directions; `move` then only hears when the finger lifts.
struct Scrub: UIViewRepresentable {
    var tap: (() -> Void)?
    var spot: ((CGPoint) -> Void)?
    let move: (CGFloat?) -> Void
    func makeCoordinator() -> Co { Co(move) }
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Co.pan)); pan.delegate = context.coordinator
        v.addGestureRecognizer(pan)
        v.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Co.tap)))
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.move = move; context.coordinator.onTap = tap; context.coordinator.spot = spot }

    final class Co: NSObject, UIGestureRecognizerDelegate {
        var move: (CGFloat?) -> Void
        var onTap: (() -> Void)?
        var spot: ((CGPoint) -> Void)?
        init(_ m: @escaping (CGFloat?) -> Void) { move = m }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began, .changed: if let spot { spot(g.location(in: g.view)) } else { move(g.location(in: g.view).x / max(1, g.view?.bounds.width ?? 1)) }
            default: move(nil)
            }
        }
        @objc func tap(_ g: UITapGestureRecognizer) {
            if let onTap { onTap() } else if let spot { spot(g.location(in: g.view)) } else { move(g.location(in: g.view).x / max(1, g.view?.bounds.width ?? 1)) }
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return true }
            let v = p.velocity(in: p.view); return abs(v.x) > abs(v.y)
        }
    }
}
