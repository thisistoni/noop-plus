import Combine
import SwiftUI
import UIKit
import WhoopProtocol

/// One saved recording. A file each, so the database the original Noop shares stays untouched.
struct Ecg: Codable, Identifiable, Hashable {
    var at: Date, samples: [Int16], bpm: Int?, quality: Int, left: Bool
    var code: Int                            // the strap's own rhythm code. Kept, never shown: nobody has checked it outside of WHOOP.
    var id: Date { at }
    var seconds: Double { Double(samples.count) / Self.rate }
    static let rate = 100.0
    var clear: String { quality >= 3 ? "Clear" : quality == 2 ? "Good enough" : "Noisy" }

    static let folder: URL = { let u = URL.applicationSupportDirectory.appending(path: "ecg"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }()
    private var file: URL { Self.folder.appending(path: "\(Int(at.timeIntervalSince1970)).json") }
    static func all() -> [Ecg] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { try? JSONDecoder().decode(Ecg.self, from: Data(contentsOf: $0)) }.sorted { $0.at > $1.at }
    }
    func save() { try? JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    func delete() { try? FileManager.default.removeItem(at: file) }
}

/// What gets drawn. The saved samples stay as the strap sent them.
/// Slow waves from breathing and moving fingers are several times taller than a heartbeat at the wrist, so they are taken out.
struct EcgLine {
    var v: [Double], low: Double, high: Double
    init(_ e: Ecg) { self.init(e.samples) }
    init(_ raw: [Int16]) {
        var f = HighPass(), b = HighPass()
        let s = raw.dropFirst(Self.settled(raw)).map(Double.init)
        v = s.map { f.next($0) }.reversed().map { b.next($0) }.reversed()   // forwards and backwards, so no beat moves
        (low, high) = Self.reach(v[...])
    }
    /// Right after the first touch the signal jumps far out, then goes flat for a moment. Where that's over, in samples.
    static func settled(_ s: [Int16]) -> Int {
        let span = stride(from: 0, to: s.count - 99, by: 100).map { i in Int(s[i..<i + 100].max()!) - Int(s[i..<i + 100].min()!) }
        guard span.count > 8 else { return 0 }
        let usual = span.sorted()[span.count / 2]
        return ((span.prefix(6).lastIndex { $0 * 2 > usual * 5 || $0 * 10 < usual }) ?? -1) * 100 + 100
    }
    /// The usual lowest and highest of two seconds, with room around them. One bad movement can't flatten every beat.
    static func reach(_ s: ArraySlice<Double>) -> (Double, Double) {
        let parts = stride(from: s.startIndex, to: s.endIndex, by: 200).map { s[$0..<min($0 + 200, s.endIndex)] }.filter { $0.count >= 100 }
        guard !parts.isEmpty else { return (-100, 100) }
        let a = parts.map { $0.min()! }.sorted()[parts.count / 2], b = parts.map { $0.max()! }.sorted()[parts.count / 2]
        let m = (a + b) / 2, h = max(40, (b - a) / 2 * 1.4); return (m - h, m + h)
    }
}
/// Second order Butterworth high-pass at 2 Hz.
struct HighPass {
    private static let k = tan(Double.pi * 2 / Ecg.rate), n = 1 / (1 + 2.0.squareRoot() * k + k * k)
    private var first: Double?, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    mutating func next(_ raw: Double) -> Double {
        if first == nil { first = raw }
        let x = raw - first!, k = Self.k, n = Self.n
        let y = n * (x - 2 * x1 + x2) - 2 * (k * k - 1) * n * y1 - (1 - 2.0.squareRoot() * k + k * k) * n * y2
        (x2, x1, y2, y1) = (x1, x, y1, y); return y
    }
}

/// Talks to the strap during a recording.
@MainActor final class EcgRecorder: ObservableObject {
    enum Step: Equatable { case idle, starting, running, done(Ecg), failed(String) }
    @Published private(set) var step = Step.idle
    @Published private(set) var progress = 0.0
    @Published private(set) var touching = true
    @Published private(set) var bpm: Int?
    private(set) var samples: [Int16] = []
    private(set) var line: [Double] = []     // the same without slow waves, for the moving line
    private var filter = HighPass(), from = (-100.0, 100.0), to = (-100.0, 100.0), since = Date.distantPast
    /// Lowest and highest of the moving line. Glides, so the line never jumps.
    func reach(_ now: Date) -> (Double, Double) {
        let p = min(1, max(0, now.timeIntervalSince(since))), q = p * p * (3 - 2 * p)
        return (from.0 + (to.0 - from.0) * q, from.1 + (to.1 - from.1) * q)
    }
    private func add(_ s: [Int16]) {
        samples += s; line += s.map { filter.next(Double($0)) }
        let now = Date(); from = reach(now); to = EcgLine.reach(line.suffix(600)); since = now
        if samples.count <= 400 { from = to }
    }
    private(set) var first = Date()          // when the first packet came, so the line can run smoothly behind it
    private var best: [Int] = [], watch: Task<Void, Never>?, tried = false, heard = false, last = Date(), began = Date()
    private weak var model: AppModel?
    private var left = true

