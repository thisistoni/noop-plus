import StrandAnalytics
import SwiftUI
import WhoopStore

/// Heart rate as one calm line, in the colour of its zone.
struct HeartLine {
    let resting: Double, highest: Double, low: Double, high: Double

    /// Where zone `i` starts, 1 to 5.
    func edge(_ i: Int) -> Double { resting + (highest - resting) * Double(40 + i * 10) / 100 }
    func zone(_ bpm: Double) -> Int { (1...5).last { bpm >= edge($0) } ?? 0 }
    func y(_ v: Double, _ h: CGFloat) -> CGFloat { h - CGFloat((min(high, max(low, v)) - low) / (high - low)) * h }

    func gradient(_ h: CGFloat, zones z: [Color] = C.zones) -> GraphicsContext.Shading {
        var s: [Gradient.Stop] = []
        func at(_ v: Double, _ c: Color) { s.append(.init(color: c, location: min(1, max(0, y(v, h) / h)))) }
        at(high, z[5])
        for i in (1...5).reversed() { at(edge(i) + 2, z[i]); at(edge(i) - 2, z[i - 1]) }
        at(low, z[0])
        return .linearGradient(Gradient(stops: s), startPoint: .zero, endPoint: CGPoint(x: 0, y: h))
    }

    func path(_ p: [CGPoint]) -> Path {
        var l = Path(); l.move(to: p[0])
        for i in 1..<p.count - 1 { l.addQuadCurve(to: CGPoint(x: (p[i].x + p[i + 1].x) / 2, y: (p[i].y + p[i + 1].y) / 2), control: p[i]) }
        l.addLine(to: p[p.count - 1]); return l
    }

