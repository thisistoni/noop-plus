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

/// A block of dots that fills from the bottom, like on Today.
struct Tank: View {
    let v: Int?, c: Color
    var cols = 6, rows = 10, aim: Int?
    var body: some View {
        Canvas { x, s in
            let n = cols * rows, on = v.map { max(1, Int((Double($0) / 100 * Double(n)).rounded())) } ?? 0, dx = s.width / CGFloat(cols), dy = s.height / CGFloat(rows)
            let goal = aim.map { Int((Double($0) / 100 * Double(n)).rounded()) } ?? 0
            for i in 0..<n {
                let full = i < on, r = min(dx, dy) * (full ? 0.4 : i < goal ? 0.22 : 0.12)
                x.fill(Path(ellipseIn: CGRect(x: (CGFloat(i % cols) + 0.5) * dx - r, y: s.height - (CGFloat(i / cols) + 0.5) * dy - r, width: 2 * r, height: 2 * r)), with: .color(full ? c : i < goal ? W.hex(0x8C5E2A) : W.dim))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: The scores

struct ScoresFace: View {
    let g: Glance
    let f: WidgetFamily
    var body: some View {
        switch f {
        case .accessoryInline: Text("Recovery \(num(g.recovery)), strain \(num(g.strain))")
        case .accessoryCircular:
            Gauge(value: Double(g.recovery ?? 0), in: 0...100) { Text("Recovery") } currentValueLabel: { Text(num(g.recovery)).font(W.f(19, "SemiBold")) }
                .gaugeStyle(.accessoryCircularCapacity).widgetURL(Place.recovery.url).accessibilityLabel("Recovery \(num(g.recovery))")
        case .accessoryRectangular:
            HStack(spacing: 8) { small(g.recovery, "Recovery"); small(g.sleep, "Sleep"); small(g.strain, "Strain") }.widgetURL(Place.today.url)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    tile(g.recovery, "Recovery", g.recovery.map(W.recovery) ?? W.dim, .recovery)
                    tile(g.sleep, "Sleep", W.blue, .sleep)
                    tile(g.strain, "Strain", W.amber, .training, g.aim)
                }
                Text(g.head.isEmpty ? " " : g.head).font(W.f(14)).foregroundStyle(W.sub).lineLimit(1)
            }
            .foregroundStyle(.white).widgetURL(Place.today.url)
        default:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(num(g.recovery)).font(W.f(50, "Light")).tracking(-2).lineLimit(1).minimumScaleFactor(0.7).frame(height: 46)
                        Text("Recovery").font(W.f(14, "Medium")).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Tank(v: g.recovery, c: g.recovery.map(W.recovery) ?? W.dim, cols: 5, rows: 8).frame(width: 38, height: 62)
                }
                Spacer(minLength: 4)
                line("Sleep", g.sleep, W.blue); line("Strain", g.strain, W.amber).padding(.top, 5)
            }
            .foregroundStyle(.white).widgetURL(Place.today.url)
        }
    }
    private func line(_ n: String, _ v: Int?, _ c: Color) -> some View {
        HStack(spacing: 6) { Circle().fill(v == nil ? W.dim : c).frame(width: 7, height: 7); Text(n).foregroundStyle(W.sub); Spacer(); Text(num(v)).font(W.f(15, "SemiBold")) }.font(W.f(15)).accessibilityElement(children: .combine)
    }
    private func small(_ v: Int?, _ n: String) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(num(v)).font(W.f(26, "Medium")).tracking(-0.6); Text(n).font(W.f(12)).opacity(0.8).minimumScaleFactor(0.7).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    private func tile(_ v: Int?, _ n: String, _ c: Color, _ to: Place, _ aim: Int? = nil) -> some View {
        Link(destination: to.url) {
            HStack(alignment: .bottom, spacing: 8) {
                Tank(v: v, c: c, cols: 4, rows: 9, aim: aim).frame(width: 34)
                VStack(alignment: .leading, spacing: 0) { Text(num(v)).font(W.f(30, "Light")).tracking(-1); Text(n).font(W.f(12, "Medium")).foregroundStyle(W.sub).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("\(n) \(num(v))")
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
                HStack { Text("Last 24 hours"); Spacer(); if f == .systemMedium { Text("until ") + Text(Date(timeIntervalSince1970: Double(g.until)), style: .time) } }.font(W.f(11)).foregroundStyle(W.grey).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(.white).widgetURL(Place.today.url).accessibilityElement().accessibilityLabel(v.isEmpty ? "No heart rate" : "Heart rate from \(g.low ?? 0) to \(g.high ?? 0) in the last 24 hours")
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
