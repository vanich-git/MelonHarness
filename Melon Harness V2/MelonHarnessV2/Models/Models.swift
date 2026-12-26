import Foundation

// MARK: - Configuration

struct AppConfig: Codable, Equatable {
    var apiKey: String = ""
    var baseURL: String = "https://api.melon.su/v1"
    var selectedModel: String = "deepseek-v4.1-flash-1214"
    var userName: String = ""
    var models: [ModelInfo] = ModelInfo.fallback
    var lastModelsSync: Date?
    var toolsEnabled: Bool = true
    var maxToolSteps: Int = 18
    var onboarded: Bool = false
    var reasoningEffort: ReasoningEffort = .max
    var planMode: Bool = false
    var accessMode: AccessMode = .workspaceWrite
    /// Run command for chats in the default workspace (no project).
    var defaultRunCommand: String = ""
    /// Disabled plugin ids. New plugins in a newer core are enabled by default,
    /// while explicit user choices survive restarts.
    var disabledPlugins: [String] = []
    /// Banner notifications when an agent finishes or fails in the background.
    var notificationsEnabled: Bool = true
    /// UI language; the English shell is provided by en.lproj/Localizable.strings
    /// and applies after the app restarts.
    var language: AppLanguage = .ru
    /// Model for subagents; empty means the chat's selected model.
    var subagentModel: String = ""
    /// Attach images to the request for vision models (and OCR for the rest).
    var sendImagesToModel: Bool = true
    /// Saved API provider presets (Base URL, key and configured models).
    var providers: [ProviderProfile] = []
    /// Backend of the Melon account (login, bonus, key) independent from the
    /// active chat gateway in `baseURL`.
    var melonBaseURL: String = "https://api.melon.su/v1"
    /// Last Melon gateway key, kept when the user switches to a custom provider
    /// so the built-in Melon API row can restore it.
    var melonAPIKey: String = ""
    /// Selected provider for the default model; nil means built-in Melon API.
    var selectedProviderID: UUID?
    /// Selected provider for the subagent model; nil means built-in Melon API.
    var subagentProviderID: UUID?
    /// Proxy for the embedded browser: `host:port` (HTTP CONNECT) or
    /// `socks5://host:port`; empty means the system proxy.
    var browserProxy: String = ""
    /// Use the selected model for context compaction (off: extractive summary).
    var llmCompact: Bool = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case apiKey, baseURL, selectedModel, userName, models, lastModelsSync, toolsEnabled, maxToolSteps, onboarded, disabledPlugins, enabledPlugins, reasoningEffort, planMode, accessMode, defaultRunCommand, notificationsEnabled, language, subagentModel, sendImagesToModel, providers, melonBaseURL, melonAPIKey, selectedProviderID, subagentProviderID, browserProxy, llmCompact
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(apiKey, forKey: .apiKey)
        try c.encode(baseURL, forKey: .baseURL)
        try c.encode(selectedModel, forKey: .selectedModel)
        try c.encode(userName, forKey: .userName)
        try c.encode(models, forKey: .models)
        try c.encodeIfPresent(lastModelsSync, forKey: .lastModelsSync)
        try c.encode(toolsEnabled, forKey: .toolsEnabled)
        try c.encode(maxToolSteps, forKey: .maxToolSteps)
        try c.encode(onboarded, forKey: .onboarded)
        try c.encode(disabledPlugins, forKey: .disabledPlugins)
        try c.encode(reasoningEffort, forKey: .reasoningEffort)
        try c.encode(planMode, forKey: .planMode)
        try c.encode(accessMode, forKey: .accessMode)
        try c.encode(defaultRunCommand, forKey: .defaultRunCommand)
        try c.encode(notificationsEnabled, forKey: .notificationsEnabled)
        try c.encode(language, forKey: .language)
        try c.encode(subagentModel, forKey: .subagentModel)
        try c.encode(sendImagesToModel, forKey: .sendImagesToModel)
        try c.encode(providers, forKey: .providers)
        try c.encode(melonBaseURL, forKey: .melonBaseURL)
        try c.encode(melonAPIKey, forKey: .melonAPIKey)
        try c.encodeIfPresent(selectedProviderID, forKey: .selectedProviderID)
        try c.encodeIfPresent(subagentProviderID, forKey: .subagentProviderID)
        try c.encode(browserProxy, forKey: .browserProxy)
        try c.encode(llmCompact, forKey: .llmCompact)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.melon.su/v1"
        selectedModel = try c.decodeIfPresent(String.self, forKey: .selectedModel) ?? "deepseek-v4.1-flash-1214"
        userName = try c.decodeIfPresent(String.self, forKey: .userName) ?? ""
        models = try c.decodeIfPresent([ModelInfo].self, forKey: .models) ?? ModelInfo.fallback
        lastModelsSync = try c.decodeIfPresent(Date.self, forKey: .lastModelsSync)
        toolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .toolsEnabled) ?? true
        maxToolSteps = try c.decodeIfPresent(Int.self, forKey: .maxToolSteps) ?? 18
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
        reasoningEffort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .reasoningEffort) ?? .max
        planMode = try c.decodeIfPresent(Bool.self, forKey: .planMode) ?? false
        accessMode = try c.decodeIfPresent(AccessMode.self, forKey: .accessMode) ?? .workspaceWrite
        defaultRunCommand = try c.decodeIfPresent(String.self, forKey: .defaultRunCommand) ?? ""
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .ru
        subagentModel = try c.decodeIfPresent(String.self, forKey: .subagentModel) ?? ""
        sendImagesToModel = try c.decodeIfPresent(Bool.self, forKey: .sendImagesToModel) ?? true
        providers = try c.decodeIfPresent([ProviderProfile].self, forKey: .providers) ?? []
        melonBaseURL = try c.decodeIfPresent(String.self, forKey: .melonBaseURL) ?? "https://api.melon.su/v1"
        melonAPIKey = try c.decodeIfPresent(String.self, forKey: .melonAPIKey) ?? ""
        selectedProviderID = try c.decodeIfPresent(UUID.self, forKey: .selectedProviderID)
        subagentProviderID = try c.decodeIfPresent(UUID.self, forKey: .subagentProviderID)
        browserProxy = try c.decodeIfPresent(String.self, forKey: .browserProxy) ?? ""
        llmCompact = try c.decodeIfPresent(Bool.self, forKey: .llmCompact) ?? false
        if let disabled = try c.decodeIfPresent([String].self, forKey: .disabledPlugins) {
            disabledPlugins = disabled
        } else if let legacyEnabled = try c.decodeIfPresent([String].self, forKey: .enabledPlugins) {
            let enabledSet = Set(legacyEnabled)
            disabledPlugins = PluginID.allCases
                .filter { !$0.isRequired && !enabledSet.contains($0.rawValue) }
                .map(\.rawValue)
        } else {
            disabledPlugins = []
        }
    }
}

