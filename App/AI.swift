import Foundation
import Security
import SwiftUI

/// The AIs Ask can use. All are called straight from the phone, with the person's own key.
enum Brain: String, CaseIterable, Identifiable {
    case claude, chatgpt, gemini, own
    var id: String { rawValue }
    var name: String { switch self { case .claude: "Claude"; case .chatgpt: "ChatGPT"; case .gemini: "Gemini"; case .own: "Own server" } }
    var company: String { switch self { case .claude: "Anthropic"; case .chatgpt: "OpenAI"; case .gemini: "Google"; case .own: "your server" } }
    var keyPage: URL? {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/keys")
        case .chatgpt: URL(string: "https://platform.openai.com/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .own: nil
        }
    }
}

/// How much an answer may think and say. Quick: a few sentences and little reasoning. Thorough: the answer
/// grows with the question, and the model reasons more where its provider allows it.
enum Depth: String, CaseIterable, Identifiable {
    case quick, thorough
    var id: String { rawValue }
    var name: String { self == .quick ? "Quick" : "Thorough" }
}

struct AIModel: Codable, Hashable, Identifiable { let id: String, name: String }

struct AIError: LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    var errorDescription: String? { text }
}

/// Which AI is picked, its key and its model. Keys stay in this phone's keychain.
@MainActor
final class AISettings: ObservableObject {
    @Published var brain: Brain { didSet { d.set(brain.rawValue, forKey: "ask.brain"); load() } }
    @Published private(set) var key = ""
    @Published private(set) var model: AIModel?
    @Published private(set) var models: [AIModel] = []
    @Published private(set) var address = ""
    @Published private(set) var checking = false
    @Published var problem: String?
    @Published var depth = Depth(rawValue: UserDefaults.standard.string(forKey: "ask.depth") ?? "") ?? .thorough {
        didSet { d.set(depth.rawValue, forKey: "ask.depth") }
    }
    private let d = UserDefaults.standard

