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
    static let moon = Path { p in
        p.move(to: .init(x: 10.2, y: 3.2))
        p.addCurve(to: .init(x: 20.8, y: 14.4), control1: .init(x: 8.2, y: 10), control2: .init(x: 13.8, y: 16.2))
        p.addCurve(to: .init(x: 12, y: 21), control1: .init(x: 19.7, y: 18.2), control2: .init(x: 16.2, y: 21))
        p.addCurve(to: .init(x: 3, y: 12), control1: .init(x: 7, y: 21), control2: .init(x: 3, y: 17))
        p.addCurve(to: .init(x: 10.2, y: 3.2), control1: .init(x: 3, y: 7.6), control2: .init(x: 6.1, y: 4))
        p.closeSubpath()
    }
    private static func line(_ q: [(CGFloat, CGFloat)]) -> Path { Path { p in p.addLines(q.map { CGPoint(x: $0.0, y: $0.1) }) } }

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
            shape(Self.moon)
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

/// Our own small drawings for sports, sleep and what was logged. Same grid and line as the tab bar.
enum Glyph: String, CaseIterable {
    case run, walk, hike, bike, swim, paddle, strength, hiit, yoga, racket, ball, fight, snow, golf, dance, any
    case moon, sun, cup, glass, drop, meal, heat, tense, mark

    /// The drawing for a sport, by the words in its name. Anything without one of its own gets the flame.
    static func sport(_ name: String) -> Glyph {
        let s = name.lowercased()
        func has(_ w: String...) -> Bool { w.contains { s.contains($0) } }
        if has("golf") { return .golf }
        if has("cycl", "bik", "spinning") { return .bike }
        if has("run") { return .run }
        if has("walk", "rucking") { return .walk }
        if has("hik", "climb", "snowshoe") { return .hike }
        if has("swim", "water polo", "scuba", "surf") { return .swim }
        if has("row", "kayak", "paddle", "sailing", "kite") { return .paddle }
        if has("strength", "weight", "bodybuild", "powerlift", "crossfit", "calisthenics", "boot camp") { return .strength }
        if has("hiit", "jump rope", "stair", "elliptical") { return .hiit }
        if has("yoga", "pilates", "stretch", "meditat", "ballet", "gymnast") { return .yoga }
        if has("tennis", "padel", "squash", "badminton", "pickleball", "racquet") { return .racket }
        if has("box", "martial", "judo", "jitsu", "fencing") { return .fight }
        if has("ski", "snowboard", "ice skating", "curling") { return .snow }
        if has("danc", "cheer") { return .dance }
        if has("ball", "soccer", "rugby", "cricket", "hockey", "lacrosse", "hurling", "frisbee") { return .ball }
        return .any
    }
    /// The drawing for something logged: a cup for coffee, a glass for a drink, a drop for cold water, a fork and knife for a meal, a ring for the rest.
    static func logged(_ tag: String) -> Glyph {
        let s = tag.lowercased()
        return s.contains("coffee") || s.contains("caffeine") || s.contains("tea") ? .cup : s.contains("alcohol") || s.contains("wine") || s.contains("beer") || s.contains("drink") ? .glass
            : s.contains("cold") || s.contains("shower") || s.contains("swim") ? .drop
            : ["meal", "food", "dinner", "lunch", "breakfast", "snack"].contains(where: s.contains) ? .meal
            : ["sauna", "hot bath", "steam"].contains(where: s.contains) ? .heat : ["stress", "argument"].contains(where: s.contains) ? .tense : .mark
    }