/// Saved API provider: Base URL, key and configured models. Providers are
/// always available in the model picker; selecting their model routes the
/// request to that gateway without switching Melon API off.
struct ProviderProfile: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var baseURL: String
    var apiKey: String
    /// Models fetched from `/models` and configured in the Providers editor.
    var models: [ProviderModelConfig] = []
    var modelsLoadedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        apiKey: String,
        models: [ProviderModelConfig] = [],
        modelsLoadedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.models = models
        self.modelsLoadedAt = modelsLoadedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, baseURL, apiKey, models, modelsLoadedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        models = try c.decodeIfPresent([ProviderModelConfig].self, forKey: .models) ?? []
        modelsLoadedAt = try c.decodeIfPresent(Date.self, forKey: .modelsLoadedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(baseURL, forKey: .baseURL)
        try c.encode(apiKey, forKey: .apiKey)
        try c.encode(models, forKey: .models)
        try c.encodeIfPresent(modelsLoadedAt, forKey: .modelsLoadedAt)
    }

    var enabledModels: [ProviderModelConfig] {
        models.filter(\.enabled)
    }
}

/// One model of a custom provider with per-model limits and reasoning level.
struct ProviderModelConfig: Codable, Hashable, Identifiable {
    var id: String
    var displayName: String?
    var contextWindow: Int?
    var maxOutputTokens: Int?
    var reasoningEffort: ReasoningEffort = .max
    var enabled: Bool = true

    init(
        id: String,
        displayName: String? = nil,
        contextWindow: Int? = nil,
        maxOutputTokens: Int? = nil,
        reasoningEffort: ReasoningEffort = .max,
        enabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.contextWindow = contextWindow
        self.maxOutputTokens = maxOutputTokens
        self.reasoningEffort = reasoningEffort
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, contextWindow, maxOutputTokens, reasoningEffort, enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        contextWindow = try c.decodeIfPresent(Int.self, forKey: .contextWindow)
        maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        reasoningEffort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .reasoningEffort) ?? .max
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encodeIfPresent(contextWindow, forKey: .contextWindow)
        try c.encodeIfPresent(maxOutputTokens, forKey: .maxOutputTokens)
        try c.encode(reasoningEffort, forKey: .reasoningEffort)
        try c.encode(enabled, forKey: .enabled)
    }

    var title: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return ModelInfo.prettyName(id)
    }

    var isChatLikely: Bool {
        ModelInfo(id: id, displayName: displayName).isChatLikely
    }

    func asModelInfo(providerID: UUID, providerName: String) -> ModelInfo {
        ModelInfo(
            id: id,
            ownedBy: providerName,
            displayName: displayName,
            contextWindow: contextWindow,
            isFallback: false,
            providerID: providerID,
            maxOutputTokens: maxOutputTokens,
            reasoningEffort: reasoningEffort
        )
    }
}

/// Provider-qualified model reference: the same model id may exist in Melon
/// API and in a custom gateway at the same time.
struct ModelSelection: Hashable {
    var providerID: UUID?
    var modelID: String
}

enum ReasoningEffort: String, Codable, CaseIterable, Identifiable, Hashable {
    case low
    case high
    case max

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: return "Low"
        case .high: return "High"
        case .max: return "Max"
        }
    }
}

/// Access rights of the agent, like DeepSeek Harness: read only, write inside
/// the workspace, or full access.
enum AccessMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case readOnly
    case workspaceWrite
    case fullAccess

    var id: String { rawValue }

    var title: String {
        switch self {
        case .readOnly: return "Только чтение"
        case .workspaceWrite: return "Запись в рабочей области"
        case .fullAccess: return "Полный доступ"
        }
    }

    var icon: String {
        switch self {
        case .readOnly: return "eye"
        case .workspaceWrite: return "square.and.pencil"
        case .fullAccess: return "lock.open"
        }
    }

    var detail: String {
        switch self {
        case .readOnly:
            return "Читает файлы в рабочей папке, ищет по коду, смотрит веб и браузер (снимки сохраняются в данные приложения), запускает MCP/LSP-серверы и субагента (только на чтение). Не меняет файлы, не запускает команды, не отправляет IM-сообщения, не кликает по страницам, не переключает плагины и не меняет общие задачи."
        case .workspaceWrite:
            return "Меняет файлы в рабочей папке (файловые инструменты не выходят за её пределы) и запускает команды в ней. Bash выполняется от вашего пользователя без песочницы."
        case .fullAccess:
            return "Любые файлы (файловые инструменты могут выходить за пределы рабочей папки), команды и инструменты без ограничений путей. Bash по-прежнему выполняется от вашего пользователя без песочницы."
        }
    }

    /// Shown in the composer popover: the mode lives in AppConfig and applies
    /// to every chat and subagent, not just the open chat.
    static let scopeNote = "Действует для всех чатов и субагентов: какие инструменты видит модель и насколько далеко она может выйти за рабочую папку."
}

// MARK: - Models

struct ModelInfo: Codable, Hashable, Identifiable {
    var id: String
    var ownedBy: String?
    var displayName: String?
    var contextWindow: Int?
    var inputPrice: Double?
    var outputPrice: Double?
    var isFallback: Bool = false
    /// Set for models of a custom provider; nil means built-in Melon API.
    var providerID: UUID?
    var maxOutputTokens: Int?
    var reasoningEffort: ReasoningEffort?