    init() {
        brain = Brain(rawValue: UserDefaults.standard.string(forKey: "ask.brain") ?? "") ?? .claude; load()
        #if DEBUG
        // `--demo-ai`: Claude looks connected, with a made-up key and list, so Ask and the model sheet can be seen
        // without one. Nothing is saved, and nothing is checked with Anthropic.
        if CommandLine.arguments.contains("--demo-ai") {
            demo = true; brain = .claude
            key = "sk-ant-demo-0000000000000000000000004f2a"
            models = [.init(id: "claude-opus-5-5", name: "Claude Opus 5.5"), .init(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"), .init(id: "claude-haiku-5-5", name: "Claude Haiku 5.5")]
            model = models[1]
        }
        #endif
    }
    #if DEBUG
    private var demo = false
    #endif

    var ready: Bool { model != nil && (brain == .own ? !address.isEmpty : !key.isEmpty) }
    /// "sk-ant-••••4f2a"
    var masked: String { key.isEmpty ? "" : String(key.prefix(key.count > 20 ? 7 : 2)) + "••••••••" + String(key.suffix(4)) }

    private func load() {
        key = Keychain.read("ask.\(brain.rawValue)") ?? ""
        address = brain == .own ? d.string(forKey: "ask.address") ?? "" : ""
        let get = { (k: String) in self.d.data(forKey: "ask.\(k).\(self.brain.rawValue)") }
        model = get("model").flatMap { try? JSONDecoder().decode(AIModel.self, from: $0) }
        models = get("models").flatMap { try? JSONDecoder().decode([AIModel].self, from: $0) } ?? []
        problem = nil
    }
    private func put<T: Encodable>(_ v: T?, _ k: String) { d.set(v.flatMap { try? JSONEncoder().encode($0) }, forKey: "ask.\(k).\(brain.rawValue)") }

    func pick(_ m: AIModel) {
        model = m
        #if DEBUG
        if demo { return }
        #endif
        put(m, "model")
    }

    /// Tries the key by asking for the list of models. Only a key that works is kept.
    func check(key new: String? = nil, address to: String? = nil) async {
        #if DEBUG
        if demo { return }
        #endif
        let k = (new ?? key).trimmingCharacters(in: .whitespacesAndNewlines), b = brain
        checking = true; problem = nil
        defer { checking = false }
        do {
            let a = try b == .own ? Wire.base(to ?? address) : ""
            let list = try await Wire.models(b, key: k, address: a)
            guard b == brain else { return }
            guard !list.isEmpty else { throw AIError("It answered, but offers no model for chatting.") }
            if !Keychain.write("ask.\(b.rawValue)", k) { throw AIError("The key couldn’t be saved in the keychain.") }
            if b == .own { d.set(a, forKey: "ask.address"); address = a }
            key = k; models = list; put(list, "models")
            if model.map({ m in !list.contains { $0.id == m.id } }) ?? true { pick(Wire.preferred(b, list)) }
        } catch { if b == brain { problem = error.localizedDescription } }
    }
    func remove() {
        _ = Keychain.write("ask.\(brain.rawValue)", "")
        if brain == .own { d.removeObject(forKey: "ask.address") }
        put(nil as AIModel?, "model"); put(nil as [AIModel]?, "models"); load()
    }
}

enum Keychain {
    private static func q(_ n: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "noop-plus", kSecAttrAccount as String: n]
    }
    static func read(_ n: String) -> String? {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.string(forKey: "keychain.\(n)")      // unsigned simulator builds have no keychain
        #else
        var x = q(n), out: AnyObject?
        x[kSecReturnData as String] = true
        guard SecItemCopyMatching(x as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
        #endif
    }
    /// An empty value removes it.
    static func write(_ n: String, _ v: String) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.set(v, forKey: "keychain.\(n)"); return true
        #else
        SecItemDelete(q(n) as CFDictionary)
        if v.isEmpty { return true }
        var x = q(n)
        x[kSecValueData as String] = Data(v.utf8)
        x[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(x as CFDictionary, nil) == errSecSuccess
        #endif
    }
}

/// The requests themselves.
enum Wire {
    struct Message { let mine: Bool, text: String }

    private static func host(_ b: Brain, _ address: String) -> String {
        #if DEBUG
        if b != .own, let h = UserDefaults.standard.string(forKey: "ask.testHost") { return h }
        #endif
        switch b {
        case .claude: return "https://api.anthropic.com"
        case .chatgpt: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .own: return address
        }
    }

    /// "192.168.1.5:11434" becomes "http://192.168.1.5:11434". Plain http never leaves the local network.
    static func address(_ s: String, like example: String) throws -> URLComponents {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix("/") { t.removeLast() }
        guard !t.isEmpty else { throw AIError("Enter the address of your server first.") }
        if !t.contains("://") {
            let h = URLComponents(string: "http://" + t)?.host ?? ""
            t = (AIProvider.isPrivateLANOrLoopback(h) ? "http://" : "https://") + t
        }
        guard let c = URLComponents(string: t), let h = c.host, !h.isEmpty, c.scheme == "http" || c.scheme == "https" else {
            throw AIError("That address isn’t valid. It looks like \(example).")
        }
        if c.scheme == "http", !AIProvider.isPrivateLANOrLoopback(h) { throw AIError("Use https for a server outside of your own network.") }
        return c
    }
    static func base(_ s: String) throws -> String {
        var c = try address(s, like: "http://192.168.1.5:11434")
        if c.path.isEmpty { c.path = "/v1" }
        return c.string ?? s
    }

    private static func request(_ b: Brain, _ url: String, key: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let u = URL(string: url) else { throw AIError("That address isn’t valid.") }
        var r = URLRequest(url: u, timeoutInterval: body == nil ? 20 : 180)
        switch b {
        case .claude: r.setValue(key, forHTTPHeaderField: "x-api-key"); r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini: r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        default: if !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        }
        if let body {
            r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    private static func explain(_ b: Brain, _ code: Int, _ data: Data) -> AIError {
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let e = j?["error"] as? [String: Any], m = e?["message"] as? String ?? j?["error"] as? String ?? ""
        if code == 401 || code == 403 || (code == 400 && m.lowercased().contains("api key")) { return AIError("\(b == .own ? "Your server" : b.company) didn’t accept this key.") }
        if code == 429 { return AIError(m.lowercased().contains("quota") ? "Your \(b.company) account has no credit left." : "Too many questions at once. Try again in a minute.") }
        if m.lowercased().contains("credit balance") { return AIError("Your \(b.company) account has no credit left.") }
        if code == 529 || code == 503 { return AIError("\(b.name) is very busy right now. Try again in a moment.") }
        return AIError("\(b == .own ? "Your server" : b.company) answered with an error (\(code))." + (m.isEmpty ? "" : " \(m.prefix(200))"))
    }
    private static func network(_ b: Brain, _ e: Error) -> Error {
        guard let u = e as? URLError else { return e }
        if u.code == .cancelled { return CancellationError() }
        if u.code == .notConnectedToInternet { return AIError("You’re offline.") }
        return AIError(b == .own ? "Your server didn’t answer. Is it running, and on the same network?" : "\(b.company) didn’t answer. Try again.")
    }

    static func models(_ b: Brain, key: String, address: String) async throws -> [AIModel] {
        let h = host(b, address)
        let url = switch b { case .claude: h + "/v1/models?limit=100"; case .gemini: h + "/models?pageSize=200"; default: h + "/models" }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: request(b, url, key: key)) } catch { throw network(b, error) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw explain(b, code, data) }
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AIError("The answer wasn’t a list of models.") }
        let l = (j["data"] ?? j["models"]) as? [[String: Any]] ?? []
        switch b {
        case .claude: return l.compactMap { m in (m["id"] as? String).map { AIModel(id: $0, name: m["display_name"] as? String ?? $0) } }
        case .chatgpt:
            let no = ["audio", "image", "realtime", "transcribe", "tts", "search", "instruct", "embedding", "codex", "moderation"]
            return l.sorted { ($0["created"] as? Int ?? 0) > ($1["created"] as? Int ?? 0) }.compactMap { $0["id"] as? String }
                .filter { i in (i.hasPrefix("gpt-") || i.range(of: "^o[0-9]", options: .regularExpression) != nil) && !no.contains { i.contains($0) }
                    && i.range(of: "-[0-9]{4}(-[0-9]{2}-[0-9]{2})?$", options: .regularExpression) == nil }
                .map { AIModel(id: $0, name: $0.replacingOccurrences(of: "gpt-", with: "GPT-")) }
        case .gemini:
            let no = ["tts", "image", "embedding", "live", "robotics", "computer", "audio"]
            return l.compactMap { m in
                guard let n = (m["name"] as? String)?.replacingOccurrences(of: "models/", with: ""), n.hasPrefix("gemini"), !no.contains(where: { n.contains($0) }),
                      (m["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") else { return nil }
                return AIModel(id: n, name: m["displayName"] as? String ?? n)
            }
        case .own: return l.compactMap { $0["id"] as? String }.filter { !$0.contains("embed") }.map { AIModel(id: $0, name: $0) }
        }
    }
    static func preferred(_ b: Brain, _ l: [AIModel]) -> AIModel {
        let want: (AIModel) -> Bool = switch b {
        case .claude: { $0.id == "claude-opus-5-5" }
        case .chatgpt: { m in !["mini", "nano", "pro", "chat"].contains { m.id.contains($0) } }
        case .gemini: { $0.id == "gemini-flash-latest" }
        case .own: { _ in true }
        }
        return l.first(where: want) ?? (b == .gemini ? l.last { $0.id.contains("flash") && !$0.id.contains("lite") } : nil) ?? l[0]
    }

    /// Streams the answer's text.
    static func ask(_ b: Brain, key: String, address: String, model: String, depth: Depth, system: String, _ msgs: [Message]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { out in
            let t = Task {
                do {
                    do { try await run(b, key, address, model, depth, system, msgs, extras: true, out) }
                    catch Retry.plain { try await run(b, key, address, model, depth, system, msgs, extras: false, out) }
                    out.finish()
                } catch { out.finish(throwing: network(b, error)) }
            }
            out.onTermination = { _ in t.cancel() }
        }
    }
    private enum Retry: Error { case plain }

    /// What Quick and Thorough ask of a model, sent only to models whose provider documents the field. Anything else
    /// gets the plain request. A request these fields make fail is sent once more without them (`Retry`).
    static func reasoning(_ b: Brain, _ model: String, _ depth: Depth) -> [String: Any] {
        let m = model.lowercased(), quick = depth == .quick
        switch b {
        case .claude:
            // Effort and adaptive thinking: Claude 4.6 and later. Haiku 4.5 and older models take neither. Quick leaves
            // thinking as the model has it (off on Opus 4.6 to 4.8, always on in the 5 family) and lowers effort.
            let takes = ["claude-fable-5", "claude-mythos-5", "claude-opus-5", "claude-sonnet-5", "claude-haiku-5-5",
                         "claude-opus-4-6", "claude-opus-4-7", "claude-opus-4-8", "claude-sonnet-4-6"].contains { m.hasPrefix($0) }
            guard takes else { return [:] }
            var x: [String: Any] = ["output_config": ["effort": quick ? "low" : "high"]]
            if !quick { x["thinking"] = ["type": "adaptive"] }
            return x
        case .chatgpt:
            // `reasoning_effort` is for reasoning models only: GPT-5 on, and the o series. Low and high are the values all of them take.
            let reasons = (m.hasPrefix("gpt-5") || m.hasPrefix("gpt-6") || m.range(of: "^o[1-9]", options: .regularExpression) != nil)
                && !m.contains("chat") && !["o1-mini", "o1-preview"].contains { m.hasPrefix($0) }
            return reasons ? ["reasoning_effort": quick ? "low" : "high"] : [:]
        case .gemini:
            // `thinkingLevel` is for Gemini 3 and later; earlier models answer it with an error.
            guard m.range(of: "^gemini-([3-9]|[1-9][0-9])", options: .regularExpression) != nil else { return [:] }
            return ["generationConfig": ["thinkingConfig": ["thinkingLevel": quick ? "LOW" : "HIGH"]]]
        case .own: return [:]
        }
    }

    private static func run(_ b: Brain, _ key: String, _ address: String, _ model: String, _ depth: Depth, _ system: String, _ msgs: [Message], extras: Bool,
                            _ out: AsyncThrowingStream<String, Error>.Continuation) async throws {
        let h = host(b, address), chat = msgs.map { ["role": $0.mine ? "user" : "assistant", "content": $0.text] }
        var r: URLRequest
        // If Claude's safety filter wrongly stops a health question, let another Claude model answer it.
        let spare = b == .claude && extras && ["claude-opus-5-5", "claude-fable-5-2", "claude-sonnet-5-5"].contains(model)
        let deep = extras ? reasoning(b, model, depth) : [:]
        switch b {
        case .claude:
            // Room for the thinking as well as the answer. Sent once more without the extras, the request is the one it always was.
            var body: [String: Any] = ["model": model, "max_tokens": deep.isEmpty ? 16_000 : 32_000, "stream": true, "messages": chat,
                                       "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]] as [String: Any]]]
            if spare { body["fallbacks"] = "default" }
            body.merge(deep) { _, b in b }
            r = try request(b, h + "/v1/messages", key: key, body: body)
            if spare { r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        case .gemini:
            var body: [String: Any] = ["systemInstruction": ["parts": [["text": system]]],
                                       "contents": msgs.map { ["role": $0.mine ? "user" : "model", "parts": [["text": $0.text]]] as [String: Any] }]
            body.merge(deep) { _, b in b }
            r = try request(b, h + "/models/\(model):streamGenerateContent?alt=sse", key: key, body: body)
        default:
            var body: [String: Any] = ["model": model, "stream": true, "messages": [["role": "system", "content": system]] + chat]
            body.merge(deep) { _, b in b }
            r = try request(b, h + "/chat/completions", key: key, body: body)
        }
        let (bytes, resp) = try await URLSession.shared.bytes(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            var data = Data(); for try await x in bytes { data.append(x); if data.count > 20_000 { break } }
            // Rejected as asked, perhaps for a field this model doesn't take: once more without the extras.
            if code == 400 || code == 422, spare || !deep.isEmpty { throw Retry.plain }
            throw explain(b, code, data)
        }
        var got = false, stop = ""
        for try await l in bytes.lines where l.hasPrefix("data:") {
            guard let j = (try? JSONSerialization.jsonObject(with: Data(l.dropFirst(5).utf8))) as? [String: Any] else { continue }
            if let e = j["error"] as? [String: Any] { throw AIError(e["message"] as? String ?? "The answer was cut off.") }
            var s: String?
            switch b {
            case .claude:
                let x = j["delta"] as? [String: Any]
                if j["type"] as? String == "content_block_delta", x?["type"] as? String == "text_delta" { s = x?["text"] as? String }
                stop = x?["stop_reason"] as? String ?? stop
            case .gemini:
                let c = (j["candidates"] as? [[String: Any]])?.first, p = (c?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
                s = p?.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
                stop = c?["finishReason"] as? String ?? stop
            default:
                let c = (j["choices"] as? [[String: Any]])?.first
                s = (c?["delta"] as? [String: Any])?["content"] as? String
                stop = c?["finish_reason"] as? String ?? stop
            }
            if let s, !s.isEmpty { got = true; out.yield(s) }
        }
        try Task.checkCancellation()
        if !got { throw AIError(["refusal", "SAFETY", "content_filter"].contains(stop) ? "\(b.name) didn’t want to answer that one." : "The answer came back empty. Try again.") }
    }
}
