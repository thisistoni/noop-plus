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

    static let heart = Path { p in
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

/// A reading's icon, in its own colour, before its name. Same grid and line as the tab bar.
struct SignalIcon: View {
    let s: Signal
    var size: CGFloat = 20
    var body: some View {
        Canvas { c, z in
            c.scaleBy(x: z.width / 24, y: z.height / 24)
            c.stroke(Self.path(s), with: .color(s.tint.color), style: .init(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
    private static func path(_ s: Signal) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        var p = Path()
        switch s {
        case .hrv:
            p.addLines([pt(2, 13), pt(5.2, 13), pt(6.8, 7.5), pt(9, 17.5), pt(10.6, 13), pt(13.6, 13), pt(14.9, 8.5), pt(16.8, 17), pt(18.2, 13), pt(22, 13)])
        case .rhr:
            p = IconView.heart
        case .resp:
            p.move(to: pt(3, 8.5)); p.addLine(to: pt(13.5, 8.5))
            p.addArc(center: pt(13.5, 5.75), radius: 2.75, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: true)
            p.move(to: pt(3, 12.5)); p.addLine(to: pt(18.5, 12.5))
            p.addArc(center: pt(18.5, 15.25), radius: 2.75, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: false)
            p.move(to: pt(3, 16.5)); p.addLine(to: pt(9.5, 16.5))
        case .temp:
            p.move(to: pt(9.75, 14.2)); p.addLine(to: pt(9.75, 5.25))
            p.addArc(center: pt(12, 5.25), radius: 2.25, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            p.addLine(to: pt(14.25, 14.2))
            p.addArc(center: pt(12, 17.806), radius: 4.25, startAngle: .degrees(-58.04), endAngle: .degrees(238.04), clockwise: false)
            p.closeSubpath()
            p.move(to: pt(12, 10.5)); p.addLine(to: pt(12, 16.5))
        case .ox:
            p.move(to: pt(12, 3.2)); p.addCurve(to: pt(18.2, 14.1), control1: pt(15.6, 7.5), control2: pt(18.2, 10.8))
            p.addArc(center: pt(12, 14.1), radius: 6.2, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            p.addCurve(to: pt(12, 3.2), control1: pt(5.8, 10.8), control2: pt(8.4, 7.5)); p.closeSubpath()
            p.move(to: pt(9.2, 14.4)); p.addArc(center: pt(12, 14.4), radius: 2.8, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        case .steps:
            p.move(to: pt(2.8, 7.4)); p.addLine(to: pt(2.8, 16.5)); p.addLine(to: pt(19.4, 16.5))
            p.addArc(center: pt(19.65, 14.125), radius: 2.39, startAngle: .degrees(96), endAngle: .degrees(-84), clockwise: true)
            for q in [pt(14.8, 10.6), pt(12.1, 6), pt(9.8, 6), pt(8.9, 7.9), pt(5.4, 7.9)] { p.addLine(to: q) }; p.closeSubpath()
            p.move(to: pt(2.8, 19.6)); p.addLine(to: pt(21.2, 19.6))
            p.move(to: pt(10.4, 9.9)); p.addLine(to: pt(12.1, 9))
            p.move(to: pt(11.7, 11.9)); p.addLine(to: pt(13.4, 11))
        }
        return p
    }
}
