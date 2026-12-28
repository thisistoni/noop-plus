#if DEBUG || WIDGET
import AppIntents
import SwiftUI
import WidgetKit

/// What the widgets look like. The debug build of the app has it too, to check every size without a home screen.

// MARK: Looks, the same as in the app

enum W {
    static let grey = hex(0x939AA5), sub = hex(0xA9AFB9), dim = hex(0x30353E), card = hex(0x15181D)
    static let blue = hex(0x6FA0FF), amber = hex(0xFFA336), red = hex(0xFF4A26), white = hex(0xE9EEF5), slate = hex(0x9EA7B5)
    static let zones = [0x7D8794, 0xE9EEF5, 0x6FA0FF, 0xFFA336, 0xFF7A2E, 0xFF4A26].map(hex)
    static func hex(_ h: Int) -> Color { Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
    static func recovery(_ r: Int) -> Color { r >= 67 ? white : r >= 34 ? slate : red }
    static func f(_ s: CGFloat, _ w: String = "Regular") -> Font { .custom("Geist-" + w, fixedSize: s) }
}
func num(_ v: Int?) -> String { v.map(String.init) ?? "–" }

/// One of Today's rings with its number inside. Glows on the home screen; tinted and clear widgets get it in white.
struct WRing: View {
    let v: Int?, col: RGB, d: CGFloat
    var aim: ClosedRange<Int>?
    var size: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        Canvas { c, s in
            let o = (s.width - d) / 2
            RingArt.draw(c, CGRect(x: o, y: o, width: d, height: d), p: v.map { Double($0) / 100 }, lit: 1,
                         .init(col: col, aim: aim.map { Double($0.lowerBound) / 100...Double($0.upperBound) / 100 }, soft: false, mono: mode != .fullColor))
        }
        .frame(width: d * 1.3, height: d * 1.3).frame(width: d, height: d)
        .overlay { Text(num(v)).font(W.f(size, d > 50 ? "Light" : "Regular")).tracking(-size * 0.03).monospacedDigit().minimumScaleFactor(0.6).padding(.horizontal, d * 0.14) }
        .accessibilityHidden(true)
    }
}

// MARK: The scores

struct ScoresFace: View {
    let g: Glance
    let f: WidgetFamily
    private var aim: ClosedRange<Int>? { g.aim.flatMap { a in g.aimTo.map { a...$0 } } }
    var body: some View {
        switch f {
        case .accessoryInline: Text("Recovery \(num(g.recovery)), strain \(num(g.strain))")
        case .accessoryCircular:
            ZStack { AccessoryWidgetBackground(); WRing(v: g.recovery, col: .white, d: 50, size: 19) }
                .widgetURL(Place.recovery.url).accessibilityElement().accessibilityLabel("Recovery \(num(g.recovery))")
        case .accessoryRectangular:
            HStack(spacing: 0) { small(g.recovery, "Recovery", .white); small(g.sleep, "Sleep", .blue); small(g.strain, "Strain", .amber) }.widgetURL(Place.today.url)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    tile(g.recovery, "Recovery", g.recovery.map(RGB.recovery) ?? .slate, .recovery)
                    tile(g.sleep, "Sleep", .blue, .sleep)
                    tile(g.strain, "Strain", .amber, .training, aim)
                }
                Spacer(minLength: 6)
                Text(g.head.isEmpty ? " " : g.head).font(W.f(14)).foregroundStyle(W.sub).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(.white).widgetURL(Place.today.url)
        default:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    ring(g.recovery, "Recovery", g.recovery.map(RGB.recovery) ?? .slate)
                    ring(g.sleep, "Sleep", .blue)
                    ring(g.strain, "Strain", .amber, aim)
                }
                Spacer(minLength: 4)
                Text(g.head.isEmpty ? " " : g.head).font(W.f(14, "Medium")).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white).widgetURL(Place.today.url)
        }
    }
    private func ring(_ v: Int?, _ n: String, _ c: RGB, _ aim: ClosedRange<Int>? = nil) -> some View {
        VStack(spacing: 6) { WRing(v: v, col: c, d: 38, aim: aim, size: 14); Text(n).font(W.f(10.5)).foregroundStyle(W.grey).lineLimit(1).minimumScaleFactor(0.8) }
            .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("\(n) \(num(v))")
    }
    private func small(_ v: Int?, _ n: String, _ c: RGB) -> some View {
        VStack(spacing: 3) { WRing(v: v, col: c, d: 36, size: 13); Text(n).font(W.f(10)).opacity(0.8).minimumScaleFactor(0.7).lineLimit(1) }
            .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("\(n) \(num(v))")
    }
    private func tile(_ v: Int?, _ n: String, _ c: RGB, _ to: Place, _ aim: ClosedRange<Int>? = nil) -> some View {
        Link(destination: to.url) {
            VStack(spacing: 6) { WRing(v: v, col: c, d: 62, aim: aim, size: 22); Text(n).font(W.f(12, "Medium")).foregroundStyle(W.sub).lineLimit(1).minimumScaleFactor(0.8) }
                .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("\(n) \(num(v))")
    }
}

