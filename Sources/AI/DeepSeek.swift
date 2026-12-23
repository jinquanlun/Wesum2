import Foundation
import Security
import WeChatData

enum Keychain {
    private static let service = "WQSummary"

    static func set(_ value: String, account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func delete(account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
    }
}

// MARK: - Generic OpenAI-Compatible LLM Profile & Presets

struct LLMProfile: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var baseURL: String
    var model: String
    var temperature: Double
    var maxTokens: Int              // 0 means omit max_tokens
    var supportsJSONMode: Bool      // false for reasoning/custom models rejecting response_format
    var customHeaders: [String: String]

    var keychainAccount: String {
        id == LLMConfigStore.legacyDefaultProfileID ? DeepSeekClient.keyAccount : "llm_api_key_\(id)"
    }

    var isLocalEndpoint: Bool {
        let lower = baseURL.lowercased()
        return lower.contains("localhost")
            || lower.contains("127.0.0.1")
            || lower.contains("://192.168.")
            || lower.contains("://10.")
            || lower.contains(".local")
    }

    init(id: String = UUID().uuidString,
         name: String,
         baseURL: String,
         model: String,
         temperature: Double = 0.3,
         maxTokens: Int = 8192,
         supportsJSONMode: Bool = true,
         customHeaders: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.supportsJSONMode = supportsJSONMode
        self.customHeaders = customHeaders
    }

    enum CodingKeys: String, CodingKey {
        case id, name, baseURL, model, temperature, maxTokens, supportsJSONMode, customHeaders
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义模型"
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.deepseek.com/v1"
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "deepseek-chat"
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.3
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? 8192
        supportsJSONMode = try c.decodeIfPresent(Bool.self, forKey: .supportsJSONMode) ?? true
        customHeaders = try c.decodeIfPresent([String: String].self, forKey: .customHeaders) ?? [:]
    }
}

