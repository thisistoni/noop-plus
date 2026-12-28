import AppIntents
import StrandAnalytics

/// What Siri, the Shortcuts app, Spotlight and the Action button can do.
struct NoopShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartWorkout(), phrases: ["Start a workout in \(.applicationName)", "Start a workout with \(.applicationName)"], shortTitle: "Start a workout", systemImageName: "figure.run")
        AppShortcut(intent: AskNoop(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) something"], shortTitle: "Ask", systemImageName: "circle.grid.3x3.fill")
        AppShortcut(intent: LogSomething(), phrases: ["Log \(\.$thing) in \(.applicationName)", "Log \(\.$thing) with \(.applicationName)", "Log something in \(.applicationName)"], shortTitle: "Log something", systemImageName: "checkmark.circle")
        AppShortcut(intent: MarkMoment(), phrases: ["Mark a moment in \(.applicationName)", "Mark this in \(.applicationName)"], shortTitle: "Mark a moment", systemImageName: "mappin")
        AppShortcut(intent: FindStrap(), phrases: ["Find my strap with \(.applicationName)", "Buzz my strap with \(.applicationName)"], shortTitle: "Find my strap", systemImageName: "dot.radiowaves.left.and.right")
        AppShortcut(intent: SyncStrap(), phrases: ["Sync my strap with \(.applicationName)", "Sync \(.applicationName)"], shortTitle: "Sync my strap", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: ReadScores(), phrases: ["How recovered am I in \(.applicationName)", "My scores in \(.applicationName)"], shortTitle: "Today’s scores", systemImageName: "chart.bar.fill")
    }
    static var shortcutTileColor: ShortcutTileColor { .navy }
}

private let noStrap: IntentDialog = "Your strap isn’t in reach."

struct StartWorkout: AppIntent {
    static let title: LocalizedStringResource = "Start a workout"
    static let description = IntentDescription("Opens Noop+ and starts recording.")
    static let openAppWhenRun = true
    @Parameter(title: "Sport", description: "Leave empty to choose in the app.") var sport: String?
    @MainActor func perform() async throws -> some IntentResult {
        Door.shared.sport = sport.flatMap { WorkoutCatalog.sport(named: $0)?.name ?? WorkoutCatalog.matching($0).first?.name }
        Door.shared.go(.workout); return .result()
    }
}
struct AskNoop: AppIntent {
    static let title: LocalizedStringResource = "Ask about your data"
    static let openAppWhenRun = true
    @Parameter(title: "Question", description: "Leave empty to type it in the app.") var question: String?
    @MainActor func perform() async throws -> some IntentResult { Door.shared.question = question; Door.shared.go(.ask); return .result() }
}
/// A thing on the list, as Siri and Shortcuts know it. The lasting ones aren't here: those are switched on and off in the app.
struct LogTag: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Thing to log"
    static let defaultQuery = LogTags()
    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}
struct LogTags: EntityStringQuery {
    /// A shortcut keeps working after its thing was taken off the list.
    func entities(for ids: [String]) async throws -> [LogTag] { ids.map(LogTag.init) }
    func entities(matching s: String) async throws -> [LogTag] {
        let l = LogList.load().list, exact = l.filter { $0.localizedCaseInsensitiveCompare(s) == .orderedSame }
        return (exact.isEmpty ? l.filter { $0.localizedCaseInsensitiveContains(s) } : exact).map(LogTag.init)
    }
    func suggestedEntities() async throws -> [LogTag] { LogList.load().list.map(LogTag.init) }
}
struct LogSomething: AppIntent {
    static let title: LocalizedStringResource = "Log something"
    static let description = IntentDescription("Adds a coffee, a sauna or anything else on your list to your log.")
    @Parameter(title: "What", requestValueDialog: "What do you want to log?") var thing: LogTag
    @Parameter(title: "When", description: "Leave empty for now.") var when: Date?
    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$thing)") { \.$when } }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date(), at = min(when ?? now, now)
        guard LogQueue.add(thing.id, at: at) else { return .result(dialog: "That didn’t work. Unlock your iPhone and try again.") }
        return .result(dialog: "\(thing.id) logged at \(Fmt.string(at, "HH:mm")).")
    }
}
struct MarkMoment: AppIntent {
    static let title: LocalizedStringResource = "Mark a moment"
    static let description = IntentDescription("Puts a mark on your day, so you can see later what your heart did.")
    @Parameter(title: "Note") var note: String?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let m = AppModel.shared else { return .result(dialog: "Open Noop+ once and try again.") }
        let now = Date(); m.markMoment(at: now)
        if let note, !note.isEmpty { Moments.shared.note(now, note) }
        return .result(dialog: "Marked at \(Fmt.string(now, "HH:mm")).")
    }
}
struct FindStrap: AppIntent {
    static let title: LocalizedStringResource = "Find my strap"
    static let description = IntentDescription("Makes your strap buzz.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let m = await AppModel.readyStrap() else { return .result(dialog: noStrap) }
        for i in 0..<3 { if i > 0 { try? await Task.sleep(for: .seconds(1.6)) }; m.buzzStrapOnce() }
        return .result(dialog: "Your strap is buzzing.")
    }
}
struct SyncStrap: AppIntent {
    static let title: LocalizedStringResource = "Sync my strap"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let m = await AppModel.readyStrap() else { return .result(dialog: noStrap) }
        for _ in 0..<12 where !m.live.historyReady { try? await Task.sleep(for: .milliseconds(500)) }
        if m.live.historyReady { if !m.live.backfilling { m.ble.syncNow() } } else { m.ble.armPendingManualSync() }
        return .result(dialog: "Syncing your strap.")
    }
}
struct ReadScores: AppIntent {
    static let title: LocalizedStringResource = "Today’s scores"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let g = Glance.load(), g.day == Glance.key(Date()) else { return .result(dialog: "Today’s scores aren’t in yet.") }
        let p = [g.recovery.map { "recovery is \($0)" }, g.sleep.map { "sleep \($0)" }, g.strain.map { "strain \($0)" }].compactMap { $0 }
        return .result(dialog: p.isEmpty ? "Today’s scores aren’t in yet." : "Your \(p.joined(separator: ", ")). \(g.head)")
    }
}
