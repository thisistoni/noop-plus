import SwiftUI
import UIKit

/// What the connected AI has to say about today, for those who switched it on: a headline of its own and two or three things
/// it noticed in the last weeks. Asked for in the morning and once more when the day's strain is done or in the evening,
/// never more often, on the person's own key. Kept on this phone.
@MainActor final class Insights: ObservableObject {
    static let shared = Insights(), key = "insights.on", seen = "insights.asked"
    struct Point: Codable, Equatable, Identifiable { let title: String, text: String; var id: String { title + text } }
    struct Note: Codable, Equatable {
        let day: String, late: Bool
        /// It speaks about these, so it's left out once they've changed.
        let recovery: Int
        let head: String, line: String, points: [Point], by: String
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
    HEAD: Late nights are your ceiling right now.
    LINE: Your three lowest mornings this month all came after falling asleep past 00:30.
    POINT: Bedtime beats length | You recovered to 71 on average after nights that began before 23:45, and 52 after later ones, with about the same hours asleep.
    POINT: Today's window | HRV is 66 ms, inside your normal, so one steady session of 45 minutes fits. Leave the intervals for Thursday.
    POINT: Worth a try | Coffee was logged after 16:00 on four of the last six bad nights. Try a week without it; four nights prove nothing yet.
    """
    #endif

    /// Today's, while it still speaks about the numbers on screen.
    func today(_ d: Day) -> Note? { on && d.offset == 0 ? notes.first { $0.day == d.key && $0.recovery == d.recovery } : nil }

    /// Asks if it's time to. Called when Today shows and when new readings are in.
    /// `asked`: by a tap on Try again, which doesn't wait for the night to settle.
    func look(_ ai: AISettings, _ store: DayStore, _ model: AppModel, asked: Bool = false) async {
        guard on, !busy, store.loaded, let d = store.today, let r = d.recovery else { return }
        let now = Date(), hour = Calendar.current.component(.hour, from: now)
        // The first version of a night can still grow, and its recovery with it.
        if !asked, let n = d.night, now.timeIntervalSince1970 - Double(n.end) < 1200 { return }
        let late = store.done(d) || hour >= 18, mine = notes.filter { $0.day == d.key }
        // One for the morning, one for later. A recovery worked out again gets a new one, four a day at the very most.
        guard mine.count < 4, !mine.contains(where: { $0.recovery == r && $0.late == late }), !(mine.contains { $0.recovery == r && $0.late }) else { return }
        if let t = tried, now.timeIntervalSince(t) < 900 { return }
        #if DEBUG
        if demo { put(Self.parse(Self.sample, day: d.key, late: late, recovery: r, by: "Claude"), keep: false); return }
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
        let before = notes.prefix(6).map(\.head)
        let text = Self.rules(late: late, before: before) + "\n\n" + AskContext.context(await AskContext.facts(store, model))
        var all = ""
        do {
            for try await x in Wire.ask(ai.brain, key: ai.key, address: ai.address, model: m.id, depth: .thorough, system: text, [.init(mine: true, text: late ? "What should I know this evening?" : "What should I know today?")]) { all += x }
        } catch {
            // Cut off because the app was left: no error to show, it asks again on the way back.
            if left { tried = nil } else if !(error is CancellationError) { problem = error.localizedDescription }
            if left, UIApplication.shared.applicationState == .active { returned += 1 }
            return
        }
        // Readings may have changed while it was thinking, or it was switched off.
        guard on, store.today?.key == d.key, store.today?.recovery == r else { return }
        if let n = Self.parse(all, day: d.key, late: late, recovery: r, by: ai.brain.name) { put(n, keep: true) } else { problem = "\(ai.brain.name)’s answer couldn’t be read." }
    }
    func again() { tried = nil; problem = nil }
    private func put(_ n: Note?, keep: Bool) {
        guard let n else { return }
        withAnimation(.easeInOut(duration: 0.4)) { notes = Array(([n] + notes).prefix(14)) }
        guard keep else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(notes) { try? d.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
    /// Switched off, nothing it said stays behind.
    func forget() { notes = []; try? FileManager.default.removeItem(at: Self.file) }

    /// HEAD, LINE and POINT lines, whatever stands around them. Without a headline and a point it isn't an answer.
    static func parse(_ raw: String, day: String, late: Bool, recovery: Int, by: String) -> Note? {
        var head = "", line = "", points: [Point] = []
        for l in raw.replacingOccurrences(of: "**", with: "").components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let after = { (k: String) in l.hasPrefix(k) ? l.dropFirst(k.count).trimmingCharacters(in: .whitespaces) : nil }
            if let x = after("HEAD:"), head.isEmpty { head = x }
            else if let x = after("LINE:"), line.isEmpty { line = x }
            else if let x = after("POINT:"), points.count < 3 {
                let p = x.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if p.count == 2, !p[0].isEmpty, !p[1].isEmpty, p[0].count <= 60, p[1].count <= 320 { points.append(.init(title: p[0], text: p[1])) }
            }
        }
        guard !head.isEmpty, head.count <= 70, line.count <= 180, !points.isEmpty else { return nil }
        return Note(day: day, late: late, recovery: recovery, head: head, line: line, points: points, by: by)
    }

    static func rules(late: Bool, before: [String]) -> String {
        """
        You write the few lines someone sees when they open Noop+, an app that reads their fitness strap. You see their own readings below. You know the subject well and talk to them as "you".