    func start(_ m: AppModel, left: Bool) {
        model = m; self.left = left; tried = false
        UserDefaults.standard.set(true, forKey: PuffinExperiment.ecgKey); UserDefaults.standard.set(true, forKey: PuffinExperiment.ecgRawDataKey)
        UIApplication.shared.isIdleTimerDisabled = true
        begin()
    }
    private func begin() {
        guard let m = model else { return }
        samples = []; line = []; filter = HighPass(); best = []; heard = false; progress = 0; bpm = nil; touching = true; began = Date(); last = Date(); step = .starting
        m.ble.onEcg = { [weak self] p in Task { @MainActor in self?.take(p) } }
        watch?.cancel()
        watch = Task { [weak self] in
            // The strap has to know the wrist, or the line is upside down. It remembers, so that's only sent when it changes.
            let key = "ecg.wrist." + (m.live.advertisingName ?? ""), want = self?.left == true ? 2 : 1
            if UserDefaults.standard.integer(forKey: key) != want {
                m.ble.ecgSelectWrist(want == 2 ? .left : .right)
                try? await Task.sleep(for: .seconds(1))
            }
            if Task.isCancelled { return }
            m.ble.ecgStartCapture()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                if heard { UserDefaults.standard.set(want, forKey: key) }
                if !heard, Date().timeIntervalSince(began) > 9 { if tried { fail("Your strap didn’t send anything. Make sure it’s a WHOOP MG and close the WHOOP app.") } else { await unlock() }; return }
                if !m.live.connected { fail("The strap lost its connection."); return }
                if heard, samples.isEmpty, Date().timeIntervalSince(began) > 30 { fail("Nothing to read yet. Hold both metal sides of the clasp and keep your fingers there."); return }
                if heard, Date().timeIntervalSince(last) > 8 { samples.count >= 2500 ? finish(nil) : fail("The recording stopped. Try again and keep your fingers still."); return }
                if Date().timeIntervalSince(began) > 80 { samples.count >= 2500 ? finish(nil) : fail("There wasn’t enough contact. Press a little firmer."); return }
            }
        }
    }
    /// Some straps keep their ECG locked until a setting is on. One try with it.
    private func unlock() async {
        guard let m = model else { return }
        tried = true; m.ble.ecgStopCapture(reportsResult: false)
        m.ble.setEcgRawDataGate(true)
        try? await Task.sleep(for: .seconds(4))
        if step == .starting { begin() }
    }
    private func take(_ p: LabradorR17) {
        guard step == .starting || step == .running else { return }
        heard = true; last = Date(); touching = p.presence
        if p.presence || !samples.isEmpty {
            if samples.isEmpty { first = Date(); withAnimation(.snappy) { step = .running }; Haptic.tick() }
            add(p.samples)
        }
        if p.liveHR > 25 { bpm = Int(p.liveHR) }
        if p.signalQualityRaw <= 3 { best.append(Int(p.signalQualityRaw)) }
        if p.progress.raw <= 100 { withAnimation(.linear(duration: 1)) { progress = max(progress, Double(p.progress.raw) / 100) } }
        if p.isInvalid, samples.count > 500 { fail("The strap couldn’t read it. Sit still and rest your arms on a table."); return }
        if p.isTerminal { finish(p) }
    }
    private func finish(_ p: LabradorR17?) {
        let q = best.sorted(), e = Ecg(at: began, samples: samples, bpm: p.flatMap { $0.averageHR > 25 ? Int($0.averageHR) : nil } ?? bpm, quality: q.isEmpty ? 0 : q[q.count / 2], left: left, code: Int(p?.arrhythmiaCheckResultRaw ?? 0))
        end(); e.save(); UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.snappy) { progress = 1; step = .done(e) }
    }
    private func fail(_ t: String) { end(); UINotificationFeedbackGenerator().notificationOccurred(.warning); withAnimation(.snappy) { step = .failed(t) } }
    private func end() {
        watch?.cancel(); watch = nil; model?.ble.onEcg = nil; UIApplication.shared.isIdleTimerDisabled = false
        model?.ble.ecgStopCapture(reportsResult: false)
        // Starting pauses a running sync, so go on with it.
        let m = model; Task { try? await Task.sleep(for: .seconds(3)); m?.ble.requestSync(.foreground) }
    }
    func stop() { if step == .starting || step == .running { end() }; step = .idle }

    /// If a recording was cut off, the strap goes on measuring. Tells it to stop once it's back.
    static func tidy(_ m: AppModel) {
        cut = m.live.$connected.removeDuplicates().filter { $0 }.delay(for: .seconds(6), scheduler: DispatchQueue.main).sink { [weak m] _ in
            if let b = m?.ble, b.ecgMayBeRunning, b.onEcg == nil { b.ecgStopCapture(reportsResult: false) }
        }
    }
    private static var cut: AnyCancellable?

    #if DEBUG
    /// A made-up heartbeat for the simulator.
    nonisolated static func fake(_ n: Int, _ from: Int = 0) -> [Int16] {
        (from..<from + n).map { i in
            let t = (Double(i) / 100).truncatingRemainder(dividingBy: 0.86), g = { (c: Double, w: Double, a: Double) in a * exp(-pow((t - c) / w, 2)) }
            return Int16(g(0.18, 0.025, 90) + g(0.30, 0.009, -110) + g(0.325, 0.011, 1000) + g(0.352, 0.011, -230) + g(0.56, 0.045, 210) + 14 * sin(Double(i) / 3.1) + 30 * sin(Double(i) / 160))
        }
    }
    func pretend(_ upTo: Double) {
        step = .running; first = Date(); touching = true; bpm = 70; began = Date()
        let real = CommandLine.arguments.contains("--ecg-saved") ? Ecg.all().last?.samples : nil
        Task { var i = 0; while step == .running { add(real.map { Array($0.dropFirst(i * 100).prefix(100)) } ?? Self.fake(100, i * 100)); i += 1; progress = Double(i) / 38; if progress >= upTo { finish(nil); return }; try? await Task.sleep(for: .seconds(1)) } }
    }
    #endif
}

