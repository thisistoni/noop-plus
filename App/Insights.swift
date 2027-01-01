import SwiftUI
import UIKit

/// The short lines under the scores, written for this one day by the connected AI, for those who switched it on. They stand
/// where the app's own lines stand, and those come back whenever there's none. Whoever wants more asks in Ask.
/// Asked for in the morning and once more when the day's strain is done or in the evening, never more often, on the
/// person's own key. Kept on this phone.
@MainActor final class Insights: ObservableObject {
    static let shared = Insights(), key = "insights.on", seen = "insights.asked"
    enum Place: String, CaseIterable, Codable {
        case head = "HEAD", why = "WHY", recovery = "RECOVERY", sleep = "SLEEP", training = "TRAINING"
        /// The most letters that fit its place. A longer one is left out.
        var room: Int { self == .head ? 32 : 84 }
    }
    struct Note: Codable, Equatable {
        let day: String, late: Bool
        /// It speaks about these, so it's left out once they've changed.
        let recovery: Int
        let lines: [String: String]
        subscript(_ p: Place) -> String? { lines[p.rawValue] }
    }
    @Published private(set) var notes: [Note] = []            // newest first, a week of them
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    @Published var on = UserDefaults.standard.bool(forKey: Insights.key) { didSet { if !demo { UserDefaults.standard.set(on, forKey: Self.key) }; problem = nil; tried = nil } }
    /// Goes up when a cut-off answer has to be asked for again and the app is already back.
    @Published private(set) var returned = 0
    private var tried: Date?, demo = false
    private static let file = URL.applicationSupportDirectory.appending(path: "insights.json")

    init() {
        if let d = try? Data(contentsOf: Self.file), let n = try? JSONDecoder().decode([Note].self, from: d) { notes = n }
        #if DEBUG
        // `--demo-insights`: switched on, with a made-up answer for whatever today is. Nothing is sent or saved.
        demo = CommandLine.arguments.contains("--demo-insights"); if demo { on = true }
        #endif
    }
    #if DEBUG
    static let sample = """
    HEAD: Good for one hard hour.
    WHY: HRV is back at 89 ms after two short nights.
    RECOVERY: HRV did most of it, 7 ms above your normal.
    SLEEP: Short at 6:42 h, but with your best deep sleep this week.
    TRAINING: A 45 minute run gets you into 33 to 56.
    """
    #endif

    /// Today's, while it still speaks about the numbers on screen.
    func today(_ d: Day) -> Note? { on && d.offset == 0 ? notes.first { $0.day == d.key && $0.recovery == d.recovery } : nil }
    func line(_ p: Place, _ d: Day) -> String? { today(d)?[p] }
    /// Whether the AI wrote this line, or the app did.
    func wrote(_ line: String) -> Bool { on && notes.contains { $0.lines.values.contains(line) } }