        Find what is worth knowing \(late ? "this evening, for tonight and tomorrow" : "today") that the app's three scores don't already say. They see recovery, sleep score, strain, today's strain target and tonight's bedtime right next to your words, so repeating those is worthless. Look through all 30 days, the weeks before, the workouts and what they logged for:
        - patterns: what their good and bad mornings have in common (bedtimes, sleep length, strain the day before, logged_day_before, weekdays). List the lowest mornings and check each of these for them before you choose; if two fit equally well, name both
        - something that is changing over days or weeks
        - a cause for today's reading that lies one to three days back
        - one concrete thing to do \(late ? "tonight" : "today"), with a time, a length or a limit, that follows from their numbers

        Answer in exactly this form, nothing before or after it:
        HEAD: the one thing that matters most, 7 words at most
        LINE: one sentence of at most 18 words with the number that proves it
        POINT: two to four words that say the finding | one or two short sentences, at most 35 words
        POINT: two to four words | one or two short sentences, at most 35 words
        POINT: (only if there is a third thing worth reading)

        Rules:
        - Every point needs a number from the readings, and says how many days it rests on when it compares days. Count and average carefully, and leave a pattern out if you aren't sure of it.
        - Never invent a reading. Never blame a reading that is inside their normal range. Few days never prove a cause: say "might".
        - Days differ by chance: a gap under 8 points of recovery or under 6 ms of HRV between groups of days isn't a finding. If nothing real stands out, say so in the HEAD in their own numbers (how long things have been good, what they've kept up) and use the points for today.
        - Nothing that would fit anyone: no "listen to your body", "stay hydrated", "keep it up", "steady" or "keep it moderate".
        - Stay inside today's suited strain. If they marked themselves ill or are run down, rest comes first, no training ideas.
        - No diagnosis and no general warnings. If several readings are far outside their normal, say so plainly.
        - Plain words, no jargon beyond the app's own names, no markdown, no emoji. Times as 23:15, lengths as 6:45 h.
        \(before.isEmpty ? "" : "- These were your last headlines. Say something else unless it has become urgent: " + before.map { "\"\($0)\"" }.joined(separator: ", ") + ".\n")- \(Locale.current.identifier.hasPrefix("en") ? "Write in English." : "The app is in English, so write in English.")
        - Recovery, sleep score and strain each go from 0 to 100. Recovery from 67 is recovered, 34 to 66 steady, below 34 run down. HRV is more than half of recovery. An empty field means it wasn't measured. Today's row is still growing.
        """
    }
}

/// The insights on Today: each opens Ask to go on from there.
struct InsightList: View {
    let d: Day
    @EnvironmentObject private var ai: AISettings
    @EnvironmentObject private var store: DayStore
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var insights = Insights.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Always there: an empty view would never start the task below.
            Color.clear.frame(height: 0)
            if insights.on, d.recovery != nil {
                if let n = insights.today(d) {
                    Section2("What \(n.by) noticed")
                    ForEach(Array(n.points.enumerated()), id: \.element.id) { i, p in
                        Button { Haptic.tick(); Door.shared.question = "\(p.title): \(p.text) Tell me more about this."; Door.shared.go(.ask) } label: {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(p.title).font(.g(17, .medium))
                                    Text(p.text).font(.g(16)).foregroundStyle(C.sub).lineSpacing(2).monospacedDigit()
                                }
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                                Chevron(flip: true, size: 13).foregroundStyle(C.faint).padding(.top, 5)
                            }
                            .padding(.vertical, 14)
                            .overlay(alignment: .top) { if i > 0 { Rectangle().fill(C.line).frame(height: 1) } }
                        }
                        .buttonStyle(Press()).accessibilityHint("Asks more about it")
                    }
                } else if insights.busy {
                    Section2("Insights")
                    Text("\(ai.brain.name) is reading your last weeks.").font(.g(17)).foregroundStyle(C.grey).padding(.vertical, 10)
                } else if let p = insights.problem {
                    Section2("Insights")
                    Row("Try again", p, first: true) { insights.again(); Task { await insights.look(ai, store, model, asked: true) } }
                }
            }
        }
        .task(id: "\(store.version) \(phase == .active) \(insights.on) \(insights.returned) \(ai.ready) \(d.recovery ?? -1)") {
            guard phase == .active else { return }
            try? await Task.sleep(for: .seconds(1.5))          // until a sync has come to rest
            // Its own task: a reading that comes in meanwhile starts this one over, and would throw a paid answer away.
            if !Task.isCancelled { Task { await insights.look(ai, store, model) } }
        }
    }
}
