import SwiftUI
import UIKit

/// Colours and type, taken from design/app-prototype.src.html.
enum C {
    static let grey = Color(hex: 0x939AA5), sub = Color(hex: 0xA9AFB9), line = Color(hex: 0x1D2026)
    static let card = Color(hex: 0x15181D), pill = Color(hex: 0x343941), faint = Color(hex: 0x4A505A)
    static let recovered = Color(hex: 0xE9EEF5), steady = Color(hex: 0x7F8896), runDown = Color(hex: 0xFF4A26)
    static let blue = Color(hex: 0x6FA0FF), amber = Color(hex: 0xFFA336), sheetLine = Color(hex: 0x2A2E36)
    static let runDownText = Color(hex: 0xFF6A4A), ok = Color(hex: 0x8FD9A8)
    /// Below zone 1, then zones 1 to 5.
    static let zones = RGB.zones.map(\.color)

    static func recovery(_ r: Int) -> Color { r >= 67 ? recovered : r >= 34 ? steady : runDown }
}

/// A colour of its own for a line or a reading: the line, the deeper glow under it, and how it shows outside the usual range.
struct Tint: Equatable {
    let base: RGB, deep: RGB
    var hot = RGB.pure
    var color: Color { base.color }
    /// Charts that aren't one reading: blue, amber outside the usual.
    static let plain = Tint(base: .blue, deep: .deep, hot: .amber)
    static let sleep = Tint(base: .blue, deep: .deep)
    static let cool = RGB(0xB4C6DC)        // skin temperature below zero: icy, kept apart from sleep blue
    /// A recovery part by its name.
    static func of(_ name: String) -> Tint { name == "Sleep score" ? .sleep : Signal.allCases.first { $0.name == name }?.tint ?? .plain }
}

