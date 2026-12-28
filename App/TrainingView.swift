import StrandAnalytics
import SwiftUI
import WhoopStore

struct Workout: Hashable, Identifiable {
    let row: WorkoutRow
    var id: String { "\(row.startTs)|\(row.sport)" }
    var name: String { Say.sport(row.sport) }
    var start: Date { Date(timeIntervalSince1970: TimeInterval(row.startTs)) }
    var minutes: Double { (row.durationS ?? Double(row.endTs - row.startTs)) / 60 }
    /// "Today", "Yesterday", "Friday", "3 Dec"
    var when: String {
        let c = Calendar.current, n = c.dateComponents([.day], from: c.startOfDay(for: start), to: c.startOfDay(for: Date())).day ?? 0
        return n <= 0 ? "Today" : n == 1 ? "Yesterday" : n < 7 ? Fmt.string(start, "EEEE")
            : Fmt.string(start, c.component(.year, from: start) == c.component(.year, from: Date()) ? "d MMM" : "d MMM yyyy")
    }
    static func == (a: Self, b: Self) -> Bool { a.row == b.row }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct HeartPoint { let ts: Int; let bpm: Double }

struct WorkoutDetail {
    var line: [HeartPoint] = []
    var zones: [Double] = []
    var resting = 60.0, highest = 190.0
    var drop: (end: Int, after: Int)?
    var route: [RouteMath.LatLng] = []
}

/// What's open while choosing and doing a workout. The workout itself lives in the engine.
@MainActor final class Session: ObservableObject {
    @Published var choosing = false
    @Published var live = false
    @Published var note: String?
    @Published var draft: Draft?
    var saved: Workout?

    func start(_ model: AppModel) { if model.activeWorkout != nil { live = true } else { choosing = true } }

    func finish(_ model: AppModel) {
        let short = (model.activeWorkout?.elapsed() ?? 0) < AppModel.minimumWorkoutSeconds
        model.endWorkout()
        saved = model.lastWorkout.map(Workout.init)
        if saved == nil, !short { note = "There was no heart rate and no route, so there was nothing to save." }
        live = false
    }
}

struct TrainingView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @State private var sheet: How?
    @State private var poster: Poster?

    var body: some View {
        Page {
            HStack {
                Text("Training").font(.g(17, .semi)); Spacer()
                if !store.workouts.isEmpty {
                    Button { Haptic.tick(); path.append(.workouts) } label: { Text("All workouts").font(.g(17, .medium)).frame(height: 44) }.buttonStyle(Press())
                }
                Button { Haptic.tick(); path.append(.workoutSettings) } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 18, weight: .medium)).frame(width: 40, height: 44, alignment: .trailing) }
                    .buttonStyle(Press()).accessibilityLabel("Workout settings")
            }
        } content: {
            if let d = store.today {
                let s = store.strain(d)
                Headline(value: s.map { String(Int($0.rounded())) } ?? "–", name: "Strain today", line: line(d, s ?? 0), info: s == nil ? nil : { sheet = .strain(d) })
                WeekChart().padding(.top, 34)
            }
            Button(model.activeWorkout == nil ? "Start a workout" : "Back to your workout") { Haptic.tick(); session.start(model) }
                .buttonStyle(Big()).padding(.top, 28)
            if !store.workouts.isEmpty {
                Section2("Recent")
                ForEach(Array(store.workouts.prefix(5).enumerated()), id: \.element.id) { i, w in WorkoutLine(w: w, first: i == 0) { path.append(.workout(w)) } }
            }
            if !squared.isEmpty {
                // On top of the title's line, so the title stays as it is.
                Section2("Workouts by day").overlay(alignment: .bottomTrailing) { ShareIcon { poster = .squares(squared) }.offset(y: 3) }
                WorkoutSquares(all: squared, path: $path)
            }
            TrendSection(score: .strain)
            if let l = store.load {
                Section2("Training load")
                Button { Haptic.tick(); path.append(.load) } label: {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack { VStack(alignment: .leading, spacing: 1) { Text(l.title).font(.g(17)); Text(l.line).font(.g(15)).foregroundStyle(C.grey) }; Spacer(); Chevron(flip: true).foregroundStyle(C.faint) }
                        LoadChart(l: l)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(Press())
            }
            if let z = store.weekZones, z.dropFirst().reduce(0, +) >= 1 {
                Section2("Time in each zone, last 7 days")
                ZoneBars(zones: z, resting: store.resting(store.today), highest: store.highest)
            }
        }
        .formulaSheet($sheet)
        .posterSheet($poster)
        #if DEBUG
        .task { if Debug.arg("--poster-sheet") == "squares" { try? await Task.sleep(for: .seconds(3)); poster = .squares(squared) } }
        #endif
    }

    private var squared: [Workout] {
        #if DEBUG
        if let d = Debug.squares { return d }
        #endif
        return store.workouts
    }

    private func line(_ d: Day, _ s: Double) -> String {
        if store.isIll(d) { return "You’re ill, so there’s no target. Rest is training too." }
        guard let r = d.recovery, let t = store.target(d)?.range else { return "It builds up as your heart works." }
        let v = Int(s.rounded())
        if r < 34 { return v > t.upperBound ? "That’s enough for today. Under \(t.upperBound) suits you." : "You’re run down. Stay under \(t.upperBound)." }
        if v > t.upperBound { return "\(v - t.upperBound) past the \(t.lowerBound) to \(t.upperBound) that suits today. Rest now." }
        return v >= t.lowerBound ? "Target reached. It was \(t.lowerBound) to \(t.upperBound)." : "Aim for \(t.lowerBound) to \(t.upperBound) today."
    }
}

