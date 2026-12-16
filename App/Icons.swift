import SwiftUI

/// The icons of the tab bar, drawn on a 24 point grid with one line width. The chosen one is filled.
enum Icon: String, CaseIterable {
    case today, sleep, training, body

    @MainActor private static var made: [String: Image] = [:]
    /// As an image, which is what the system's tab bar wants.
    @MainActor func image(_ on: Bool) -> Image {
        if let i = Self.made["\(rawValue)\(on)"] { return i }
        let r = ImageRenderer(content: IconView(icon: self, on: on)); r.scale = 3
        guard let c = r.cgImage else { return Image(systemName: "circle") }
        let i = Image(decorative: c, scale: 3).renderingMode(.template)
        Self.made["\(rawValue)\(on)"] = i
        return i
    }
}

struct IconView: View {
    let icon: Icon, on: Bool
    var body: some View { Canvas { c, _ in draw(&c) }.frame(width: 26, height: 26) }

    private static let heart = Path { p in
        p.move(to: .init(x: 12, y: 20.6))
        p.addCurve(to: .init(x: 2.4, y: 8.9), control1: .init(x: 7.2, y: 17.4), control2: .init(x: 2.4, y: 13.6))
        p.addCurve(to: .init(x: 7.5, y: 3.6), control1: .init(x: 2.4, y: 5.8), control2: .init(x: 4.6, y: 3.6))
        p.addCurve(to: .init(x: 12, y: 6.2), control1: .init(x: 9.4, y: 3.6), control2: .init(x: 11, y: 4.6))
        p.addCurve(to: .init(x: 16.5, y: 3.6), control1: .init(x: 13, y: 4.6), control2: .init(x: 14.6, y: 3.6))
        p.addCurve(to: .init(x: 21.6, y: 8.9), control1: .init(x: 19.4, y: 3.6), control2: .init(x: 21.6, y: 5.8))
        p.addCurve(to: .init(x: 12, y: 20.6), control1: .init(x: 21.6, y: 13.6), control2: .init(x: 16.8, y: 17.4))
        p.closeSubpath()
    }
    private static let moon = Path { p in
        p.move(to: .init(x: 10.2, y: 3.2))
        p.addCurve(to: .init(x: 20.8, y: 14.4), control1: .init(x: 8.2, y: 10), control2: .init(x: 13.8, y: 16.2))
        p.addCurve(to: .init(x: 12, y: 21), control1: .init(x: 19.7, y: 18.2), control2: .init(x: 16.2, y: 21))
        p.addCurve(to: .init(x: 3, y: 12), control1: .init(x: 7, y: 21), control2: .init(x: 3, y: 17))
        p.addCurve(to: .init(x: 10.2, y: 3.2), control1: .init(x: 3, y: 7.6), control2: .init(x: 6.1, y: 4))
        p.closeSubpath()
    }
    private static func line(_ q: [(CGFloat, CGFloat)]) -> Path { Path { p in p.addLines(q.map { CGPoint(x: $0.0, y: $0.1) }) } }
    private static func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path { p in
            p.move(to: .init(x: x, y: y - r))
            for (dx, dy) in [(1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0)] as [(CGFloat, CGFloat)] { p.addQuadCurve(to: .init(x: x + dx * r, y: y + dy * r), control: .init(x: x, y: y)) }
        }
    }

    private func draw(_ c: inout GraphicsContext) {
        c.translateBy(x: 1, y: 1)
        let ink = GraphicsContext.Shading.color(.white), pen = StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
        /// Drawn as a line, or cut out of the filled shape.
        func inside(_ p: Path, _ w: CGFloat = 1.75) {
            var c = c
            if on { c.blendMode = .destinationOut }
            c.stroke(p, with: ink, style: .init(lineWidth: on ? w + 0.15 : w, lineCap: .round, lineJoin: .round))
        }
        func shape(_ p: Path) { c.stroke(p, with: ink, style: pen); if on { c.fill(p, with: ink) } }
        switch icon {
        case .today:
            // The three scores, in a ring.
            shape(Path(ellipseIn: .init(x: 2.9, y: 2.9, width: 18.2, height: 18.2)))
            inside(Self.line([(8.1, 12.6), (8.1, 15.6)]), 2); inside(Self.line([(12, 8.2), (12, 15.6)]), 2); inside(Self.line([(15.9, 10.6), (15.9, 15.6)]), 2)
        case .sleep:
            shape(Self.moon); c.fill(Self.star(17.6, 6.4, 3.9), with: ink)
        case .training:
            c.translateBy(x: 12, y: 12); c.rotate(by: .degrees(-45)); c.translateBy(x: -12, y: -12)
            c.stroke(Self.line([(8.4, 12), (15.6, 12)]), with: ink, style: pen)
            for m in [false, true] {
                var c = c
                if m { c.translateBy(x: 24, y: 0); c.scaleBy(x: -1, y: 1) }
                let big = Path(roundedRect: .init(x: 4.6, y: 5.9, width: 3.8, height: 12.2), cornerRadius: 1.7)
                c.stroke(big, with: ink, style: pen); if on { c.fill(big, with: ink) }
                c.stroke(Self.line([(1.4, 9.6), (1.4, 14.4)]), with: ink, style: pen)
            }
        case .body:
            shape(Self.heart); inside(Self.line([(5.6, 11.6), (8.7, 11.6), (10.6, 8.6), (13.2, 14.8), (15, 11.6), (18.4, 11.6)]), 1.6)
        }
    }
}