struct EcgView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var ble: BLEManager
    @State private var all: [Ecg] = []
    @State private var recording = false
    var body: some View {
        Page { BackHeader("Body") } content: {
            PageTitle("ECG", "The electrical signal of your heart, in 40 seconds.").padding(.bottom, 16)
            if let e = all.first { let l = EcgLine(e); Strip(v: Array(l.v.prefix(500)), low: l.low, high: l.high).frame(height: 110) } else { VStack(spacing: 16) { Hands(); Text("Hold both metal sides with your other hand").font(.g(15)).foregroundStyle(C.grey).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).padding(.vertical, 10) }
            Button("Record") { Haptic.tick(); recording = true }.buttonStyle(Big()).padding(.top, 18).disabled(!ready).opacity(ready ? 1 : 0.4)
            if !ready { Text(live.connected ? "This needs a WHOOP MG. The 5.0 and 4.0 have no electrodes." : "Connect your strap first.").font(.g(15)).foregroundStyle(C.grey).padding(.top, 10) }
            if !all.isEmpty {
                Section2("Recordings")
                ForEach(Array(all.enumerated()), id: \.element.id) { i, e in
                    Row(Fmt.string(e.at, "EEE d MMM, HH:mm"), e.clear, value: e.bpm.map { "\($0) bpm" } ?? "", first: i == 0, opens: true) { path.append(.ecgOne(e)) }
                }
            }
        }
        .onAppear { all = Ecg.all() }
        .fullScreenCover(isPresented: $recording, onDismiss: { all = Ecg.all() }) { EcgRecording { e in recording = false; if let e { path.append(.ecgOne(e)) } } }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--ecg") { recording = true } }
        #endif
    }
    private var ready: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--demo-live") { return true }
        #endif
        return live.connected && live.encryptedBond && ble.isWhoop5MG
    }
}

