import SwiftUI

struct SettingsProvidersTab: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel

    @State private var showEditor = false
    @State private var editingID: UUID?
    @State private var name = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var showKey = false
    @State private var modelDrafts: [ProviderModelConfig] = []
    @State private var loadingProviderID: UUID?
    @State private var loadErrors: [UUID: String] = [:]
    @State private var manualModelID = ""

    private var isEditorValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsTabHeader(
                    icon: "server.rack",
                    title: "Провайдеры",
                    subtitle: "Melon API и свои OpenAI-совместимые шлюзы"
                ) {
                    GlassPillButton(title: "Добавить провайдера", icon: "plus", kind: .accent, compact: true) {
                        openNewEditor()
                    }
                }

                melonPanel

                if showEditor {
                    editorPanel
                }

                customProvidersPanel
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .onAppear {
            guard !showEditor,
                  let raw = LaunchOptions.current.providerEditor,
                  let id = UUID(uuidString: raw),
                  let provider = model.config.providers.first(where: { $0.id == id }) else { return }
            openEditor(provider)
            if LaunchOptions.current.providerLoad {
                loadModels(id)
            }
        }
    }

    @ViewBuilder
    private var melonStatusBadge: some View {
        switch model.connectionState {
        case .idle:
            SettingsBadge(text: "ключ не задан", color: GlassTheme.secondary, dot: true)
        case .checking:
            SettingsBadge(text: "проверка…", color: GlassTheme.blue, dot: true)
        case .connected:
            SettingsBadge(text: "на связи", color: GlassTheme.green, dot: true)
        case .failed:
            SettingsBadge(text: "ошибка", color: GlassTheme.red, dot: true)
        }
    }

    private var melonPanel: some View {
        HStack(spacing: 10) {
            SettingsIconBadge(icon: "cloud.fill", size: 32, iconSize: 11)

            VStack(alignment: .leading, spacing: 2) {
                Text("Melon API")
                    .font(.glass(13, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Text("Всегда доступен · бесплатные модели")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)
            melonStatusBadge
            GlassPillButton(title: "Настроить", icon: "key.fill", kind: .plain, compact: true) {
                model.settingsTab = .general
            }
        }
        .padding(14)
        .settingsPanel(cornerRadius: 16)
    }

    private var customProvidersPanel: some View {
        SettingsSection(title: "Свои провайдеры") {
            if !model.config.providers.isEmpty {
                SettingsBadge(text: "\(model.config.providers.count)", color: GlassTheme.secondary, mono: true)
            }
        } content: {
            if model.config.providers.isEmpty {
                Text("Пока нет своих провайдеров. Добавьте OpenAI-совместимый шлюз — он появится в выборе моделей.")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(model.config.providers.enumerated()), id: \.element.id) { index, provider in
                        if index > 0 {
                            SettingsDivider()
                        }
                        providerCard(provider)
                    }
                }
            }
        }
    }

    private func providerCard(_ provider: ProviderProfile) -> some View {
        let enabled = provider.models.filter { $0.enabled && $0.isChatLikely }.count
        let total = provider.models.count
        let loading = loadingProviderID == provider.id
        let errorText = showEditor && editingID == provider.id ? nil : loadErrors[provider.id]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SettingsIconBadge(icon: "key.horizontal.fill", size: 30, iconSize: 10)

                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name)
                        .font(.glass(12.5, .semibold))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text(provider.baseURL)
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(total == 0 ? "Модели не загружены" : "Выбрано \(enabled) из \(total)")
                        .font(.glass(10.8))
                        .foregroundStyle(GlassTheme.tertiary)
                }

                Spacer(minLength: 6)

                if loading {
                    PulsingDots(width: 24)
                }
                GlassPillButton(
                    title: loading ? "Загружаю…" : "Загрузить модели",
                    icon: loading ? nil : "arrow.clockwise",
                    kind: .plain,
                    compact: true,
                    isEnabled: !loading
                ) {
                    loadModels(provider.id)
                }
                GlassIconButton(icon: "pencil", navigation: .plain, size: 26, iconSize: 10, help: "Изменить провайдера") {
                    openEditor(provider)
                }
                GlassIconButton(icon: "trash", navigation: .plain, size: 26, iconSize: 9.5, help: "Удалить провайдера") {
                    deleteProvider(provider)
                }
            }

            if let errorText, !errorText.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(GlassTheme.red)
                        .padding(.top, 1)
                    Text("Не удалось загрузить модели: \(errorText)")
                        .font(.glass(10.8))
                        .foregroundStyle(GlassTheme.red)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button("Скрыть") {
                        loadErrors[provider.id] = nil
                    }
                    .buttonStyle(.plain)
                    .font(.glass(10.5, .medium))
                    .foregroundStyle(GlassTheme.tertiary)
                }
            }
        }
    }

    private var editorPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(editingID == nil ? "Новый провайдер" : "Изменить провайдера")
                    .font(.glass(13.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Spacer()
                GlassIconButton(icon: "xmark", navigation: .plain, size: 24, iconSize: 9, help: "Закрыть форму") {
                    closeEditor()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "Название")
                SettingsTextFieldBox(placeholder: "Например, DeepSeek", text: $name)
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "Base URL")
                SettingsTextFieldBox(placeholder: "https://api.deepseek.com/v1", text: $baseURL)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SettingsFieldLabel(title: "API-ключ")
                    Spacer()
                    Button(showKey ? "Скрыть" : "Показать") {
                        showKey.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.glass(10.5, .medium))
                    .foregroundStyle(GlassTheme.secondary)
                }
                SettingsTextFieldBox(placeholder: "sk-…", text: $apiKey, secure: !showKey)
            }

            HStack(spacing: 8) {
                GlassPillButton(
                    title: editingID == nil ? "Сохранить и загрузить модели" : "Сохранить",
                    icon: "checkmark",
                    kind: .accent,
                    compact: true,
                    isEnabled: isEditorValid
                ) {
                    saveEditor()
                }
                GlassPillButton(title: editingID == nil ? "Отмена" : "Закрыть", kind: .plain, compact: true) {
                    closeEditor()
                }
                Spacer(minLength: 0)
            }

            if let editingID {
                SettingsDivider()

                if let errorText = loadErrors[editingID], !errorText.isEmpty {
                    errorBox(errorText, providerID: editingID)
                }

                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Модели")
                            .font(.glass(13, .semibold))
                            .foregroundStyle(GlassTheme.text)
                        Text(modelDrafts.isEmpty
                             ? "Модели ещё не загружены"
                             : "Выбрано \(modelDrafts.filter { $0.enabled && $0.isChatLikely }.count) из \(modelDrafts.count)")
                            .font(.glass(10.8))
                            .foregroundStyle(GlassTheme.tertiary)
                    }
                    Spacer(minLength: 6)
                    let loading = loadingProviderID == editingID
                    GlassPillButton(
                        title: loading ? "Загружаю…" : "Загрузить модели",
                        icon: loading ? nil : "arrow.clockwise",
                        kind: .plain,
                        compact: true,
                        isEnabled: !loading
                    ) {
                        loadModels(editingID)
                    }
                }

                if modelDrafts.isEmpty {
                    Text("Нажмите «Загрузить модели» или добавьте ID вручную.")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach($modelDrafts) { $config in
                            ProviderModelEditorRow(config: $config) {
                                model.saveProviderModels(id: editingID, models: modelDrafts)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("ID модели вручную", text: $manualModelID)
                        .textFieldStyle(.plain)
                        .font(.glassMono(11))
                        .foregroundStyle(GlassTheme.text)
                        .tint(GlassTheme.accent)
                        .onSubmit { addManualModel(editingID) }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .settingsField(cornerRadius: 10)
                    GlassPillButton(
                        title: "Добавить модель",
                        icon: "plus",
                        kind: .plain,
                        compact: true,
                        isEnabled: !manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        addManualModel(editingID)
                    }
                }
            }
        }
        .padding(14)
        .settingsPanel(cornerRadius: 16)
    }

    private func errorBox(_ errorText: String, providerID: UUID) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(GlassTheme.red)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Не удалось загрузить модели")
                    .font(.glass(11, .medium))
                    .foregroundStyle(GlassTheme.red)
                Text(errorText)
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text("Проверьте ключ и Base URL или добавьте модель вручную.")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button {
                loadErrors[providerID] = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.tertiary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Скрыть ошибку")
        }
        .padding(10)
        .settingsRow(cornerRadius: 10)
    }

    private func openNewEditor() {
        editingID = nil
        name = ""
        baseURL = ""
        apiKey = ""
        showKey = false
        modelDrafts = []
        manualModelID = ""
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            showEditor = true
        }
    }

    private func openEditor(_ provider: ProviderProfile) {
        editingID = provider.id
        name = provider.name
        baseURL = provider.baseURL
        apiKey = provider.apiKey
        showKey = false
        modelDrafts = provider.models
        manualModelID = ""
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            showEditor = true
        }
    }

    private func closeEditor() {
        editingID = nil
        name = ""
        baseURL = ""
        apiKey = ""
        showKey = false
        modelDrafts = []
        manualModelID = ""
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            showEditor = false
        }
    }

    private func saveEditor() {
        let wasNew = editingID == nil
        guard let profile = model.saveProviderProfile(id: editingID, name: name, baseURL: baseURL, apiKey: apiKey) else { return }
        editingID = profile.id
        name = profile.name
        baseURL = profile.baseURL
        apiKey = profile.apiKey
        modelDrafts = profile.models
        loadErrors[profile.id] = nil
        if wasNew || profile.models.isEmpty {
            loadModels(profile.id)
        }
    }

    private func deleteProvider(_ provider: ProviderProfile) {
        if editingID == provider.id {
            closeEditor()
        }
        loadErrors[provider.id] = nil
        model.deleteProviderProfile(provider.id)
    }

    private func addManualModel(_ id: UUID) {
        let modelID = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty,
              let provider = model.config.providers.first(where: { $0.id == id }) else { return }
        guard !provider.models.contains(where: { $0.id == modelID }) else {
            manualModelID = ""
            model.showToast("Модель «\(modelID)» уже есть в списке", kind: .info)
            return
        }
        var models = provider.models
        models.append(ProviderModelConfig(
            id: modelID,
            displayName: nil,
            contextWindow: nil,
            maxOutputTokens: nil,
            reasoningEffort: model.config.reasoningEffort,
            enabled: true
        ))
        model.saveProviderModels(id: id, models: models)
        modelDrafts = model.config.providers.first(where: { $0.id == id })?.models ?? models
        manualModelID = ""
        model.showToast("Модель «\(modelID)» добавлена", kind: .success)
    }

    private func loadModels(_ id: UUID) {
        guard loadingProviderID == nil else { return }
        loadingProviderID = id
        loadErrors[id] = nil
        Task {
            let result = await model.refreshProviderModels(id)
            loadingProviderID = nil
            switch result {
            case .success(let count):
                loadErrors[id] = nil
                if editingID == id {
                    modelDrafts = model.config.providers.first(where: { $0.id == id })?.models ?? []
                }
                model.showToast("Модели загружены · выбрано \(count)", kind: .success)
            case .failure(let error):
                let message = Formatting.errorText(error)
                loadErrors[id] = message
                model.showToast("Не удалось загрузить модели: \(message)", kind: .error)
            }
        }
    }
}

