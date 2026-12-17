import CryptoKit
import Network
import SwiftUI
import WhoopStore

/// Keeps a copy of the history on someone's own server. Off until they link one.
@MainActor
final class ServerLink: ObservableObject {
    struct Remote: Decodable, Equatable {
        struct Backup: Decodable, Equatable { let at: Int, bytes: Int }
        struct Access: Decodable, Equatable { var on: Bool; let url: String }
        struct App: Decodable, Equatable, Identifiable { let id: String, name: String; let used: Int? }
        let backups: [Backup]
        var mcp: Access
        var apps: [App]
    }
    @Published private(set) var address = UserDefaults.standard.string(forKey: "server.address") ?? ""
    @Published private(set) var linked = !(Keychain.read("server") ?? "").isEmpty
    @Published private(set) var remote: Remote?
    @Published private(set) var working: String?
    @Published var problem: String?
    @Published private(set) var lastSync = UserDefaults.standard.object(forKey: "server.synced") as? Date

    private let store: DayStore, model: AppModel
    private var waiting: Task<Void, Never>?
    private let path = NWPathMonitor()
    private var token: String { Keychain.read("server") ?? "" }
    private static let sentFile = URL.applicationSupportDirectory.appending(path: "server-sent.json")

    var host: String {
        #if DEBUG
        if let h = UserDefaults.standard.string(forKey: "server.shownHost") { return h }      // for pictures
        #endif
        return URLComponents(string: address).map { ($0.host ?? "") + ($0.port.map { ":\($0)" } ?? "") } ?? address
    }
    /// Only reachable from the home network.
    var atHome: Bool { remote?.mcp.url.hasPrefix("http://") ?? address.hasPrefix("http://") }

    init(store: DayStore, model: AppModel) {
        self.store = store; self.model = model
        path.start(queue: .global(qos: .utility))
    }

    // MARK: Linking

    func link(_ where_: String, code: String) async {
        problem = nil; working = "Connecting"
        defer { working = nil }
        do {
            let c = try Wire.address(where_, like: "noop.example.com")
            let base = "\(c.scheme!)://\(c.host!)" + (c.port.map { ":\($0)" } ?? "") + c.path
            struct R: Decodable { let token: String }
            let r: R = try await call("POST", "/api/link", ["code": code, "name": UIDevice.current.name], base: base)
            guard Keychain.write("server", r.token) else { throw AIError("The link couldn’t be saved in this iPhone’s keychain.") }
            UserDefaults.standard.set(base, forKey: "server.address")
            address = base; Self.forget()
            withAnimation(.snappy) { linked = true }
            await refresh()
        } catch { problem = error.localizedDescription }
        if linked { working = nil; await sync() }
    }

    func unlink(deleting: Bool) async {
        waiting?.cancel(); problem = nil; working = "Disconnecting"
        defer { working = nil }
        do {
            if deleting { try await send("DELETE", "/api/data") }
            try await send("DELETE", "/api/link")
        } catch { if deleting { problem = "Nothing was deleted. " + error.localizedDescription; return } }
        drop()
    }
    private func drop() {
        _ = Keychain.write("server", ""); Self.forget()
        UserDefaults.standard.removeObject(forKey: "server.synced")
        withAnimation(.snappy) { linked = false; remote = nil; lastSync = nil }
    }
    private static func forget() { try? FileManager.default.removeItem(at: sentFile) }

    func refresh() async {
        guard linked else { return }
        do { let r: Remote = try await call("GET", "/api/state"); withAnimation(.snappy) { remote = r } } catch { if problem == nil { problem = error.localizedDescription } }
    }

    // MARK: Syncing

