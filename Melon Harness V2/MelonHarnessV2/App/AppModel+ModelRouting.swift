import Foundation

// MARK: - Multi-provider model routing

@MainActor
extension AppModel {
    /// Moves a legacy config where `baseURL`/`apiKey` pointed at a custom
    /// gateway: Melon API credentials are restored from `melonAPIKey`, and the
    /// custom gateway is kept in `providers` with the model selection pointing
    /// at it. Returns true when the config changed.
    static func migrateProviderConfiguration(_ config: inout AppConfig) -> Bool {
        let melonBase = normalizedBaseURL(config.melonBaseURL)
        let currentBase = normalizedBaseURL(config.baseURL)
        guard currentBase.lowercased() != melonBase.lowercased() else { return false }

        let legacyBase = config.baseURL
        let legacyKey = config.apiKey
        if let index = config.providers.firstIndex(where: {
            normalizedBaseURL($0.baseURL).lowercased() == currentBase.lowercased()
        }) {
            if config.providers[index].apiKey.isEmpty, !legacyKey.isEmpty {
                config.providers[index].apiKey = legacyKey
            }
            if config.selectedProviderID == nil {
                config.selectedProviderID = config.providers[index].id
            }
        } else if !legacyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let host = URL(string: legacyBase)?.host ?? ""
            let profile = ProviderProfile(
                name: host.isEmpty ? "Пользовательский провайдер" : host,
                baseURL: legacyBase,
                apiKey: legacyKey
            )
            config.providers.append(profile)
            config.selectedProviderID = profile.id
        }
        config.baseURL = melonBase
        config.apiKey = config.melonAPIKey
        return true
    }

    // MARK: Selection

    var defaultModelSelection: ModelSelection {
        ModelSelection(
            providerID: resolvedProviderID(config.selectedProviderID, modelID: config.selectedModel),
            modelID: config.selectedModel
        )
    }

    var currentModelSelection: ModelSelection {
        if let thread = activeThread, let modelID = thread.modelID, !modelID.isEmpty {
            return ModelSelection(
                providerID: resolvedProviderID(thread.modelProviderID, modelID: modelID),
                modelID: modelID
            )
        }
        return defaultModelSelection
    }

    func modelSelection(forThread thread: ChatThread) -> ModelSelection {
        if let modelID = thread.modelID, !modelID.isEmpty {
            return ModelSelection(
                providerID: resolvedProviderID(thread.modelProviderID, modelID: modelID),
                modelID: modelID
            )
        }
        return defaultModelSelection
    }

    /// Resolves a provider id against the current providers/catalogs, falling
    /// back to Melon API for unknown or deleted providers and for a provider
    /// whose model list is still empty.
    func resolvedProviderID(_ preferred: UUID?, modelID: String) -> UUID? {
        if let preferred, let provider = providerProfile(id: preferred) {
            if provider.models.contains(where: { $0.id == modelID }) {
                return preferred
            }
            // Provider exists but its catalogue is not loaded yet: keep a
            // non-Melon selection routed to it, while a Melon model stays on
            // Melon API instead of being sent to an unrelated gateway.
            if provider.models.isEmpty, !config.models.contains(where: { $0.id == modelID }) {
                return preferred
            }
        }
        if config.models.contains(where: { $0.id == modelID }) {
            return nil
        }
        if let provider = config.providers.first(where: { provider in
            provider.models.contains(where: { $0.id == modelID && $0.enabled })
        }) {
            return provider.id
        }
        return nil
    }

    func providerProfile(id: UUID?) -> ProviderProfile? {
        guard let id else { return nil }
        return config.providers.first(where: { $0.id == id })
    }

    func modelInfo(providerID: UUID?, id: String) -> ModelInfo {
        if let providerID, let provider = providerProfile(id: providerID) {
            if let model = provider.models.first(where: { $0.id == id }) {
                return model.asModelInfo(providerID: provider.id, providerName: provider.name)
            }
        }
        if let melon = config.models.first(where: { $0.id == id }) {
            return melon
        }
        for provider in config.providers {
            if let model = provider.models.first(where: { $0.id == id }) {
                return model.asModelInfo(providerID: provider.id, providerName: provider.name)
            }
        }
        return ModelInfo.fallbackInfo(id: id)
    }

    func modelInfo(for selection: ModelSelection) -> ModelInfo {
        modelInfo(providerID: selection.providerID, id: selection.modelID)
    }

    var defaultModelInfo: ModelInfo {
        modelInfo(for: defaultModelSelection)
    }

    /// All models available for the picker: Melon API catalog first, then
    /// enabled models of every custom provider.
    func availableModels() -> [ModelInfo] {
        var result = config.models
        for provider in config.providers {
            for model in provider.enabledModels {
                result.append(model.asModelInfo(providerID: provider.id, providerName: provider.name))
            }
        }
        return result
    }

    func providerModels(_ provider: ProviderProfile, includeDisabled: Bool = false) -> [ModelInfo] {
        provider.models
            .filter { includeDisabled || $0.enabled }
            .map { $0.asModelInfo(providerID: provider.id, providerName: provider.name) }
    }

    func providerChatModels(_ provider: ProviderProfile) -> [ModelInfo] {
        provider.models
            .filter { $0.enabled && $0.isChatLikely }
            .map { $0.asModelInfo(providerID: provider.id, providerName: provider.name) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func resolvedSelection(_ selection: ModelSelection) -> ModelSelection {
        ModelSelection(
            providerID: resolvedProviderID(selection.providerID, modelID: selection.modelID),
            modelID: selection.modelID
        )
    }

    func hasCredentials(for selection: ModelSelection) -> Bool {
        if let pid = selection.providerID, let provider = providerProfile(id: pid) {
            return !provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func makeClient(for selection: ModelSelection) throws -> MelonClient {
        let resolved = resolvedSelection(selection)
        if let pid = resolved.providerID, let provider = providerProfile(id: pid) {
            return try MelonClient(baseURL: provider.baseURL, apiKey: provider.apiKey)
        }
        return try MelonClient(baseURL: config.baseURL, apiKey: config.apiKey)
    }

    // MARK: Effective per-model settings

    func effectiveReasoningEffort(for selection: ModelSelection) -> ReasoningEffort {
        if let pid = selection.providerID, let provider = providerProfile(id: pid),
           let model = provider.models.first(where: { $0.id == selection.modelID }) {
            return model.reasoningEffort
        }
        return config.reasoningEffort
    }

    func effectiveMaxOutputTokens(for selection: ModelSelection) -> Int {
        if let pid = selection.providerID, let provider = providerProfile(id: pid),
           let model = provider.models.first(where: { $0.id == selection.modelID }),
           let value = model.maxOutputTokens, value > 0 {
            return value
        }
        if let value = modelInfo(for: selection).maxOutputTokens, value > 0 {
            return value
        }
        return 16_384
    }

    func effectiveContextWindow(for selection: ModelSelection) -> Int {
        if let pid = selection.providerID, let provider = providerProfile(id: pid),
           let model = provider.models.first(where: { $0.id == selection.modelID }),
           let value = model.contextWindow, value > 0 {
            return value
        }
        if let value = modelInfo(for: selection).contextWindow, value > 0 {
            return value
        }
        return 128_000
    }

    // MARK: Subagent selection

    func subagentSelection(requested: String? = nil) -> ModelSelection {
        let requestedID = requested?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !requestedID.isEmpty {
            if config.models.contains(where: { $0.id == requestedID }) {
                return ModelSelection(providerID: nil, modelID: requestedID)
            }
            if let provider = config.providers.first(where: { provider in
                provider.models.contains(where: { $0.id == requestedID && $0.enabled })
            }) {
                return ModelSelection(providerID: provider.id, modelID: requestedID)
            }
        }
        let preferred = config.subagentModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preferred.isEmpty {
            let providerID = resolvedProviderID(config.subagentProviderID, modelID: preferred)
            if let providerID {
                if let provider = providerProfile(id: providerID),
                   provider.models.contains(where: { $0.id == preferred && $0.enabled }) {
                    return ModelSelection(providerID: providerID, modelID: preferred)
                }
            } else if config.models.contains(where: { $0.id == preferred }) {
                return ModelSelection(providerID: nil, modelID: preferred)
            }
        }
        return defaultModelSelection
    }

    @discardableResult
    func setSubagentModel(_ rawID: String, providerID: UUID?) -> ModelSelection {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty {
            config.subagentModel = ""
            config.subagentProviderID = nil
        } else {
            config.subagentModel = id
            config.subagentProviderID = resolvedProviderID(providerID, modelID: id)
        }
        save()
        return subagentSelection()
    }

    // MARK: Provider model management

    /// Fetches `/models` of a custom provider, preserves existing per-model
    /// settings and stores the new list in the profile.
    @discardableResult
    func refreshProviderModels(_ id: UUID) async -> Result<Int, Error> {
        guard let index = config.providers.firstIndex(where: { $0.id == id }) else {
            return .failure(MelonAPIError("Провайдер не найден."))
        }
        let provider = config.providers[index]
        guard !provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(MelonAPIError("Укажите API-ключ провайдера."))
        }
        do {
            let client = try MelonClient(baseURL: provider.baseURL, apiKey: provider.apiKey)
            let fetched = try await client.fetchModels()
            guard !fetched.isEmpty else {
                throw MelonAPIError("Провайдер не вернул ни одной модели.")
            }
            guard let currentIndex = config.providers.firstIndex(where: { $0.id == id }) else {
                return .failure(MelonAPIError("Провайдер удалён."))
            }
            var existing: [String: ProviderModelConfig] = [:]
            for model in config.providers[currentIndex].models {
                existing[model.id] = model
            }
            let merged = fetched.map { info -> ProviderModelConfig in
                if var previous = existing[info.id] {
                    if previous.displayName == nil { previous.displayName = info.displayName }
                    if previous.contextWindow == nil { previous.contextWindow = info.contextWindow }
                    return previous
                }
                return ProviderModelConfig(
                    id: info.id,
                    displayName: info.displayName,
                    contextWindow: info.contextWindow,
                    maxOutputTokens: nil,
                    reasoningEffort: config.reasoningEffort,
                    enabled: true
                )
            }
            config.providers[currentIndex].models = merged
            config.providers[currentIndex].modelsLoadedAt = Date()
            normalizeSelections(forProvider: id)
            save()
            return .success(merged.filter(\.enabled).count)
        } catch {
            return .failure(error)
        }
    }

    func saveProviderModels(id: UUID, models: [ProviderModelConfig]) {
        guard let index = config.providers.firstIndex(where: { $0.id == id }) else { return }
        var sanitized = models
        for modelIndex in sanitized.indices {
            if let context = sanitized[modelIndex].contextWindow, context <= 0 {
                sanitized[modelIndex].contextWindow = nil
            }
            if let output = sanitized[modelIndex].maxOutputTokens, output <= 0 {
                sanitized[modelIndex].maxOutputTokens = nil
            }
            if let name = sanitized[modelIndex].displayName,
               name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sanitized[modelIndex].displayName = nil
            }
        }
        config.providers[index].models = sanitized
        normalizeSelections(forProvider: id)
        save()
    }

    func setProviderModelReasoningEffort(providerID: UUID, modelID: String, effort: ReasoningEffort) {
        guard let index = config.providers.firstIndex(where: { $0.id == providerID }),
              let modelIndex = config.providers[index].models.firstIndex(where: { $0.id == modelID }) else { return }
        config.providers[index].models[modelIndex].reasoningEffort = effort
        save()
    }

    /// Keeps default/chat/subagent selections valid after a provider's model
    /// list changes or a model is switched off.
    func normalizeSelections(forProvider id: UUID) {
        guard let provider = config.providers.first(where: { $0.id == id }) else { return }
        let enabled = provider.models.filter(\.enabled)
        let chatEnabled = enabled.filter(\.isChatLikely)
        let replacement = (chatEnabled.first ?? enabled.first)?.id
        let enabledIDs = Set(enabled.map(\.id))

        if config.selectedProviderID == id, !enabledIDs.contains(config.selectedModel) {
            let providerHadModel = provider.models.contains(where: { $0.id == config.selectedModel })
            let melonHasModel = config.models.contains(where: { $0.id == config.selectedModel })
            if providerHadModel, let replacement {
                config.selectedModel = replacement
            } else if providerHadModel || !melonHasModel {
                if let replacement {
                    config.selectedModel = replacement
                } else {
                    config.selectedProviderID = nil
                    if !melonHasModel {
                        config.selectedModel = chooseDefaultModel(from: config.models)
                    }
                }
            } else {
                // A Melon model was accidentally marked with this provider
                // (for example before the provider had any models): return to
                // the built-in Melon API selection.
                config.selectedProviderID = nil
            }
        }

        for index in threads.indices where threads[index].modelProviderID == id {
            let currentID = threads[index].modelID ?? ""
            if !enabledIDs.contains(currentID) {
                if let replacement {
                    threads[index].modelID = replacement
                } else {
                    threads[index].modelID = nil
                    threads[index].modelProviderID = nil
                }
            }
        }

        if config.subagentProviderID == id {
            let currentID = config.subagentModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if currentID.isEmpty || !enabledIDs.contains(currentID) {
                if let replacement {
                    config.subagentModel = replacement
                } else {
                    config.subagentModel = ""
                    config.subagentProviderID = nil
                }
            }
        }
    }

    func refreshProvidersMissingModels() async {
        let ids = config.providers
            .filter { $0.models.isEmpty && !$0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map(\.id)
        for id in ids {
            _ = await refreshProviderModels(id)
        }
    }
}