// MARK: Last night

/// The night sky of the Sleep page: a few stars, the moon as it stands today, and the night in stages as dots.
struct SleepFace: View {
    let g: Glance, f: WidgetFamily, now: Date
    @Environment(\.widgetRenderingMode) private var mode
    private var n: Glance.Slept? { g.slept }
    private var old: Bool { n.map { !$0.fresh(now) } ?? false }
    private var color: Bool { mode == .fullColor }
    static let sky = LinearGradient(stops: [.init(color: W.hex(0x111C52), location: 0), .init(color: W.hex(0x0A1238), location: 0.4), .init(color: W.hex(0x050920), location: 0.78), .init(color: W.hex(0x03050F), location: 1)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        Group {
            switch f {
            case .accessoryRectangular:
                HStack(spacing: 10) {
                    Canvas { c, s in moon(c, CGPoint(x: s.width / 2, y: s.height / 2), 19, 5, 1.75, 0.75) }.frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(num(n?.score)).font(W.f(24)).tracking(-0.7)
                        Text(n.map { Fmt2.hours($0.asleep) + " asleep" } ?? "No night yet").font(W.f(13, "Medium"))
                        Text(n.map { old ? Fmt2.day($0.day) : Fmt2.span($0) } ?? "Wear it tonight").font(W.f(12)).opacity(0.7)
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .background { AccessoryWidgetBackground().clipShape(RoundedRectangle(cornerRadius: 14)) }
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Canvas { c, s in
                        let k = 40, on = Int((Double(n?.score ?? 0) / 100 * Double(k)).rounded()), r = s.width / 2 - 5
                        for i in 0..<k {
                            let a = (Double(i) + 0.5) / Double(k) * 2 * .pi - .pi / 2, lit = i < on && !old, d: CGFloat = lit ? 1.7 : 0.8
                            c.fill(Path(ellipseIn: CGRect(x: s.width / 2 + cos(a) * r - d, y: s.height / 2 + sin(a) * r - d, width: 2 * d, height: 2 * d)), with: .color(.white.opacity(lit ? 1 : 0.4)))
                        }
                    }
                    VStack(spacing: 1) { Text(num(n?.score)).font(W.f(20)).tracking(-0.6); Text(n.map { Fmt2.hours($0.asleep) } ?? "–").font(W.f(10)).opacity(0.75) }
                }
            default:
                ZStack(alignment: .topLeading) {
                    Canvas { c, s in sky(c, s) }.padding(-16)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Sleep").font(W.f(13, "Medium")).foregroundStyle(color ? W.hex(0xA9B8EE) : .white)
                        Spacer(minLength: 0)
                        Text(num(n?.score)).font(W.f(46, "Light")).tracking(-2.4).frame(height: 46).opacity(old ? 0.5 : 1)
                        Text(n.map { Fmt2.hours($0.asleep) } ?? "No night yet").font(W.f(15, "Medium")).padding(.top, 4).opacity(old ? 0.5 : 1)
                        Text(n.map { old ? Fmt2.day($0.day) : Fmt2.span($0) } ?? "Wear your strap tonight").font(W.f(12)).foregroundStyle(color ? W.hex(0x8F9BC4) : .white.opacity(0.7)).padding(.top, 1)
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                    if f == .systemMedium, let n, !n.stages.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Deepest at the bottom").font(W.f(12)).foregroundStyle(color ? W.hex(0x8F9BC4) : .white.opacity(0.7))
                            Spacer(minLength: 0)
                            HStack { Text(Fmt2.clock(n.from)); Spacer(); Text(Fmt2.clock(n.to)) }.font(W.f(12)).foregroundStyle(color ? W.hex(0x8F9BC4) : .white.opacity(0.7)).monospacedDigit()
                        }
                        .padding(.leading, 132).opacity(old ? 0.55 : 1)
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .widgetURL(Place.sleep.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(n.map { "Sleep \(num($0.score)), \(Fmt2.hours($0.asleep)) asleep, \(Fmt2.span($0))\(old ? ", \(Fmt2.day($0.day))" : "")" } ?? "No night yet")
    }

    /// Stars, the moon and, on the medium one, the night's stages. All dots, in one canvas.
    private func sky(_ c: GraphicsContext, _ s: CGSize) {
        let wide = f == .systemMedium, mc = CGPoint(x: wide ? 112 : s.width - 36, y: 38), mr: CGFloat = wide ? 17 : 21
        var seed: UInt64 = wide ? 5 : 3
        func r() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        for _ in 0..<40 {
            let x = r() * s.width, y = r() * s.height, b = r()
            if hypot(x - mc.x, y - mc.y) < mr + 9 || y > 66 || x < 74 || (wide && x > 140) { continue }        // clear of the moon, the words and the stages
            let k = Double(0.45 + 0.55 * (1 - y / s.height)), d = 0.45 + b * b * 1.05
            c.fill(Path(ellipseIn: CGRect(x: x - d, y: y - d, width: 2 * d, height: 2 * d)), with: .color(color ? Color(.sRGB, red: 170 * k / 255, green: 190 * k / 255, blue: 1 * k) : .white.opacity(0.5 * k)))
        }
        moon(c, mc, mr, wide ? 4 : 5, wide ? 1.9 : 1.85, 0.8)
        guard wide, let n, !n.stages.isEmpty else { return }
        // Each slice of the night hangs from the top: the deeper, the longer.
        let st = Array(n.stages), area = CGRect(x: 162, y: 44, width: s.width - 162 - 30, height: 78), rows = 12, rr: CGFloat = 1.45
        for (i, q) in st.enumerated() {
            let m = q == "W" ? 1 : q == "R" ? rows / 3 : q == "L" ? Int((Double(rows) * 0.58).rounded()) : rows
            for j in 0..<m {
                let t = Double(j) / Double(rows - 1)
                let col: Color = !color ? .white.opacity(q == "W" ? 1 : 0.85 - 0.4 * t) : q == "W" ? .white : q == "R" ? W.hex(0xB9CEFF) : Color(.sRGB, red: (150 - 89 * t) / 255, green: (188 - 81 * t) / 255, blue: (255 - 23 * t) / 255)
                let x = area.minX + (CGFloat(i) + 0.5) * area.width / CGFloat(st.count), y = area.minY + (CGFloat(j) + 0.5) * area.height / CGFloat(rows)
                c.fill(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: 2 * rr, height: 2 * rr)), with: .color(old ? col.opacity(0.5) : col))
            }
        }
    }
    /// The moon of today, the same as on the Sleep page.
    private func moon(_ c: GraphicsContext, _ at: CGPoint, _ mr: CGFloat, _ n: Int, _ rl: CGFloat, _ ru: CGFloat) {
        let today = Moon(now), full = f == .systemSmall || f == .systemMedium
        for a in -n...n { for b in -n...n {
            let u = Double(a) / (Double(n) + 0.2), v = Double(b) / (Double(n) + 0.2)
            if u * u + v * v > 1 { continue }
            let lit = today.lit(u, v), d = lit ? rl : ru
            let col: Color = full && color ? (lit ? W.hex(0xFFF6DE) : W.hex(0x465696)) : .white.opacity(lit ? 1 : 0.4)
            c.fill(Path(ellipseIn: CGRect(x: at.x + CGFloat(u) * mr - d, y: at.y + CGFloat(v) * mr - d, width: 2 * d, height: 2 * d)), with: .color(col))
        } }
    }
}

/// Words for times in the widgets, which can't reach the app's.
enum Fmt2 {
    static func hours(_ m: Double) -> String { let x = Int(m.rounded()); return "\(x / 60):" + String(format: "%02d", x % 60) + " h" }
    static func clock(_ t: Int) -> String { let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(t))); return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }
    static func span(_ n: Glance.Slept) -> String { "\(clock(n.from)) to \(clock(n.to))" }
    /// "Night to Mon 15 Dec", for a night that isn't last night.
    static func day(_ k: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: k) else { return "An older night" }
        f.dateFormat = "EEE d MMM"; return "Night to \(f.string(from: d))"
    }
}

