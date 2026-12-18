import SwiftUI

/// A colour from 0 to 255 per channel, so dots can blend from one to another. The app and the widgets share it.
struct RGB: Equatable {
    var r: Double, g: Double, b: Double
    init(_ hex: Int) { r = Double(hex >> 16 & 255); g = Double(hex >> 8 & 255); b = Double(hex & 255) }
    static let blue = RGB(0x6FA0FF), deep = RGB(0x3D6BE0), amber = RGB(0xFFA336), red = RGB(0xFF4A26)
    static let white = RGB(0xE9EEF5), pure = RGB(0xFFFFFF), dim = RGB(0x30353E), slate = RGB(0x9EA7B5)
    static let aim = RGB(0x8C5E2A), mid = RGB(0x7E8794), track = RGB(0x363B45)
    /// The same colour, far in the background.
    var faded: RGB { times(0.36) }
    func times(_ k: Double) -> RGB { var c = self; c.r *= k; c.g *= k; c.b *= k; return c }
    func mix(_ o: RGB, _ t: Double) -> RGB { var c = self; c.r += (o.r - r) * t; c.g += (o.g - g) * t; c.b += (o.b - b) * t; return c }
    var color: Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255) }
    func color(_ a: Double) -> Color { color.opacity(a) }
    static func recovery(_ r: Int) -> RGB { r >= 67 ? white : r >= 34 ? slate : red }
}

/// A score as a ring of light: a glowing arc from the top, clockwise, over dots that fade inwards, and a bright point where it ends.
/// Drawn the same in the app and in the widgets. `box` is the ring itself; the glow reaches a little outside it.
enum RingArt {
    struct Look {
        var col: RGB
        var aim: ClosedRange<Double>?       // a target, as quiet dots just outside the ring
        var soft = true                     // blurred glow; widgets stack lines instead, which costs no memory
        var mono = false                    // tinted and clear widgets: white, told apart by brightness
        var flat = false                    // over a photo: no glow, which shows there as a smudge, and a plain point at the end
        var track: Color?                   // the quiet dots in a colour of their own, for a photo
    }

