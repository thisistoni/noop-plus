import SwiftUI

/// Our sign: dots laid out like the seeds of a sunflower, from sleep blue to training amber.
enum Mark {
    private static let gold = Double.pi * (3 - 5.0.squareRoot())
    /// Seed `i` of `n` in a circle of 1: the angle and the distance from the middle.
    static func seed(_ i: Int, _ n: Int) -> (a: Double, d: Double) { (Double(i) * gold, ((Double(i) + 0.5) / Double(n)).squareRoot()) }

    /// The colour at `x`, from -1 at the left to 1 at the right.
    static func color(_ x: Double, _ light: Double = 1) -> Color {
        let l = (0x6F, 0xA0, 0xFF), m = (0xF1, 0xF2, 0xF5), r = (0xFF, 0xA3, 0x36)
        let t = min(1, abs(x) * 1.08), e = x < 0 ? l : r
        func c(_ a: Int, _ b: Int) -> Double { (Double(a) + Double(b - a) * t) / 255 * light }
        return Color(.sRGB, red: c(m.0, e.0), green: c(m.1, e.1), blue: c(m.2, e.2))
    }
}

/// The sign standing still, as on the app's icon.
struct MarkView: View {
    var seeds = 72, plain = false
    var body: some View {
        Canvas { c, s in
            let R = min(s.width, s.height) / 2 * 0.9
            for i in 0..<seeds {
                let (a, d) = Mark.seed(i, seeds), x = cos(a + 0.35) * d, y = sin(a + 0.35) * d
                let r = R * (0.026 + 0.076 * pow(d, 1.25)) * (72 / Double(seeds)).squareRoot()
                c.fill(Path(ellipseIn: CGRect(x: s.width / 2 + x * R - r, y: s.height / 2 + y * R - r, width: 2 * r, height: 2 * r)), with: .color(plain ? .white : Mark.color(x)))
            }
        }
    }
}