struct LLMPreset: Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let defaultModel: String
    let supportsJSONMode: Bool
    let note: String

    static let all: [LLMPreset] = [
        LLMPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-chat", supportsJSONMode: true, note: "性价比高，中文总结效果好"),
        LLMPreset(id: "deepseek-r1", name: "DeepSeek R1", baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-reasoner", supportsJSONMode: false, note: "深度推理模型"),
        LLMPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", defaultModel: "gpt-4o-mini", supportsJSONMode: true, note: "GPT-4o / GPT-4.1 系列"),
        LLMPreset(id: "gemini", name: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", defaultModel: "gemini-2.5-flash", supportsJSONMode: true, note: "Google OpenAI 兼容接口"),
        LLMPreset(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", defaultModel: "deepseek/deepseek-chat-v3-0324", supportsJSONMode: true, note: "聚合多厂商模型"),
        LLMPreset(id: "siliconflow", name: "硅基流动", baseURL: "https://api.siliconflow.cn/v1", defaultModel: "deepseek-ai/DeepSeek-V3", supportsJSONMode: true, note: "国内高速直连"),
        LLMPreset(id: "volc", name: "火山方舟", baseURL: "https://ark.cn-beijing.volces.com/api/v3", defaultModel: "doubao-1-5-pro-32k-250115", supportsJSONMode: true, note: "豆包 / 接入点 ID"),
        LLMPreset(id: "dashscope", name: "通义千问", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", defaultModel: "qwen-plus", supportsJSONMode: true, note: "阿里云 DashScope"),
        LLMPreset(id: "ollama", name: "Ollama 本地", baseURL: "http://127.0.0.1:11434/v1", defaultModel: "qwen2.5:14b", supportsJSONMode: true, note: "局域网/本地模型，Key 可留空"),
        LLMPreset(id: "custom", name: "自定义兼容", baseURL: "https://", defaultModel: "", supportsJSONMode: true, note: "任意 OpenAI /v1 协议接口")
    ]
}

// MARK: - Persistent Multi-Profile LLM Store

enum LLMConfigStore {
    static let legacyDefaultProfileID = "default_deepseek"
    private static let profilesKey = "llm_profiles_v1"
    private static let activeIDKey = "llm_active_profile_id_v1"

    static func loadProfiles() -> [LLMProfile] {
        let d = UserDefaults.standard
        if let data = d.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([LLMProfile].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        // Migrate existing single-profile settings seamlessly
        let legacyBase = d.string(forKey: "baseURL") ?? "https://api.deepseek.com/v1"
        let legacyModel = d.string(forKey: "model") ?? "deepseek-chat"
        let migratedName = legacyBase.contains("deepseek") ? "DeepSeek" : "默认模型"
        let initial = LLMProfile(
            id: legacyDefaultProfileID,
            name: migratedName,
            baseURL: legacyBase,
            model: legacyModel,
            temperature: 0.3,
            maxTokens: 8192,
            supportsJSONMode: !legacyModel.lowercased().contains("reasoner")
        )
        saveProfiles([initial])
        setActiveProfileID(initial.id)
        return [initial]
    }

    static func saveProfiles(_ profiles: [LLMProfile]) {
        guard !profiles.isEmpty else { return }
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }

    static var activeProfileID: String {
        let profiles = loadProfiles()
        if let saved = UserDefaults.standard.string(forKey: activeIDKey),
           profiles.contains(where: { $0.id == saved }) {
            return saved
        }
        return profiles[0].id
    }

    static func setActiveProfileID(_ id: String) {
        UserDefaults.standard.set(id, forKey: activeIDKey)
        if let p = loadProfiles().first(where: { $0.id == id }) {
            UserDefaults.standard.set(p.baseURL, forKey: "baseURL")
            UserDefaults.standard.set(p.model, forKey: "model")
        }
    }

    static var activeProfile: LLMProfile {
        let profiles = loadProfiles()
        let aid = activeProfileID
        return profiles.first(where: { $0.id == aid }) ?? profiles[0]
    }

    static func profile(id: String?) -> LLMProfile {
        let profiles = loadProfiles()
        if let id, let found = profiles.first(where: { $0.id == id }) {
            return found
        }
        return activeProfile
    }

    static func apiKey(for profile: LLMProfile) -> String {
        Keychain.get(account: profile.keychainAccount) ?? ""
    }

    static func setAPIKey(_ key: String, for profile: LLMProfile) {
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), account: profile.keychainAccount)
    }

    static func upsert(_ profile: LLMProfile, apiKey: String) {
        var list = loadProfiles()
        if let idx = list.firstIndex(where: { $0.id == profile.id }) {
            list[idx] = profile
        } else {
            list.append(profile)
        }
        saveProfiles(list)
        setAPIKey(apiKey, for: profile)
        if profile.id == activeProfileID {
            setActiveProfileID(profile.id)
        }
    }

    static func delete(id: String) {
        var list = loadProfiles()
        guard list.count > 1 else { return }
        if let victim = list.first(where: { $0.id == id }) {
            Keychain.delete(account: victim.keychainAccount)
        }
        list.removeAll { $0.id == id }
        saveProfiles(list)
        if activeProfileID == id, let first = list.first {
            setActiveProfileID(first.id)
        }
    }
}

// MARK: - Generic OpenAI-Compatible Client

typealias LLMClient = DeepSeekClient

struct DeepSeekClient {
    static let keyAccount = "deepseek_api_key"
    let profileName: String
    let baseURL: String
    let model: String
    let apiKey: String
    let defaultTemperature: Double
    let defaultMaxTokens: Int
    let supportsJSONMode: Bool
    let customHeaders: [String: String]

    init(profileName: String = "DeepSeek",
         baseURL: String,
         model: String,
         apiKey: String,
         defaultTemperature: Double = 0.3,
         defaultMaxTokens: Int = 8192,
         supportsJSONMode: Bool = true,
         customHeaders: [String: String] = [:]) {
        self.profileName = profileName
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.defaultTemperature = defaultTemperature
        self.defaultMaxTokens = defaultMaxTokens
        self.supportsJSONMode = supportsJSONMode
        self.customHeaders = customHeaders
    }

    static func fromProfile(_ profile: LLMProfile, apiKey overrideKey: String? = nil) throws -> DeepSeekClient {
        let key = (overrideKey ?? LLMConfigStore.apiKey(for: profile)).trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty && !profile.isLocalEndpoint {
            throw AppError.noKey
        }
        let cleanedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedModel.isEmpty else {
            throw AppError.api("请先在「设置 → AI 模型」里填写模型名称")
        }
        return DeepSeekClient(
            profileName: profile.name,
            baseURL: profile.baseURL,
            model: cleanedModel,
            apiKey: key,
            defaultTemperature: profile.temperature,
            defaultMaxTokens: profile.maxTokens,
            supportsJSONMode: profile.supportsJSONMode,
            customHeaders: profile.customHeaders
        )
    }

    static func fromSettings(profileID: String? = nil) throws -> DeepSeekClient {
        let profile = LLMConfigStore.profile(id: profileID)
        return try fromProfile(profile)
    }

    private func endpointURL(path: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AppError.api("Base URL 不能为空") }
        let normalized = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        if path == "/chat/completions" && normalized.hasSuffix("/chat/completions") {
            guard let url = URL(string: normalized) else { throw AppError.api("Base URL 无效：\(trimmed)") }
            return url
        }
        let baseRoot: String
        if normalized.hasSuffix("/chat/completions") {
            baseRoot = String(normalized.dropLast("/chat/completions".count))
        } else {
            baseRoot = normalized
        }
        guard let url = URL(string: baseRoot + path) else {
            throw AppError.api("Base URL 无效：\(trimmed)")
        }
        return url
    }

    func fetchModels() async throws -> [String] {
        let url = try endpointURL(path: "/models")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 25
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in customHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw AppError.http(code, String(decoding: data, as: UTF8.self))
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["data"] as? [[String: Any]] else {
            throw AppError.api("该接口未返回标准 /models 列表")
        }
        return list.compactMap { $0["id"] as? String }.sorted()
    }

    func chat(_ messages: [[String: String]],
              temperature: Double? = nil,
              jsonMode: Bool = false,
              maxTokens: Int? = nil) async throws -> String {
        let url = try endpointURL(path: "/chat/completions")
        let effectiveTemp = temperature ?? defaultTemperature
        let effectiveMax: Int? = maxTokens ?? (defaultMaxTokens > 0 ? defaultMaxTokens : nil)
        let effectiveJSON = jsonMode && supportsJSONMode

        do {
            return try await sendRequest(url: url, messages: messages, temperature: effectiveTemp, jsonMode: effectiveJSON, maxTokens: effectiveMax)
        } catch let AppError.http(code, body) where code == 400 {
            let lower = body.lowercased()
            if effectiveJSON && (lower.contains("response_format") || lower.contains("json_object")) {
                return try await sendRequest(url: url, messages: messages, temperature: effectiveTemp, jsonMode: false, maxTokens: effectiveMax)
            }
            if effectiveMax != nil && (lower.contains("max_tokens") || lower.contains("max_completion_tokens")) {
                return try await sendRequest(url: url, messages: messages, temperature: effectiveTemp, jsonMode: effectiveJSON, maxTokens: 4096)
            }
            if lower.contains("temperature") {
                return try await sendRequest(url: url, messages: messages, temperature: nil, jsonMode: effectiveJSON, maxTokens: effectiveMax)
            }
            throw AppError.http(code, body)
        }
    }

    private func sendRequest(url: URL,
                             messages: [[String: String]],
                             temperature: Double?,
                             jsonMode: Bool,
                             maxTokens: Int?) async throws -> String {
        var payload: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": false,
        ]
        if let temperature {
            payload["temperature"] = temperature
        }
        if let maxTokens {
            payload["max_tokens"] = maxTokens
        }
        if jsonMode {
            payload["response_format"] = ["type": "json_object"]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in customHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let backoff: [UInt64] = [1, 3]
        var attempt = 0
        while true {
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 {
                    return try Self.parse(data)
                }
                if (code == 429 || code >= 500), attempt < backoff.count {
                    try await Task.sleep(nanoseconds: backoff[attempt] * 1_000_000_000)
                    attempt += 1
                    continue
                }
                throw AppError.http(code, String(decoding: data, as: UTF8.self))
            } catch let e as AppError {
                throw e
            } catch {
                if attempt < 1 { attempt += 1; continue }
                throw AppError.api(error.localizedDescription)
            }
        }
    }

    /// Fault-tolerant JSON object call: parses flexible dictionaries and auto-repairs truncated JSON tails.
    func chatJSONObject(_ messages: [[String: String]], temperature: Double? = nil) async throws -> [String: Any] {
        let raw = try await chat(messages, temperature: temperature, jsonMode: true, maxTokens: nil)
        if let dict = FlexibleJSON.parseObject(raw) {
            return dict
        }
        throw AppError.api("JSON 解析失败 — 原始返回：\(raw.prefix(220))")
    }

    private static func parse(_ data: Data) throws -> String {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw AppError.api("返回格式不认识：\(String(decoding: data, as: UTF8.self).prefix(200))")
        }
        if let content = message["content"] as? String, !content.isEmpty {
            return content
        }
        if let parts = message["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }.joined()
            if !joined.isEmpty { return joined }
        }
        throw AppError.api("模型返回空内容：\(String(decoding: data, as: UTF8.self).prefix(200))")
    }
}