    var title: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return ModelInfo.prettyName(id)
    }

    var provider: String {
        ModelInfo.providerName(id: id, ownedBy: ownedBy)
    }

    var isChatLikely: Bool {
        let lower = id.lowercased()
        let excluded = ["embed", "image", "video", "whisper", "tts", "speech", "moderation", "rerank"]
        return !excluded.contains { lower.contains($0) }
    }

    /// Rough check for image-input models: the gateway catalog does not
    /// report modalities, so ids and names are matched.
    var supportsVision: Bool {
        let haystack = (id + " " + (displayName ?? "")).lowercased()
        let hints = ["vision", "-vl", "vl-", "4o", "gpt-5", "gpt-6", "claude", "gemini", "grok", "pixtral", "llava", "omni", "multimodal"]
        return hints.contains { haystack.contains($0) }
    }

    /// Promo/uncensored models are grouped under "Thirsty Models" in the
    /// model picker, while normal chat models stay in "Free Models".
    var isThirsty: Bool {
        let haystack = (id + " " + (displayName ?? "")).lowercased()
        return haystack.contains("promo") || haystack.contains("uncensored")
    }

    static func fallbackInfo(id: String, ownedBy: String? = nil) -> ModelInfo {
        ModelInfo(
            id: id,
            ownedBy: ownedBy ?? inferredOwner(for: id),
            displayName: curatedNames[id],
            isFallback: true
        )
    }

    static let fallback: [ModelInfo] = [
        fallbackInfo(id: "deepseek-v4.1-flash-1214"),
        fallbackInfo(id: "deepseek-v4.1-flash-1017-fast"),
        fallbackInfo(id: "deepseek-v4.1-flash-1017-uncensored"),
        fallbackInfo(id: "deepseek-4.1-flash-1017"),
        fallbackInfo(id: "deepseek-v4-flash"),
        fallbackInfo(id: "deepseek-v4-pro"),
        fallbackInfo(id: "claude-sonnet-5.5"),
        fallbackInfo(id: "claude-sonnet-5"),
        fallbackInfo(id: "claude-opus-5.5"),
        fallbackInfo(id: "claude-opus-5"),
        fallbackInfo(id: "claude-opus-4.8"),
        fallbackInfo(id: "claude-fable-5.2"),
        fallbackInfo(id: "claude-haiku-5.5"),
        fallbackInfo(id: "gemini-4-neon"),
        fallbackInfo(id: "gemini-4-carbon"),
        fallbackInfo(id: "gemini-4-argon"),
        fallbackInfo(id: "gemini-4-hydrogen"),
        fallbackInfo(id: "glm-5.4"),
        fallbackInfo(id: "glm-5.3"),
        fallbackInfo(id: "glm-5.3-flash"),
        fallbackInfo(id: "glm-5.2"),
        fallbackInfo(id: "gpt-6-luna"),
        fallbackInfo(id: "codex-auto-review"),
        fallbackInfo(id: "gpt-2.5-image-flare")
    ]

    static let curatedNames: [String: String] = [
        "claude-fable-5": "Claude Fable 5",
        "claude-fable-5.1": "Claude Fable 5.1",
        "claude-fable-5.2": "Claude Fable 5.2",
        "claude-haiku-4.5": "Claude Haiku 4.5",
        "claude-haiku-4.5-20251001": "Claude Haiku 4.5 (20251001)",
        "claude-haiku-5.5": "Claude Haiku 5.5",
        "claude-opus-4.5": "Claude Opus 4.5",
        "claude-opus-4.5-20251101": "Claude Opus 4.5 (20251101)",
        "claude-opus-4.6": "Claude Opus 4.6",
        "claude-opus-4.8": "Claude Opus 4.8",
        "claude-opus-5": "Claude Opus 5",
        "claude-opus-5.5": "Claude Opus 5.5",
        "claude-sonnet-4.5": "Claude Sonnet 4.5",
        "claude-sonnet-4.6": "Claude Sonnet 4.6",
        "claude-sonnet-5": "Claude Sonnet 5",
        "claude-sonnet-5.5": "Claude Sonnet 5.5",
        "codex-auto-review": "Codex Auto Review",
        "deepseek-4.1-flash-1017": "DeepSeek v4.1 Flash 1017",
        "deepseek-v4.1-flash-1214": "DeepSeek v4.1 Flash 1214",
        "deepseek-v4.1-flash-1017-fast": "DeepSeek v4.1 Flash 1017 Fast",
        "deepseek-v4.1-flash-1017-uncensored": "DeepSeek v4.1 Flash 1017 Uncensored",
        "deepseek-v4-flash": "DeepSeek v4 Flash",
        "deepseek-v4-pro": "DeepSeek v4 Pro",
        "gemini-4-argon": "Gemini 4 Argon",
        "gemini-4-carbon": "Gemini 4 Carbon",
        "gemini-4-hydrogen": "Gemini 4 Hydrogen",
        "gemini-4-neon": "Gemini 4 Neon",
        "glm-5.2": "GLM 5.2",
        "glm-5.3": "GLM 5.3",
        "glm-5.3-flash": "GLM 5.3 Flash",
        "glm-5.4": "GLM 5.4",
        "gpt-2.5-image-flare": "GPT 2.5 Image Flare",
        "gpt-6-luna": "GPT-6 Luna"
    ]

    static func inferredOwner(for id: String) -> String? {
        let lower = id.lowercased()
        if lower.hasPrefix("claude") { return "anthropic" }
        if lower.hasPrefix("gpt") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") || lower.hasPrefix("codex") { return "openai" }
        if lower.hasPrefix("deepseek") { return "deepseek" }
        if lower.hasPrefix("gemini") { return "google" }
        if lower.hasPrefix("glm") { return "zai" }
        if lower.hasPrefix("kimi") || lower.hasPrefix("moonshot") { return "moonshot" }
        if lower.hasPrefix("qwen") { return "qwen" }
        if lower.hasPrefix("mistral") || lower.hasPrefix("mixtral") || lower.hasPrefix("devstral") { return "mistral" }
        if lower.hasPrefix("grok") { return "xai" }
        if lower.hasPrefix("minimax") { return "minimax" }
        return nil
    }

    static func providerName(id: String, ownedBy: String?) -> String {
        let owned = (ownedBy ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let genericOwners: Set<String> = ["", "custom", "other", "unknown", "melon", "default", "user"]
        var raw = owned.lowercased()
        if genericOwners.contains(raw), let inferred = inferredOwner(for: id) {
            raw = inferred.lowercased()
        }
        if raw.contains("anthropic") || raw == "claude" { return "Anthropic" }
        if raw.contains("openai") { return "OpenAI" }
        if raw.contains("google") || raw.contains("gemini") { return "Google" }
        if raw.contains("deepseek") { return "DeepSeek" }
        if raw.contains("zai") || raw.contains("zhipu") || raw.contains("z.ai") { return "Z.ai" }
        if raw.contains("moonshot") || raw.contains("kimi") { return "Moonshot" }
        if raw.contains("qwen") || raw.contains("alibaba") { return "Qwen" }
        if raw.contains("mistral") { return "Mistral" }
        if raw.contains("minimax") { return "Minimax" }
        if raw.contains("xai") || raw.contains("x-ai") { return "xAI" }
        if raw.contains("meta") || raw.contains("llama") { return "Meta" }
        if !raw.isEmpty { return ownedBy ?? "Other" }
        return "Melon"
    }

    static func prettyName(_ id: String) -> String {
        if let curated = curatedNames[id] { return curated }
        let lower = id.lowercased()
        if let range = id.range(of: "claude-") {
            let rest = String(id[range.upperBound...])
            return "Claude " + rest.split(separator: "-").map { part -> String in
                let s = String(part)
                if s == "opus" || s == "sonnet" || s == "haiku" || s == "fable" {
                    return s.prefix(1).uppercased() + s.dropFirst()
                }
                return s
            }.joined(separator: " ")
        }
        if lower.hasPrefix("gpt-") {
            return "GPT-" + id.dropFirst(4)
        }
        return id.split(separator: "-").enumerated().map { index, part in
            let s = String(part)
            if s.count <= 3 && s.allSatisfy({ $0.isNumber || $0 == "." }) { return s }
            if s.lowercased() == "gpt" || s.lowercased() == "glm" { return s.uppercased() }
            return index == 0 ? s.prefix(1).uppercased() + s.dropFirst() : s
        }.joined(separator: " ")
    }
}

