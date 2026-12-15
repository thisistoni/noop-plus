import StrandImport
import SwiftUI
import UniformTypeIdentifiers
import WhoopProtocol
import WhoopStore

/// Where history can come from, and how to get the file out of the other app.
enum ImportSource: String, CaseIterable, Identifiable {
    case whoop, health, oura, fitbit, garmin, xiaomi, lifting, workout
    var id: String { rawValue }
    var name: String {
        switch self {
        case .whoop: "WHOOP"
        case .health: "Apple Health"
        case .oura: "Oura"
        case .fitbit: "Fitbit"
        case .garmin: "Garmin"
        case .xiaomi: "Mi Band"
        case .lifting: "Hevy or Liftosaur"
        case .workout: "A single workout"
        }
    }
    var brings: String {
        switch self {
        case .whoop: "Recovery, strain, sleep and workouts"
        case .health: "Heart rate, sleep, steps and more"
        case .oura, .fitbit, .garmin: "Sleep, resting heart rate, steps"
        case .xiaomi: "Days and sleep from Mi Fitness"
        case .lifting: "Your strength workouts"
        case .workout: "A GPX, TCX or FIT file"
        }
    }
    var steps: [String] {
        switch self {
        case .whoop: ["Sign in at app.whoop.com and open Data Management.", "Ask for a data export.", "Save the zip file to this iPhone and choose it here."]
        case .health: ["Open the Health app and tap your picture.", "Tap Export All Health Data.", "Save the zip file to Files and choose it here. A big one takes a minute or two."]
        case .oura: ["Open your account in Oura and choose Export Data.", "Save the file to this iPhone and choose it here."]
        case .fitbit: ["Open Google Takeout and pick Fitbit.", "Save the zip file to this iPhone and choose it here."]
        case .garmin: ["Open your Garmin account and choose Export Your Data.", "Save the zip file to this iPhone and choose it here."]
        case .xiaomi: ["Share the Mi Fitness data folder as a zip file.", "Save it to this iPhone and choose it here."]
        case .lifting: ["Export your workouts from Hevy as CSV, or from Liftosaur as JSON.", "Save the file to this iPhone and choose it here."]
        case .workout: ["Export the workout from your watch or bike app.", "Save the file to this iPhone and choose it here."]
        }
    }
    var types: [UTType] {
        func ext(_ e: String) -> UTType { UTType(filenameExtension: e) ?? .data }
        switch self {
        case .whoop: return [.zip]
        case .health: return [.zip, .xml]
        case .oura, .fitbit, .garmin: return [.json, .zip, .data]
        case .xiaomi: return [.zip, ext("db")]
        case .lifting: return [.commaSeparatedText, .json, .plainText]
        case .workout: return [ext("gpx"), ext("tcx"), ext("fit"), .xml, .data]
        }
    }
}

/// Runs one import at a time and keeps its result, so leaving the page doesn't lose it.
@MainActor final class Importer: ObservableObject {
    static let shared = Importer()
    @Published private(set) var running: ImportSource?
    @Published private(set) var done: (source: ImportSource, ok: Bool, text: String)?

    func clear() { done = nil }

    func start(_ s: ImportSource, _ url: URL, _ model: AppModel) async {
        guard running == nil, !model.hasActiveImport else { return }
        running = s; done = nil
        let (ok, text) = await work(s, url, model)
        model.live.append(log: "Import \(s.rawValue): \(ok ? "done" : "failed")")
        done = (s, ok, text); running = nil
    }

