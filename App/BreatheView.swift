import StrandAnalytics
import SwiftUI

/// A way to breathe. Seconds in, held, out, held.
struct Breath: Identifiable, Hashable {
    let name: String, sub: String, steps: [Double], minutes: Int
    var id: String { name }
    var round: Double { steps.reduce(0, +) }
    static let all = [Breath(name: "Calm down", sub: "4 seconds in, 6 out", steps: [4, 0, 6, 0], minutes: 5),
                      Breath(name: "Find balance", sub: "5.5 seconds in, 5.5 out", steps: [5.5, 0, 5.5, 0], minutes: 5),
                      Breath(name: "Focus", sub: "4 in, 4 hold, 4 out, 4 hold", steps: [4, 4, 4, 4], minutes: 4),
                      Breath(name: "Fall asleep", sub: "4 in, 7 hold, 8 out", steps: [4, 7, 8, 0], minutes: 3)]
    /// Where a moment falls: the step, how full the lungs are, and seconds left in the step.
    func at(_ t: Double) -> (step: Int, full: Double, left: Double) {
        var x = t.truncatingRemainder(dividingBy: round)
        for (i, s) in steps.enumerated() where s > 0 {
            if x < s { let p = x / s, e = p * p * (3 - 2 * p); return (i, [e, 1, 1 - e, 0][i], s - x) }
            x -= s
        }
        return (0, 0, 0)
    }
}

struct BreatheView: View {
    @State private var open: Breath?
    @AppStorage("breathe.buzz") private var buzz = true
    var body: some View {
        Page { BackHeader("Body") } content: {
            PageTitle("Breathe", "A few slow minutes bring your heart rate down.").padding(.bottom, 14)
            ForEach(Array(Breath.all.enumerated()), id: \.element.id) { i, b in Row(b.name, b.sub, value: "\(b.minutes) min", first: i == 0) { open = b } }
            Toggle2("Feel it on your strap", "It buzzes when it’s time to breathe in and out", on: buzz) { buzz = $0 }
        }
        .fullScreenCover(item: $open) { BreathSession(b: $0, buzz: buzz) }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--breathe") { open = Breath.all[0] } }
        #endif
    }
}

private struct BreathSession: View {
    let b: Breath, buzz: Bool
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date().addingTimeInterval(3)
    @State private var first: Int?
    @State private var lowest: Int?
    @State private var over = false

    private var total: Double { (Double(b.minutes) * 60 / b.round).rounded() * b.round }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); Button { Haptic.tick(); dismiss() } label: { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44, alignment: .trailing) }.buttonStyle(Press()).accessibilityLabel("Close") }.frame(height: 52)
            TimelineView(.animation(paused: over)) { tl in
                let t = tl.date.timeIntervalSince(start), s = b.at(max(0, t))
                VStack(spacing: 0) {
                    Text(over ? "Well done." : t < 0 ? "Get comfortable" : ["Breathe in", "Hold", "Breathe out", "Hold"][s.step]).font(.g(30, .medium)).tracking(-0.45).contentTransition(.opacity).animation(.easeInOut(duration: 0.3), value: s.step)
                    Text(over ? result : t < 0 ? b.sub : "\(Int(s.left.rounded(.up)))").font(.g(17)).monospacedDigit().foregroundStyle(C.sub).padding(.top, 4)
                    Lung(full: over || t < 0 ? 0 : s.full, t: tl.date.timeIntervalSinceReferenceDate).frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(over ? " " : Fmt.clockLeft(max(0, total - max(0, t)))).font(.g(17)).monospacedDigit().foregroundStyle(C.grey)
                }
            }
            HStack(spacing: 10) { Beat(bpm: live.connected ? live.heartRate : nil); Text(live.connected ? live.heartRate.map { "\($0) bpm" } ?? "–" : "Strap not connected").font(.g(17)).monospacedDigit().foregroundStyle(C.sub) }.frame(height: 56)
            Button("Done") { dismiss() }.buttonStyle(Big()).opacity(over ? 1 : 0).disabled(!over).padding(.bottom, 12)
        }
        .padding(.horizontal, 24).background(Color.black.ignoresSafeArea()).foregroundStyle(.white).preferredColorScheme(.dark).dynamicTypeSize(...DynamicTypeSize.xLarge)
        .task { await guide() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; model.startRealtimeHR() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; model.stopRealtimeHR() }
        .onChange(of: live.heartRate) { if let h = live.heartRate, live.connected { if first == nil { first = h }; lowest = min(lowest ?? h, h) } }
    }
    private var result: String {
        if let f = first, let l = lowest, f - l >= 3 { return "Your heart rate went from \(f) down to \(l)." }
        return "\(b.minutes) minutes of slow breathing."
    }
    /// Buzzes and taps at every change, on its own clock so it can't drift away from the picture.
    private func guide() async {
        var t = 0.0
        while t < total - 0.01 {
            for (i, s) in b.steps.enumerated() where s > 0 {
                try? await Task.sleep(for: .seconds(max(0, start.addingTimeInterval(t).timeIntervalSinceNow)))
                if Task.isCancelled { return }
                UIImpactFeedbackGenerator(style: i == 0 ? .medium : .soft).impactOccurred()
                if buzz, i == 0 || i == 2 { model.buzz(loops: UInt8(i == 0 ? BreathPacer.inhaleLoops : BreathPacer.exhaleLoops)) }
                t += s
            }
        }
        try? await Task.sleep(for: .seconds(max(0, start.addingTimeInterval(total).timeIntervalSinceNow)))
        if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.6)) { over = true }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }
}

/// A round field of dots that opens and closes with the breath.
private struct Lung: View {
    let full: Double, t: Double
    var body: some View {
        Canvas { c, s in
            let m = CGPoint(x: s.width / 2, y: s.height / 2), big = min(s.width, s.height) / 2 - 8, n = 220
            let wide = big * (0.34 + 0.66 * full)
            for i in 0..<n {
                let k = Double(i) / Double(n), a = Double(i) * 2.399963 + t * 0.05, d = sqrt(k) * wide
                let r = (1.5 + 2.6 * (1 - k)) * (0.75 + 0.45 * full) * (1 + 0.1 * sin(t * 1.3 + Double(i)))
                let p = CGPoint(x: m.x + cos(a) * d, y: m.y + sin(a) * d)
                c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: 0x6FA0FF).mix(0xE9EEF5, 0.25 + 0.75 * full * (1 - k * 0.6)).opacity(1 - 0.55 * k)))
            }
        }
        .accessibilityHidden(true)
    }
}
extension Color {
    /// From blue towards white, as the breath goes in.
    func mix(_ to: Int, _ f: Double) -> Color {
        let a = (111.0, 160.0, 255.0), b = (Double(to >> 16 & 255), Double(to >> 8 & 255), Double(to & 255)), f = min(1, max(0, f))
        return Color(.sRGB, red: (a.0 + (b.0 - a.0) * f) / 255, green: (a.1 + (b.1 - a.1) * f) / 255, blue: (a.2 + (b.2 - a.2) * f) / 255)
    }
}
extension Fmt { static func clockLeft(_ s: Double) -> String { let n = Int(s.rounded(.up)); return "\(n / 60):" + String(format: "%02d", n % 60) } }