// MARK: - Workspace

struct Project: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var path: String
    var runCommand: String = ""
    var createdAt: Date = Date()
    var lastOpenedAt: Date = Date()
    /// Extra folders that belong to this workspace (read as workspace dependencies).
    var dependencies: [String]?

    var url: URL { URL(fileURLWithPath: path) }

    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    var initials: String {
        let letters = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).prefix(2).compactMap { $0.first }
        let result = String(letters).uppercased()
        return result.isEmpty ? "M" : result
    }
}

enum MessageRole: String, Codable {
    case user
    case assistant
    case tool
    case system
}

struct ToolCallRecord: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var arguments: String
    var result: String?
    var isError: Bool = false
    var durationMs: Int?
    /// Full output saved outside harness.json when the tool result was long.
    var outputPath: String? = nil
}

struct TokenUsage: Codable, Hashable {
    var promptTokens: Int = 0
    var completionTokens: Int = 0
    var totalTokens: Int = 0

    var total: Int { totalTokens > 0 ? totalTokens : promptTokens + completionTokens }

    static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            promptTokens: lhs.promptTokens + rhs.promptTokens,
            completionTokens: lhs.completionTokens + rhs.completionTokens,
            totalTokens: lhs.totalTokens + rhs.totalTokens
        )
    }
}

/// A message waiting for the current agent run to finish. The queue is a list:
/// new messages append to it and are sent one after another.
struct QueuedPrompt: Identifiable, Equatable {
    var id: UUID = UUID()
    var threadID: UUID?
    var text: String
    var attachments: [ChatAttachment]?
}

struct ChatAttachment: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var path: String
    var size: Int = 0
    /// "text" for text files included in the prompt, "image" for pictures,
    /// "file" for everything else (only metadata is sent).
    var kind: String = "file"
}

/// One model round inside an agent run: its own reasoning, narration and
/// the number of tool calls it produced. The run stays one ChatMessage in the
/// transcript/API, while the UI shows intermediate answers separately from
/// the final answer and reconstructs the full thought process.
struct AssistantRound: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var text: String = ""
    var reasoning: String = ""
    var toolCallCount: Int = 0
}

struct ChatMessage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var role: MessageRole
    var text: String = ""
    var attachments: [ChatAttachment]?
    var reasoning: String?
    var createdAt: Date = Date()
    var toolCalls: [ToolCallRecord] = []
    var rounds: [AssistantRound]?
    var toolCallID: String?
    var name: String?
    var usage: TokenUsage?
    var isError: Bool = false
    /// Error text shown at the end of the message while its reasoning and
    /// partial answer remain visible (stopped run or failed request).
    var errorNotice: String?
    /// When the model finished this round (stream + tool calls).
    var finishedAt: Date?
}

struct ChatThread: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var projectID: UUID?
    var modelID: String?
    var modelProviderID: UUID? = nil
    var messages: [ChatMessage] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var diffAdded: Int?
    var diffRemoved: Int?
    var totalUsage: TokenUsage?
    var todos: [TodoItem]?
    var presentedFiles: [String]?
    /// Archived chats are hidden from the active lists and shown under «АРХИВ».
    var isArchived: Bool?
    /// Unsent composer text of this chat, kept when switching chats.
    var draft: String?
    /// Unsent composer attachments of this chat, kept when switching chats.
    var draftAttachments: [ChatAttachment]?
    /// Number of leading messages compacted out of the model context: the
    /// chat keeps them visible, but the request starts at this message.
    var compactedCount: Int?
    /// Extractive summary of the compacted history: the model keeps the gist
    /// of dropped turns without resending them.
    var summary: String?
    /// Plan Mode: the plan is approved and mutating tools are allowed again.
    var planApproved: Bool?
    /// Muted chats do not post banners when the agent finishes.
    var muted: Bool?
    /// Goal of the chat («/goal …»), shown above the composer.
    var goal: String?
    var goalDone: Bool?
    /// When the user last looked at this chat: answers finished later count
    /// as unread in the rail chat badge.
    var lastReadAt: Date?
    /// Explicit unread flag toggled from the chat menu (independent of replies).
    var markedUnread: Bool?
    /// Git worktree this chat is currently working in (enter_worktree).
    var worktreePath: String?
    /// Side conversation parent chat (`/side`).
    var sideParentID: UUID?
    /// Chat mode disables tool use for this thread (plain chat).
    var chatMode: Bool?

    var archived: Bool { isArchived ?? false }
    var hasMessages: Bool { !messages.isEmpty }
    var visibleMessages: [ChatMessage] { messages.filter { $0.role != .system && $0.role != .tool } }

    /// When an assistant answer arrived: the round finish time, or the
    /// creation time of an error notice that never finished a round.
    static func arrivalDate(of message: ChatMessage) -> Date? {
        if let finished = message.finishedAt { return finished }
        return message.isError ? message.createdAt : nil
    }

    /// Assistant answers the user has not seen yet: arrived after the chat
    /// was last read. A streaming reply is not counted until it finishes.
    var unreadCount: Int {
        let computed: Int
        if let readAt = lastReadAt {
            computed = messages.filter { message in
                guard message.role == .assistant, let arrival = ChatThread.arrivalDate(of: message) else { return false }
                return arrival > readAt
            }.count
        } else {
            computed = 0
        }
        if markedUnread == true { return max(1, computed) }
        return computed
    }
}

struct StoredState: Codable {
    var projects: [Project] = []
    var threads: [ChatThread] = []
    var selectedProjectID: UUID?
    var selectedThreadID: UUID?
    /// Persisted window layout state (optional for older stores).
    var sidebarWidth: Double?
    var rightBarWidth: Double?
    var historyVisible: Bool?
    /// Subagent chats restored after a restart.
    var subagentRuns: [SubagentRun]?
    /// Terminal tabs restored after a restart (shells start on demand).
    var terminalSessions: [TerminalSessionInfo]?

    enum CodingKeys: String, CodingKey {
        case projects, threads, selectedProjectID, selectedThreadID,
             sidebarWidth, rightBarWidth, historyVisible, subagentRuns, terminalSessions
    }

    init() {}