/// Everything that changes how workouts behave, in one place.
struct WorkoutSettings: View {
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(DayStore.detectKey) private var detect = true
    @AppStorage("workout.zoneBuzz") private var zoneBuzz = false
    @AppStorage(PuffinExperiment.broadcastHrKey) private var sharing = false
    var body: some View {
        Page { BackHeader("Training") } content: {
            PageTitle("Workout settings").padding(.bottom, 14)
            Toggle2("Recognise workouts", "When you forget to start one, Noop+ finds it and asks if it should be saved", on: detect, first: true) { detect = $0; Task { await store.lookForWorkout() } }
            Toggle2("Buzz in workouts", "When you reach a new heart rate zone", on: zoneBuzz) { zoneBuzz = $0 }
            Row("Share your heart rate", "With Strava, Hevy, gym machines and more", value: sharing ? "On" : "Off") { path.append(.share) }
            Row("Highest heart rate", "Your zones are worked out from it", value: "\(profile.hrMax) bpm") { path.append(.profile) }
        }
    }
}

struct WorkoutLine: View {
    let w: Workout
    var first = false
    let open: () -> Void
    var body: some View {
        Row(w.name, "\(w.when), \(Fmt.span(w.minutes).replacingOccurrences(of: " minutes", with: " min"))",
            value: w.row.strain.map { String(Int($0.rounded())) } ?? "", glyph: (.sport(w.row.sport), C.amber), first: first, action: open)
    }
}

/// Half a year of workouts, a square a day, brighter for more minutes. Touch a day to read it, then open its workout.
struct WorkoutSquares: View {
    let all: [Workout]
    @Binding var path: [Route]
    @State private var pick: String?
    static let weeks = 26

    /// The workouts of the last 26 weeks up to `last` by day, and in words what they add up to.
    static func days(_ all: [Workout], last: String) -> (days: [String: [Workout]], sum: String) {
        let from = DaySquares.columns(last: last, weeks: weeks).first?.first.flatMap { $0 } ?? last
        let days = Dictionary(grouping: all) { Repository.localDayKey($0.start) }.filter { $0.key >= from && $0.key <= last }
        let n = days.values.reduce(0) { $0 + $1.count }
        return (days, n == 0 ? "None in the last half year" : "\(n == 1 ? "1 workout" : "\(n) workouts") on \(days.count == 1 ? "1 day" : "\(days.count) days")")
    }
    static func levels(_ days: [String: [Workout]]) -> [String: Int] { days.mapValues { DaySquares.level(minutes: $0.reduce(0) { $0 + $1.minutes }) } }

    var body: some View {
        let last = Repository.localDayKey(Date()), (days, sum) = Self.days(all, last: last)
        VStack(alignment: .leading, spacing: 0) {
            readout(days, sum)
            Squares(levels: Self.levels(days), weeks: Self.weeks, last: last, pick: $pick)
                .padding(.top, 8).accessibilityElement(children: .ignore).accessibilityLabel("Workouts by day, last 26 weeks: \(sum)")
            Self.legend().padding(.top, 16).dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityElement(children: .combine)
        }
        #if DEBUG
        .onAppear { if pick == nil { pick = Debug.squaresPick } }
        #endif
    }

