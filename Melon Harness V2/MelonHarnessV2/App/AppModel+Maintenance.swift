import Foundation
import AppKit
import UniformTypeIdentifiers

// MARK: - Profiles, diagnostics, backups and composer drops

@MainActor
extension AppModel {
    // MARK: Provider profiles

    func saveProviderProfile(name rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            showToast("Введите название профиля", kind: .info)
            return
        }
        let profile = ProviderProfile(name: name, baseURL: config.baseURL, apiKey: config.apiKey)
        if let index = config.providers.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            var updated = profile
            updated.id = config.providers[index].id
            updated.models = config.providers[index].models
            updated.modelsLoadedAt = config.providers[index].modelsLoadedAt
            config.providers[index] = updated
        } else {
            config.providers.append(profile)
        }
        save()
        showToast("Профиль «\(name)» сохранён", kind: .success)
    }

    /// Adds or edits a custom OpenAI-compatible provider profile from the
    /// Providers tab. Returns nil and shows a toast when validation fails.
    @discardableResult
    func saveProviderProfile(id: UUID?, name rawName: String, baseURL rawBase: String, apiKey rawKey: String) -> ProviderProfile? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            showToast("Введите название провайдера", kind: .error)
            return nil
        }
        let base = AppModel.normalizedBaseURL(rawBase)
        guard AppModel.isValidBaseURL(base) else {
            showToast("Проверьте Base URL. Пример: https://api.example.com/v1", kind: .error)
            return nil
        }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            showToast("Введите API-ключ провайдера", kind: .error)
            return nil
        }
        var profile = ProviderProfile(name: name, baseURL: base, apiKey: key)
        if let id, let index = config.providers.firstIndex(where: { $0.id == id }) {
            profile.id = id
            let previous = config.providers[index]
            if AppModel.normalizedBaseURL(previous.baseURL).lowercased() == base.lowercased() {
                profile.models = previous.models
                profile.modelsLoadedAt = previous.modelsLoadedAt
            }
            config.providers[index] = profile
        } else {
            config.providers.append(profile)
        }
        normalizeSelections(forProvider: profile.id)
        save()
        showToast("Провайдер «\(name)» сохранён", kind: .success)
        return profile
    }

    /// Selects the provider's first enabled model as the default model.
    /// Providers are always active; this is only a convenience for scripts and
    /// the legacy profile action.
    func applyProviderProfile(_ id: UUID) async {
        guard let profile = config.providers.first(where: { $0.id == id }) else { return }
        if profile.models.isEmpty {
            _ = await refreshProviderModels(id)
        }
        guard let updated = config.providers.first(where: { $0.id == id }) else { return }
        guard let model = updated.models.first(where: { $0.enabled && $0.isChatLikely })
            ?? updated.models.first(where: \.enabled) else {
            showToast("У «\(updated.name)» нет выбранных моделей", kind: .info)
            return
        }
        config.selectedModel = model.id
        config.selectedProviderID = updated.id
        save()
        showToast("Провайдер «\(updated.name)» выбран: \(model.title)", kind: .success)
    }

    /// Switches the default selection back to the built-in Melon API catalog.
    @discardableResult
    func applyMelonProvider() async -> ConnectionState {
        config.selectedProviderID = nil
        if !config.models.contains(where: { $0.id == config.selectedModel }) {
            config.selectedModel = chooseDefaultModel(from: config.models)
        }
        save()
        return await refreshModels(silent: false)
    }

    func deleteProviderProfile(_ id: UUID) {
        let deleted = config.providers.first(where: { $0.id == id })
        config.providers.removeAll { $0.id == id }
        if config.selectedProviderID == id {
            config.selectedProviderID = nil
            if !config.models.contains(where: { $0.id == config.selectedModel }) {
                config.selectedModel = chooseDefaultModel(from: config.models)
            }
        }
        for index in threads.indices where threads[index].modelProviderID == id {
            threads[index].modelProviderID = nil
            if let modelID = threads[index].modelID, !config.models.contains(where: { $0.id == modelID }) {
                threads[index].modelID = nil
            }
        }
        if config.subagentProviderID == id {
            config.subagentProviderID = nil
            if !config.models.contains(where: { $0.id == config.subagentModel }) {
                config.subagentModel = ""
            }
        }
        save()
        if let deleted {
            showToast("Провайдер «\(deleted.name)» удалён", kind: .info)
        }
    }

    // MARK: Diagnostics

    /// Opens `harness.json` in the default editor, flushing pending saves first.
    func openConfigurationFile() {
        save()
        store.flush()
        let url = store.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            showToast("Файл конфигурации ещё не создан", kind: .error)
        }
    }

    /// Human-readable diagnostics without secrets (keys are never printed).
    func diagnosticsText() -> String {
        var lines: [String] = []
        lines.append("Melon Harness · диагностика")
        let formatter = ISO8601DateFormatter()
        lines.append("Дата: \(formatter.string(from: Date()))")
        lines.append("Приложение: \(CoreManifest.appVersion)")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Base URL: \(config.baseURL) · API-ключ: \(config.apiKey.isEmpty ? "не задан" : "задан (скрыт)")")
        lines.append("Модель: \(config.selectedModel) · моделей в каталоге: \(config.models.count) · профилей: \(config.providers.count)")
        if let session = accountSession {
            lines.append("Аккаунт: \(session.user.email) · бонус-лимит: \(bonusStatus?.limit ?? 0) · осталось: \(bonusStatus?.remaining ?? 0) · чек-ин: \(bonusStatus?.checkedIn == true ? "да" : "нет")")
        } else {
            lines.append("Аккаунт: вход не выполнен")
        }
        lines.append("Плагины включены: \(enabledPlugins().count) из \(PluginID.allCases.count)")
        lines.append("Чаты: \(threads.count) · проекты: \(projects.count) · субагенты: \(subagentRuns.count) · очередь: \(queuedPrompts.count)")
        lines.append("Терминал: сессий \(pty.sessions.count) · активная запущена: \(pty.isRunning ? "да" : "нет")")
        lines.append("Уведомления: \(config.notificationsEnabled ? "включены" : "выключены") · язык: \(config.language.rawValue)")
        lines.append("Подключение: \(connectionState.isConnected ? "на связи" : "нет связи")")
        lines.append("Данные приложения: \(dataDirectory.path)")
        lines.append("Резервные копии: " + ["harness.bak.1.json", "harness.bak.2.json", "harness.bak.3.json"].joined(separator: ", "))
        lines.append("Сеть: модель \(config.baseURL) · GitHub Releases (обновления) · melon.su (аккаунт, каталог плагинов)")
        lines.append("Ядро: \(CoreRegistry.manifest.version) · плагинов: \((CoreRegistry.manifest.plugins ?? []).count)")
        lines.append("Секреты: \(secrets.backendSummary)")
        lines.append("Журнал: \(LogService.shared.logURL.path)")
        lines.append("Размер harness.json: \(harnessFileSizeDescription())")
        lines.append("Запросов к модели: \(modelRequestCount) · ретраев: \(modelRetryCount) · таймаутов: \(modelTimeoutCount)")
        lines.append("Последние шаги агента:")
        lines.append(contentsOf: agentStepsDiagnostics())
        lines.append("Журнал (последние строки):")
        lines.append(LogService.shared.tail(15))
        lines.append("Подпись: \(signingSummary())")
        return lines.joined(separator: "\n")
    }

    private func signingSummary() -> String {
        let executable = Bundle.main.executableURL
        guard let executable else { return "неизвестно" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", "--verbose=2", executable.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "не удалось проверить"
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        if text.contains("Signature=adhoc") { return "ad-hoc (без Developer ID и нотаризации)" }
        if let authority = text.split(separator: "\n").first(where: { $0.contains("Authority=") }) {
            let name = String(authority).replacingOccurrences(of: "Authority=", with: "")
            return "\(name) · нотаризация: \(notarizationSummary())"
        }
        return text.contains("TeamIdentifier") ? "Developer ID / подписано" : "неизвестно"
    }

    private func notarizationSummary() -> String {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else { return "не применимо" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["stapler", "validate", "-q", appURL.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "не удалось проверить"
        }
        return process.terminationStatus == 0 ? "подтверждена" : "билет не найден"
    }

    func copyDiagnosticsToPasteboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnosticsText(), forType: .string)
        showToast("Диагностика скопирована", kind: .success)
    }

    /// Opens the rotating application log in the default viewer.
    func openLogFile() {
        if !LogService.shared.openLog() {
            showToast("Журнал пока пуст", kind: .info)
        }
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "melon-diagnostics.txt"
        panel.title = "Экспорт диагностики"
        panel.prompt = "Сохранить"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try diagnosticsText().write(to: url, atomically: true, encoding: .utf8)
            showToast("Диагностика сохранена", kind: .success)
        } catch {
            showToast("Не удалось сохранить диагностику: \(Formatting.errorText(error))", kind: .error)
        }
    }

    // MARK: Backup and restore

    private func backupItems() -> [URL] {
        let fm = FileManager.default
        let names = [
            "harness.json", "account.json", "mcp.json", "schedules.json",
            "team_tasks.json", "im.json", "im_transport.json", "lsp.json", "secrets.json"
        ]
        var items: [URL] = []
        for name in names {
            let url = dataDirectory.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { items.append(url) }
        }
        for folder in ["bundles", "plugins", "composer"] {
            let url = dataDirectory.appendingPathComponent(folder)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { items.append(url) }
        }
        return items
    }

    /// Asks for an optional backup password. Returns nil when the user cancels.
    private func promptBackupPassword(title: String, message: String, confirm: String, required: Bool) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Отмена")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = required ? "Пароль" : "Пароль (необязательно)"
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue
        if required && value.isEmpty { return nil }
        return value
    }

    /// Zips settings, account, MCP servers, schedules, plugins and bundles.
    /// A non-empty password encrypts the archive (AES-256-GCM, PBKDF2).
    @discardableResult
    func backupSettings(to url: URL, password: String = "") -> Bool {
        let items = backupItems()
        guard !items.isEmpty else {
            showToast("Нечего сохранять: файлов настроек ещё нет", kind: .info)
            return false
        }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("melon-backup-\(UUID().uuidString)", isDirectory: true)
        let rawZip = password.isEmpty ? url : fm.temporaryDirectory.appendingPathComponent("melon-backup-raw-\(UUID().uuidString).zip")
        defer {
            try? fm.removeItem(at: staging)
            if rawZip != url { try? fm.removeItem(at: rawZip) }
        }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for item in items {
                try? fm.copyItem(at: item, to: staging.appendingPathComponent(item.lastPathComponent))
            }
            try? fm.removeItem(at: rawZip)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", staging.path, rawZip.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                showToast("Не удалось создать архив", kind: .error)
                return false
            }
            if password.isEmpty {
                showToast("Резервная копия сохранена. В архиве могут быть токены — храните его безопасно", kind: .success)
                return true
            }
            let zip = try Data(contentsOf: rawZip)
            let encrypted = try BackupCrypto.encrypt(zip: zip, password: password)
            try? fm.removeItem(at: url)
            try encrypted.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            showToast("Зашифрованная резервная копия сохранена", kind: .success)
            return true
        } catch {
            showToast("Не удалось создать архив: \(Formatting.errorText(error))", kind: .error)
            return false
        }
    }

    /// Restores a plain or password-encrypted backup archive into the app
    /// data folder and reloads state.
    @discardableResult
    func restoreBackup(from url: URL, password: String = "") -> Bool {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("melon-restore-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            showToast("Не удалось подготовить восстановление", kind: .error)
            return false
        }
        var temporaryArchive: URL?
        var archiveURL = url
        do {
            let raw = try Data(contentsOf: url)
            if BackupCrypto.isEncrypted(raw) {
                guard !password.isEmpty else {
                    try? fm.removeItem(at: staging)
                    showToast("Архив зашифрован паролем — укажите пароль", kind: .error)
                    return false
                }
                do {
                    let zip = try BackupCrypto.decrypt(raw, password: password)
                    let temp = fm.temporaryDirectory.appendingPathComponent("melon-restore-\(UUID().uuidString).zip")
                    try zip.write(to: temp, options: .atomic)
                    temporaryArchive = temp
                    archiveURL = temp
                } catch {
                    try? fm.removeItem(at: staging)
                    showToast(Formatting.errorText(error), kind: .error)
                    return false
                }
            }
        } catch {
            try? fm.removeItem(at: staging)
            showToast("Не удалось прочитать архив: \(Formatting.errorText(error))", kind: .error)
            return false
        }
        defer { if let temporaryArchive { try? fm.removeItem(at: temporaryArchive) } }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archiveURL.path, staging.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            try? fm.removeItem(at: staging)
            showToast("Не удалось открыть архив: \(Formatting.errorText(error))", kind: .error)
            return false
        }
        guard process.terminationStatus == 0 else {
            try? fm.removeItem(at: staging)
            showToast("Архив не распознан", kind: .error)
            return false
        }
        // Validate the backup before touching the live data folder: a damaged
        // archive must not wipe projects, chats and settings.
        let stagedHarness = staging.appendingPathComponent("harness.json")
        if fm.fileExists(atPath: stagedHarness.path) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let data = try? Data(contentsOf: stagedHarness),
                  (try? decoder.decode(PersistedData.self, from: data)) != nil else {
                try? fm.removeItem(at: staging)
                showToast("Архив повреждён: harness.json не читается", kind: .error)
                return false
            }
        }
        let names = [
            "harness.json", "account.json", "mcp.json", "schedules.json",
            "team_tasks.json", "im.json", "im_transport.json", "lsp.json", "secrets.json"
        ]
        var restored = 0
        for name in names {
            let source = staging.appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path) else { continue }
            let dest = dataDirectory.appendingPathComponent(name)
            try? fm.removeItem(at: dest)
            do {
                try fm.copyItem(at: source, to: dest)
                restored += 1
            } catch {
                continue
            }
        }
        for folder in ["bundles", "plugins", "composer"] {
            let source = staging.appendingPathComponent(folder, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let dest = dataDirectory.appendingPathComponent(folder, isDirectory: true)
            try? fm.removeItem(at: dest)
            if (try? fm.copyItem(at: source, to: dest)) != nil { restored += 1 }
        }
        try? fm.removeItem(at: staging)
        guard restored > 0 else {
            showToast("В архиве нет файлов Melon Harness", kind: .error)
            return false
        }
        reloadAfterRestore()
        showToast("Настройки восстановлены из копии", kind: .success)
        return true
    }

    /// Reloads persisted state from disk after restoring a backup.
    func reloadAfterRestore() {
        let persisted = store.load()
        var loadedConfig = persisted.config
        secrets.hydrate(config: &loadedConfig)
        _ = AppModel.migrateProviderConfiguration(&loadedConfig)
        config = loadedConfig
        projects = persisted.state.projects
        threads = persisted.state.threads.map { thread in
            var updated = thread
            updated.messages = AppModel.mergeAssistantRuns(thread.messages)
            AppModel.repairInterruptedRun(&updated)
            updated.todos = AppModel.settleIdleTodos(updated.todos)
            return updated
        }
        selectedProjectID = persisted.state.selectedProjectID
        selectedThreadID = persisted.state.selectedThreadID
        subagentRuns = (persisted.state.subagentRuns ?? []).map { run in
            var updated = run
            if updated.status == .running {
                updated.status = .cancelled
                updated.errorNotice = "Приложение было закрыто до завершения."
                updated.finishedAt = updated.finishedAt ?? Date()
            }
            return updated
        }
        if let stored = account.restore() {
            accountSession = stored
            authPhase = .signedIn
        } else {
            accountSession = nil
            authPhase = .signedOut
        }
        connectionState = config.apiKey.isEmpty ? .idle : .checking
        if !config.apiKey.isEmpty {
            Task { [weak self] in await self?.refreshModels(silent: true) }
        }
        if !config.providers.isEmpty {
            Task { [weak self] in await self?.refreshProvidersMissingModels() }
        }
    }

    func exportBackupPanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "melon-harness-backup.zip"
        panel.title = "Резервная копия настроек"
        panel.prompt = "Сохранить"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let password = promptBackupPassword(
            title: "Защитить архив паролем?",
            message: "Оставьте поле пустым, чтобы сохранить обычный ZIP.",
            confirm: "Сохранить",
            required: false
        ) else { return }
        _ = backupSettings(to: url, password: password)
    }

    func restoreBackupPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip]
        panel.title = "Восстановить из резервной копии"
        panel.prompt = "Восстановить"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var password = ""
        if let raw = try? Data(contentsOf: url), BackupCrypto.isEncrypted(raw) {
            guard let entered = promptBackupPassword(
                title: "Архив зашифрован",
                message: "Введите пароль, указанный при создании резервной копии.",
                confirm: "Восстановить",
                required: true
            ) else { return }
            password = entered
        }
        _ = restoreBackup(from: url, password: password)
    }

    // MARK: Drag and drop

    /// Attaches files dropped onto the composer; returns how many were added.
    @discardableResult
    func addDroppedComposerFiles(_ urls: [URL]) -> Int {
        let before = composerAttachments.count
        addComposerAttachments(paths: urls.map(\.path))
        return composerAttachments.count - before
    }

    /// Collects file URLs from drag-and-drop item providers on the main queue.
    nonisolated static func collectDroppedURLs(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        let identifier = UTType.fileURL.identifier
        for provider in providers where provider.hasItemConformingToTypeIdentifier(identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
                    url = URL(string: text)
                } else if let value = item as? URL {
                    url = value
                } else if let value = item as? NSURL {
                    url = value as URL
                }
                if let url {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            completion(urls)
        }
    }
}