    init(
        projects: [Project] = [],
        threads: [ChatThread] = [],
        selectedProjectID: UUID? = nil,
        selectedThreadID: UUID? = nil,
        sidebarWidth: Double? = nil,
        rightBarWidth: Double? = nil,
        historyVisible: Bool? = nil,
        subagentRuns: [SubagentRun]? = nil,
        terminalSessions: [TerminalSessionInfo]? = nil
    ) {
        self.projects = projects
        self.threads = threads
        self.selectedProjectID = selectedProjectID
        self.selectedThreadID = selectedThreadID
        self.sidebarWidth = sidebarWidth
        self.rightBarWidth = rightBarWidth
        self.historyVisible = historyVisible
        self.subagentRuns = subagentRuns
        self.terminalSessions = terminalSessions
    }

    /// Older builds may not have every key; missing fields fall back to their
    /// defaults instead of failing the whole harness.json decode.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
        threads = try c.decodeIfPresent([ChatThread].self, forKey: .threads) ?? []
        selectedProjectID = try c.decodeIfPresent(UUID.self, forKey: .selectedProjectID)
        selectedThreadID = try c.decodeIfPresent(UUID.self, forKey: .selectedThreadID)
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth)
        rightBarWidth = try c.decodeIfPresent(Double.self, forKey: .rightBarWidth)
        historyVisible = try c.decodeIfPresent(Bool.self, forKey: .historyVisible)
        subagentRuns = try c.decodeIfPresent([SubagentRun].self, forKey: .subagentRuns)
        terminalSessions = try c.decodeIfPresent([TerminalSessionInfo].self, forKey: .terminalSessions)
    }
}

/// Metadata of a terminal tab: the shell itself starts when the tab opens.
struct TerminalSessionInfo: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var title: String
    var directory: String
    var createdAt: Date = Date()
}

struct PersistedData: Codable {
    var config: AppConfig = AppConfig()
    var state: StoredState = StoredState()
    var version: Int = 1

    enum CodingKeys: String, CodingKey { case config, state, version }

    init() {}

    init(config: AppConfig, state: StoredState, version: Int = 1) {
        self.config = config
        self.state = state
        self.version = version
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        config = try c.decodeIfPresent(AppConfig.self, forKey: .config) ?? AppConfig()
        state = try c.decodeIfPresent(StoredState.self, forKey: .state) ?? StoredState()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
    }
}

// MARK: - UI state enums

enum SidebarTab: String, CaseIterable {
    case threads
    case integrations
}

enum MainScreen: Equatable {
    case workspace
    case integration
}

enum CenterMode: String, CaseIterable {
    case chat
    case files
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case browser
    case changes
    case terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .browser: return "Браузер"
        case .changes: return "Изменения"
        case .terminal: return "Терминал"
        }
    }

    var icon: String {
        switch self {
        case .browser: return "globe"
        case .changes: return "plus.forwardslash.minus"
        case .terminal: return "terminal"
        }
    }
}

// MARK: - Plugins & core

/// V2 treats every capability as a plugin: panels and agent tools follow these
/// switches. Melon API is the required core plugin. Titles, captions and tool
/// lists come from the installed core manifest, so applying a core update
/// refreshes the UI and the agent tool surface together.
enum PluginID: String, CaseIterable, Codable, Identifiable {
    case workspace
    case terminal
    case web
    case browser
    case changes
    case melonAPI
    case todo
    case interaction
    case skills
    case subagents
    case deliverables
    case pluginManager
    case im
    case mcp
    case ptc
    case lsp
    case computerUse

    var id: String { rawValue }

    var title: String {
        CoreRegistry.plugin(rawValue)?.title ?? builtinTitle
    }

    var icon: String {
        CoreRegistry.plugin(rawValue)?.icon ?? builtinIcon
    }

    var caption: String {
        CoreRegistry.plugin(rawValue)?.caption ?? builtinCaption
    }

    var tools: [String] {
        CoreRegistry.plugin(rawValue)?.tools ?? builtinTools
    }

    var isRequired: Bool { self == .melonAPI || self == .pluginManager }

    var isPanel: Bool {
        [.workspace, .browser, .changes, .terminal].contains(self)
    }

    private var builtinTitle: String {
        switch self {
        case .workspace: return "Файлы"
        case .terminal: return "Терминал"
        case .web: return "Веб"
        case .browser: return "Браузер"
        case .changes: return "Изменения"
        case .melonAPI: return "Melon API"
        case .todo: return "Задачи"
        case .interaction: return "Диалог"
        case .skills: return "Навыки"
        case .subagents: return "Субагенты"
        case .deliverables: return "Результаты"
        case .pluginManager: return "Плагины"
        case .im: return "IM-чаты"
        case .mcp: return "MCP"
        case .ptc: return "PTC"
        case .lsp: return "LSP"
        case .computerUse: return "Computer Use"
        }
    }

    private var builtinIcon: String {
        switch self {
        case .workspace: return "folder.fill"
        case .terminal: return "terminal.fill"
        case .web: return "link"
        case .browser: return "globe"
        case .changes: return "plus.forwardslash.minus"
        case .melonAPI: return "key.fill"
        case .todo: return "checklist"
        case .interaction: return "questionmark.bubble.fill"
        case .skills: return "book.closed.fill"
        case .subagents: return "person.2.fill"
        case .deliverables: return "shippingbox.fill"
        case .pluginManager: return "puzzlepiece.extension.fill"
        case .im: return "bubble.left.and.bubble.right.fill"
        case .mcp: return "network"
        case .ptc: return "curlybraces"
        case .lsp: return "chevron.left.forwardslash.chevron.right"
        case .computerUse: return "cursorarrow.rays"
        }
    }

    private var builtinCaption: String {
        switch self {
        case .workspace:
            return "Дерево проекта, глобальный поиск, чтение и правка файлов, изображения, офисные документы (docx/xlsx/pptx) и patch-изменения"
        case .terminal:
            return "Bash и pwsh в корне проекта, фоновые задачи, сборка, тесты и Run"
        case .web:
            return "Поиск в интернете и чтение публичных страниц как текста"
        case .browser:
            return "Встроенный WKWebView, локальный превью, show_in_browser и автоматизация Stagehand: снимки, клики, ввод, прокрутка и скриншоты"
        case .changes:
            return "git status, diff, просмотр правок агента и git worktree для изолированных задач"
        case .melonAPI:
            return "Модели, стриминг, function calling, обзор локальных чатов и проектов"
        case .todo:
            return "Список задач агента в текущем чате и интервальные расписания запуска промптов"
        case .interaction:
            return "Вопросы пользователю через стеклянное модальное окно"
        case .skills:
            return "Каталог навыков проекта и загрузка полных инструкций по имени"
        case .subagents:
            return "Делегирование отдельной задачи субагенту, список моделей/агентов и общая доска team tasks"
        case .deliverables:
            return "Файлы-результаты, которые агент явно показывает пользователю"
        case .pluginManager:
            return "Менеджер плагинов: список, бандлы и переключение возможностей"
        case .im:
            return "Локальный IM-мост: чаты и сообщения в im.json, чтение, отправка и отметка о прочтении"
        case .mcp:
            return "MCP-клиент: stdio-серверы из mcp.json, вызов их инструментов и чтение ресурсов"
        case .ptc:
            return "PTC run_code: JavaScript в JavaScriptCore с вызовом инструментов приложения через callTool"
        case .lsp:
            return "LSP-клиент по stdio из lsp.json: диагностика, hover, definition, symbols и completion для файлов проекта"
        case .computerUse:
            return "Computer Use: обзор окон и приложений, скриншоты, клики, клавиатура и cua_run_code"
        }
    }