    /// The day picked, or all of it while none is.
    @ViewBuilder private func readout(_ days: [String: [Workout]], _ sum: String) -> some View {
        let ws = pick.flatMap { days[$0] }?.sorted { $0.minutes > $1.minutes } ?? []
        let date = pick.flatMap { k in DayStore.date(k) }.map { Fmt.string($0, "EEE d MMM") }
        Group {
            if let w = ws.first, let date {
                let m = Fmt.span(ws.reduce(0) { $0 + $1.minutes }).replacingOccurrences(of: " minutes", with: " min")
                Button { Haptic.tick(); path.append(.workout(w)) } label: {
                    HStack(spacing: 10) {
                        (Text(date) + Text(" · \(w.name)\(ws.count > 1 ? " and \(ws.count - 1) more" : ""), \(m)").foregroundColor(C.sub)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 0); Chevron(flip: true).foregroundStyle(C.faint)
                    }
                    .frame(maxHeight: .infinity)
                }
                .buttonStyle(Press()).accessibilityHint("Opens the workout")
            } else {
                (date.map { Text($0) + Text(" · No workout").foregroundColor(C.sub) } ?? Text(sum).foregroundColor(C.sub)).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .font(.g(17)).frame(height: 44).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    static func legend(_ ink: Color = C.grey, _ tone: [Color] = Squares.fills) -> some View {
        HStack(spacing: 0) {
            key(tone[1], "Under 30 min", ink); Spacer(minLength: 8); key(tone[2], "30 to 59", ink); Spacer(minLength: 8); key(tone[3], "60 to 89", ink); Spacer(minLength: 8); key(tone[4], "90 and up", ink)
        }
    }
    private static func key(_ c: Color, _ t: String, _ ink: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10)
            Text(t).font(.g(13)).foregroundStyle(ink).lineLimit(1).fixedSize()
        }
    }
}

/// Strain on each of the last seven days. Today also shows what's left to the target.
private struct WeekChart: View {
    @EnvironmentObject private var store: DayStore
    var body: some View {
        let d = (0..<7).reversed().map { store.day($0) }
        let v = d.map { $0.flatMap { store.strain($0) }.map { Int($0.rounded()) } }
        let aim = store.today?.recovery.flatMap { $0 >= 34 ? store.target(store.today)?.range.lowerBound : nil } ?? 0
        VStack(spacing: 0) {
            GeometryReader { g in
                Dots(v.map { $0 ?? -1 } + [aim]) { s in
                    (0..<7).flatMap { c in
                        (0..<92).map { k in
                            let on = k < (v[c] ?? 0), room = c == 6 && !on && k < aim
                            return Dot(x: x(c, s.width) + (CGFloat(k % 4) - 1.5) * 8.8, y: s.height - CGFloat(k / 4) * s.height / 23, r: on ? 3.7 : room ? 2 : k < 4 ? 1.3 : 0,
                                       c: on ? (c == 6 ? .amber : .slate) : room ? .aim : .dim, delay: Double(k / 4) * 0.014 + Double(c) * 0.03)
                        }
                    }
                }
                ForEach(0..<7, id: \.self) { c in
                    let n = v[c] ?? 0, open = c == 6 && n < aim, rows = max(1, (max(n, open ? aim : 0) + 3) / 4)
                    Text(open ? "aim \(aim)" : v[c].map(String.init) ?? "–").font(.g(13, .semi)).foregroundStyle(c == 6 ? .white : C.grey).fixedSize()
                        .position(x: min(g.size.width - 18, x(c, g.size.width)), y: g.size.height - CGFloat(rows) * g.size.height / 23 - 10)
                }
            }
            .frame(height: 200).monospacedDigit().accessibilityElement()
            .accessibilityLabel("Strain on the last seven days: " + (0..<7).map { "\(d[$0]?.name ?? "") \(v[$0].map(String.init) ?? "none")" }.joined(separator: ", "))
            GeometryReader { g in
                ForEach(0..<7, id: \.self) { c in
                    Text(c == 6 ? "Today" : d[c].map { Fmt.string($0.date, "EEE") } ?? "").font(.g(13)).foregroundStyle(C.grey).fixedSize()
                        .position(x: min(g.size.width - 16, x(c, g.size.width)), y: 9)
                }
            }
            .frame(height: 18).padding(.top, 14).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
        }
    }
    private func x(_ c: Int, _ w: CGFloat) -> CGFloat { 16 + CGFloat(c) * (w - 32) / 6 }
}

/// One bar for each of the five zones.
struct ZoneBars: View {
    let zones: [Double]
    var resting: Double?, highest: Double?
    var body: some View {
        let top = max(1, zones.dropFirst().max() ?? 1)
        ForEach(1..<6, id: \.self) { i in
            if zones.count == 6 {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Say.zones[i]).font(.g(17, .medium))
                        if let r = resting, let h = highest, h > r {
                            let edge = { (k: Int) in Int((r + (h - r) * Double(40 + k * 10) / 100).rounded(.up)) }
                            Text(i == 5 ? "\(edge(5)) bpm and up" : "\(edge(i)) to \(edge(i + 1) - 1) bpm").font(.g(15)).foregroundStyle(C.grey).monospacedDigit()
                        }
                        Spacer(); Text(time(zones[i])).font(.g(17, .medium)).monospacedDigit()
                    }
                    // In dots, like the sleep stages: the longest zone fills the row.
                    DotBar(from: 0, to: zones[i] >= 0.5 ? zones[i] / top : 0, col: RGB.zones[i], order: i - 1)
                }
                .padding(.vertical, 9).accessibilityElement(children: .combine)
            }
        }
    }
    private func time(_ m: Double) -> String { m < 60 ? "\(Int(m.rounded())) min" : "\(Int(m.rounded()) / 60) h \(Int(m.rounded()) % 60) min" }
}