    /// `p` from 0 to 1, nil when there's nothing yet. `lit` grows the bright point in.
    static func draw(_ c: GraphicsContext, _ box: CGRect, p: Double?, lit: Double, _ o: Look) {
        let D = min(box.width, box.height), k = D / 104, R = D / 2 - 6 * k, cx = box.midX, cy = box.midY
        let f = min(1, max(0, p ?? 0)), col = o.mono ? RGB.pure : o.col, tiny = D < 44
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r) }

        // The track: a quiet circle of small dots where the score hasn't reached.
        var track = Path()
        let nt = Int((2 * .pi * R / (5 * k)).rounded()), tr = max(0.55, 0.85 * k)
        for i in 0..<nt where Double(i) / Double(nt) >= f || p == nil {
            let a = Double(i) / Double(nt) * 2 * .pi - .pi / 2
            track.addEllipse(in: dot(cx + cos(a) * R, cy + sin(a) * R, tr))
        }
        c.fill(track, with: .color(o.track ?? (o.mono ? .white.opacity(0.3) : RGB.track.color)))
        if let aim = o.aim {
            var t = Path()
            let ar = R + 7.5 * k, n = max(1, Int(((aim.upperBound - aim.lowerBound) * 2 * .pi * ar / (4 * k)).rounded()))
            for i in 0...n {
                let a = (aim.lowerBound + (aim.upperBound - aim.lowerBound) * Double(i) / Double(n)) * 2 * .pi - .pi / 2
                t.addEllipse(in: dot(cx + cos(a) * ar, cy + sin(a) * ar, max(0.7, 1.1 * k)))
            }
            c.fill(t, with: .color(o.mono ? .white.opacity(0.45) : RGB.aim.color))
        }
        guard p != nil else { return }
        let end = -Double.pi / 2 + f * 2 * .pi, ex = cx + cos(end) * R, ey = cy + sin(end) * R

        if f > 0.002 {
            // The field: a square grid inside the ring, brightest under the arc, fading inwards and towards the start.
            // Grouped by brightness, so it's a dozen fills and not hundreds.
            if !tiny {
                let g = max(3.4, 5 * k), depth = 22 * k, dr = max(0.75, 1.25 * k), steps = 12
                var paths = [Path](repeating: Path(), count: steps + 1)
                var y = cy - R
                while y <= cy + R {
                    var x = cx - R
                    while x <= cx + R {
                        let dx = x - cx, dy = y - cy, dd = (dx * dx + dy * dy).squareRoot()
                        if dd <= R - 3 * k, dd >= R - depth {
                            var a = atan2(dy, dx) + .pi / 2; if a < 0 { a += 2 * .pi }
                            let af = a / (2 * .pi)
                            if af <= f {
                                let t = 1 - (R - dd) / depth, old = 0.45 + 0.55 * af / max(f, 0.01)
                                let lvl = Int((pow(t, 1.1) * old * Double(steps)).rounded())
                                if lvl > 0 { paths[lvl].addEllipse(in: dot(x, y, dr)) }
                            }
                        }
                        x += g
                    }
                    y += g
                }
                for (i, q) in paths.enumerated() where i > 0 { c.fill(q, with: .color(col.color(Double(i) / Double(steps) * 0.95))) }
            }
            var arc = Path()
            arc.addArc(center: CGPoint(x: cx, y: cy), radius: R, startAngle: .radians(-.pi / 2), endAngle: .radians(end), clockwise: false)
            let line = { (w: CGFloat) in StrokeStyle(lineWidth: w, lineCap: .round) }
            if o.flat {
            } else if o.soft {
                c.drawLayer { l in l.opacity = 0.5; l.addFilter(.blur(radius: 6 * k)); l.stroke(arc, with: .color(col.color), style: line(9 * k)) }
                c.drawLayer { l in l.opacity = 0.7; l.addFilter(.blur(radius: 2 * k)); l.stroke(arc, with: .color(col.color), style: line(4 * k)) }
            } else {
                for (w, a) in [(11.0, 0.07), (8.0, 0.1), (5.5, 0.16), (3.8, 0.3)] { c.stroke(arc, with: .color(col.color(a)), style: line(max(1.2, w * k))) }
            }
            // Darker where it starts, brightest where it ends.
            let stops: [Gradient.Stop] = [.init(color: col.times(0.55).color, location: 0), .init(color: col.color, location: max(0.001, f * 0.85)),
                                          .init(color: col.mix(.pure, o.flat ? 0 : 0.45).color, location: min(1, f + 0.0001)), .init(color: col.times(0.55).color, location: 1)]
            c.stroke(arc, with: .conicGradient(Gradient(stops: stops), center: CGPoint(x: cx, y: cy), angle: .radians(-.pi / 2)), style: line(max(tiny ? 1.4 : 1.6, 2.6 * k)))
        }
        guard lit > 0 else { return }
        let r = (tiny ? max(1.5, 5 * k) : max(2.4, 4.2 * k)) * lit
        if o.flat { c.fill(Path(ellipseIn: dot(ex, ey, r * 0.8)), with: .color(col.color)); return }
        if o.soft {
            c.drawLayer { l in l.opacity = 0.8; l.addFilter(.blur(radius: r * 1.3)); l.fill(Path(ellipseIn: dot(ex, ey, r * 1.6)), with: .color(col.color)) }
            c.drawLayer { l in l.opacity = 0.9; l.addFilter(.blur(radius: r * 0.5)); l.fill(Path(ellipseIn: dot(ex, ey, r)), with: .color(col.color)) }
        } else {
            c.fill(Path(ellipseIn: dot(ex, ey, r * 2.2)), with: .color(col.color(0.18)))
            c.fill(Path(ellipseIn: dot(ex, ey, r * 1.5)), with: .color(col.color(0.35)))
        }
        c.fill(Path(ellipseIn: dot(ex, ey, r)), with: .color(.white))
    }
}