/// The strap with the two places to touch.
/// The strap, with a light where thumb and index finger go. Our own render, see scripts/band.
private struct Hands: View {
    var height: CGFloat = 286
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Image("Band").resizable().scaledToFit().overlay {
            GeometryReader { g in
                TimelineView(.animation(minimumInterval: 1 / 30, paused: calm)) { t in
                    let p = calm ? 0.35 : (t.date.timeIntervalSinceReferenceDate / 1.8).truncatingRemainder(dividingBy: 1)
                    ForEach([CGPoint(x: 0.655, y: 0.428), CGPoint(x: 0.07, y: 0.29)], id: \.x) { spot($0, g.size, p) }
                }
            }
        }
        .frame(height: height).accessibilityElement().accessibilityLabel("The strap. Hold both metal sides of the clasp")
    }
    private func spot(_ at: CGPoint, _ s: CGSize, _ p: Double) -> some View {
        let h = s.height / 286
        return ZStack {
            Circle().stroke(C.blue, lineWidth: 2).frame(width: 20 * h, height: 20 * h).scaleEffect(1 + 1.5 * p).opacity(1 - p)
            Circle().fill(C.blue).frame(width: 16 * h, height: 16 * h).shadow(color: C.blue.opacity(0.9), radius: 9)
        }
        .position(x: s.width * at.x, y: s.height * at.y)
    }
}

private struct EcgRecording: View {
    let done: (Ecg?) -> Void
    @EnvironmentObject private var model: AppModel
    @StateObject private var r = EcgRecorder()
    @AppStorage("ecg.left") private var left = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Spacer(); Button { Haptic.tick(); r.stop(); done(nil) } label: { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44, alignment: .trailing) }.buttonStyle(Press()).accessibilityLabel("Close") }.frame(height: 52)
            switch r.step {
            case .idle: intro
            case .failed(let t): failed(t)
            default: running
            }
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Color.black.ignoresSafeArea()).foregroundStyle(.white).preferredColorScheme(.dark)
        .onChange(of: r.step) { if case .done(let e) = r.step { Task { try? await Task.sleep(for: .seconds(1.2)); done(e) } } }
        .onDisappear { r.stop() }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--ecg"), !CommandLine.arguments.contains("--ecg-intro") { r.pretend(CommandLine.arguments.contains("--ecg-done") ? 0.2 : 1) } }
        #endif
    }
    private var intro: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("Sit down and relax.", "It takes about 40 seconds.")
            Spacer(minLength: 0)
            Hands().frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            Row("1. Rest both arms on a table", first: true)
            Row("2. Hold both metal sides of the clasp", "With thumb and index finger of your other hand")
            Row("3. Keep still and don’t talk")
            Row(title: "The strap is on my") { Picker("Wrist", selection: $left) { Text("left wrist").tag(true); Text("right wrist").tag(false) }.tint(.white) }
            Button("Start") { Haptic.tick(); r.start(model, left: left) }.buttonStyle(Big()).padding(.top, 14).padding(.bottom, 12)
        }
    }
    private var running: some View {
        VStack(alignment: .leading, spacing: 0) {
            let wait = r.step == .starting
            PageTitle(wait ? "Hold the clasp." : !r.touching ? "Keep touching." : r.progress >= 1 ? "Done." : "Hold still.", wait ? "Waiting for the signal." : r.touching ? "\(max(0, Int((1 - r.progress) * 38))) seconds left" : "The contact was lost for a moment.").monospacedDigit()
            Spacer(minLength: 0)
            if wait { Hands().frame(maxWidth: .infinity) } else { LiveStrip(r: r).frame(height: 230).padding(.horizontal, -24) }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(tight: r.bpm.map(String.init) ?? "–", -4).font(.fixed(84)).monospacedDigit().contentTransition(.numericText()); Text("bpm").font(.g(20)).foregroundStyle(C.grey)
            }
            // One dot for each second, filling up.
            Dots(Int(r.progress * 40)) { s in (0..<40).map { i in let on = Double(i) < r.progress * 40; return Dot(x: (CGFloat(i) + 0.5) * s.width / 40, y: s.height / 2, r: on ? 3.4 : 1.4, c: on ? .white : .mid) } }
                .frame(height: 16).padding(.top, 10).padding(.bottom, 30)
        }
    }
    private func failed(_ t: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("That didn’t work.", t)
            Spacer()
            Button("Try again") { Haptic.tick(); r.start(model, left: left) }.buttonStyle(Big())
            Button("Close") { done(nil) }.font(.g(17, .medium)).foregroundStyle(C.sub).frame(maxWidth: .infinity, minHeight: 56).buttonStyle(Press())
        }
    }
}