/// Every reading keeps its colour on every page: Body, its own page, recovery, Ask's charts and the formula sheets.
extension Signal {
    var tint: Tint {
        switch self {
        case .hrv: Tint(base: RGB(0xA98BFF), deep: RGB(0x6E4FE0))
        case .rhr: Tint(base: RGB(0xFF5873), deep: RGB(0xC2304E))
        case .resp: Tint(base: RGB(0x6FDCEB), deep: RGB(0x2E9FB8))
        case .temp: Tint(base: RGB(0xFF9470), deep: RGB(0xC85A3C))
        case .ox: Tint(base: RGB(0x63E27F), deep: RGB(0x2E9E4E))
        case .steps: Tint(base: RGB(0xD2EC63), deep: RGB(0x8FA62E))
        }
    }
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

extension Font {
    enum G: String { case light = "Geist-Light", regular = "Geist-Regular", medium = "Geist-Medium", semi = "Geist-SemiBold" }
    /// Follows the reader's text size.
    static func g(_ size: CGFloat, _ w: G = .regular) -> Font { .custom(w.rawValue, size: size, relativeTo: .body) }
    /// Stays put: for figures whose place on the page is fixed.
    static func fixed(_ size: CGFloat, _ w: G = .light) -> Font { .custom(w.rawValue, fixedSize: size) }
}

enum Haptic {
    private static let g = UISelectionFeedbackGenerator()
    static func tick() { g.selectionChanged() }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct Chevron: View {
    var flip = false
    var size: CGFloat = 16
    var body: some View {
        Path { p in
            p.move(to: .init(x: 9, y: 2)); p.addLine(to: .init(x: 2, y: 9)); p.addLine(to: .init(x: 9, y: 16))
        }
        .stroke(style: .init(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        .frame(width: 11, height: 18)
        .scaleEffect(x: flip ? -1 : 1).scaleEffect(size / 18)
        .frame(width: size * 11 / 18, height: size)
    }
}

struct InfoGlyph: View {
    var size: CGFloat = 20
    var body: some View {
        Image(systemName: "info.circle").font(.system(size: size * 0.9)).foregroundStyle(C.grey)
    }
}

extension Text {
    /// Tight letter spacing for big numbers. Not after the last digit: SwiftUI would cut its right edge off.
    init(tight s: String, _ by: CGFloat) {
        var a = AttributedString(s)
        if s.count > 1 { a[a.startIndex..<a.index(beforeCharacter: a.endIndex)].tracking = by }
        self.init(a)
    }
}

/// Big number, its name, and one line about it.
struct Headline: View {
    let value: String, name: String, line: String
    var unit = ""
    var info: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(tight: value, -5.7).font(.fixed(104)).monospacedDigit().contentTransition(.numericText())
                if !unit.isEmpty { Text(unit).font(.fixed(30, .regular)).foregroundStyle(C.grey) }
            }
            .lineLimit(1).minimumScaleFactor(0.6).frame(height: 100).padding(.leading, -4)
            HStack(spacing: 2) {
                Text(name).font(.g(24, .medium)).tracking(-0.36)
                if let info {
                    Button(action: info) { InfoGlyph().frame(width: 44, height: 44) }
                        .buttonStyle(Press()).accessibilityLabel("How this is calculated").padding(.vertical, -10)
                }
            }
            .padding(.top, 4)
            if !line.isEmpty { ScoreLine(text: line).font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Section2: View {
    let t: String
    init(_ t: String) { self.t = t }
    var body: some View {
        Text(t).font(.g(20, .medium)).tracking(-0.2).padding(.top, 36).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

struct PageTitle: View {
    let t: String, sub: String
    init(_ t: String, _ sub: String = "") { self.t = t; self.sub = sub }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t).font(.g(30, .medium)).tracking(-0.45).accessibilityAddTraits(.isHeader)
            if !sub.isEmpty { Text(sub).font(.g(17)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }
}

/// One line in a list. `first` drops the rule above it.
struct Row<Trail: View>: View {
    let title: String
    var sub = ""
    var dot: Color?
    /// A drawing before the title, in place of the dot: a sport, the moon, what was logged.
    var glyph: (Glyph, Color)?
    var first = false
    var opens = false                           // a page: it gets an arrow. Rows that do something don't
    var action: (() -> Void)?
    @ViewBuilder var trail: Trail

    var body: some View {
        if let action {
            Button { Haptic.tick(); action() } label: { content }.buttonStyle(Press())
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
    private var content: some View {
        HStack(spacing: 14) {
            if let glyph { GlyphView(g: glyph.0, color: glyph.1, size: 22).padding(.horizontal, -3) } else if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.g(17))
                if !sub.isEmpty { Text(sub).font(.g(15)).foregroundStyle(C.grey) }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            trail.font(.g(17, .medium)).monospacedDigit().multilineTextAlignment(.trailing)
            if opens { Chevron(flip: true, size: 13).foregroundStyle(C.faint).padding(.leading, -4) }
        }
        .padding(.vertical, 10).frame(minHeight: 64)
        .overlay(alignment: .top) { if !first { Rectangle().fill(C.line).frame(height: 1) } }
    }
}
extension Row where Trail == Text {
    init(_ title: String, _ sub: String = "", value: String = "", dot: Color? = nil, glyph: (Glyph, Color)? = nil, first: Bool = false, opens: Bool = false,
         action: (() -> Void)? = nil) {
        self.init(title: title, sub: sub, dot: dot, glyph: glyph, first: first, opens: opens, action: action) { Text(value) }
    }
}

struct Big: ButtonStyle {
    var quiet = false, fill = C.card           // the fill of a quiet one, lighter on a sheet
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.g(17, .semi)).frame(maxWidth: .infinity).frame(height: 56)
            .background(quiet ? fill : .white, in: Capsule()).foregroundStyle(quiet ? .white : .black)
            .scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// A page with a header that never moves, and content that scrolls under it.
struct Page<H: View, B: View>: View {
    var onScroll: (CGFloat) -> Void = { _ in }
    var bar = Color.black
    @ViewBuilder var header: H
    @ViewBuilder var content: B
    /// The system's tab bar already makes room for itself, ours doesn't.
    private static var below: CGFloat { if #available(iOS 26.1, *) { 100 } else { 160 } }
    private static var fade: CGFloat { if #available(iOS 26.1, *) { 70 } else { 0 } }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 24).padding(.bottom, Self.below).id("top")
                    .background(GeometryReader { g in
                        Color.clear.onChange(of: g.frame(in: .named("page")).minY) { onScroll(-$1) }
                    })
            }
            .coordinateSpace(name: "page").scrollIndicators(.hidden)
            .overlay(alignment: .bottom) {
                // Fades out under the tab bar, so no half words shine through its glass.
                VStack(spacing: 0) {
                    LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.94), location: 0.55), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom).frame(height: 150)
                    Color.black.frame(height: 120)
                }
                .offset(y: 120).ignoresSafeArea().allowsHitTesting(false).offset(y: Self.fade)
            }
            .environment(\.toTop, { withAnimation(.snappy) { proxy.scrollTo("top", anchor: .top) } })
            .environment(\.jump, { id in withAnimation(.snappy(duration: 0.45)) { proxy.scrollTo(id, anchor: .top) } })
            .safeAreaInset(edge: .top, spacing: 0) {
                // A coloured bar fades into the page below it instead of ending in a hard edge.
                header.frame(height: 52).padding(.horizontal, 24).background(bar.ignoresSafeArea(edges: .top))
                    .background(alignment: .bottom) {
                        if bar != .black { LinearGradient(colors: [bar, bar.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 30).offset(y: 30).allowsHitTesting(false) }
                    }
                    .environment(\.toTop, { withAnimation(.snappy) { proxy.scrollTo("top", anchor: .top) } })
            }
        }
        .background(bar == .black ? Color.black : .clear).foregroundStyle(.white).toolbar(.hidden, for: .navigationBar)
    }
}
private struct ToTopKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues { var toTop: () -> Void { get { self[ToTopKey.self] } set { self[ToTopKey.self] = newValue } } }
/// Scrolls the page to the part with this id.
private struct JumpKey: EnvironmentKey { static let defaultValue: (String) -> Void = { _ in } }
extension EnvironmentValues { var jump: (String) -> Void { get { self[JumpKey.self] } set { self[JumpKey.self] = newValue } } }

struct BackButton: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    init(_ title: String) { self.title = title }
    var body: some View {
        Button { Haptic.tick(); dismiss() } label: {
            HStack(spacing: 7) { Chevron(size: 18); Text(title).font(.g(17, .semi)) }.frame(height: 44)
        }
        .buttonStyle(Press()).accessibilityLabel("Back to \(title)")
    }
}
struct BackHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { HStack { BackButton(title); Spacer() } }
}

// Our headers replace the system bar; keep its edge swipe.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    open override func viewDidLoad() { super.viewDidLoad(); interactivePopGestureRecognizer?.delegate = self }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}

extension RGB {
    /// Below zone 1, then zones 1 to 5.
    static let zones = [0x7D8794, 0xE9EEF5, 0x6FA0FF, 0xFFA336, 0xFF7A2E, 0xFF4A26].map(RGB.init)
}