// MARK: - Fault-Tolerant & Truncation-Repairing JSON Parser

enum FlexibleJSON {
    static func parseObject(_ raw: String) -> [String: Any]? {
        let cleaned = extractCandidate(from: raw)
        if let data = cleaned.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
            return obj
        }
        if let repaired = repairTruncatedJSON(cleaned),
           let data = repaired.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
            return obj
        }
        return nil
    }

    static func string(_ any: Any?) -> String? {
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let n = any as? NSNumber {
            return n.stringValue
        }
        if let dict = any as? [String: Any] {
            let parts = ["sender", "user", "title", "text", "content"].compactMap { dict[$0] as? String }
            if !parts.isEmpty { return parts.joined(separator: ": ") }
        }
        return nil
    }

    static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d.rounded()) }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String {
            let digits = s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(digits) { return i }
            if let d = Double(digits) { return Int(d.rounded()) }
        }
        return nil
    }

    static func stringArray(_ any: Any?) -> [String] {
        if let arr = any as? [Any] {
            return arr.compactMap { string($0) }.filter { $0 != "无" && $0 != "None" && $0 != "none" }
        }
        if let s = string(any), s != "无", s != "暂无", s != "None" {
            return s.components(separatedBy: CharacterSet(charactersIn: "、,，;；\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    static func dictArray(_ any: Any?) -> [[String: Any]] {
        if let arr = any as? [[String: Any]] { return arr }
        if let arr = any as? [Any] { return arr.compactMap { $0 as? [String: Any] } }
        if let single = any as? [String: Any] { return [single] }
        return []
    }

    private static func extractCandidate(from s: String) -> String {
        var text = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip <think>...</think> blocks emitted by reasoning models
        if let tStart = text.range(of: "<think>"), let tEnd = text.range(of: "</think>") {
            text.removeSubrange(tStart.lowerBound..<tEnd.upperBound)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("```") {
            if let nl = text.firstIndex(of: "\n") { text = String(text[text.index(after: nl)...]) }
            if text.hasSuffix("```") { text = String(text.dropLast(3)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = text.firstIndex(of: "{") {
            if let end = text.lastIndex(of: "}"), start <= end {
                return String(text[start...end])
            }
            return String(text[start...])
        }
        return text
    }

    /// Balances open quotes, trailing commas/colons, and open `[` / `{` brackets so truncated JSON still decodes.
    static func repairTruncatedJSON(_ input: String) -> String? {
        guard let firstBrace = input.firstIndex(of: "{") else { return nil }
        var s = String(input[firstBrace...])

        for trimPass in 0..<6 {
            if trimPass > 0 {
                if let lastSafe = s.lastIndex(where: { $0 == "," || $0 == "}" || $0 == "]" }) {
                    if s[lastSafe] == "," {
                        s = String(s[..<lastSafe])
                    } else {
                        s = String(s[...lastSafe])
                    }
                } else {
                    break
                }
            }

            let candidate = closeContainers(in: s)
            if let d = candidate.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: d)) is [String: Any] {
                return candidate
            }
        }
        return nil
    }

    private static func closeContainers(in s: String) -> String {
        var out = s
        var stack: [Character] = []
        var inString = false
        var escaped = false

        for ch in out {
            if escaped { escaped = false; continue }
            if ch == "\\" && inString { escaped = true; continue }
            if ch == "\"" { inString.toggle(); continue }
            if !inString {
                if ch == "{" { stack.append("}") }
                else if ch == "[" { stack.append("]") }
                else if (ch == "}" || ch == "]"), stack.last == ch { stack.removeLast() }
            }
        }

        if escaped { out.removeLast() }
        if inString { out.append("\"") }
        while let last = out.last, last == "," || last == " " || last == "\n" || last == "\r" || last == "\t" {
            out.removeLast()
        }
        if out.last == ":" {
            out.append("null")
        }
        while let closing = stack.popLast() {
            out.append(closing)
        }
        return out
    }
}