/// The line as it comes in: the newest on the right, with a soft light at its tip.
private struct LiveStrip: View {
    @ObservedObject var r: EcgRecorder
    var body: some View {
        TimelineView(.animation) { t in
            Canvas { c, s in
                grid(c, s, 3.6)
                // A packet holds a second, so the line runs a good second behind and never stops.
                let pos = min(Double(r.line.count), max(0, t.date.timeIntervalSince(r.first) - 0.4) * Ecg.rate), n = Int(pos), span = 360
                let a = max(0, n - span); guard n - a > 2 else { return }
                let (lo, hi) = r.reach(t.date), w = s.width - 30
                var l = Path(); var tip = CGPoint.zero
                for i in a..<n { let p = CGPoint(x: w - CGFloat(pos - Double(i)) / CGFloat(span) * w, y: s.height - CGFloat((r.line[i] - lo) / (hi - lo)) * s.height); i == a ? l.move(to: p) : l.addLine(to: p); tip = p }
                c.stroke(l, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white]), startPoint: .zero, endPoint: CGPoint(x: w * 0.4, y: 0)), style: .init(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                c.fill(Path(ellipseIn: CGRect(x: tip.x - 11, y: tip.y - 11, width: 22, height: 22)), with: .color(C.runDown.opacity(0.3)))
                c.fill(Path(ellipseIn: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10)), with: .color(C.runDown))
            }
        }
        .accessibilityHidden(true)
    }
}
/// Dots instead of ECG paper: one every fifth of a second.
private func grid(_ c: GraphicsContext, _ s: CGSize, _ seconds: Double) {
    let d = s.width / (seconds * 5); var p = Path()
    for x in stride(from: d / 2, to: s.width, by: d) { for y in stride(from: d / 2, to: s.height, by: d) { p.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)) } }
    c.fill(p, with: .color(C.line))
}

