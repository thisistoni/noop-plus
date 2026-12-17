import SwiftUI

/// Covers the app until there's something to see. Our sign is already on the launch screen at the same place and size.
/// It starts to breathe while the history is read, and opens up.
struct Opening: View {
    @EnvironmentObject private var store: DayStore
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var since = Date()
    @State private var left: Date?
    @State private var gone = false
    private static let least = 0.3, part = 0.5

    var body: some View {
        if !gone {
            TimelineView(.animation) { t in
                let a = t.date.timeIntervalSince(since), b = left.map { t.date.timeIntervalSince($0) / Self.part } ?? 0
                Canvas { c, s in draw(c, s, a, max(0, min(1, b))) }
                    .background(Color.black.opacity(1 - ease(max(0, min(1, b * 1.15)))))
            }
            .ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(left == nil)
            .task { await wait() }
        }
    }

    private func wait() async {
        since = Date(); let start = Date()
        while !store.loaded, Date().timeIntervalSince(start) < 10 { try? await Task.sleep(for: .milliseconds(40)) }
        // The heart rate of today comes right after. Worth a moment, but not more.
        let read = Date()
        while store.today.map({ store.details[$0.key] == nil }) ?? false, Date().timeIntervalSince(read) < 1.2 { try? await Task.sleep(for: .milliseconds(40)) }
        let rest = Self.least - Date().timeIntervalSince(since)
        if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
        left = Date(); Curtain.shared.open = true
        try? await Task.sleep(for: .seconds(Self.part + 0.05))
        gone = true
    }
    private func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }

    private func draw(_ c: GraphicsContext, _ s: CGSize, _ a: Double, _ b: Double) {
        let n = 72, R = 46.0, out = calm ? 0 : b * b * 2.6
        for i in 0..<n {
            let (angle, d) = Mark.seed(i, n)
            let breath = calm ? 1 : 1 + 0.035 * min(1, a * 1.5) * sin(a * 3.2 - d * 2.4)
            let turn = angle + 0.35 + b * b * 0.5, far = d * breath * R * (1 + out * (0.6 + d))
            let r = R * (0.026 + 0.076 * pow(d, 1.25)) * (1 + out * 0.5)
            guard r > 0.1 else { continue }
            var g = c; g.opacity = 1 - ease(b)
            g.fill(Path(ellipseIn: CGRect(x: s.width / 2 + cos(turn) * far - r, y: s.height / 2 + sin(turn) * far - r, width: 2 * r, height: 2 * r)), with: .color(Mark.color(cos(angle + 0.35) * d)))
        }
    }
}