struct HeartFace: View {
    let g: Glance
    let f: WidgetFamily
    var body: some View {
        let v = g.heart.filter { $0 > 0 }, lock = f == .accessoryRectangular
        VStack(alignment: .leading, spacing: lock ? 3 : 8) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(v.isEmpty ? "–" : "\(g.low ?? v.min()!) to \(g.high ?? v.max()!)").font(W.f(lock ? 17 : 24, "Medium")).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.7)
                Text("bpm").font(W.f(lock ? 12 : 14)).foregroundStyle(lock ? .white.opacity(0.8) : W.grey)
            }
            Canvas { c, s in
                guard let lo = v.min(), let hi = v.max() else { return }
                let n = g.heart.count, w = s.width / CGFloat(max(1, n)), a = Double(lo) - 4, b = Double(max(hi, lo + 30)) + 2, rows = lock ? 6 : 11, h = s.height / CGFloat(rows)
                for (i, x) in g.heart.enumerated() where x > 0 {
                    let k = max(1, Int(((Double(x) - a) / (b - a) * Double(rows)).rounded()))
                    for j in 0..<k {
                        let r = min(w, h) * 0.38
                        c.fill(Path(ellipseIn: CGRect(x: (CGFloat(i) + 0.5) * w - r, y: s.height - (CGFloat(j) + 0.5) * h - r, width: 2 * r, height: 2 * r)), with: .color(lock ? .white : x == hi ? W.red : W.slate))
                    }
                }
            }
            if !lock, g.until > 0 {
                // Said plainly: the chart is the last 24 hours, or, once it's older, the 24 hours up to when it ends.
                let end = Date(timeIntervalSince1970: Double(g.until))
                HStack { if end.timeIntervalSinceNow > -5400 { Text("Last 24 hours") } else { Text("24 hours to ") + Text(end, style: .time) }; Spacer() }.font(W.f(11)).foregroundStyle(W.grey).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(.white).widgetURL(Place.today.url).accessibilityElement().accessibilityLabel(v.isEmpty ? "No heart rate" : "Heart rate from \(g.low ?? 0) to \(g.high ?? 0) in the last 24 hours")
    }
}

