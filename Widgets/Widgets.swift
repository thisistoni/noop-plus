import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct NoopWidgets: WidgetBundle {
    var body: some Widget {
        ScoresWidget(); SleepWidget(); HeartWidget(); LogWidget(); WorkoutActivity()
        if #available(iOS 18, *) { WorkoutControl(); MomentControl() }
    }
}

// MARK: The scores

struct Moment: TimelineEntry { let date: Date; let g: Glance }
struct Reader: TimelineProvider {
    private func now(_ d: Date) -> Moment { Moment(date: d, g: (Glance.load() ?? Glance(head: "Open Noop+ once.")).at(d)) }
    func placeholder(in c: Context) -> Moment { Moment(date: .now, g: .sample) }
    func getSnapshot(in c: Context, completion: @escaping (Moment) -> Void) { completion(c.isPreview && Glance.load() == nil ? Moment(date: .now, g: .sample) : now(.now)) }
    func getTimeline(in c: Context, completion: @escaping (Timeline<Moment>) -> Void) {
        // The app redraws it when something changes. On its own it only has to notice the new day.
        let k = Calendar.current, four = k.nextDate(after: .now, matching: DateComponents(hour: 4), matchingPolicy: .nextTime) ?? .now + 86_400
        completion(Timeline(entries: [now(.now), now(four)], policy: .after(.now + 3600)))
    }
}

private struct Sized<V: View>: View { @Environment(\.widgetFamily) private var f; let v: (WidgetFamily) -> V; var body: some View { v(f) } }

struct ScoresWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "scores", provider: Reader()) { e in Sized { ScoresFace(g: e.g, f: $0) }.containerBackground(.black, for: .widget) }
            .configurationDisplayName("Today").description("Recovery, sleep and strain.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
// MARK: Last night

struct SleepWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "sleep", provider: Reader()) { e in Sized { SleepFace(g: e.g, f: $0, now: e.date) }.containerBackground(for: .widget) { SleepFace.sky } }
            .configurationDisplayName("Sleep").description("Last night, with its score and stages.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}
// MARK: The heart rate of the last day

struct HeartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "heart", provider: Reader()) { e in Sized { HeartFace(g: e.g, f: $0) }.containerBackground(.black, for: .widget) }
            .configurationDisplayName("Heart rate").description("Your last 24 hours.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
// MARK: The log

struct LogEntry: TimelineEntry { let date: Date; let log: [Glance.Logged] }
struct LogReader: TimelineProvider {
    private func at(_ d: Date) -> LogEntry { LogEntry(date: d, log: Glance.load()?.log(at: d, LogQueue.all()) ?? []) }
    func placeholder(in c: Context) -> LogEntry { LogEntry(date: .now, log: Glance.sample.log ?? []) }
    func getSnapshot(in c: Context, completion: @escaping (LogEntry) -> Void) { let e = at(.now); completion(c.isPreview && e.log.isEmpty ? placeholder(in: c) : e) }
    func getTimeline(in c: Context, completion: @escaping (Timeline<LogEntry>) -> Void) {
        // At midnight the counts start again.
        let k = Calendar.current, next = k.date(byAdding: .day, value: 1, to: k.startOfDay(for: .now)) ?? .now + 86_400
        completion(Timeline(entries: [at(.now), at(next)], policy: .after(next)))
    }
}
struct LogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "log", provider: LogReader()) { e in Sized { LogFace(log: e.log, f: $0) }.containerBackground(.black, for: .widget) }
            .configurationDisplayName("Log").description("Coffee, a sauna: one tap when it happens.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
// MARK: The running workout

struct WorkoutActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutAttributes.self) { c in
            LockFace(sport: c.attributes.sport, s: c.state, stale: c.isStale).activityBackgroundTint(.black).activitySystemActionForegroundColor(.white).widgetURL(Place.workout.url)
        } dynamicIsland: { c in
            let s = c.state, col = s.paused != nil || c.isStale ? W.grey : W.zones[min(5, max(1, s.zone))]
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) { Text(num(s.bpm)).font(.custom("Anton-Regular", fixedSize: 40)).foregroundStyle(col).contentTransition(.numericText()); Text("bpm").font(W.f(13)).foregroundStyle(W.grey) }.padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) { WorkoutClock(s: s).font(W.f(26, "Medium")).frame(maxWidth: 110, alignment: .trailing).padding(.top, 8) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.paused != nil ? "Paused" : LockFace.names[min(5, s.zone)]).font(W.f(16, "Medium"))
                            Text("\(c.attributes.sport), " + (s.far ?? "strain \(s.strain)")).font(W.f(13)).foregroundStyle(W.sub).lineLimit(1)
                        }
                        Spacer(); PauseButton(s: s, d: 42)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                HStack(spacing: 4) { Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(col); Text(num(s.bpm)).font(W.f(15, "SemiBold")).monospacedDigit() }
            } compactTrailing: {
                WorkoutClock(s: s).font(W.f(15, "Medium")).frame(maxWidth: 52, alignment: .trailing)
            } minimal: { Text(num(s.bpm)).font(W.f(14, "SemiBold")).foregroundStyle(col).minimumScaleFactor(0.7) }
                .widgetURL(Place.workout.url)
        }
    }
}

// MARK: Control Center

@available(iOS 18, *) struct WorkoutControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "workout") { ControlWidgetButton(action: OpenPlace(.workout)) { Label("Start a workout", systemImage: "figure.run") } }.displayName("Start a workout")
    }
}
@available(iOS 18, *) struct MomentControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "moment") { ControlWidgetButton(action: OpenPlace(.moments)) { Label("Mark a moment", systemImage: "mappin") } }.displayName("Mark a moment")
    }
}