struct WorkoutsView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    var body: some View {
        let months = Dictionary(grouping: store.workouts) { Fmt.string($0.start, "yyyy-MM") }.sorted { $0.key > $1.key }
        Page { BackHeader("Training") } content: {
            PageTitle("All workouts", store.workouts.count == 1 ? "1 workout" : "\(store.workouts.count) workouts")
            LazyVStack(spacing: 0) {
                ForEach(months, id: \.key) { m in
                    Section2(Fmt.string(m.value[0].start, "MMMM yyyy"))
                    ForEach(Array(m.value.enumerated()), id: \.element.id) { i, w in WorkoutLine(w: w, first: i == 0) { path.append(.workout(w)) } }
                }
            }
        }
    }
}

// MARK: - Starting

struct StartSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: DayStore
    @State private var all = false

    /// What was done last, filled up with the usual ones.
    private var usual: [(name: String, sub: String)] {
        var seen: [String: String] = [:], order: [String] = []
        for w in store.workouts { if let s = WorkoutCatalog.sport(named: Say.sport(w.row.sport)), s.name != "Other", seen[s.name] == nil { seen[s.name] = "Last time: " + w.when.lowercasedDay; order.append(s.name) } }
        for s in RecentSportsPrefs.recent() + ["Strength", "Running", "Cycling", "Walking"] where seen[s] == nil { seen[s] = ""; order.append(s) }
        return order.prefix(4).map { ($0, seen[$0] ?? "") }
    }
    var body: some View {
        if all {
            SportPicker(title: "Start a workout") { go($0) }
        } else {
            Text("Start a workout").font(.g(20, .medium)).tracking(-0.2).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            ForEach(Array(usual.enumerated()), id: \.element.name) { i, s in Row(s.name, s.sub, glyph: (.sport(s.name), C.amber), first: i == 0) { go(s.name) } }
            Row("All sports") { withAnimation(.snappy) { all = true } }
            Row("Add one you’ve already done") {
                session.choosing = false
                Task { try? await Task.sleep(for: .milliseconds(450)); session.draft = Draft(kind: .new, start: Date().addingTimeInterval(-5400), end: Date().addingTimeInterval(-1800), sport: usual.first?.name ?? "Strength") }
            }
        }
    }
    private func go(_ s: String) {
        RecentSportsPrefs.recordSelection(s)
        model.startWorkout(sport: s)
        session.choosing = false
    }
}

struct SportPicker: View {
    let title: String
    let pick: (String) -> Void
    @State private var q = ""
    var body: some View {
        Text(title).font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
        TextField("Search", text: $q).font(.g(17)).autocorrectionDisabled().submitLabel(.done)
            .padding(.horizontal, 18).frame(height: 52).background(Color(hex: 0x0B0D11), in: RoundedRectangle(cornerRadius: 18)).padding(.top, 14).padding(.bottom, 6)
        LazyVStack(spacing: 0) {
            // "Weightlifting" is found too, as the one name it has here (`Say.sport`).
            let names = WorkoutCatalog.matching(q).map { Say.sport($0.name) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            ForEach(names, id: \.self) { s in Row(s, glyph: (.sport(s), C.amber), first: s == names.first) { pick(s) } }
        }
        .frame(minHeight: 520, alignment: .top)
    }
}

extension String {
    /// "Yesterday" inside a sentence, but "Friday" and "3 Dec" as they are.
    var lowercasedDay: String { self == "Today" || self == "Yesterday" ? lowercased() : self }
}