struct Strip: View {
    let v: [Double], low: Double, high: Double
    var body: some View {
        Canvas { c, s in
            grid(c, s, Double(v.count) / Ecg.rate)
            guard v.count > 2 else { return }
            var l = Path()
            for i in v.indices { let p = CGPoint(x: CGFloat(i) / CGFloat(v.count - 1) * s.width, y: s.height - CGFloat((v[i] - low) / (high - low)) * s.height); i == 0 ? l.move(to: p) : l.addLine(to: p) }
            c.stroke(l, with: .color(.white), style: .init(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
        }
        .accessibilityLabel("ECG line")
    }
}

struct EcgOneView: View {
    let e: Ecg
    private let line: EcgLine
    init(e: Ecg) { self.e = e; line = EcgLine(e) }
    @Environment(\.dismiss) private var dismiss
    @State private var pdf: URL?
    @State private var deleting = false
    var body: some View {
        Page { HStack { BackButton("ECG"); Spacer(); if let pdf { ShareLink(item: pdf) { Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44, alignment: .trailing) }.accessibilityLabel("Share as PDF") } } } content: {
            Headline(value: e.bpm.map(String.init) ?? "–", name: "Average heart rate", line: Fmt.string(e.at, "EEEE d MMMM, HH:mm"), unit: "bpm")
            VStack(spacing: 18) { ForEach(0..<rows, id: \.self) { i in row(i) } }.padding(.top, 26)
            Text("Five seconds in each line").font(.g(13)).foregroundStyle(C.grey).padding(.top, 10)
            Section2("Details")
            Row("Signal", value: e.clear, first: true); Row("Length", value: "\(line.v.count / 100) s"); Row("Worn on", value: e.left ? "Left wrist" : "Right wrist")
            Text("Noop+ shows the signal and doesn’t judge the rhythm. A doctor can read it from the PDF.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            Row("Delete this recording") { deleting = true }.padding(.top, 14)
        }
        .task { pdf = EcgPaper.pdf(e) }
        .alert("Delete this recording?", isPresented: $deleting) { Button("Delete", role: .destructive) { e.delete(); dismiss() }; Button("Cancel", role: .cancel) {} }
    }
    private var rows: Int { (line.v.count + 499) / 500 }
    private func row(_ i: Int) -> some View {
        let p = Array(line.v.dropFirst(i * 500).prefix(500))
        return GeometryReader { g in Strip(v: p, low: line.low, high: line.high).frame(width: max(1, g.size.width * CGFloat(p.count) / 500)) }.frame(height: 84)
    }
}

/// An A4 page for every 40 seconds that a doctor can read: 25 mm a second, on ECG paper.
enum EcgPaper {
    @MainActor static func pdf(_ e: Ecg) -> URL? {
        let mm = 72 / 25.4, page = CGRect(x: 0, y: 0, width: 297 * mm, height: 210 * mm), left = 23.5 * mm, wide = 250 * mm, tall = 35 * mm
        let to = URL.temporaryDirectory.appending(path: "ECG \(Fmt.string(e.at, "yyyy-MM-dd HH.mm")).pdf")
        let d = UIGraphicsPDFRenderer(bounds: page).pdfData { k in
            let c = k.cgContext
            func text(_ t: String, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ w: UIFont.Weight = .regular, _ col: UIColor = .black) { (t as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: s, weight: w), .foregroundColor: col]) }
            func words() {
                text("ECG, single lead", left, 10 * mm, 17, .semibold)
                text("\(Fmt.string(e.at, "d MMMM yyyy, HH:mm"))   Average heart rate \(e.bpm.map { "\($0) bpm" } ?? "not available")   \(e.left ? "Left" : "Right") wrist to the other hand   Signal: \(e.clear.lowercased())", left, 18 * mm, 10)
                text("25 mm per second. The height is not calibrated in millivolts. Slow waves under 2 Hz are filtered out, which changes the shape of ST and T.", left, 188 * mm, 9, .regular, .darkGray)
                text("Recorded with a WHOOP MG and Noop+.", left, 193 * mm, 9, .regular, .darkGray)
            }
            let l = EcgLine(e)
            for at in 0..<max(4, (l.v.count + 999) / 1000) {
                let r = at % 4
                if r == 0 { k.beginPage(); c.setFillColor(UIColor.white.cgColor); c.fill(page); words() }
                let y = (27 + CGFloat(r) * 40) * mm
                for (gap, col) in [(1.0, UIColor(red: 1, green: 0.87, blue: 0.87, alpha: 1)), (5.0, UIColor(red: 1, green: 0.68, blue: 0.68, alpha: 1))] {
                    c.setStrokeColor(col.cgColor); c.setLineWidth(gap == 1 ? 0.25 : 0.5)
                    for x in stride(from: 0.0, through: 250, by: gap) { c.move(to: CGPoint(x: left + x * mm, y: y)); c.addLine(to: CGPoint(x: left + x * mm, y: y + tall)) }
                    for v in stride(from: 0.0, through: 35, by: gap) { c.move(to: CGPoint(x: left, y: y + v * mm)); c.addLine(to: CGPoint(x: left + wide, y: y + v * mm)) }
                    c.strokePath()
                }
                let p = l.v.dropFirst(at * 1000).prefix(1000); guard p.count > 2 else { continue }
                c.saveGState(); c.clip(to: CGRect(x: left, y: y, width: wide, height: tall))   // a movement can be taller than the box
                c.setStrokeColor(UIColor.black.cgColor); c.setLineWidth(0.8); c.setLineJoin(.round)
                for (i, v) in p.enumerated() { let q = CGPoint(x: left + CGFloat(i) / 1000 * wide, y: y + tall - CGFloat((v - l.low) / (l.high - l.low)) * tall); i == 0 ? c.move(to: q) : c.addLine(to: q) }
                c.strokePath(); c.restoreGState()
            }
        }
        return (try? d.write(to: to)) == nil ? nil : to
    }
}
