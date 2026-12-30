import CryptoKit
import Network
import StrandAnalytics
import SwiftUI
import WhoopStore

/// Keeps a copy of the history on someone's own server. Off until they link one.
@MainActor
final class ServerLink: ObservableObject {
    struct Remote: Decodable, Equatable {
        struct Backup: Decodable, Equatable { let at: Int, bytes: Int }
        struct Access: Decodable, Equatable { var on: Bool; let url: String }
        /// `host` and `created` came later; older servers send only id, name and used.
        struct App: Decodable, Equatable, Identifiable { let id: String, name: String; let used: Int?; let host: String?; let created: Int? }
        /// A sign-in waiting for a yes. Older servers don't send these at all.
        struct Ask: Decodable, Equatable, Identifiable {
            let id: String, name: String, host: String, word: String
            let kind: String?, from: String?, expires: Int?
            var open: Bool { expires.map { Double($0) > Date().timeIntervalSince1970 } ?? true }
        }
        let backups: [Backup]
        var mcp: Access
        var apps: [App]
        var asks: [Ask]
        /// False for a server from before sign-ins could be approved here.
        let asksSent: Bool
        enum K: String, CodingKey { case backups, mcp, apps, asks }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            backups = try c.decode([Backup].self, forKey: .backups); mcp = try c.decode(Access.self, forKey: .mcp)
            apps = try c.decodeIfPresent([App].self, forKey: .apps) ?? []; asks = try c.decodeIfPresent([Ask].self, forKey: .asks) ?? []
            asksSent = c.contains(.asks)
        }
    }
    /// What the phone can honestly say about who reaches the AI address.
    enum Reach: Equatable { case home, plain, outside, publicUntested }
    @Published private(set) var reach: Reach?
    /// The server page is open, so it shows sign-ins itself.
    @Published var watching = false
    /// A sign-in that came in while the server page was closed.
    @Published var knock: Remote.Ask?
    private var seen: Set<String> = []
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
        do {
            let r: Remote = try await call("GET", "/api/state"); withAnimation(.snappy) { remote = r }
            await judgeReach(r.mcp.url)
        } catch { if problem == nil { problem = error.localizedDescription } }
    }

    // MARK: Sign-ins waiting

    /// Looks for sign-ins waiting for an answer. Quiet on failure: an older server simply has none.
    func checkAsks() async {
        guard linked else { return }
        if remote == nil { await refresh() }
        guard let st = remote, st.asksSent, st.mcp.on else { return }
        struct R: Decodable { let asks: [Remote.Ask] }
        do {
            let r: R = try await call("GET", "/api/asks")
            let open = r.asks.filter(\.open)
            if remote?.asks != open { withAnimation(.snappy) { remote?.asks = open } }
            if !watching, knock == nil, let a = open.first(where: { !seen.contains($0.id) }) { seen.insert(a.id); knock = a }
            if let k = knock, !open.contains(where: { $0.id == k.id }) { knock = nil }
        } catch {}
    }
    /// Approves or refuses. The browser page moves on by itself within a few seconds.
    func answer(_ a: Remote.Ask, yes: Bool) async {
        seen.insert(a.id); if knock?.id == a.id { knock = nil }
        withAnimation(.snappy) { remote?.asks.removeAll { $0.id == a.id } }
        do { try await send("POST", "/api/asks/\(a.id)", ["approve": yes]); if yes { await refresh() } } catch { problem = error.localizedDescription }
    }

    /// Private and VPN addresses can't be reached from the internet, and web apps need https. A public
    /// address is only proven when the phone itself reached it over mobile data.
    private func judgeReach(_ url: String) async {
        guard let c = URLComponents(string: url), let h = c.host else { reach = nil; return }
        let ips = await Task.detached { Self.resolve(h) }.value
        let cell = path.currentPath.usesInterfaceType(.cellular) && !path.currentPath.usesInterfaceType(.wifi)
        let r: Reach = h.hasSuffix(".local") || (!ips.isEmpty && ips.allSatisfy(Self.isPrivate)) ? .home
            : c.scheme == "http" ? .plain : cell ? .outside : .publicUntested
        if reach != r { withAnimation(.snappy) { reach = r } }
    }
    nonisolated static func resolve(_ host: String) -> [String] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = [], p: UnsafeMutablePointer<addrinfo>? = first
        while let a = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 { out.append(String(cString: buf)) }
            p = a.pointee.ai_next
        }
        return out
    }
    nonisolated static func isPrivate(_ ip: String) -> Bool {
        let l = ip.lowercased()
        if l.contains(":") { return l == "::1" || l.hasPrefix("fc") || l.hasPrefix("fd") || l.hasPrefix("fe80") }
        let o = l.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || o[0] == 127 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168)
            || (o[0] == 169 && o[1] == 254) || (o[0] == 100 && (64...127).contains(o[1]))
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
        await workOutExtras()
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

    /// `salt` changes the hash without being sent: raising it sends those records once more, with what's added at send time.
    private func record(_ kind: String, _ id: String, _ d: [String: Any?], salt: Int = 0) -> Record {
        let data = d.compactMapValues { $0 }
        var h = data; if salt > 0 { h["~"] = salt }
        let j = (try? JSONSerialization.data(withJSONObject: h, options: .sortedKeys)) ?? Data()
        return Record(kind: kind, id: id, data: data, hash: SHA256.hash(data: j).prefix(8).map { String(format: "%02x", $0) }.joined())
    }

    /// The same readings the app shows, under names that explain themselves.
    private func records() async -> [Record] {
        func r(_ v: Double?, _ d: Double = 1) -> Double? { v.map { ($0 * d).rounded() / d } }
        var out: [Record] = []
        let extras = Self.extras
        let logs = Dictionary(grouping: Moments.shared.entries(model), by: { Fmt.string($0.at, "yyyy-MM-dd") })
        func at(_ t: Int) -> String { Fmt.string(Date(timeIntervalSince1970: TimeInterval(t)), "yyyy-MM-dd'T'HH:mm") }
        // The lasting things (Ill, Night shift, their own) that were on each day, by name. Left out on days without any,
        // so those days aren't sent again.
        var marked: [String: [String]] = [:]
        for (name, s) in SpellStore.shared.stretches() { for k in Spells.days(s) { marked[k, default: []].append(name) } }
        for d in store.days where !d.isEmpty {
            let m = d.metric
            var x: [String: Any?] = ["date": d.key, "recovery": d.recovery, "sleep_score": r(d.sleepScore), "strain": r(store.strain(d))]
            x["asleep_min"] = r(d.sleepMin); x["deep_min"] = r(m?.deepMin); x["rem_min"] = r(m?.remMin); x["light_min"] = r(m?.lightMin)
            x["efficiency_pct"] = r(m?.efficiency.map { $0 <= 1 ? $0 * 100 : $0 })
            x["fell_asleep"] = d.night.map { Fmt.clock($0.start) }; x["woke_up"] = d.night.map { Fmt.clock($0.end) }
            x["hrv_ms"] = r(m?.avgHrv); x["resting_bpm"] = m?.restingHr; x["breathing"] = r(m?.respRateBpm, 10)
            x["skin_temp_diff_c"] = r(store.value(.temp, d), 10); x["spo2_pct"] = r(m?.spo2Pct); x["steps"] = store.value(.steps, d).map { Int($0) }
            x["naps"] = d.naps.sorted { $0.start < $1.start }.map { ["start": at($0.start), "end": at($0.end), "asleep_min": Int($0.asleepMin.rounded())] }
            if d.night != nil || d.sleepMin != nil, let b = d.book { x["sleep_need_min"] = Int(b.aim.rounded()); x["sleep_debt_min"] = Int(b.debtBefore.rounded()) }
            if let e = extras[d.key], e.count == 3 { x["stress"] = e[0] >= 0 ? r(e[0], 10) : nil; x["unrecorded_min"] = e[1] >= 0 ? Int(e[1]) : nil }
            x["logs"] = (logs[d.key] ?? []).sorted { $0.at < $1.at }.prefix(60).map { ["at": Fmt.string($0.at, "yyyy-MM-dd'T'HH:mm"), "what": $0.tag] }
            x["marked"] = marked[d.key]
            out.append(record("day", d.key, x))
        }
        for w in store.workouts {
            let s = Fmt.string(w.start, "yyyy-MM-dd'T'HH:mm"), row = w.row
            var x: [String: Any?] = ["start": s, "sport": w.name, "minutes": r(w.minutes), "strain": r(row.strain)]
            x["average_bpm"] = row.avgHr; x["highest_bpm"] = row.maxHr; x["distance_m"] = r(row.distanceM); x["energy_kcal"] = r(row.energyKcal)
            out.append(record("workout", "\(s) \(row.startTs) \(row.sport)".prefix(110).description, x, salt: 2))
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
        let aim = store.target(store.today)?.range
        // Tonight: the night's aim (need plus catch-up, minus naps), what is owed now (naps since the night taken off), and when to be in bed.
        let tonight: [String: Any]? = store.tonight.map { t in
            var x: [String: Any] = ["need_min": Int(t.aim.rounded()), "debt_min": Int(t.owed.rounded()), "usual_need_min": Int(t.need.minutes.rounded())]
            if let b = store.bedtime { x["bed_by"] = Fmt.clock(minutes: b) }
            return x
        }
        out.append(record("profile", "me", ["person": person, "normal": normal, "strain_target": aim.map { ["from": $0.lowerBound, "to": $0.upperBound] },
                                            "tz": TimeZone.current.identifier, "sleep_tonight": tonight]))
        return out
    }
    /// Reading a day's heart rate takes longer, so it's only done for days that get sent.
    private func withHeart(_ r: Record) async -> [String: Any] {
        if r.kind == "workout", let s = r.data["start"] as? String, let w = store.workouts.first(where: { Fmt.string($0.start, "yyyy-MM-dd'T'HH:mm") == s && r.id.contains(" \($0.row.startTs) ") }) {
            // One whole number per minute from the start, 0 where nothing was measured. Twelve hours at most.
            let a = w.row.startTs, n = min(720, max(1, Int((Double(w.row.endTs - a) / 60).rounded(.up))))
            var by = [Int](repeating: 0, count: n)
            for b in await model.repo.hrBuckets(from: a, to: a + n * 60 - 1, bucketSeconds: 60) {
                let i = (b.ts - a) / 60; if (0..<n).contains(i) { by[i] = Int(b.bpm.rounded()) }
            }
            guard by.contains(where: { $0 > 0 }) else { return r.data }
            var x = r.data; x["heart_by_minute"] = by
            return x
        }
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

    /// Stress and unrecorded minutes take long to work out, so each finished day is worked out once, and again when what it rests on changes, a few per sync, newest first.
    private static let extrasKey = "server.extras.v3"
    private static var extras: [String: [Double]] { (UserDefaults.standard.dictionary(forKey: extrasKey) as? [String: [Double]]) ?? [:] }
    private func workOutExtras() async {
        var e = Self.extras, done = 0
        let now = Int(Date().timeIntervalSince1970)
        for d in store.days.prefix(31) where d.offset > 0 && !d.isEmpty {
            guard done < 4, !Task.isCancelled else { break }
            let basis = Double(await store.stressBasis(d))
            guard e[d.key]?.count != 3 || e[d.key]?[2] != basis else { continue }
            let c = Calendar.current, a = Int(c.startOfDay(for: d.date).timeIntervalSince1970)
            let b = Int((c.date(byAdding: .day, value: 1, to: d.date).map { c.startOfDay(for: $0) } ?? d.date).timeIntervalSince1970)
            guard b <= now else { continue }
            let buckets = await model.repo.hrBuckets(from: a, to: b - 1, bucketSeconds: 60)
            // A day without a single reading came from somewhere else (an import), so there's nothing to say about the strap.
            let unrecorded = buckets.isEmpty ? -1 : DayStore.unworn(buckets.map(\.ts), from: a, to: b).minutes
            e[d.key] = [await dayStress(d, a, b) ?? -1, unrecorded, basis]
            done += 1
        }
        let keep = Set(store.days.prefix(40).map(\.key))
        e = e.filter { keep.contains($0.key) }
        if e != Self.extras { UserDefaults.standard.set(e, forKey: Self.extrasKey) }
    }
    /// Mean stress over the day's waking hours: the day's heart rate without any sleep in it, as the Stress page reads it.
    private func dayStress(_ d: Day, _ a: Int, _ b: Int) async -> Double? {
        let repo = model.repo
        let sleep = store.days.filter { abs($0.offset - d.offset) <= 1 }.flatMap { [$0.night].compactMap { $0 } + $0.naps }.map { ($0.start, $0.end) }
        let hr = await repo.hrSamples(from: a, to: b - 1, limit: 200_000).filter { s in !sleep.contains { $0.0 <= s.ts && s.ts <= $0.1 } }
        guard hr.count >= DaytimeStress.minHourHRSamples else { return nil }
        let gravity = await repo.gravitySamplesUnion(from: a, to: b - 1, limit: 200_000)
        let start = Date(timeIntervalSince1970: Double(a)), tz = TimeZone.current.secondsFromGMT(for: start)
        let mode = await DaytimeStressMode.selected(repo: repo, startOfToday: Calendar.current.startOfDay(for: start), personalBaseline: true)
        return await Task.detached(priority: .utility) { DaytimeStress.analyze(hr: hr, rr: [], gravity: gravity, tzOffsetSeconds: tz, mode: mode, includeTimeline: false, anyHour: true) }.value.dayMean
    }

    // MARK: Backups

    private func backUp() async throws {
        // What a stopped backup left behind, each as large as a whole one. Only one runs at a time.
        for old in (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("server-") && old.pathExtension == "noopbak" {
            try? FileManager.default.removeItem(at: old)
        }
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