    /// Called whenever something changed. Waits a moment, because changes come in groups.
    func soon() {
        guard linked else { return }
        waiting?.cancel()
        waiting = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { await sync() } }
    }

    func sync() async {
        guard linked, working == nil, store.loaded else { return }
        working = "Syncing"; problem = nil
        var bg = UIBackgroundTaskIdentifier.invalid
        let end = { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
        // When iOS won't wait any longer, stop instead of being stopped. The rest goes out next time.
        bg = UIApplication.shared.beginBackgroundTask { [weak self] in self?.waiting?.cancel(); end() }
        defer { working = nil; end() }
        do {
            if store.oldest > 0 || store.today?.isEmpty == false { try await push() }
            let r: Remote = try await call("GET", "/api/state")
            withAnimation(.snappy) { remote = r }
            lastSync = Date(); UserDefaults.standard.set(lastSync, forKey: "server.synced")
            let newest = r.backups.first.map { Date(timeIntervalSince1970: Double($0.at)) } ?? .distantPast
            let wifi = path.currentPath.status == .satisfied && !path.currentPath.isExpensive
            if store.oldest > 0, wifi, newest < Date().addingTimeInterval(-86_400) { working = "Saving a backup"; try await backUp(); await refresh() }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private struct Sent: Codable { var epoch = "", hashes: [String: String] = [:] }
    private struct Record { let kind: String, id: String, data: [String: Any], hash: String; var key: String { kind + "|" + id } }

    private func push(again: Bool = true) async throws {
        var sent = (try? JSONDecoder().decode(Sent.self, from: Data(contentsOf: Self.sentFile))) ?? Sent()
        let all = await records(), known = Set(all.map(\.key))
        var changed: [Record] = []
        for r in all where sent.hashes[r.key] != r.hash { changed.append(r) }
        // Days older than the app looks back stay on the server.
        let first = store.days.last?.key ?? "9"
        let gone = sent.hashes.keys.filter { !known.contains($0) && ($0.split(separator: "|").last.map { String($0.prefix(10)) } ?? "") >= first }
        struct R: Decodable { let epoch: String }
        var i = 0
        repeat {
            let part = Array(changed[i..<min(i + 150, changed.count)]), drop = i == 0 ? gone : []
            var put: [[String: Any]] = []
            for r in part { put.append(["kind": r.kind, "id": r.id, "data": await withHeart(r)]) }
            let dropped = drop.map { k -> [String: String] in let p = k.split(separator: "|", maxSplits: 1); return ["kind": String(p[0]), "id": String(p[1])] }
            let r: R = try await call("POST", "/api/sync", ["put": put, "drop": dropped])
            if r.epoch != sent.epoch {
                // A new or emptied server: everything goes again.
                let fresh = sent.epoch.isEmpty
                sent = Sent(epoch: r.epoch)
                if !fresh, again { try JSONEncoder().encode(sent).write(to: Self.sentFile, options: .atomic); return try await push(again: false) }
            }
            for k in drop { sent.hashes[k] = nil }
            for r in part { sent.hashes[r.key] = r.hash }
            try JSONEncoder().encode(sent).write(to: Self.sentFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            i += 150
        } while i < changed.count
    }

    private func record(_ kind: String, _ id: String, _ d: [String: Any?]) -> Record {
        let data = d.compactMapValues { $0 }
        let j = (try? JSONSerialization.data(withJSONObject: data, options: .sortedKeys)) ?? Data()
        return Record(kind: kind, id: id, data: data, hash: SHA256.hash(data: j).prefix(8).map { String(format: "%02x", $0) }.joined())
    }

    /// The same readings the app shows, under names that explain themselves.
    private func records() async -> [Record] {
        func r(_ v: Double?, _ d: Double = 1) -> Double? { v.map { ($0 * d).rounded() / d } }
        var out: [Record] = []
        for d in store.days where !d.isEmpty {
            let m = d.metric
            var x: [String: Any?] = ["date": d.key, "recovery": d.recovery, "sleep_score": r(d.sleepScore), "strain": r(store.strain(d))]
            x["asleep_min"] = r(d.sleepMin); x["deep_min"] = r(m?.deepMin); x["rem_min"] = r(m?.remMin); x["light_min"] = r(m?.lightMin)
            x["efficiency_pct"] = r(m?.efficiency.map { $0 <= 1 ? $0 * 100 : $0 })
            x["fell_asleep"] = d.night.map { Fmt.clock($0.start) }; x["woke_up"] = d.night.map { Fmt.clock($0.end) }
            x["hrv_ms"] = r(m?.avgHrv); x["resting_bpm"] = m?.restingHr; x["breathing"] = r(m?.respRateBpm, 10)
            x["skin_temp_diff_c"] = r(store.value(.temp, d), 10); x["spo2_pct"] = r(m?.spo2Pct); x["steps"] = store.value(.steps, d).map { Int($0) }
            out.append(record("day", d.key, x))
        }
        for w in store.workouts {
            let s = Fmt.string(w.start, "yyyy-MM-dd'T'HH:mm"), row = w.row
            var x: [String: Any?] = ["start": s, "sport": w.name, "minutes": r(w.minutes), "strain": r(row.strain)]
            x["average_bpm"] = row.avgHr; x["highest_bpm"] = row.maxHr; x["distance_m"] = r(row.distanceM); x["energy_kcal"] = r(row.energyKcal)
            out.append(record("workout", "\(s) \(row.startTs) \(row.sport)".prefix(110).description, x))
        }
        for (day, e) in Dictionary(grouping: await model.repo.journalEntries(days: 730), by: \.day) {
            let yes = e.filter(\.answeredYes).map { Habit.label($0.question) }.sorted(), no = e.filter { !$0.answeredYes }.map { Habit.label($0.question) }.sorted()
            out.append(record("note", day, ["date": day, "yes": yes, "no": no]))
        }
        let p = model.profile
        var normal: [String: Any] = [:]
        for (s, k) in [(Signal.hrv, "hrv_ms"), (.rhr, "resting_bpm"), (.resp, "breathing"), (.temp, "skin_temp_diff_c"), (.steps, "steps")] {
            if let n = store.normal(s) { normal[k] = ["from": r(n.low, 10)!, "to": r(n.high, 10)!] }
        }
        let person: [String: Any] = ["age": p.age, "sex": p.sex, "height_cm": Int(p.heightCm), "weight_kg": Int(p.weightKg), "highest_bpm": Int(store.highest)]
        let aim = store.today?.recovery.map { Say.target($0) }
        out.append(record("profile", "me", ["person": person, "normal": normal, "strain_target": aim.map { ["from": $0.lowerBound, "to": $0.upperBound] }]))
        return out
    }
    /// Reading a day's heart rate takes longer, so it's only done for days that get sent.
    private func withHeart(_ r: Record) async -> [String: Any] {
        guard r.kind == "day", let d = store.days.first(where: { $0.key == r.id }) else { return r.data }
        let c = Calendar.current, a = c.startOfDay(for: d.date), b = c.date(byAdding: .day, value: 1, to: a) ?? a
        var sum = [Double](repeating: 0, count: 24), n = sum
        for h in await model.repo.hrBuckets(from: Int(a.timeIntervalSince1970), to: Int(b.timeIntervalSince1970) - 1, bucketSeconds: 900) {
            let i = c.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(h.ts))); sum[i] += h.bpm; n[i] += 1
        }
        guard n.contains(where: { $0 > 0 }) else { return r.data }
        var x = r.data; x["heart_by_hour"] = (0..<24).map { n[$0] > 0 ? Int((sum[$0] / n[$0]).rounded()) : 0 }
        return x
    }

    // MARK: Backups

    private func backUp() async throws {
        let f = URL.temporaryDirectory.appending(path: "server-\(UUID().uuidString).noopbak")
        defer { try? FileManager.default.removeItem(at: f) }
        let repo = model.repo
        switch await DataBackup.writeBackup(checkpoint: { await repo.checkpointForBackup() }, to: f) {
        case .exported, .exportedOversize: break
        case .failure(let m): throw AIError(m)
        default: return
        }
        let h = try FileHandle(forReadingFrom: f); defer { try? h.close() }
        let id = UUID().uuidString, piece = 16 << 20
        var at = 0, sum = SHA256()
        // Pieces, because proxies such as Cloudflare refuse large requests.
        while let d = try h.read(upToCount: piece), !d.isEmpty {
            sum.update(data: d)
            _ = try await raw("PUT", "/api/backup?id=\(id)&at=\(at)", body: d, type: "application/octet-stream", timeout: 180)
            at += d.count
        }
        try await send("POST", "/api/backup", ["id": id, "sha256": sum.finalize().map { String(format: "%02x", $0) }.joined()])
    }

    /// Replaces what's in the app with a backup from the server. The engine checks it and keeps the current history aside.
    func restore(_ b: Remote.Backup) async -> Bool {
        problem = nil; working = "Getting your backup"
        defer { working = nil }
        do {
            let (f, r) = try await URLSession.shared.download(for: request("GET", "/api/backup?at=\(b.at)", timeout: 600))
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw AIError("The server couldn’t send the backup.") }
            let to = URL.temporaryDirectory.appending(path: "from-server.noopbak")
            try? FileManager.default.removeItem(at: to); try FileManager.default.moveItem(at: f, to: to)
            defer { try? FileManager.default.removeItem(at: to) }
            working = "Putting it in place"
            switch await Task.detached(priority: .userInitiated, operation: { DataBackup.restore(from: to) }).value {
            case .imported: Self.forget(); return true
            case .failure(let m): throw AIError(m)
            case .restoreTooLarge: throw AIError("This backup is too large to restore here.")
            default: return false
            }
        } catch { problem = (error as? URLError) == nil ? error.localizedDescription : "Your server didn’t answer."; return false }
    }

    // MARK: AI apps

    func setAccess(_ on: Bool) async {
        problem = nil; let before = remote?.mcp.on ?? false
        withAnimation(.snappy) { remote?.mcp.on = on }
        do { try await send("PUT", "/api/mcp", ["on": on]) } catch { withAnimation(.snappy) { remote?.mcp.on = before }; problem = error.localizedDescription }
    }
    func accessCode() async throws -> (code: String, until: Date) {
        struct R: Decodable { let code: String, expires: Double }
        let r: R = try await call("POST", "/api/mcp/code")
        return (r.code, Date(timeIntervalSince1970: r.expires))
    }
    func revoke(_ a: Remote.App) async {
        do { try await send("DELETE", "/api/apps/\(a.id)"); withAnimation(.snappy) { remote?.apps.removeAll { $0.id == a.id } } } catch { problem = error.localizedDescription }
    }

    // MARK: Requests

    private func request(_ method: String, _ p: String, base: String? = nil, timeout: TimeInterval = 30) throws -> URLRequest {
        guard let u = URL(string: (base ?? address) + p) else { throw AIError("That address isn’t valid.") }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = method
        if base == nil { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }
    @discardableResult
    private func raw(_ method: String, _ p: String, body: Data? = nil, type: String = "application/json", base: String? = nil, timeout: TimeInterval = 30) async throws -> Data {
        var r = try request(method, p, base: base, timeout: timeout)
        if let body { r.httpBody = body; r.setValue(type, forHTTPHeaderField: "Content-Type") }
        let d: Data, a: URLResponse
        do { (d, a) = try await URLSession.shared.data(for: r) } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            throw AIError(e.code == .notConnectedToInternet ? "You’re offline. It syncs when you’re back." : "Your server didn’t answer. Is it running?")
        }
        let code = (a as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200 { return d }
        struct E: Decodable { let error: String }
        let said = (try? JSONDecoder().decode(E.self, from: d))?.error
        if code == 401, base == nil { drop(); throw AIError("This iPhone isn’t linked to the server any more. Link it again with a new code.") }
        throw AIError(said ?? "There’s no Noop+ server at this address.")
    }
    private func call<T: Decodable>(_ method: String, _ p: String, _ body: [String: Any]? = nil, base: String? = nil) async throws -> T {
        let d = try await raw(method, p, body: body.map { try JSONSerialization.data(withJSONObject: $0) }, base: base)
        do { return try JSONDecoder().decode(T.self, from: d) } catch { throw AIError("There’s no Noop+ server at this address.") }
    }
    private func send(_ method: String, _ p: String, _ body: [String: Any]? = nil) async throws {
        try await raw(method, p, body: body.map { try JSONSerialization.data(withJSONObject: $0) })
    }
}
