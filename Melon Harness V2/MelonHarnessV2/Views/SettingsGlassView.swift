import SwiftUI
import AppKit

// MARK: - Settings modal

struct SettingsGlassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var apiKey: String = ""
    @State private var baseURL: String = ""
    @State private var showKey = false
    @State private var showModelPopover = false
    @State private var showSubagentPicker = false
    @State private var showAdvanced = false
    @State private var manualModelID: String = ""
    @State private var didLoad = false

    private var sheetSize: CGSize {
        GlassSheetMetrics.size(preferredWidth: 900, preferredHeight: 640)
    }

    private var defaultModel: ModelInfo {
        model.defaultModelInfo
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(GlassTheme.hairline)
                .frame(height: 0.5)

            HStack(spacing: 0) {
                sidebar
                Rectangle()
                    .fill(GlassTheme.hairline)
                    .frame(width: 0.5)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if let toast = model.toasts.toast {
                            GlassToastView(toast: toast)
                                .frame(maxWidth: 540)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 14)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: sheetSize.width, height: sheetSize.height, alignment: .top)
        .background { AuroraGlassBackground() }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: model.toasts.toast)
        .preferredColorScheme(.dark)
        .onAppear {
            guard !didLoad else { return }
            loadFields()
            didLoad = true
        }
        .onChange(of: model.settingsTab) { _, tab in
            if tab == .general { loadFields() }
        }
        .onChange(of: model.config.melonBaseURL) { _, _ in
            loadFields()
        }
        .onChange(of: model.config.apiKey) { _, newValue in
            apiKey = newValue
        }
        .onChange(of: model.config.selectedModel) { _, newValue in
            manualModelID = newValue
        }
        .sheet(isPresented: $model.showModelPicker) {
            ModelPickerPopover(setsDefault: model.modelPickerSetsDefault)
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            SettingsIconBadge(icon: "gearshape.fill", size: 34, iconSize: 12)

            Text("Настройки")
                .font(.glass(17, .semibold))
                .foregroundStyle(GlassTheme.text)

            Spacer(minLength: 8)

            GlassIconButton(icon: "xmark", navigation: .plain, size: 30, iconSize: 10.5, help: "Закрыть настройки") {
                model.closeSettings()
                dismiss()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsSidebarRow(
                    tab: tab,
                    selected: model.settingsTab == tab,
                    showsUpdateDot: tab == .general && model.appUpdates.hasAvailableUpdate
                ) {
                    model.settingsTab = tab
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                Text("Melon Harness · \(CoreManifest.appVersion)")
                    .font(.glass(10))
                    .lineLimit(1)
            }
            .foregroundStyle(GlassTheme.tertiary)
            .padding(.horizontal, 9)
            .padding(.top, 6)
        }
        .padding(12)
        .frame(width: 194, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch model.settingsTab {
        case .account:
            accountTab
        case .general:
            generalTab
        case .providers:
            SettingsProvidersTab()
        case .plugins:
            PluginsGlassView()
        case .mcp:
            SettingsMCPTab()
        }
    }

    private func loadFields() {
        apiKey = model.config.apiKey
        baseURL = model.config.melonBaseURL
        manualModelID = model.config.selectedModel
    }

    private func tabScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
    }

    // MARK: - Account tab

    private var accountTab: some View {
        tabScroll {
            SettingsTabHeader(
                icon: "person.fill",
                title: "Аккаунт",
                subtitle: accountSubtitle
            ) {
                if model.accountSession != nil {
                    SettingsBadge(text: "вход выполнен", color: GlassTheme.green, dot: true)
                } else if model.demoMode {
                    SettingsBadge(text: "демо", color: GlassTheme.secondary, dot: true)
                }
            }

            if let session = model.accountSession {
                signedInContent(session)
            } else {
                signInPanel
            }
        }
    }

    private var accountSubtitle: String {
        guard let session = model.accountSession else { return "melon.su" }
        let email = session.user.email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty { return email }
        let name = session.user.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "melon.su" : name
    }

    @ViewBuilder
    private func signedInContent(_ session: AccountSession) -> some View {
        let bonus = session.bonus
        SettingsSection(title: "Бонусные модели") {
            if let bonus {
                if bonus.unlimited {
                    SettingsRow(title: "Дневной лимит", subtitle: "Без ограничений")
                } else if bonus.limit > 0 {
                    SettingsRow(
                        title: "Осталось сегодня",
                        subtitle: "\(Formatting.tokens(bonus.remaining)) из \(Formatting.tokens(bonus.limit)) токенов"
                    )
                }
                if !bonus.models.isEmpty {
                    SettingsDivider()
                    SettingsRow(title: "Моделей в бонусе", subtitle: "\(bonus.models.count)")
                }
                if !bonus.rankName.isEmpty {
                    SettingsDivider()
                    SettingsRow(title: "Ранг", subtitle: bonus.rankName)
                }
                if let resetsAt = bonus.resetsAt {
                    SettingsDivider()
                    SettingsRow(title: "Сброс лимита", subtitle: Self.resetFormatter.string(from: resetsAt))
                }
            } else {
                Text("Бонусные модели загружаются…")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
            }

            if let notice = model.accountNotice, !notice.isEmpty {
                SettingsDivider()
                Text(notice)
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.bonusError, !error.isEmpty {
                SettingsDivider()
                Text(error)
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if let bonus, !bonus.referralURL.isEmpty || !bonus.telegramReferralURL.isEmpty {
            SettingsSection(title: "Пригласить друзей") {
                if !bonus.referralURL.isEmpty {
                    referralRow(title: "Реферальная ссылка", url: bonus.referralURL)
                }
                if !bonus.referralURL.isEmpty && !bonus.telegramReferralURL.isEmpty {
                    SettingsDivider()
                }
                if !bonus.telegramReferralURL.isEmpty {
                    referralRow(title: "Telegram", url: bonus.telegramReferralURL)
                }
            }
        }

        HStack(spacing: 8) {
            GlassPillButton(
                title: model.checkInBusy ? "Отмечаю…" : "Чек ин",
                icon: model.checkInBusy ? nil : "calendar.badge.checkmark",
                kind: .accent,
                compact: true,
                isEnabled: !model.checkInBusy && model.bonusStatus?.checkedIn != true
            ) {
                Task { await model.checkInAccount() }
            }
            GlassPillButton(title: "Выйти из аккаунта", icon: "rectangle.portrait.and.arrow.right", kind: .plainDanger, compact: true) {
                Task {
                    await model.signOutAccount()
                    model.closeSettings()
                    dismiss()
                }
            }
            Spacer(minLength: 0)
        }

        PillFlowLayout(spacing: 8) {
            GlassPillButton(title: "Получить ключ", icon: "key.fill", kind: .plain, compact: true) {
                model.openExternal("https://melon.su/keys")
            }
            GlassPillButton(title: "Личный кабинет", icon: "person.crop.circle", kind: .plain, compact: true) {
                model.openExternal("https://melon.su/dashboard")
            }
        }
    }

    private func referralRow(title: String, url: String) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.glass(12.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                Text(url)
                    .font(.glassMono(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            GlassPillButton(title: "Копировать", icon: "doc.on.doc", kind: .plain, compact: true) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url, forType: .string)
                model.showToast("Реферальная ссылка скопирована", kind: .success)
            }
            GlassIconButton(icon: "arrow.up.right", navigation: .plain, size: 26, iconSize: 10, help: "Открыть ссылку") {
                model.openExternal(url)
            }
        }
    }

    private var signInPanel: some View {
        SettingsSection(title: "Вход") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Войдите по почте — ключ и бонусные модели подтянутся автоматически.")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                GlassPillButton(title: "Войти по почте", icon: "envelope.fill", kind: .accent, compact: true) {
                    model.closeSettings()
                    dismiss()
                    model.resetLogin()
                }
            }
        }
    }

    private static let resetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter
    }()

    // MARK: - General tab

    private var generalTab: some View {
        tabScroll {
            SettingsTabHeader(
                icon: "slider.horizontal.3",
                title: "Общие",
                subtitle: "Подключение, модель и интерфейс"
            )

            connectionPanel
            modelPanel
            interfacePanel
            agentPanel
            remotePanel
            updatePanel
            advancedPanel
            dataPanel
        }
    }

    private var dataPanel: some View {
        SettingsSection(title: "Данные и сеть") {
            VStack(alignment: .leading, spacing: 5) {
                Text("Данные приложения: \(model.dataDirectory.path)")
                Text("Резервные копии: harness.bak.1.json … harness.bak.3.json")
                Text("Запросы к модели: \(model.config.baseURL) — ваш ключ уходит только туда.")
                Text("melon.su: вход в аккаунт и каталог плагинов. GitHub Releases: обновления. Телеметрии в приложении нет.")
                Text("В архиве могут быть account.json, mcp.json и secrets.json с токенами и ключами (API-ключи также хранятся в macOS Keychain). Резервную копию можно защитить паролем (AES-256-GCM). Не отправляйте архив посторонним.")
                    .foregroundStyle(GlassTheme.accent.opacity(0.9))
                Text("Удалённое подключение работает по локальной сети без TLS — включайте только в доверенной сети.")
                HStack(spacing: 8) {
                    GlassPillButton(title: "Экспорт диагностики…", icon: "doc.text", kind: .glass, compact: true) {
                        model.exportDiagnostics()
                    }
                    GlassPillButton(title: "Резервная копия…", icon: "square.and.arrow.down", kind: .glass, compact: true) {
                        model.exportBackupPanel()
                    }
                    GlassPillButton(title: "Восстановить…", icon: "square.and.arrow.up", kind: .glass, compact: true) {
                        model.restoreBackupPanel()
                    }
                    GlassPillButton(title: "Открыть журнал", icon: "doc.text", kind: .glass, compact: true) {
                        model.openLogFile()
                    }
                }
                .padding(.top, 3)
            }
            .font(.glass(11))
            .foregroundStyle(GlassTheme.secondary)
            .lineSpacing(2.5)
            .textSelection(.enabled)
        }
    }

    private var keyIsSaved: Bool {
        !model.config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var keyIsFromAccount: Bool {
        keyIsSaved && model.accountSession != nil && model.config.apiKey == model.accountSession?.apiKey
    }

    private var connectionPanel: some View {
        SettingsSection(title: "Подключение") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    SettingsFieldLabel(title: "API-ключ")
                    Spacer(minLength: 6)
                    if keyIsFromAccount {
                        SettingsBadge(text: "ключ аккаунта", color: GlassTheme.green, icon: "person.fill")
                    } else if keyIsSaved {
                        SettingsBadge(text: "сохранён", color: GlassTheme.green, icon: "checkmark")
                    }
                    Button(showKey ? "Скрыть" : "Показать") {
                        showKey.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.glass(10.5, .medium))
                    .foregroundStyle(GlassTheme.secondary)
                }

                HStack(spacing: 6) {
                    Group {
                        if showKey {
                            TextField("sk-…", text: $apiKey)
                        } else {
                            SecureField("sk-…", text: $apiKey)
                        }
                    }
                    .textFieldStyle(.plain)
                    .font(.glassMono(11.5))
                    .foregroundStyle(GlassTheme.text)
                    .tint(GlassTheme.accent)

                    Button {
                        if let pasted = NSPasteboard.general.string(forType: .string) {
                            apiKey = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(GlassTheme.secondary)
                            .frame(width: 25, height: 25)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Вставить ключ из буфера")
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .settingsField(cornerRadius: 13)
            }

            connectionStatusRow

            HStack(spacing: 8) {
                GlassPillButton(
                    title: model.isSyncingModels ? "Проверяю…" : "Сохранить и проверить",
                    icon: model.isSyncingModels ? nil : "bolt.fill",
                    kind: .accent,
                    compact: true,
                    isEnabled: !model.isSyncingModels
                ) {
                    saveAndCheck()
                }

                if keyIsSaved {
                    GlassPillButton(
                        title: "Удалить ключ",
                        icon: "trash",
                        kind: .plain,
                        compact: true,
                        isEnabled: !model.isSyncingModels
                    ) {
                        model.disconnectIntegration()
                        apiKey = ""
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var connectionStatusRow: some View {
        switch model.connectionState {
        case .idle:
            if !keyIsSaved {
                statusLine(icon: "key.fill", color: GlassTheme.secondary, text: "Ключ ещё не добавлен")
            }
        case .checking:
            HStack(spacing: 8) {
                PulsingDots(width: 24)
                Text("Проверяю ключ и модели…")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
            }
        case .connected(let count, let latency, let fallback):
            statusLine(
                icon: "checkmark",
                color: GlassTheme.green,
                text: fallback
                    ? "API на связи · базовый список моделей (\(count))"
                    : "API на связи · моделей \(count) · \(latency) мс"
            )
        case .failed(let message):
            VStack(alignment: .leading, spacing: 2) {
                statusLine(icon: "exclamationmark", color: GlassTheme.red, text: "Не удалось подключиться", textColor: GlassTheme.red)
                Text(message)
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.leading, 20)
            }
        }
    }

    private func statusLine(icon: String, color: Color, text: String, textColor: Color = GlassTheme.secondary) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 12)
            Text(text)
                .font(.glass(11.5, .medium))
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveAndCheck() {
        Task {
            let state = await model.saveIntegration(apiKey: apiKey, baseURL: baseURL)
            if state.isConnected {
                apiKey = model.config.apiKey
                baseURL = model.config.melonBaseURL
                manualModelID = model.config.selectedModel
            }
        }
    }

    private var modelPanel: some View {
        SettingsSection(title: "Модель") {
            HStack(spacing: 10) {
                ZStack {
                    Circle().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
                    ModelBrandIcon(model: defaultModel, size: 20)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(defaultModel.title)
                        .font(.glass(12.5, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text("\(defaultModel.provider) · \(defaultModel.id)")
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)

                GlassPillButton(title: "Сменить", icon: "square.grid.2x2", kind: .plain, compact: true) {
                    showModelPopover.toggle()
                }
                .popover(isPresented: $showModelPopover, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                    ModelPickerPopover(setsDefault: true) {
                        showModelPopover = false
                    }
                    .environmentObject(model)
                    .preferredColorScheme(.dark)
                    .presentationBackground(.clear)
                }
            }

            SettingsDivider()

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Модель субагентов")
                        .font(.glass(12.5, .medium))
                        .foregroundStyle(GlassTheme.text)
                    Text(subagentModelSummary)
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)

                GlassPillButton(title: "Выбрать", icon: "square.grid.2x2", kind: .plain, compact: true) {
                    showSubagentPicker = true
                }
                .popover(isPresented: $showSubagentPicker, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                    ModelPickerPopover(setsDefault: true, subagent: true) {
                        showSubagentPicker = false
                    }
                    .environmentObject(model)
                    .preferredColorScheme(.dark)
                    .presentationBackground(.clear)
                }
            }
        }
    }

    private func useManualModel() {
        let id = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        model.modelPickerSetsDefault = true
        model.chooseModel(id, providerID: nil)
        model.modelPickerSetsDefault = false
        manualModelID = model.config.selectedModel
    }

    // MARK: - Interface

    private var interfacePanel: some View {
        SettingsSection(title: "Интерфейс") {
            SettingsRow(title: "Уведомления", subtitle: "Когда агент закончил в фоне") {
                GlassToggle(isOn: Binding(
                    get: { model.config.notificationsEnabled },
                    set: { model.config.notificationsEnabled = $0; model.save() }
                ))
            }

            SettingsDivider()

            SettingsRow(title: "Язык") {
                HStack(spacing: 6) {
                    ForEach(AppLanguage.allCases) { language in
                        let selected = model.config.language == language
                        Button(language.title) { model.setLanguage(language) }
                            .buttonStyle(.plain)
                            .font(.glass(11, selected ? .semibold : .regular))
                            .foregroundStyle(selected ? GlassTheme.text : GlassTheme.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .glassHairline(Capsule(), color: selected ? GlassTheme.hairlineStrong : GlassTheme.hairline)
                    }
                }
            }

            SettingsDivider()

            SettingsRow(title: "Картинки в модель", subtitle: "Vision-моделям — изображения, остальным — текст") {
                GlassToggle(isOn: Binding(
                    get: { model.config.sendImagesToModel },
                    set: { model.config.sendImagesToModel = $0; model.save() }
                ))
            }

            SettingsDivider()

            Text("Тёмная тема: приложение всегда использует тёмное оформление. При включённом в macOS «Уменьшении прозрачности» стеклянные поверхности становятся непрозрачными.")
                .font(.glass(10.5))
                .foregroundStyle(GlassTheme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var agentPanel: some View {
        SettingsSection(title: "Агент") {
            SettingsRow(title: "Инструменты", subtitle: "Файлы, терминал, браузер и субагенты") {
                GlassToggle(
                    isOn: Binding(
                        get: { model.config.toolsEnabled },
                        set: { model.setToolsEnabled($0) }
                    )
                )
            }

            SettingsDivider()

            SettingsRow(title: "Автопродолжение", subtitle: "Продолжать прерванные сессии при запуске") {
                GlassToggle(isOn: Binding(
                    get: { model.autoResumeEnabled },
                    set: { model.autoResumeEnabled = $0 }
                ))
            }

            SettingsDivider()

            SettingsRow(title: "LLM-сжатие контекста", subtitle: "Сжимать историю выбранной моделью; выключено — экстрактивная сводка") {
                GlassToggle(isOn: Binding(
                    get: { model.config.llmCompact },
                    set: { model.config.llmCompact = $0; model.save() }
                ))
            }
        }
    }

    private var remotePanel: some View {
        RemoteConnectionPanel()
    }

    private var updatePanel: some View {
        SettingsSection(title: "Обновления") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Melon Harness \(model.appUpdates.currentVersion)")
                        .font(.glass(12.5, .medium))
                        .foregroundStyle(GlassTheme.text)
                    Text("Обновления загружаются из GitHub Releases")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                GlassPillButton(
                    title: updateButtonTitle,
                    icon: updateButtonIcon,
                    kind: model.appUpdates.hasAvailableUpdate ? .accent : .plain,
                    compact: true,
                    isEnabled: !model.appUpdates.isBusy
                ) {
                    performUpdateAction()
                }
            }
            updateStatusContent
        }
    }

    private var updateButtonTitle: String {
        switch model.appUpdates.phase {
        case .checking: return "Проверяю…"
        case .working: return "Устанавливаю…"
        case .available(_, _): return "Обновить"
        case .failed: return "Повторить"
        default: return "Проверить"
        }
    }

    private var updateButtonIcon: String {
        switch model.appUpdates.phase {
        case .available(_, _): return "arrow.down.circle"
        case .failed: return "arrow.clockwise"
        default: return "arrow.clockwise"
        }
    }

    private func performUpdateAction() {
        if model.appUpdates.hasAvailableUpdate {
            model.installAppUpdate()
        } else {
            Task { await model.appUpdates.check(manual: true) }
        }
    }

    @ViewBuilder
    private var updateStatusContent: some View {
        switch model.appUpdates.phase {
        case .idle:
            EmptyView()
        case .checking:
            SettingsDivider()
            HStack(spacing: 8) {
                PulsingDots(width: 24)
                Text("Проверяю обновления…")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
            }
        case .upToDate(_):
            SettingsDivider()
            statusLine(icon: "checkmark", color: GlassTheme.green, text: "Установлена последняя версия")
        case .available(let version, let notes):
            SettingsDivider()
            VStack(alignment: .leading, spacing: 5) {
                statusLine(icon: "arrow.down.circle", color: GlassTheme.green, text: "Доступно обновление \(version)", textColor: GlassTheme.text)
                Text(notes)
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text("Приложение закроется, установит обновление и откроется заново.")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .working(let text):
            SettingsDivider()
            if let progress = model.appUpdates.download, progress.total > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(GlassTheme.accent)
                    Text(Self.updateBytes(progress.received) + " из " + Self.updateBytes(progress.total) + " · " + Self.updateBytes(Int64(max(0, progress.bytesPerSecond))) + "/с")
                        .font(.glass(10.5))
                        .foregroundStyle(GlassTheme.tertiary)
                        .monospacedDigit()
                }
            } else {
                HStack(spacing: 8) {
                    PulsingDots(width: 24)
                    Text(text)
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                }
            }
        case .failed(let message):
            SettingsDivider()
            VStack(alignment: .leading, spacing: 3) {
                statusLine(icon: "exclamationmark", color: GlassTheme.red, text: "Не удалось проверить обновления", textColor: GlassTheme.red)
                Text(message)
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private static func updateBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    private var advancedPanel: some View {
        SettingsDisclosure(title: "Дополнительно", subtitle: "Base URL, ID модели и прокси", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SettingsFieldLabel(title: "Base URL")
                    Spacer()
                    Button("Сбросить") {
                        baseURL = AppModel.normalizedBaseURL(model.config.melonBaseURL)
                    }
                    .buttonStyle(.plain)
                    .font(.glass(10.5, .medium))
                    .foregroundStyle(GlassTheme.tertiary)
                }

                TextField("https://api.melon.su/v1", text: $baseURL)
                    .textFieldStyle(.plain)
                    .font(.glassMono(11.5))
                    .foregroundStyle(GlassTheme.text)
                    .tint(GlassTheme.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .settingsField(cornerRadius: 12)
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "ID модели вручную")
                HStack(spacing: 6) {
                    TextField("например, deepseek-v4.1-flash-1214", text: $manualModelID)
                        .textFieldStyle(.plain)
                        .font(.glassMono(11))
                        .foregroundStyle(GlassTheme.text)
                        .tint(GlassTheme.accent)
                        .onSubmit {
                            useManualModel()
                        }
                    GlassPillButton(
                        title: "Использовать",
                        kind: .plain,
                        compact: true,
                        isEnabled: !manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        useManualModel()
                    }
                }
                .padding(.leading, 11)
                .padding(.trailing, 5)
                .padding(.vertical, 5)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: 0.5))
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "Прокси браузера")
                TextField("host:port или socks5://host:port", text: Binding(
                    get: { model.config.browserProxy },
                    set: { model.config.browserProxy = $0; model.browser.proxyAddress = $0 }
                ))
                .textFieldStyle(.plain)
                .font(.glassMono(11))
                .foregroundStyle(GlassTheme.text)
                .tint(GlassTheme.accent)
                .onSubmit { model.save() }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .settingsField(cornerRadius: 12)
            }
        }
    }

    private var subagentModelSummary: String {
        if model.config.subagentModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Как у чата · \(model.defaultModelInfo.title)"
        }
        let info = model.modelInfo(for: model.subagentSelection())
        if let pid = model.config.subagentProviderID, let provider = model.providerProfile(id: pid) {
            return "\(provider.name) · \(info.title)"
        }
        return "Melon API · \(info.title)"
    }
}

// MARK: - Sidebar row

private struct SettingsSidebarRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: SettingsTab
    let selected: Bool
    var showsUpdateDot: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(selected ? GlassTheme.text.opacity(0.92) : GlassTheme.secondary)
                    .frame(width: 18)
                Text(tab.title)
                    .font(.glass(12.5, selected ? .semibold : .medium))
                    .foregroundStyle(selected ? GlassTheme.text : GlassTheme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if showsUpdateDot {
                    Circle()
                        .fill(GlassTheme.accent)
                        .frame(width: 6, height: 6)
                        .help("Доступно обновление")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? GlassTheme.hairlineStrong : (hovering ? GlassTheme.hairline : Color.clear),
                        lineWidth: GlassTheme.hairlineWidth
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
    }
}

// MARK: - Shared settings fields

struct SettingsFieldLabel: View {
    let title: String
    var hint: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.glass(11.5, .medium))
                .foregroundStyle(GlassTheme.secondary)
            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsTextFieldBox: View {
    let placeholder: String
    @Binding var text: String
    var secure: Bool = false

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textFieldStyle(.plain)
        .font(.glassMono(11.5))
        .foregroundStyle(GlassTheme.text)
        .tint(GlassTheme.accent)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .settingsField(cornerRadius: 12)
    }
}

struct SettingsTextEditorBox: View {
    @Binding var text: String
    var height: CGFloat = 56

    var body: some View {
        TextEditor(text: $text)
            .font(.glassMono(11))
            .foregroundStyle(GlassTheme.text)
            .tint(GlassTheme.accent)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(height: height)
            .settingsField(cornerRadius: 12)
    }
}