    private var builtinTools: [String] {
        switch self {
        case .workspace:
            return ["glob", "grep", "read", "read_image", "write", "edit", "apply_patch", "str_replace_editor", "document_convert", "document_recalculate", "document_render"]
        case .terminal:
            return ["bash", "pwsh", "job_list", "job_output", "job_kill", "terminal_open", "terminal_read", "terminal_send", "terminal_signal", "terminal_list", "terminal_close", "user_terminal_list", "user_terminal_read"]
        case .web:
            return ["web_fetch", "web_search"]
        case .browser:
            return ["stagehand_act", "stagehand_extract", "stagehand_navigate", "stagehand_observe", "stagehand_screenshot", "stagehand_tabs"]
        case .changes:
            return ["enter_worktree", "exit_worktree"]
        case .melonAPI:
            return ["list_session", "list_workspace", "session_send_message", "session_event_read", "session_event_search", "session_event_trace", "session_search", "session_trace", "list_host", "change_host", "load_workspace_dependencies"]
        case .todo:
            return ["todo_write", "schedule_create", "schedule_edit", "schedule_list", "schedule_view", "create_goal", "get_goal", "update_goal"]
        case .interaction:
            return ["ask_user_question", "exit_plan_mode"]
        case .skills:
            return ["skill"]
        case .subagents:
            return ["subagent", "subagent_fork", "list_subagent_models", "list_agents", "send_message", "wait_agent", "interrupt_agent", "subagent_oar", "ralph", "workflow", "team_task_create", "team_task_get", "team_task_list", "team_task_update"]
        case .deliverables:
            return ["present"]
        case .pluginManager:
            return ["plugin_manager", "plugin_market", "cordis_inspect"]
        case .im:
            return ["im_history", "im_members", "im_read", "im_read_file", "im_read_image", "im_reply", "im_send", "im_send_file"]
        case .mcp:
            return ["list_mcp_resource_templates", "list_mcp_resources", "read_mcp_resource"]
        case .ptc:
            return ["run_code"]
        case .lsp:
            return ["lsp"]
        case .computerUse:
            return ["cua_run_code"]
        }
    }

    static var builtinDefinitions: [CorePluginDefinition] {
        allCases.map { plugin in
            CorePluginDefinition(
                id: plugin.rawValue,
                title: plugin.builtinTitle,
                icon: plugin.builtinIcon,
                caption: plugin.builtinCaption,
                tools: plugin.builtinTools,
                required: plugin.isRequired
            )
        }
    }
}

struct CorePluginDefinition: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var icon: String
    var caption: String
    var tools: [String]
    var required: Bool
}

struct CoreManifest: Codable, Equatable {
    var schema: Int = 1
    var version: String
    var notes: String = ""
    var publishedAt: String?
    var minAppVersion: String?
    var appVersion: String?
    var downloadURL: String?
    var downloadSHA256: String?
    var downloadSize: Int?
    var plugins: [CorePluginDefinition]?

    enum CodingKeys: String, CodingKey {
        case schema, version, notes, publishedAt, minAppVersion, appVersion, downloadURL, downloadSHA256, downloadSize, plugins
    }

    init(
        schema: Int = 1,
        version: String,
        notes: String = "",
        publishedAt: String? = nil,
        minAppVersion: String? = nil,
        appVersion: String? = nil,
        downloadURL: String? = nil,
        downloadSHA256: String? = nil,
        downloadSize: Int? = nil,
        plugins: [CorePluginDefinition]? = nil
    ) {
        self.schema = schema
        self.version = version
        self.notes = notes
        self.publishedAt = publishedAt
        self.minAppVersion = minAppVersion
        self.appVersion = appVersion
        self.downloadURL = downloadURL
        self.downloadSHA256 = downloadSHA256
        self.downloadSize = downloadSize
        self.plugins = plugins
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 1
        version = try c.decode(String.self, forKey: .version)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        minAppVersion = try c.decodeIfPresent(String.self, forKey: .minAppVersion)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion)
        downloadURL = try c.decodeIfPresent(String.self, forKey: .downloadURL)
        downloadSHA256 = try c.decodeIfPresent(String.self, forKey: .downloadSHA256)
        downloadSize = try c.decodeIfPresent(Int.self, forKey: .downloadSize)
        plugins = try c.decodeIfPresent([CorePluginDefinition].self, forKey: .plugins)
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
    }

    static func bundled() -> CoreManifest {
        CoreManifest(
            schema: 1,
            version: "2.1.0",
            notes: "V2: файлы (создание/переименование/удаление, офисные документы docx/xlsx/pptx), терминал (bash, pwsh) и фоновые задачи, веб, браузер с автоматизацией Stagehand (iframe/shadow DOM, browser_open), IM-чаты (локальный мост), MCP-клиент и ресурсы (stdio), PTC run_code, задачи и расписания, общая доска team tasks, диалог, навыки, субагенты, результаты и плагины; инструменты фильтруются манифестом и переключателями плагинов.",
            publishedAt: "2026-12-21",
            minAppVersion: "0.3.0-rc5",
            appVersion: appVersion,
            plugins: PluginID.builtinDefinitions
        )
    }
}

enum CoreRegistry {
    static var manifest: CoreManifest = CoreManifest.bundled()

    static func plugin(_ id: String) -> CorePluginDefinition? {
        manifest.plugins?.first(where: { $0.id == id })
    }