    var path: Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func turn(_ p: Path, _ deg: CGFloat, _ x: CGFloat, _ y: CGFloat) -> Path {
            p.applying(CGAffineTransform(translationX: x, y: y).rotated(by: deg * .pi / 180).translatedBy(x: -x, y: -y))
        }
        var p = Path()
        switch self {
        case .run:
            // A running shoe.
            p.move(to: pt(3, 7.5)); p.addLine(to: pt(3, 17)); p.addLine(to: pt(19.6, 17))
            p.addQuadCurve(to: pt(21.4, 15.2), control: pt(21.4, 17)); p.addQuadCurve(to: pt(19.2, 12.9), control: pt(21.4, 13.5))
            p.addLine(to: pt(14.2, 11.4)); p.addLine(to: pt(10.2, 7.2)); p.addQuadCurve(to: pt(6.6, 8.6), control: pt(8.4, 9.4)); p.closeSubpath()
            p.move(to: pt(3, 14)); p.addLine(to: pt(21, 14))
            p.move(to: pt(10.4, 10.6)); p.addLine(to: pt(12, 9.4))
        case .walk:
            for (x, y) in [(5.0, 2.5), (14.0, 7.5)] as [(CGFloat, CGFloat)] {
                p.addEllipse(in: CGRect(x: x, y: y, width: 5, height: 8.4)); p.addEllipse(in: CGRect(x: x + 0.6, y: y + 9.8, width: 3.8, height: 3.6))
            }
        case .hike:
            p.addLines([pt(2, 19.5), pt(9, 6.5), pt(13, 13.2), pt(15.6, 9.6), pt(22, 19.5)]); p.closeSubpath()
            p.move(to: pt(6.9, 10.4)); p.addLine(to: pt(9, 11.8)); p.addLine(to: pt(11.1, 10.4))
        case .bike:
            p.addEllipse(in: CGRect(x: 1.8, y: 11.5, width: 8.4, height: 8.4)); p.addEllipse(in: CGRect(x: 13.8, y: 11.5, width: 8.4, height: 8.4))
            p.addLines([pt(6, 15.7), pt(9.6, 9), pt(15.4, 9), pt(18, 15.7)]); p.move(to: pt(9.6, 9)); p.addLine(to: pt(12.4, 15.7)); p.addLine(to: pt(6, 15.7))
            p.move(to: pt(9.6, 9)); p.addLine(to: pt(8.8, 6.6)); p.move(to: pt(7.4, 6.6)); p.addLine(to: pt(10.6, 6.6))
            p.move(to: pt(15.4, 9)); p.addLine(to: pt(14.6, 6.2)); p.addLine(to: pt(16.8, 6.2))
        case .swim:
            for y in [13.0, 18.0] as [CGFloat] {
                p.move(to: pt(2.5, y))
                for k in 0..<3 { let x = 2.5 + CGFloat(k) * 6.33; p.addQuadCurve(to: pt(x + 3.17, y), control: pt(x + 1.58, y - 2.4)); p.addQuadCurve(to: pt(x + 6.33, y), control: pt(x + 4.75, y + 2.4)) }
            }
            p.addEllipse(in: CGRect(x: 14.2, y: 3.4, width: 4.2, height: 4.2)); p.move(to: pt(5.5, 9.5)); p.addLine(to: pt(11.5, 6.5)); p.addLine(to: pt(14, 9.4))
        case .paddle:
            p.move(to: pt(4.5, 19.5)); p.addLine(to: pt(15.2, 8.8))
            p.addPath(turn(Path(roundedRect: CGRect(x: 15.6, y: 1.8, width: 4.6, height: 8.4), cornerRadius: 2.3), 45, 17.9, 6))
            p.move(to: pt(11, 20.5)); p.addQuadCurve(to: pt(16.3, 20.5), control: pt(13.65, 18.3)); p.addQuadCurve(to: pt(21.6, 20.5), control: pt(18.95, 22.7))
        case .strength:
            // A kettlebell, so it isn't the Training tab's dumbbell.
            p.addEllipse(in: CGRect(x: 4.5, y: 8.5, width: 15, height: 13))
            p.move(to: pt(7.2, 10.4)); p.addCurve(to: pt(16.8, 10.4), control1: pt(4.6, 2), control2: pt(19.4, 2))
            p.move(to: pt(9, 21.2)); p.addLine(to: pt(15, 21.2))
        case .hiit:
            p.addLines([pt(13.5, 2.5), pt(5.5, 13.5), pt(11.5, 13.5), pt(10.5, 21.5), pt(18.5, 10.5), pt(12.5, 10.5)]); p.closeSubpath()
        case .yoga:
            p.move(to: pt(12, 4.5)); p.addCurve(to: pt(12, 18.5), control1: pt(8, 9), control2: pt(8.4, 15.5)); p.addCurve(to: pt(12, 4.5), control1: pt(15.6, 15.5), control2: pt(16, 9))
            for m in [CGFloat(1), -1] {
                p.move(to: pt(12, 18.5)); p.addCurve(to: pt(12 - 9 * m, 11), control1: pt(12 - 4.6 * m, 18.5), control2: pt(12 - 8.6 * m, 15.6))
                p.addCurve(to: pt(12 - 2.6 * m, 12.6), control1: pt(12 - 6.4 * m, 11), control2: pt(12 - 4 * m, 11.6))
            }
        case .racket:
            p.addPath(turn(Path(ellipseIn: CGRect(x: 9.2, y: 1.8, width: 10, height: 12.4)), 45, 14.2, 8))
            p.move(to: pt(9.8, 12.4)); p.addLine(to: pt(4, 18.2)); p.addEllipse(in: CGRect(x: 17.6, y: 17.6, width: 3.6, height: 3.6))
        case .ball:
            p.addEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18)); p.move(to: pt(12, 3)); p.addLine(to: pt(12, 21)); p.move(to: pt(3, 12)); p.addLine(to: pt(21, 12))
            p.move(to: pt(5.8, 5.6)); p.addQuadCurve(to: pt(5.8, 18.4), control: pt(10.6, 12)); p.move(to: pt(18.2, 5.6)); p.addQuadCurve(to: pt(18.2, 18.4), control: pt(13.4, 12))
        case .fight:
            p.addRoundedRect(in: CGRect(x: 7, y: 2.5, width: 12, height: 13.5), cornerSize: CGSize(width: 5.6, height: 5.6))
            p.move(to: pt(7.4, 8.2)); p.addQuadCurve(to: pt(5, 11.6), control: pt(4.6, 8.6)); p.addQuadCurve(to: pt(11.2, 12.4), control: pt(6.6, 14.6))
            p.addRoundedRect(in: CGRect(x: 8.5, y: 16, width: 9, height: 5.5), cornerSize: CGSize(width: 1.4, height: 1.4))
        case .snow:
            for a in [90.0, 30, -30] as [Double] {
                let r = a * .pi / 180, dx = CGFloat(cos(r)) * 9.5, dy = CGFloat(sin(r)) * 9.5
                p.move(to: pt(12 - dx, 12 - dy)); p.addLine(to: pt(12 + dx, 12 + dy))
                for e in [CGFloat(1), -1] {
                    let ex = 12 + dx * e * 0.62, ey = 12 + dy * e * 0.62, nx = -dy / 9.5 * 2.6, ny = dx / 9.5 * 2.6, bx = dx * e / 9.5 * 2.6, by = dy * e / 9.5 * 2.6
                    p.move(to: pt(ex + nx + bx, ey + ny + by)); p.addLine(to: pt(ex, ey)); p.addLine(to: pt(ex - nx + bx, ey - ny + by))
                }
            }
        case .golf:
            p.move(to: pt(9, 19.5)); p.addLine(to: pt(9, 3)); p.addLine(to: pt(18.5, 6.8)); p.addLine(to: pt(9, 10.6))
            p.addEllipse(in: CGRect(x: 3.5, y: 18.2, width: 11, height: 3.6))
        case .dance:
            p.addEllipse(in: CGRect(x: 3.8, y: 15, width: 5.4, height: 4.6)); p.addEllipse(in: CGRect(x: 13.8, y: 13, width: 5.4, height: 4.6))
            p.move(to: pt(9.2, 17.3)); p.addLine(to: pt(9.2, 5.5)); p.addLine(to: pt(19.2, 3)); p.addLine(to: pt(19.2, 15.3)); p.move(to: pt(9.2, 9)); p.addLine(to: pt(19.2, 6.5))
        case .any:
            // A flame: effort of any kind.
            p.move(to: pt(12, 21.5)); p.addCurve(to: pt(5, 14.5), control1: pt(8, 21.5), control2: pt(5, 18.5))
            p.addCurve(to: pt(11.5, 2.5), control1: pt(5, 9.5), control2: pt(10, 7)); p.addCurve(to: pt(19, 14.5), control1: pt(14.5, 7), control2: pt(19, 9.5))
            p.addCurve(to: pt(12, 21.5), control1: pt(19, 18.5), control2: pt(16, 21.5))
            p.move(to: pt(12, 18.8)); p.addCurve(to: pt(9.6, 15.8), control1: pt(10.6, 18.8), control2: pt(9.6, 17.5)); p.addCurve(to: pt(12, 11.5), control1: pt(9.6, 14), control2: pt(11, 12.8))
            p.addCurve(to: pt(14.4, 15.8), control1: pt(13, 12.8), control2: pt(14.4, 14)); p.addCurve(to: pt(12, 18.8), control1: pt(14.4, 17.5), control2: pt(13.4, 18.8))
        case .moon:
            p = IconView.moon
        case .sun:
            p.addEllipse(in: CGRect(x: 7.6, y: 7.6, width: 8.8, height: 8.8))
            for k in 0..<8 { let a = Double(k) * .pi / 4, c = CGFloat(cos(a)), s = CGFloat(sin(a)); p.move(to: pt(12 + c * 7.2, 12 + s * 7.2)); p.addLine(to: pt(12 + c * 9.6, 12 + s * 9.6)) }
        case .cup:
            p.move(to: pt(4.5, 9.5)); p.addLine(to: pt(4.5, 14.5)); p.addQuadCurve(to: pt(9, 19), control: pt(4.5, 19)); p.addLine(to: pt(12, 19))
            p.addQuadCurve(to: pt(16.5, 14.5), control: pt(16.5, 19)); p.addLine(to: pt(16.5, 9.5)); p.closeSubpath()
            p.move(to: pt(16.5, 11)); p.addCurve(to: pt(16.5, 16.4), control1: pt(20.8, 11), control2: pt(20.8, 16.4))
            for x in [8.6, 12.4] as [CGFloat] { p.move(to: pt(x, 6.6)); p.addCurve(to: pt(x, 2.8), control1: pt(x - 1.4, 5.4), control2: pt(x + 1.4, 4)) }
        case .glass:
            p.move(to: pt(6.5, 3)); p.addLine(to: pt(17.5, 3)); p.addCurve(to: pt(12, 13.6), control1: pt(18.4, 9.5), control2: pt(15.4, 13.6)); p.addCurve(to: pt(6.5, 3), control1: pt(8.6, 13.6), control2: pt(5.6, 9.5))
            p.move(to: pt(12, 13.6)); p.addLine(to: pt(12, 20.5)); p.move(to: pt(8, 20.5)); p.addLine(to: pt(16, 20.5))
        case .drop:
            p.move(to: pt(12, 3.2)); p.addCurve(to: pt(18.2, 14.1), control1: pt(15.6, 7.5), control2: pt(18.2, 10.8))
            p.addArc(center: pt(12, 14.1), radius: 6.2, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            p.addCurve(to: pt(12, 3.2), control1: pt(5.8, 10.8), control2: pt(8.4, 7.5)); p.closeSubpath()
        case .meal:
            p.move(to: pt(5, 3)); p.addLine(to: pt(5, 7.5)); p.addQuadCurve(to: pt(7.75, 10.5), control: pt(5, 10.5)); p.addQuadCurve(to: pt(10.5, 7.5), control: pt(10.5, 10.5)); p.addLine(to: pt(10.5, 3))
            p.move(to: pt(7.75, 3)); p.addLine(to: pt(7.75, 21))
            p.move(to: pt(17, 21)); p.addLine(to: pt(17, 3)); p.addCurve(to: pt(13.8, 11), control1: pt(14.8, 4.5), control2: pt(13.8, 7.5)); p.addLine(to: pt(13.8, 13.5)); p.addLine(to: pt(17, 13.5))
        case .heat:
            // Steam, rising.
            for x in [6.5, 12, 17.5] as [CGFloat] { p.move(to: pt(x, 20)); p.addCurve(to: pt(x, 12), control1: pt(x - 3.4, 17), control2: pt(x + 3.4, 15)); p.addCurve(to: pt(x, 4), control1: pt(x - 3.4, 9), control2: pt(x + 3.4, 7)) }
        case .tense:
            p.move(to: pt(13.5, 2.8)); p.addLine(to: pt(5.5, 13.2)); p.addLine(to: pt(11.3, 13.2)); p.addLine(to: pt(10.3, 21.2)); p.addLine(to: pt(18.5, 10.4)); p.addLine(to: pt(12.6, 10.4)); p.closeSubpath()
        case .mark:
            p.addEllipse(in: CGRect(x: 7.5, y: 7.5, width: 9, height: 9))
        }
        return p
    }

    /// Drawn into a Canvas, centred on `at`.
    func draw(_ c: GraphicsContext, at: CGPoint, size: CGFloat, color: Color, width: CGFloat = 1.75) {
        let k = size / 24
        c.stroke(path.applying(CGAffineTransform(translationX: at.x - size / 2, y: at.y - size / 2).scaledBy(x: k, y: k)), with: .color(color),
                 style: .init(lineWidth: width * max(1, 18 / size) * k, lineCap: .round, lineJoin: .round))
    }
}

struct GlyphView: View {
    let g: Glyph
    var color = C.amber
    var size: CGFloat = 20
    var body: some View {
        Canvas { c, s in g.draw(c, at: CGPoint(x: s.width / 2, y: s.height / 2), size: min(s.width, s.height), color: color) }
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

#if DEBUG
/// `--glyphs`: every drawing, large and small, to check them by eye.
struct GlyphSheet: View {
    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 18) {
                ForEach(Glyph.allCases, id: \.self) { g in
                    VStack(spacing: 6) {
                        GlyphView(g: g, color: .white, size: 48)
                        HStack(spacing: 8) { GlyphView(g: g, color: C.amber, size: 22); GlyphView(g: g, color: C.blue, size: 16) }
                        Text(g.rawValue).font(.g(12)).foregroundStyle(C.grey)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 70)
        }
        .background(Color.black.ignoresSafeArea())
    }
}
#endif