    private func work(_ s: ImportSource, _ url: URL, _ model: AppModel) async -> (Bool, String) {
        func finish(_ summary: String?, _ failed: Bool) -> (Bool, String) {
            failed ? (false, "Noop+ couldn’t read this file. Check that it’s the \(s.name) export, then try again.")
                : (true, (summary ?? "Imported").replacingOccurrences(of: " · ", with: ", ")
                    .replacingOccurrences(of: #"(\p{L}+\.? \d{4})-\1"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #"(\d{4})-(\p{L})"#, with: "$1 to $2", options: .regularExpression) + ".")
        }
        func wait() async { while model.hasActiveImport { try? await Task.sleep(for: .milliseconds(150)) } }
        switch s {
        case .whoop: model.importWhoop(url: url); await wait(); return finish(model.whoopImportSummary, model.whoopImportFailed)
        case .health: model.importAppleHealth(url: url); await wait(); return finish(model.appleHealthImportSummary, model.appleHealthImportFailed)
        case .xiaomi: model.importXiaomi(url: url); await wait(); return finish(model.xiaomiImportSummary, model.xiaomiImportFailed)
        default: break
        }
        guard let store = await model.repo.storeHandle() else { return finish(nil, true) }
        do {
            let text: String?
            switch s {
            case .lifting: text = try await lifting(url, store)
            case .workout: text = try await workout(url, store, model)
            default:
                let r = try await WearableImporter.importExport(url: url, into: store)
                text = r.days.isEmpty && r.sleeps.isEmpty ? nil : WearableExportImporter.summaryText(r)
            }
            await model.repo.refresh()
            return finish(text, text == nil)
        } catch { return finish(nil, true) }
    }

    private func lifting(_ url: URL, _ store: WhoopStore) async throws -> String? {
        let r = LiftingImporter.parse(data: try Data(contentsOf: url))
        guard r.sessionCount > 0 else { return nil }
        // No strain: these files carry no heart rate, so there is nothing to score.
        try await store.upsertWorkouts(r.sessions.map {
            WorkoutRow(startTs: Int($0.start.timeIntervalSince1970), endTs: Int($0.end.timeIntervalSince1970), sport: LiftingImporter.sport,
                       source: LiftingImporter.sourceId, durationS: $0.durationS, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                       distanceM: nil, zonesJSON: nil, notes: $0.volumeLoadNote(), steps: nil)
        }, deviceId: LiftingImporter.sourceId)
        return "Imported \(r.sessionCount) workout\(r.sessionCount == 1 ? "" : "s")"
    }

    /// Same steps as upstream's data sources screen: the workout, its heart rate, and that day's steps.
    private func workout(_ url: URL, _ store: WhoopStore, _ model: AppModel) async throws -> String? {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe]), id = ActivityFileImporter.sourceId
        guard data.count <= ActivityFileImporter.maxBytes,
              let a = ActivityFileImporter.parse(data: data, filename: url.lastPathComponent).activity, let s = a.durationS, s > 0 else { return nil }
        try await store.upsertWorkouts([
            WorkoutRow(startTs: Int(a.start.timeIntervalSince1970), endTs: Int(a.end.timeIntervalSince1970),
                       sport: ActivityFileImporter.workoutSport(from: a.sport), source: id, durationS: a.durationS, energyKcal: a.energyKcal,
                       avgHr: a.avgHr, maxHr: a.maxHr, strain: nil, distanceM: a.distanceM, zonesJSON: nil, notes: a.importNote(), steps: a.steps)
        ], deviceId: id)
        if !a.hrSamples.isEmpty {
            _ = try await store.insert(Streams(hr: a.hrSamples.map { HRSample(ts: $0.ts, bpm: $0.bpm) }), deviceId: id)
        }
        if (a.steps ?? 0) > 0 {
            let from = Calendar.current.startOfDay(for: a.start), to = Calendar.current.date(byAdding: .day, value: 1, to: from) ?? from + 86_400
            let n = try await store.sumWorkoutSteps(deviceId: id, from: Int(from.timeIntervalSince1970), to: Int(to.timeIntervalSince1970))
            if n > 0 {
                try await store.upsertDailyMetrics([DailyMetric(day: Repository.localDayKey(a.start), totalSleepMin: nil, efficiency: nil, deepMin: nil,
                    remMin: nil, lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil, steps: n)],
                    deviceId: id)
            }
        }
        let now = Int(Date().timeIntervalSince1970)
        model.registerDevice(PairedDevice(id: id, brand: "Workout files", model: "", sourceKind: .activityFile, capabilities: [.hr],
                                          status: .paired, addedAt: now, lastSeenAt: now), makeActive: false)
        return ActivityFileImporter.summaryText(a)
    }
}

struct ImportView: View {
    @ObservedObject private var importer = Importer.shared
    @State private var open: ImportSource?

    var body: some View {
        Page { BackHeader("Settings") } content: {
            PageTitle("Bring your history", "Pick where it is now. It’s added to what’s already here.").padding(.bottom, 14)
            ForEach(ImportSource.allCases) { s in
                Row(s.name, importer.running == s ? "Reading the file" : s.brings, first: s == .whoop) { open = s }
            }
        }
        .sheet(item: $open) { s in Sheet { ImportSteps(s: s) } }
    }
}

private struct ImportSteps: View {
    let s: ImportSource
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var importer = Importer.shared
    @Environment(\.dismiss) private var dismiss
    private var result: (source: ImportSource, ok: Bool, text: String)? { importer.done.flatMap { $0.source == s ? $0 : nil } }

    var body: some View {
        Text(s.name).font(.g(20, .medium)).padding(.bottom, 14)
        ForEach(Array(s.steps.enumerated()), id: \.offset) { i, t in
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("\(i + 1)").foregroundStyle(C.grey).frame(width: 14, alignment: .leading)
                Text(t).fixedSize(horizontal: false, vertical: true)
            }
            .font(.g(17)).padding(.vertical, 7).accessibilityElement(children: .combine)
        }
        Text(importer.running == s ? "Reading the file. You can leave this page open." : result?.text ?? " ")
            .font(.g(15)).foregroundStyle(result.map { $0.ok ? C.ok : C.amber } ?? C.grey)
            .fixedSize(horizontal: false, vertical: true).frame(minHeight: 42, alignment: .topLeading).padding(.top, 10)
        Button(importer.running != nil ? "Importing…" : result?.ok == true ? "Done" : "Choose the file") {
            if result?.ok == true { dismiss(); return }
            Task { if let url = await DocumentPicker.importFile(s.types) { await importer.start(s, url, model) } }
        }
        .buttonStyle(Big()).disabled(importer.running != nil).padding(.top, 8)
        .onAppear { if importer.running == nil { importer.clear() } }
    }
}