    static func merged(_ incoming: CoreManifest) -> CoreManifest {
        var result = incoming
        let valid = Set(PluginID.allCases.map(\.rawValue))
        var definitions: [String: CorePluginDefinition] = [:]
        for base in manifest.plugins ?? PluginID.builtinDefinitions {
            definitions[base.id] = base
        }
        if let incomingPlugins = incoming.plugins, !incomingPlugins.isEmpty {
            for definition in incomingPlugins where valid.contains(definition.id) {
                if let base = definitions[definition.id] {
                    definitions[definition.id] = CorePluginDefinition(
                        id: definition.id,
                        title: definition.title.isEmpty ? base.title : definition.title,
                        icon: definition.icon.isEmpty ? base.icon : definition.icon,
                        caption: definition.caption.isEmpty ? base.caption : definition.caption,
                        // A newer app bundle can add tools to a plugin that an
                        // older remote manifest does not know about: keep the
                        // bundled tools and append any new ones from the core.
                        // A core metadata update therefore cannot remove a
                        // bundled tool, only add or relabel metadata.
                        tools: definition.tools.isEmpty
                            ? base.tools
                            : base.tools + definition.tools.filter { !base.tools.contains($0) },
                        required: definition.required || base.required
                    )
                } else {
                    definitions[definition.id] = definition
                }
            }
        }
        result.plugins = PluginID.allCases.compactMap { definitions[$0.rawValue] }
        return result
    }

    static func isToolListed(_ name: String) -> Bool {
        guard let manifestPlugins = manifest.plugins else { return true }
        for plugin in manifestPlugins where plugin.tools.contains(name) {
            return true
        }
        return false
    }
}

// MARK: - Session-owned task list and questions

enum TodoStatus: String, Codable, Hashable {
    case pending
    case inProgress = "in_progress"
    case completed
}

struct TodoItem: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var content: String
    var status: TodoStatus
}

struct UserQuestionOption: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var label: String
    var detail: String?

    enum CodingKeys: String, CodingKey { case id, label, description }
    init(id: UUID = UUID(), label: String, detail: String? = nil) {
        self.id = id
        self.label = label
        self.detail = detail
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decode(String.self, forKey: .label)
        detail = try c.decodeIfPresent(String.self, forKey: .description)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(detail, forKey: .description)
    }
}

struct UserQuestionItem: Codable, Hashable, Identifiable {
    var id: String
    var header: String?
    var question: String
    var options: [UserQuestionOption]
    var multiSelect: Bool

    enum CodingKeys: String, CodingKey { case id, header, question, options, multiSelect }
    init(id: String, header: String?, question: String, options: [UserQuestionOption], multiSelect: Bool) {
        self.id = id
        self.header = header
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        header = try c.decodeIfPresent(String.self, forKey: .header)
        question = try c.decode(String.self, forKey: .question)
        options = try c.decodeIfPresent([UserQuestionOption].self, forKey: .options) ?? []
        multiSelect = try c.decodeIfPresent(Bool.self, forKey: .multiSelect) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(header, forKey: .header)
        try c.encode(question, forKey: .question)
        try c.encode(options, forKey: .options)
        try c.encode(multiSelect, forKey: .multiSelect)
    }
}

struct UserQuestionPrompt: Identifiable, Equatable {
    let id = UUID()
    let items: [UserQuestionItem]
}

enum MainPane: String, CaseIterable, Identifiable {
    case chat
    case workspace
    case browser
    case changes
    case terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chat: return "Чат"
        case .workspace: return "Файлы"
        case .browser: return "Браузер"
        case .changes: return "Изменения"
        case .terminal: return "Терминал"
        }
    }

    var icon: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .workspace: return "folder.fill"
        case .browser: return "globe"
        case .changes: return "plus.forwardslash.minus"
        case .terminal: return "terminal.fill"
        }
    }

    var requiredPlugin: PluginID? {
        switch self {
        case .workspace: return .workspace
        case .browser: return .browser
        case .changes: return .changes
        case .terminal: return .terminal
        case .chat: return nil
        }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case account
    case general
    case providers
    case plugins
    case mcp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: return "Аккаунт"
        case .general: return "Общие"
        case .providers: return "Провайдеры"
        case .plugins: return "Плагины"
        case .mcp: return "MCP"
        }
    }

    var icon: String {
        switch self {
        case .account: return "person.crop.circle"
        case .general: return "slider.horizontal.3"
        case .providers: return "server.rack"
        case .plugins: return "puzzlepiece.extension"
        case .mcp: return "network"
        }
    }
}

// MARK: - Right inspector tabs

enum RightTabKind: String, CaseIterable, Identifiable, Hashable {
    case browser
    case terminal
    case files
    case artifacts
    case document
    case changes
    case project
    case thoughtProcess
    case subagentChat
    case job
    case sessionPanel
    case timeline
    case codeReview
    case sideChat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .browser: return "Браузер"
        case .terminal: return "Терминал"
        case .files: return "Файлы"
        case .artifacts: return "Артефакты"
        case .document: return "Документ"
        case .changes: return "Изменения"
        case .project: return "Настройки проекта"
        case .thoughtProcess: return "Размышления"
        case .subagentChat: return "Субагент"
        case .job: return "Фоновая задача"
        case .sessionPanel: return "Панель сессии"
        case .timeline: return "Timeline"
        case .codeReview: return "Code Review"
        case .sideChat: return "Боковой чат"
        }
    }

    var icon: String {
        switch self {
        case .browser: return "globe"
        case .terminal: return "terminal.fill"
        case .files: return "folder.fill"
        case .artifacts: return "shippingbox.fill"
        case .document: return "doc.text.fill"
        case .changes: return "plus.forwardslash.minus"
        case .project: return "info.circle.fill"
        case .thoughtProcess: return "list.bullet"
        case .subagentChat: return "person.2.fill"
        case .job: return "gearshape.2.fill"
        case .sessionPanel: return "rectangle.3.group.fill"
        case .timeline: return "chart.bar.doc.horizontal.fill"
        case .codeReview: return "checkmark.seal.fill"
        case .sideChat: return "bubble.left.and.bubble.right.fill"
        }
    }

    var requiredPlugin: PluginID? {
        switch self {
        case .browser: return .browser
        case .terminal, .job: return .terminal
        case .files: return .workspace
        case .changes, .codeReview: return .changes
        case .subagentChat: return .subagents
        case .artifacts, .document, .project, .thoughtProcess, .sessionPanel, .timeline, .sideChat: return nil
        }
    }

    static let plusMenuKinds: [RightTabKind] = [
        .browser, .terminal, .files, .artifacts, .changes, .codeReview, .sessionPanel, .timeline, .project
    ]
}

struct RightTab: Identifiable, Hashable {
    let id = UUID()
    var kind: RightTabKind
    /// Target of a subagent chat (run UUID) or a background job (job-N).
    var refID: String? = nil
    /// Specific tab label for subagent and job tabs; nil uses the kind title.
    var customTitle: String? = nil
    var title: String { customTitle ?? kind.title }
    var icon: String { kind.icon }
}

// MARK: - Subagent runs

enum SubagentStatus: String, Codable, Hashable {
    case running
    case completed
    case failed
    case cancelled

    var title: String {
        switch self {
        case .running: return "выполняется"
        case .completed: return "готово"
        case .failed: return "ошибка"
        case .cancelled: return "остановлен"
        }
    }

