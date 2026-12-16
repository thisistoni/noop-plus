import SwiftUI

/// A heart made of dots that beats as fast as yours does. It lies still when nothing comes in.
struct Beat: View {
    let bpm: Int?
    var size: CGFloat = 26
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var clock = Clock()
    private static let shape = [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."].map(Array.init)

    /// Keeps its place in the beat when the rate changes, so it never jumps.
    private final class Clock {
        private var phase = 0.0, last = 0.0
        func at(_ t: Double, _ bpm: Int) -> Double { if last > 0 { phase += min(0.1, t - last) * Double(bpm) / 60 }; last = t; return phase.truncatingRemainder(dividingBy: 1) }
    }
    /// A heart knocks twice: once hard, and once softer right after.
    private static func knock(_ t: Double, _ f: Double) -> Double { t < 0 ? 0 : f * exp(-t * 9) * min(1, t * 40) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: calm || bpm == nil)) { tl in
            Canvas { c, s in
                let p = bpm.map { calm ? 0 : clock.at(tl.date.timeIntervalSinceReferenceDate, $0) }
                let u = s.width / 7
                for (y, l) in Self.shape.enumerated() { for (x, k) in l.enumerated() where k == "X" {
                    let d = hypot(Double(x) - 3, Double(y) - 2) / 4                 // it spreads from the middle
                    let hit: Double = p.map { Self.knock($0 - d * 0.09, 1) + Self.knock($0 - 0.22 - d * 0.09, 0.5) } ?? 0
                    let r: CGFloat = u * (p == nil ? 0.22 : 0.31 + 0.2 * hit), cx: CGFloat = (CGFloat(x) + 0.5) * u, cy: CGFloat = (CGFloat(y) + 0.5) * u + s.height / 2 - 3 * u
                    let lit = C.runDown.opacity(calm ? 1 : 0.55 + 0.45 * min(1, hit * 1.3))
                    c.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)), with: .color(p == nil ? C.faint : lit))
                } }
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}