    /// Asks if it's time to. Called when Today shows and when new readings are in.
    func look(_ ai: AISettings, _ store: DayStore, _ model: AppModel) async {
        guard on, !busy, store.loaded, let d = store.today, let r = d.recovery else { return }
        let now = Date(), hour = Calendar.current.component(.hour, from: now)
        // The first version of a night can still grow, and its recovery with it.
        if let n = d.night, now.timeIntervalSince1970 - Double(n.end) < 1200 { return }
        let late = store.done(d) || hour >= 18, mine = notes.filter { $0.day == d.key }
        // One for the morning, one for later. A recovery worked out again gets a new one, four a day at the very most.
        guard mine.count < 4, !mine.contains(where: { $0.recovery == r && $0.late == late }), !(mine.contains { $0.recovery == r && $0.late }) else { return }
        if let t = tried, now.timeIntervalSince(t) < 900 { return }
        #if DEBUG
        if demo { put(Self.parse(Self.sample, day: d.key, late: late, recovery: r), keep: false); return }
        #endif
        guard ai.ready, let m = ai.model else { return }
        tried = now; busy = true; problem = nil
        // Whoever leaves the app while it's thinking still gets the answer, as long as iOS allows.
        var bg = UIBackgroundTaskIdentifier.invalid
        let end = { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
        bg = UIApplication.shared.beginBackgroundTask { end() }
        var left = false
        let gone = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in left = true }
        defer { busy = false; end(); NotificationCenter.default.removeObserver(gone) }
        let before = notes.prefix(6).compactMap { $0[.head] }
        let text = Self.rules(late: late, before: before) + "\n\n" + AskContext.context(await AskContext.facts(store, model))
        var all = ""
        do {
            for try await x in Wire.ask(ai.brain, key: ai.key, address: ai.address, model: m.id, depth: .thorough, system: text, [.init(mine: true, text: late ? "Write this evening's lines." : "Write today's lines.")]) { all += x }
        } catch {
            // Cut off because the app was left: no error to show, it asks again on the way back.
            if left { tried = nil } else if !(error is CancellationError) { problem = error.localizedDescription }
            if left, UIApplication.shared.applicationState == .active { returned += 1 }
            return
        }
        // Readings may have changed while it was thinking, or it was switched off.
        guard on, store.today?.key == d.key, store.today?.recovery == r else { return }
        if let n = Self.parse(all, day: d.key, late: late, recovery: r) { put(n, keep: true) } else { problem = "\(ai.brain.name)’s answer couldn’t be read." }
    }
    private func put(_ n: Note?, keep: Bool) {
        guard let n else { return }
        withAnimation(.easeInOut(duration: 0.4)) { notes = Array(([n] + notes).prefix(14)) }
        guard keep else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(notes) { try? d.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
    /// Switched off, nothing it said stays behind.
    func forget() { notes = []; try? FileManager.default.removeItem(at: Self.file) }

    /// One line for each place, whatever stands around them. One that is missing or too long leaves the app's own in its place.
    static func parse(_ raw: String, day: String, late: Bool, recovery: Int) -> Note? {
        var lines: [String: String] = [:]
        for l in raw.replacingOccurrences(of: "**", with: "").components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            for p in Place.allCases where l.hasPrefix(p.rawValue + ":") && lines[p.rawValue] == nil {
                let t = l.dropFirst(p.rawValue.count + 1).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty, t != "-", t.count <= p.room { lines[p.rawValue] = t }
            }
        }
        // The headline and its reason belong together.
        if lines["HEAD"] == nil || lines["WHY"] == nil { lines["HEAD"] = nil; lines["WHY"] = nil }
        return lines.isEmpty ? nil : Note(day: day, late: late, recovery: recovery, lines: lines)
    }

    static func rules(late: Bool, before: [String]) -> String {
        """
        You write five short lines for Noop+, an app that reads someone's fitness strap. Each stands under one of their scores for \(late ? "this evening" : "today"), where the app would otherwise show a stock sentence. They are read in one second. You see their readings below and talk to them as "you".

        Answer in exactly this form, nothing before or after it:
        HEAD: what \(late ? "tonight" : "today") is good for, 3 to 5 short words, at most 28 letters with spaces
        WHY: the one thing behind it, with its number, at most 11 words
        RECOVERY: the reading that moved today's recovery the most, its value and their normal, at most 11 words
        SLEEP: what stood out about last night's sleep, at most 11 words
        TRAINING: what kind of session, how long, and the suited strain as "X to Y", at most 11 words

        Each line is one plain sentence with one thought. How to write them:
        - Only about today, last night or yesterday. No analysis, no averages of groups of days, no history of the last weeks, no old illness. You may use the weeks only to know what's normal for them, as in "your best deep sleep this week".
        - Say something only they could have been told today. Never "steady", "keep it moderate", "keep it up", "listen to your body", "stay hydrated".
        - The five lines say five different things. Don't repeat a number or a reason in two of them. The score itself, the hours asleep and the bedtimes already stand next to your lines, so don't just say them again.
        - If something they logged yesterday, a late or hard workout, a late bedtime or a nap fits as the reason, name it, with "may" as you can't be sure.
        - At most two numbers in a line. Never invent one, never call a reading unusual that is inside their normal range. It may still have moved recovery the most, so name it with both numbers, and never answer that everything was normal.
        - Stay inside today's suited strain. Name a sport they do. If they marked themselves ill now, or recovery is below 34, rest or something very easy comes first; if there's no suited strain, write TRAINING: -
        - A difference too small to notice isn't worth a line: under 15 minutes of any kind of sleep, 5 ms of HRV, 3 bpm. No sleep debt under 1 h either.
        - A suited strain that begins at 0 is written "under Y".
        - If a line has nothing true and useful to say, write - after its name.
        - No diagnosis. If several readings are far outside their normal today, HEAD and WHY say so plainly.
        - Plain words, no jargon beyond the app's own names, no markdown, no emoji, no dashes inside a sentence. Times as 23:15, lengths as 6:45 h or 45 minutes. English.
        \(before.isEmpty ? "" : "- Your last headlines, so say it differently: " + before.map { "\"\($0)\"" }.joined(separator: ", ") + ".\n")- Recovery, sleep score and strain each go from 0 to 100. Recovery from 67 is recovered, 34 to 66 steady, below 34 run down. HRV is more than half of recovery. An empty field means it wasn't measured. Today's row is still growing.
        """
    }
}

/// A line under a score, with a small "AI" before it if the AI wrote it.
struct ScoreLine: View {
    let text: String
    @ObservedObject private var insights = Insights.shared
    @ScaledMetric(relativeTo: .body) private var size = 11.0
    @Environment(\.displayScale) private var scale
    var body: some View {
        if insights.wrote(text), let tag { (Text(tag).baselineOffset(-size * 0.22) + Text("\u{00A0}") + Text(text)).accessibilityLabel("Written by AI: \(text)") } else { Text(text) }
    }
    /// A picture, so it stands in the sentence and the sentence wraps around it.
    private var tag: Image? {
        let r = ImageRenderer(content: Text("AI").font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, size * 0.45).padding(.vertical, size * 0.14).background(C.pill, in: RoundedRectangle(cornerRadius: size * 0.42)))
        r.scale = scale
        return r.cgImage.map { Image(decorative: $0, scale: scale) }
    }
}

/// Asks for today's lines while Today is there. Draws nothing: what comes back shows where the app's own lines stand.
struct InsightWatch: View {
    let recovery: Int?
    @EnvironmentObject private var ai: AISettings
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var insights = Insights.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        // Not an empty view: that would never start the task.
        Color.clear.frame(height: 0).accessibilityHidden(true)
            .task(id: "\(store.version) \(phase == .active) \(insights.on) \(insights.returned) \(ai.ready) \(recovery ?? -1)") {
                guard phase == .active else { return }
                try? await Task.sleep(for: .seconds(1.5))          // until a sync has come to rest
                // Its own task: a reading that comes in meanwhile starts this one over, and would throw a paid answer away.
                if !Task.isCancelled { Task { await insights.look(ai, store, model) } }
            }
    }
}