/// The first things on the list, each a button. White once it was logged today, as on Today.
struct LogFace: View {
    let log: [Glance.Logged], f: WidgetFamily
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let wide = f == .systemMedium, x = Array(log.prefix(wide ? 6 : 3))
        if x.isEmpty { Text("Open Noop+ once.").font(W.f(14, "Medium")).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
        else {
            HStack(spacing: 7) { ForEach(0..<(wide ? 2 : 1), id: \.self) { c in
                VStack(spacing: 7) { ForEach(0..<3, id: \.self) { r in
                    let i = c * 3 + r
                    if i < x.count { chip(x[i]) } else { Color.clear }
                } }
            } }
        }
    }
    private func chip(_ l: Glance.Logged) -> some View {
        let on = l.n > 0, color = mode == .fullColor
        return Button(intent: LogThing(l.tag)) {
            HStack(spacing: 6) {
                Text(l.tag).lineLimit(1).minimumScaleFactor(0.75); Spacer(minLength: 0)
                if on { Text(l.n == 1 ? "✓" : "\(l.n)×").monospacedDigit() }
            }
            .font(W.f(15, "Medium")).padding(.horizontal, 13).frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(on && color ? .black : .white)
            // A tinted home screen draws everything in one colour, so black on white would be gone there.
            .background(color ? (on ? .white : W.card) : .white.opacity(on ? 0.4 : 0.12), in: Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel("Log \(l.tag)").accessibilityValue(on ? "\(l.n) today" : "")
    }
}

/// The running workout on the lock screen.
struct LockFace: View {
    let sport: String, s: WorkoutAttributes.ContentState, stale: Bool
    static let names = ["Below zone 1", "Zone 1", "Zone 2", "Zone 3", "Zone 4", "Zone 5"]
    var body: some View {
        let quiet = stale || s.paused != nil
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(num(s.bpm)).font(.custom("Anton-Regular", fixedSize: 54)).foregroundStyle(quiet ? W.grey : W.zones[min(5, max(1, s.zone))]).contentTransition(.numericText())
                    Text("bpm").font(W.f(15)).foregroundStyle(W.grey)
                }
                Text(s.paused != nil ? "Paused" : stale ? "Waiting for your strap" : Self.names[min(5, s.zone)]).font(W.f(15, "Medium"))
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 5) {
                WorkoutClock(s: s).font(W.f(28, "Medium")).frame(maxWidth: 120, alignment: .trailing)
                Text("\(sport), " + (s.far ?? "strain \(s.strain)")).font(W.f(14)).foregroundStyle(W.sub).lineLimit(1)
            }
            PauseButton(s: s, d: 46)
        }
        .padding(18).foregroundStyle(.white)
    }
}
/// Runs on its own between updates.
struct WorkoutClock: View {
    let s: WorkoutAttributes.ContentState
    var body: some View {
        if let p = s.paused { Text(Duration.seconds(p.rounded()), format: p >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond)).monospacedDigit() }
        else { Text(timerInterval: s.since...s.since.addingTimeInterval(86_400), countsDown: false).monospacedDigit().multilineTextAlignment(.trailing) }
    }
}
struct PauseButton: View {
    let s: WorkoutAttributes.ContentState, d: CGFloat
    var body: some View {
        Button(intent: PauseWorkout()) { Image(systemName: s.paused == nil ? "pause.fill" : "play.fill").font(.system(size: d * 0.38, weight: .bold)).foregroundStyle(s.paused == nil ? .white : .black).frame(width: d, height: d).background(s.paused == nil ? W.hex(0x2A2E36) : .white, in: Circle()) }
            .buttonStyle(.plain).accessibilityLabel(s.paused == nil ? "Pause" : "Go on")
    }
}
#endif