private struct ProviderModelEditorRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var config: ProviderModelConfig
    let onChange: () -> Void
    @State private var expanded = false

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { config.enabled },
            set: { newValue in
                config.enabled = newValue
                onChange()
            }
        )
    }

    private var contextBinding: Binding<String> {
        Binding(
            get: { config.contextWindow.map(String.init) ?? "" },
            set: { newValue in
                let digits = newValue.filter(\.isNumber)
                if digits.isEmpty {
                    config.contextWindow = nil
                } else if let value = Int(digits), value > 0 {
                    config.contextWindow = value
                }
                onChange()
            }
        )
    }

    private var outputBinding: Binding<String> {
        Binding(
            get: { config.maxOutputTokens.map(String.init) ?? "" },
            set: { newValue in
                let digits = newValue.filter(\.isNumber)
                if digits.isEmpty {
                    config.maxOutputTokens = nil
                } else if let value = Int(digits), value > 0 {
                    config.maxOutputTokens = value
                }
                onChange()
            }
        )
    }

    private var effortBinding: Binding<ReasoningEffort> {
        Binding(
            get: { config.reasoningEffort },
            set: { newValue in
                config.reasoningEffort = newValue
                onChange()
            }
        )
    }

    private var summary: String {
        var parts: [String] = []
        if let context = config.contextWindow {
            parts.append("вход \(Formatting.tokens(context))")
        }
        if let output = config.maxOutputTokens {
            parts.append("выход \(Formatting.tokens(output))")
        }
        if parts.isEmpty {
            parts.append("лимиты по умолчанию")
        }
        parts.append(config.reasoningEffort.title)
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                GlassToggle(isOn: enabledBinding)
                    .help(config.enabled ? "Скрыть модель из выбора" : "Показать модель в выборе")

                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(config.title)
                                .font(.glass(12, .medium))
                                .foregroundStyle(GlassTheme.text)
                                .lineLimit(1)
                            Text(summary)
                                .font(.glass(10.5))
                                .foregroundStyle(GlassTheme.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(GlassTheme.tertiary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    if config.title != config.id {
                        Text(config.id)
                            .font(.glassMono(10))
                            .foregroundStyle(GlassTheme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack(alignment: .bottom, spacing: 10) {
                        tokenField(title: "Вход, ток.", placeholder: "128000", text: contextBinding)
                        tokenField(title: "Выход, ток.", placeholder: "16384", text: outputBinding)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Рассуждения")
                                .font(.glass(10))
                                .foregroundStyle(GlassTheme.tertiary)
                            SettingsEffortPicker(effort: effortBinding, compact: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.top, 2)
            }
        }
        .opacity(config.enabled ? 1 : 0.62)
    }

    private func tokenField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.glass(10))
                .foregroundStyle(GlassTheme.tertiary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.glassMono(10.5))
                .foregroundStyle(GlassTheme.text)
                .tint(GlassTheme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .frame(width: 86)
                .settingsField(cornerRadius: 8)
        }
    }
}