    var icon: String {
        switch self {
        case .running: return "ellipsis.circle"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }
}

/// One delegated subagent run. Its messages are kept separately from the
/// parent chat so the subagent conversation can be opened in the right
/// sidebar while the parent chat keeps working.
struct SubagentRun: Identifiable, Hashable, Codable {
    var id: UUID
    var parentThreadID: UUID?
    var name: String
    var description: String
    var prompt: String
    var modelID: String
    var modelProviderID: UUID? = nil
    var status: SubagentStatus
    var messages: [ChatMessage]
    var startedAt: Date
    var finishedAt: Date?
    var usage: TokenUsage?
    var errorNotice: String?

    init(
        id: UUID = UUID(),
        parentThreadID: UUID?,
        name: String,
        description: String,
        prompt: String,
        modelID: String,
        modelProviderID: UUID? = nil,
        status: SubagentStatus = .running,
        messages: [ChatMessage] = [],
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        usage: TokenUsage? = nil,
        errorNotice: String? = nil
    ) {
        self.id = id
        self.parentThreadID = parentThreadID
        self.name = name
        self.description = description
        self.prompt = prompt
        self.modelID = modelID
        self.modelProviderID = modelProviderID
        self.status = status
        self.messages = messages
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.usage = usage
        self.errorNotice = errorNotice
    }

    var title: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedDescription.isEmpty ? "Субагент" : trimmedDescription
    }

    var visibleMessages: [ChatMessage] {
        messages.filter { $0.role == .user || $0.role == .assistant }
    }

    var lastAssistantID: UUID? {
        messages.last(where: { $0.role == .assistant })?.id
    }
}

enum ConnectionState: Equatable {
    case idle
    case checking
    case connected(count: Int, latencyMs: Int, usingFallback: Bool)
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isChecking: Bool {
        if case .checking = self { return true }
        return false
    }

    var shortTitle: String {
        switch self {
        case .idle: return "Не подключено"
        case .checking: return "Проверка…"
        case .connected(let count, _, let fallback): return fallback ? "Подключено · базовый каталог" : "Подключено · \(count) моделей"
        case .failed: return "Ошибка подключения"
        }
    }
}

enum ToastKind: Equatable {
    case success
    case error
    case info

    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let kind: ToastKind
}

struct PendingToolCall {
    var id: String
    var name: String
    var arguments: String
    var index: Int
}

enum ToolCallDelta {
    case id(Int, String)
    case name(Int, String)
    case arguments(Int, String)

    var index: Int {
        switch self {
        case .id(let i, _), .name(let i, _), .arguments(let i, _): return i
        }
    }
}

enum StreamEvent {
    case content(String)
    case reasoning(String)
    case toolName(index: Int, name: String)
    case toolArguments(index: Int, arguments: String)
    case toolID(index: Int, id: String)
    case usage(TokenUsage)
    case finished(reason: String?)
}

// MARK: - Melon API account (email OTP sign-in, bonus models and limits)

struct AccountUser: Codable, Equatable {
    var id: Int
    var username: String
    var displayName: String
    var email: String
    var role: Int
    var group: String
    var quota: Int
    var usedQuota: Int
}

struct BonusKeyInfo: Codable, Equatable {
    var id: Int
    var status: Int
    var name: String
    var maskedKey: String?

    var isEnabled: Bool { status == 1 }
}

struct BonusRankInfo: Codable, Equatable {
    var name: String
    var minDays: Int
    var minReferrals: Int
}

/// Response of GET /api/token/bonus: bonus models and the daily token limit
/// of the signed-in account. Read-only snapshot for the UI.
struct BonusStatus: Codable, Equatable {
    var group: String = "bonus"
    var unlimited: Bool = false
    var duplicateKeyRevoked: Bool = false
    var key: BonusKeyInfo?
    var limit: Int = 0
    var used: Int = 0
    var reserved: Int = 0
    var remaining: Int = 0
    var checkedIn: Bool = false
    var resetsAt: Date?
    var models: [String] = []
    var rankName: String = ""
    var rankNumber: Int = 0
    var daysActive: Int = 0
    var affCount: Int = 0
    var nextRank: BonusRankInfo?
    var rpmLimit: Int = 0
    var concurrentLimit: Int = 0
    var blocked: Bool = false
    var blockedReason: String = ""
    var affCode: String = ""
    var referralURL: String = ""
    var telegramReferralURL: String = ""
    var updatedAt: Date = Date()

    /// Remaining share of the daily token limit in percent: 100 for an
    /// unlimited account, nil when no daily limit was granted.
    var limitRemainingPercent: Int? {
        if unlimited { return 100 }
        guard limit > 0 else { return nil }
        let value = min(limit, max(0, remaining))
        return Int((Double(value) / Double(limit) * 100).rounded())
    }

    /// Spent share of the daily token limit for the header slice: 0 for an
    /// unlimited account, nil when no daily limit was granted.
    var limitSpentPercent: Double? {
        if unlimited { return 0 }
        guard limit > 0 else { return nil }
        let value = min(limit, max(0, remaining))
        return min(100, max(0, 100 - Double(value) / Double(limit) * 100))
    }

    /// Label next to the header slice: ∞ for unlimited access, the remaining
    /// percent for a finite limit, a dash when no daily limit was granted.
    var limitLabel: String {
        if unlimited { return "∞" }
        if let percent = limitRemainingPercent { return "\(percent)%" }
        return "—"
    }

    /// Tooltip of the header slice.
    var limitHelp: String {
        if unlimited { return "Безлимитный доступ: дневной лимит токенов не ограничен" }
        if limit > 0 { return "Остаток дневного лимита Free-моделей: \(remaining) из \(limit) токенов" }
        return "Дневной лимит токенов не выдан"
    }
}

/// Persisted dashboard session from the email OTP sign-in. Stored in
/// `account.json` (mode 600) next to `harness.json`.
struct AccountSession: Codable, Equatable {
    var accessToken: String
    var accessExpiresAt: Date?
    var refreshToken: String?
    var cookies: [String: String] = [:]
    var user: AccountUser
    var sessionID: String?
    var bonus: BonusStatus?
    var apiKey: String?
    var savedAt: Date = Date()
}

struct AccountOTPChallenge: Equatable {
    var email: String
    var challengeID: String
    var resendAfter: TimeInterval
    var expiresIn: TimeInterval
    var createdAt: Date

    var resendAvailableAt: Date { createdAt.addingTimeInterval(resendAfter) }
    var expiresAt: Date { createdAt.addingTimeInterval(expiresIn) }
}

struct TwoFactorChallenge: Equatable {
    var flowToken: String
    var expiresAt: Date
}

enum AuthPhase: Equatable {
    case checking
    case signedOut
    case otpSent
    case twoFactor
    case signedIn
}