    func draw(_ c: GraphicsContext, _ p: [CGPoint], _ h: CGFloat, on back: Color = .black) {
        guard p.count > 1 else { return }
        let l = path(p)
        var f = l; f.addLine(to: CGPoint(x: p[p.count - 1].x, y: h)); f.addLine(to: CGPoint(x: p[0].x, y: h)); f.closeSubpath()
        var g = c; g.opacity = 0.2; g.fill(f, with: gradient(h))
        c.fill(f, with: .linearGradient(Gradient(colors: [back.opacity(0), back]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        c.stroke(l, with: gradient(h), style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }

    /// Two lines to read the height by: where Steady and Very hard begin.
    func rules(_ c: GraphicsContext, _ s: CGSize) {
        for i in [2, 4] {
            let v = y(edge(i), s.height)
            c.fill(Path(CGRect(x: 0, y: v, width: s.width - 34, height: 1)), with: .color(C.line))
            c.draw(Text("\(Int(edge(i).rounded(.up)))").font(.fixed(13, .medium)).foregroundColor(C.grey), at: CGPoint(x: s.width, y: v), anchor: .trailing)
        }
    }
}

extension HeartLine {
    /// Fitted to a workout's line, with room above and below it.
    init(_ x: WorkoutDetail) {
        let bpm = x.line.map(\.bpm)
        self.init(resting: x.resting, highest: x.highest, low: min(x.resting + 15, bpm.min()! - 4), high: max(bpm.max()! + 6, x.resting + (x.highest - x.resting) * 0.84))
    }
}

struct Three: View {
    let items: [(String, String)]
    var notes: [String?] = []           // a quiet line under each, such as "4 more than usual"
    init(_ i: [(String, String)], notes: [String?] = []) { items = i; self.notes = notes }
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(tight: items[i].0, -0.7).font(.g(28, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                    Text(items[i].1).font(.g(15)).foregroundStyle(C.grey)
                    if notes.contains(where: { $0 != nil }) { Text(notes.indices.contains(i) ? notes[i] ?? " " : " ").font(.g(13)).foregroundStyle(C.grey).monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.trailing, 8) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    /// 3.42 km
}

struct WorkoutView: View {
    @State var w: Workout
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var moving: Draft?
    @Environment(\.dismiss) private var dismiss
    @State private var x: WorkoutDetail?
    @State private var sheet: How?
    @State private var renaming = false
    @State private var deleting = false
    @State private var poster: Poster?

    private var mine: Bool { let k = WorkoutSource.classify(w.row.source); return k == .manual || k == .detected }

    var body: some View {
        Page {
            // There from the start, and usable once the heart rate line is in, so the header never changes.
            HStack { BackButton("Back"); Spacer(); ShareIcon { if let x { poster = .workout(w, x) } }.opacity(x == nil ? 0.4 : 1).disabled(x == nil) }
        } content: {
            let r = w.row
            PageTitle(w.name, "\(w.when), \(Fmt.clock(r.startTs)) to \(Fmt.clock(r.endTs))").padding(.bottom, 10)
            Headline(value: r.strain.map { String(Int($0.rounded())) } ?? "–", name: "Strain",
                     line: "",
                     info: r.strain != nil && x?.zones.count == 6 ? { if let x { sheet = .workout(w, x) } } : nil)
            if let x {
                if x.line.count > 2 { WorkoutChart(x: x, from: r.startTs, to: r.endTs).padding(.top, 26) }
                let was = earlier
                Three([(r.avgHr.map(String.init) ?? "–", "Average bpm"), (r.maxHr.map(String.init) ?? "–", "Highest bpm"), w.minutes < 60 ? (String(Int(w.minutes.rounded())), "Minutes") : (Fmt.hm(w.minutes), "Hours")],
                      notes: [r.avgHr.flatMap { Self.than(Double($0), was.compactMap { $0.avgHr.map(Double.init) }) { "\(Int($0.rounded()))" } },
                              r.maxHr.flatMap { Self.than(Double($0), was.compactMap { $0.maxHr.map(Double.init) }) { "\(Int($0.rounded()))" } },
                              Self.than(w.minutes, was.map { Workout(row: $0).minutes }) { "\(Int($0.rounded())) min" }]).padding(.top, 28)
                if let m = r.distanceM, m >= 50 {
                    let onFoot = WorkoutCatalog.isOnFoot(r.sport), km = m / 1000
                    Three([(UnitText.far(m), UnitText.farName),
                           onFoot ? (UnitText.pace(w.minutes * 60 / km), UnitText.paceName) : (UnitText.speed(m / (w.minutes * 60)), UnitText.speedName),
                           (r.energyKcal.map { String(Int($0.rounded())) } ?? "–", "Calories")],
                          notes: [Self.than(m, was.compactMap(\.distanceM), still: UnitText.imperial ? 160.9 : 100) { "\(UnitText.far($0)) \(UnitText.farShort)" }]).padding(.top, 20)
                } else if let k = r.energyKcal {
                    Three([(String(Int(k.rounded())), "Calories")]).padding(.top, 20)
                }
                if x.route.count > 1 { Section2("Route"); RouteShape(p: x.route) }
                if x.zones.dropFirst().reduce(0, +) >= 0.5 { Section2("Time in each zone"); ZoneBars(zones: x.zones, resting: x.resting, highest: x.highest, below: true) }
                if let d = x.drop, d.end > d.after {
                    Section2("After you stopped")
                    Row("Your heart rate fell by \(d.end - d.after) bpm", "From \(d.end) to \(d.after) in the first minute", first: true)
                }
            }
            if mine {
                Section2("Edit")
                Row("Change the sport", first: true) { renaming = true }
                Row("Change the time") { moving = Draft(kind: .edit, start: w.start, end: Date(timeIntervalSince1970: Double(w.row.endTs)), sport: w.row.sport, old: w.row) }
                Row("Delete this workout") { deleting = true }
            }
        }
        .task(id: w) { x = await store.workoutDetail(w) }
        // Right after a workout, the strap may still hold some of it.
        .onChange(of: live.lastSyncedAt) { Task { x = await store.workoutDetail(w) } }
        .formulaSheet($sheet)
        .sheet(item: $moving) { d in Sheet { DraftSheet(d: d) { w = $0 } } }
        .sheet(isPresented: $renaming) { Sheet { SportPicker(title: "Change the sport") { change($0) } } }
        .posterSheet($poster)
        #if DEBUG
        .task(id: x == nil) { if let x, Debug.arg("--poster-sheet") == "workout" { try? await Task.sleep(for: .seconds(1)); poster = .workout(w, x) } }
        #endif
        .alert("Delete this workout?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { Task { await model.repo.deleteWorkout(w.row); dismiss(); await store.workoutsChanged() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your heart rate and the day’s strain stay.") }
    }

    /// The last ten of the same sport before this one.
    private var earlier: [WorkoutRow] { Array(store.workouts.map(\.row).filter { Say.sport($0.sport) == w.name && $0.startTs < w.row.startTs }.prefix(10)) }
    /// "4 more than usual", from three of the same sport before it or more. Within `still` of the usual, it's "as usual".
    static func than(_ v: Double, _ earlier: [Double], still: Double = 1, _ say: (Double) -> String) -> String? {
        guard let d = Usual.against(v, earlier) else { return nil }
        return abs(d) < still ? "as usual" : "\(say(abs(d))) \(d > 0 ? "more" : "less") than usual"
    }

    private func change(_ sport: String) {
        renaming = false
        let o = w.row
        guard sport != o.sport else { return }
        let n = WorkoutRow(startTs: o.startTs, endTs: o.endTs, sport: sport, source: "manual", durationS: o.durationS, energyKcal: o.energyKcal, avgHr: o.avgHr,
                           maxHr: o.maxHr, strain: o.strain, distanceM: o.distanceM, zonesJSON: o.zonesJSON, notes: o.notes, steps: o.steps)
        if let way = RouteStore.load(startTs: o.startTs, sport: o.sport) { RouteStore.store(way, startTs: n.startTs, sport: sport) }
        Task { await model.repo.saveManualWorkout(n, replacing: o); w = Workout(row: n); await store.workoutsChanged() }
    }
}

struct WorkoutChart: View {
    let x: WorkoutDetail, from: Int, to: Int
    @State private var at: Int?
    @State private var shown: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let h = HeartLine(x)
        VStack(alignment: .leading, spacing: 0) {
        Text(read(h)).font(.g(17)).monospacedDigit().foregroundStyle(C.sub).frame(minHeight: 24, alignment: .leading)
        GeometryReader { g in
            let s = CGSize(width: g.size.width, height: g.size.height), wide = s.width - 38
            let pts = x.line.map { CGPoint(x: CGFloat($0.ts - from) / CGFloat(max(1, to - from)) * wide, y: h.y($0.bpm, s.height)) }
            Canvas { c, s in h.rules(c, s) }
            Canvas { c, s in h.draw(c, pts, s.height) }
                .mask(alignment: .leading) { Rectangle().frame(width: shown * (s.width + 8)).padding(.vertical, -8).offset(x: -4) }
            if let at, pts.indices.contains(at) {
                Rectangle().fill(C.faint).frame(width: 1, height: s.height + 10).position(x: pts[at].x, y: s.height / 2 - 5)
                Circle().fill(.white).frame(width: 12, height: 12).position(pts[at])
            }
            Scrub { f in
                let n = f.flatMap { f in pts.indices.min { abs(pts[$0].x - f * s.width) < abs(pts[$1].x - f * s.width) } }
                if n != at { if n != nil { Haptic.tick() }; at = n }
            }
        }
        .frame(height: 190).padding(.top, 14).accessibilityElement().accessibilityLabel("Heart rate during the workout. \(String(read(h).characters))")
        HStack { Text(Fmt.clock(from)); Spacer(); Text(Fmt.clock((from + to) / 2)); Spacer(); Text(Fmt.clock(to)) }
            .font(.g(13)).foregroundStyle(C.grey).monospacedDigit().padding(.trailing, 38).padding(.top, 12)
            .onAppear { if calm { shown = 1 } else { withAnimation(.easeOut(duration: 0.8)) { shown = 1 } } }
        }
    }
    private func read(_ h: HeartLine) -> AttributedString {
        guard let at, x.line.indices.contains(at) else { return AttributedString("Heart rate, in the colour of its zone") }
        let p = x.line[at]
        var a = AttributedString(Fmt.clock(p.ts)); a.foregroundColor = .white; a.font = .g(17, .medium)
        var z = AttributedString("  \(Say.zones[h.zone(p.bpm)])"); z.foregroundColor = C.zones[h.zone(p.bpm)]
        return a + z + AttributedString("  \(Int(p.bpm.rounded())) bpm")
    }
}

/// The shape of the way you went. No map, so nothing about it leaves the phone.
private struct RouteShape: View {
    let p: [RouteMath.LatLng]
    var body: some View {
        Canvas { c, s in
            let k = cos((p[0].lat) * .pi / 180), xs = p.map { $0.lon * k }, ys = p.map { -$0.lat }
            let x0 = xs.min()!, x1 = xs.max()!, y0 = ys.min()!, y1 = ys.max()!
            let f = min((s.width - 24) / max(1e-9, x1 - x0), (s.height - 24) / max(1e-9, y1 - y0))
            let mx = (x0 + x1) / 2, my = (y0 + y1) / 2, cx: Double = s.width / 2, cy: Double = s.height / 2
            let q: [CGPoint] = xs.indices.map { i in
                let px: Double = cx + (xs[i] - mx) * f, py: Double = cy + (ys[i] - my) * f
                return CGPoint(x: px, y: py)
            }
            var l = Path(); l.addLines(q)
            c.stroke(l, with: .color(C.recovered), style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))
            func dot(_ a: CGPoint, _ col: Color) { c.fill(Path(ellipseIn: CGRect(x: a.x - 6, y: a.y - 6, width: 12, height: 12)), with: .color(col)) }
            dot(q[0], C.ok); dot(q[q.count - 1], C.amber)
        }
        .frame(height: 220).accessibilityLabel("Drawing of your route")
        HStack(spacing: 18) { key(C.ok, "Start"); key(C.amber, "Finish") }.font(.g(13)).foregroundStyle(C.grey).padding(.top, 8)
    }
    private func key(_ c: Color, _ t: String) -> some View { HStack(spacing: 6) { Circle().fill(c).frame(width: 8, height: 8); Text(t) } }
}
