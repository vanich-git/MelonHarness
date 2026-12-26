import Foundation
import AppKit

// MARK: - Checks for the full-audit fixes

@MainActor
extension AppModel {
    /// Self-test checks for R1–R19 (summary compaction, images to the model,
    /// Keychain, PTY tabs, message search, plan mode, goals, subagents,
    /// skills, localization, drag and drop, notifications, profiles,
    /// diagnostics, backups and quota errors).
    func runAuditFixChecks(check: (Bool, String) -> Void) async {
        let fm = FileManager.default
        let projectURL = LaunchOptions.current.projectPath.map { URL(fileURLWithPath: $0) } ?? defaultWorkspaceURL

        // Sidebar header: greeting by time of day, account name, slice bites.
        let calendar = Calendar.current
        let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
        let daytime = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: Date()) ?? Date()
        let evening = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: Date()) ?? Date()
        let night = calendar.date(bySettingHour: 2, minute: 0, second: 0, of: Date()) ?? Date()
        check(Formatting.greeting(for: morning) == "Доброе утро,", "Шапка: утреннее приветствие")
        check(Formatting.greeting(for: daytime) == "Добрый день,", "Шапка: дневное приветствие")
        check(Formatting.greeting(for: evening) == "Добрый вечер,", "Шапка: вечернее приветствие")
        check(Formatting.greeting(for: night) == "Доброй ночи,", "Шапка: ночное приветствие")
        let previousSession = accountSession
        let headerUser = AccountUser(
            id: 7,
            username: "mail_tester",
            displayName: "Иван",
            email: "tester@melon.su",
            role: 1,
            group: "default",
            quota: 0,
            usedQuota: 0
        )
        accountSession = AccountSession(
            accessToken: "x",
            accessExpiresAt: nil,
            refreshToken: nil,
            cookies: [:],
            user: headerUser,
            sessionID: nil,
            bonus: nil,
            apiKey: nil,
            savedAt: Date()
        )
        check(headerRemainingLabel == "—" && headerSpentPercent == 0, "Долька: без данных Free не подменяем лимит контекстом чата")
        check(displayName == "Иван", "Шапка: показывается имя аккаунта")
        var unlimitedBonus = BonusStatus()
        unlimitedBonus.unlimited = true
        unlimitedBonus.limit = 30_000_000
        unlimitedBonus.remaining = 29_000_000
        unlimitedBonus.used = 1_000_000
        accountSession = AccountSession(
            accessToken: "x",
            accessExpiresAt: nil,
            refreshToken: nil,
            cookies: [:],
            user: headerUser,
            sessionID: nil,
            bonus: unlimitedBonus,
            apiKey: nil,
            savedAt: Date()
        )
        check(headerRemainingLabel == "∞" && headerRemainingPercent == 100 && headerSpentPercent == 0 && headerRemainingHelp.contains("Безлимитный"), "Долька: безлимитный доступ — целая долька и ∞, а не остаток контекста")
        accountSession = previousSession
        var finiteBonus = BonusStatus()
        finiteBonus.limit = 1000
        finiteBonus.remaining = 250
        check(finiteBonus.limitRemainingPercent == 25 && finiteBonus.limitSpentPercent == 75 && finiteBonus.limitLabel == "25%", "Долька: конечный лимит — остаток в процентах и надкусы по лимиту")
        let noLimitBonus = BonusStatus()
        check(noLimitBonus.limitRemainingPercent == nil && noLimitBonus.limitLabel == "—", "Долька: без дневного лимита — прочерк")
        let slots = 0..<MelonSliceView.biteSlots
        check(slots.allSatisfy { MelonSliceView.biteDepth(for: 0, slot: $0) == 0 }, "Долька: 0% — целая")
        check(MelonSliceView.biteDepth(for: 5, slot: 3) > MelonSliceView.biteDepth(for: 5, slot: 0), "Долька: первый надкус по центру")
        check(MelonSliceView.biteDepth(for: 50, slot: 3) == 0.5, "Долька: половина глубины при расходе 50%")
        check(slots.allSatisfy { MelonSliceView.biteDepth(for: 100, slot: $0) == 1 }, "Долька: на нуле остаётся корка")
        check(slots.allSatisfy { i in
            (0..<100).allSatisfy { p in
                MelonSliceView.biteDepth(for: Double(p), slot: i) <= MelonSliceView.biteDepth(for: Double(p + 1), slot: i)
            }
        }, "Долька: глубина надкусов не уменьшается при расходе Free")

        let savedInspector = (rightTabs, selectedRightTabID, rightBarVisible, activePane)
        rightTabs = []
        selectedRightTabID = nil
        rightBarVisible = false
        toggleRightBar()
        check(rightBarVisible && selectedRightTab != nil, "Правая панель: первый показ открывает вкладку")
        openProjectDetails()
        let detailsID = selectedRightTabID
        toggleRightBar()
        check(!rightBarVisible && selectedRightTabID == detailsID, "Правая панель: скрытие сохраняет выбор")
        toggleRightBar()
        check(rightBarVisible && selectedRightTabID == detailsID && selectedRightTabKind == .project, "Правая панель: повторный показ возвращает выбранную вкладку")
        (rightTabs, selectedRightTabID, rightBarVisible, activePane) = savedInspector

        // R1: summary compaction.
        var summaryThread = ChatThread(title: "Сводка", projectID: selectedProjectID)
        summaryThread.messages = [
            ChatMessage(role: .user, text: "Сделай отчёт по продажам"),
            ChatMessage(role: .assistant, text: "Готово: отчёт собран."),
            ChatMessage(role: .user, text: "Добавь график"),
            ChatMessage(role: .assistant, text: "Готово: график добавлен.")
        ]
        threads.insert(summaryThread, at: 0)
        selectThread(summaryThread.id)
        compactActiveThread()
        let compacted = threads.first(where: { $0.id == summaryThread.id })
        check(
            compacted?.summary?.contains("Сделай отчёт по продажам") == true
                && compacted?.summary?.contains("Готово: отчёт собран.") == true,
            "R1: «Компакт» сохраняет сводку старых ходов"
        )
        check(
            compacted?.summary?.contains("Добавь график") == false,
            "R1: сводка не включает последний ход"
        )
        let compactedRequestMessages = apiMessages(for: compacted ?? summaryThread)
        let compactedSystem = compactedRequestMessages.first?["content"] as? String ?? ""
        check(compactedSystem.contains("Сводка предыдущих ходов"), "R1: сводка попадает в системный промпт")
        deleteThread(summaryThread.id)

        // Auto-compaction: a long history is summarised on the fly.
        var autoThread = ChatThread(title: "Авто-сводка", projectID: selectedProjectID, modelID: "mock-tool-model")
        var autoMessages: [ChatMessage] = []
        for turn in 0..<12 {
            autoMessages.append(ChatMessage(role: .user, text: "Авто-вопрос \(turn): " + String(repeating: "а", count: 20_000)))
            autoMessages.append(ChatMessage(role: .assistant, text: "Авто-ответ \(turn): " + String(repeating: "б", count: 20_000)))
        }
        autoThread.messages = autoMessages
        let autoRequest = apiMessages(for: autoThread)
        let autoSystem = autoRequest.first?["content"] as? String ?? ""
        check(autoSystem.contains("авто-сжатие"), "R1: авто-сводка появляется для большой истории")
        check(autoSystem.contains("Авто-вопрос 0"), "R1: авто-сводка помнит старые запросы")

        // R2: images to the model.
        let pixelBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="
        let visionURL = projectURL.appendingPathComponent("selftest-vision.png")
        if let data = Data(base64Encoded: pixelBase64) { try? data.write(to: visionURL) }
        let imageAttachment = ChatAttachment(
            name: "selftest-vision.png",
            path: visionURL.path,
            size: 70,
            kind: "image"
        )
        var visionThread = ChatThread(title: "Картинка", projectID: selectedProjectID, modelID: "gpt-6-vision-test")
        visionThread.messages = [ChatMessage(role: .user, text: "Что на картинке?", attachments: [imageAttachment])]
        let visionRequest = apiMessages(for: visionThread)
        let visionContent = visionRequest.first(where: { $0["role"] as? String == "user" })?["content"] as? [[String: Any]]
        let visionHasImage = visionContent?.contains(where: { ($0["type"] as? String) == "image_url" }) == true
        check(visionHasImage, "R2: vision-модель получает картинку частями image_url")
        var textThread = visionThread
        textThread.modelID = "mock-tool-model"
        let textRequest = apiMessages(for: textThread)
        let textMessage = textRequest.first(where: { $0["role"] as? String == "user" })?["content"] as? String ?? ""
        check(textMessage.contains("OCR"), "R2: текстовая модель получает OCR-текст картинки")
        try? fm.removeItem(at: visionURL)

        // R3: Keychain for the refresh token.
        let keychainProbe = "selftest-refresh-\\(UUID().uuidString)"
        KeychainStore.set(keychainProbe, account: "selftest")
        check(KeychainStore.get(account: "selftest") == keychainProbe, "R3: Keychain хранит refresh-токен")
        KeychainStore.remove(account: "selftest")
        check(KeychainStore.get(account: "selftest") == nil, "R3: Keychain удаляет refresh-токен")

        // R4: PTY tabs.
        let ptyA = projectURL.appendingPathComponent("selftest-pty-a", isDirectory: true)
        let ptyB = projectURL.appendingPathComponent("selftest-pty-b", isDirectory: true)
        try? fm.createDirectory(at: ptyA, withIntermediateDirectories: true)
        try? fm.createDirectory(at: ptyB, withIntermediateDirectories: true)
        let tabA = pty.newSession(in: ptyA, title: "A", start: true)
        let tabB = pty.newSession(in: ptyB, title: "B", start: true)
        check(pty.sessions.count >= 2 && pty.active?.id == tabB.id, "R4: создаются отдельные PTY-вкладки")
        let tabDeadline = Date().addingTimeInterval(8)
        while (!tabA.output.contains("%") || !tabB.output.contains("%")) && Date() < tabDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        tabA.send("pwd")
        tabB.send("pwd")
        let pwdDeadline = Date().addingTimeInterval(8)
        while (!tabA.output.contains("selftest-pty-a") || !tabB.output.contains("selftest-pty-b")) && Date() < pwdDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(tabA.output.contains("selftest-pty-a") && tabB.output.contains("selftest-pty-b"), "R4: каждая PTY-вкладка работает в своей папке")
        pty.selectSession(tabA.id)
        check(pty.active?.id == tabA.id && pty.output == tabA.output, "R4: активная вкладка переключается")
        pty.closeSession(tabB.id)
        check(pty.sessions.contains(where: { $0.id == tabB.id }) == false, "R4: PTY-вкладка закрывается")
        pty.closeSession(tabA.id)
        let restoredTabs = PTYTerminal()
        restoredTabs.restore([
            TerminalSessionInfo(title: "A", directory: ptyA.path),
            TerminalSessionInfo(title: "B", directory: ptyB.path)
        ])
        check(restoredTabs.sessions.count == 2 && !restoredTabs.isRunning, "R4: вкладки терминала восстанавливаются без запуска оболочки")
        try? fm.removeItem(at: ptyA)
        try? fm.removeItem(at: ptyB)

        // R5: message search.
        var searchThread = ChatThread(title: "Поиск", projectID: selectedProjectID)
        let searchMessage = ChatMessage(role: .user, text: "Найди меня: ПОИСК-МАРКЕР-42 в тексте")
        searchThread.messages = [searchMessage]
        threads.insert(searchThread, at: 0)
        let found = searchMessages("ПОИСК-МАРКЕР-42")
        check(
            found.contains(where: { $0.threadID == searchThread.id && $0.messageID == searchMessage.id && $0.snippet.contains("ПОИСК-МАРКЕР-42") }),
            "R5: поиск находит сообщение по тексту"
        )
        openMessage(threadID: searchThread.id, messageID: searchMessage.id)
        check(selectedThreadID == searchThread.id && scrollMessageID == searchMessage.id, "R5: клик открывает чат и прокручивает к сообщению")
        scrollMessageID = nil
        deleteThread(searchThread.id)

        // R6: real plan mode.
        var planThread = ChatThread(title: "План", projectID: selectedProjectID)
        planThread.messages = [ChatMessage(role: .user, text: "Спланируй задачу")]
        threads.insert(planThread, at: 0)
        selectThread(planThread.id)
        config.planMode = true
        let planNames = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(
            planNames.contains("read") && !planNames.contains("write") && !planNames.contains("bash"),
            "R6: в режиме плана мутирующие инструменты скрыты"
        )
        check(isPlanApprovalPending, "R6: режим плана ждёт утверждения")
        approveActivePlan(run: false)
        let approvedNames = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(
            approvedNames.contains("write") && approvedNames.contains("bash") && !isPlanApprovalPending,
            "R6: после утверждения плана инструменты записи возвращаются"
        )
        setPlanMode(false)
        check(!config.planMode, "R6: режим плана выключается")
        deleteThread(planThread.id)

        // R7: goals.
        let goalThread = ChatThread(title: "Цель", projectID: selectedProjectID)
        threads.insert(goalThread, at: 0)
        selectThread(goalThread.id)
        setGoal("Выпустить релиз 2.0")
        let goalPrompt = systemPrompt(project: activeProject ?? defaultWorkspaceProject, thread: activeThread ?? goalThread)
        check(goalPrompt.contains("Цель пользователя в этом чате: Выпустить релиз 2.0"), "R7: цель попадает в системный промпт")
        completeGoal()
        check(activeThread?.goalDone == true, "R7: цель отмечается выполненной")
        clearGoal()
        check(activeThread?.goal == nil, "R7: цель убирается")
        deleteThread(goalThread.id)

        // R8: subagent model and persistence.
        config.subagentModel = "mock-plain-model"
        check(subagentModelID() == "mock-plain-model", "R8: субагент берёт модель из настроек")
        check(subagentModelID(requested: "mock-tool-model") == "mock-tool-model", "R8: субагент уважает явную модель")
        config.subagentModel = ""
        let fakeRun = SubagentRun(
            id: UUID(),
            parentThreadID: nil,
            name: "persist",
            description: "Проверка сохранения",
            prompt: "Ничего не делать",
            modelID: "mock-tool-model",
            status: .completed,
            messages: [ChatMessage(role: .user, text: "Проверка сохранения")],
            finishedAt: Date()
        )
        subagentRuns.append(fakeRun)
        save()
        store.flush()
        let reloaded = store.load()
        check(reloaded.state.subagentRuns?.contains(where: { $0.id == fakeRun.id }) == true, "R8: прогоны субагентов сохраняются в harness.json")
        subagentRuns.removeAll { $0.id == fakeRun.id }
        save()

        // R9: skill installation.
        let skillSource = fm.temporaryDirectory.appendingPathComponent("melon-skill-src-\\(UUID().uuidString)", isDirectory: true)
        let skillRoot = fm.temporaryDirectory.appendingPathComponent("melon-skill-root-\\(UUID().uuidString)", isDirectory: true)
        let skillRootZip = fm.temporaryDirectory.appendingPathComponent("melon-skill-root-zip-\\(UUID().uuidString)", isDirectory: true)
        let skillFile = skillSource.appendingPathComponent("SKILL.md")
        try? fm.createDirectory(at: skillSource, withIntermediateDirectories: true)
        try? "---\nname: selftest-skill\ndescription: Проверка установки\n---\n\n# Selftest\n".write(to: skillFile, atomically: true, encoding: .utf8)
        do {
            let installed = try SkillRegistry.install(from: skillSource, into: skillRoot)
            check(installed == "selftest-skill", "R9: навык устанавливается из папки")
            check(fm.fileExists(atPath: skillRoot.appendingPathComponent("selftest-skill/SKILL.md").path), "R9: SKILL.md оказывается в папке навыков")
            let installedAgain = try SkillRegistry.install(from: skillSource, into: skillRoot)
            check(installedAgain == "selftest-skill", "R9: повторная установка обновляет навык")
            let zipURL = fm.temporaryDirectory.appendingPathComponent("selftest-skill-\\(UUID().uuidString).zip")
            let zipProcess = Process()
            zipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            zipProcess.arguments = ["-c", "-k", "--keepParent", skillSource.path, zipURL.path]
            try zipProcess.run()
            zipProcess.waitUntilExit()
            let installedZip = try SkillRegistry.install(from: zipURL, into: skillRootZip)
            check(installedZip == "selftest-skill" && fm.fileExists(atPath: skillRootZip.appendingPathComponent("selftest-skill/SKILL.md").path), "R9: навык устанавливается из ZIP")
            try? fm.removeItem(at: zipURL)
        } catch {
            check(false, "R9: установка навыка: \\(Formatting.errorText(error))")
        }
        try? fm.removeItem(at: skillSource)
        try? fm.removeItem(at: skillRoot)
        try? fm.removeItem(at: skillRootZip)

        // R10: localization dictionary.
        check(L10n.t("Утвердить план", language: .en) == "Approve plan", "R10: английские строки новых элементов")
        check(L10n.t("Навыки", language: .en) == "Skills", "R10: раздел навыков переведён")
        check(L10n.t("Чек Ин", language: .en) == "Check In", "R10: «Чек Ин» переведён")

        // R11: drag and drop into the composer.
        clearComposerAttachments()
        if fm.fileExists(atPath: projectURL.appendingPathComponent("selftest-attachment.txt").path) {
            let dropped = addDroppedComposerFiles([projectURL.appendingPathComponent("selftest-attachment.txt")])
            check(dropped == 1, "R11: файл из drag & drop прикрепляется к композеру")
        } else {
            let droppedURL = projectURL.appendingPathComponent("selftest-drop.txt")
            try? "drop".write(to: droppedURL, atomically: true, encoding: .utf8)
            let dropped = addDroppedComposerFiles([droppedURL])
            check(dropped == 1, "R11: файл из drag & drop прикрепляется к композеру")
            clearComposerAttachments()
            try? fm.removeItem(at: droppedURL)
        }
        clearComposerAttachments()

        // R12: notifications, dock badge and per-chat mute.
        var mutedThread = ChatThread(title: "Без звука", projectID: nil)
        mutedThread.muted = true
        check(notificationsEnabled(for: mutedThread) == false, "R12: чат можно заглушить")
        config.notificationsEnabled = true
        check(notificationsEnabled(for: ChatThread(title: "Обычный", projectID: nil)) == true, "R12: обычный чат получает уведомления")
        addDockBadge()
        check(dockBadgeCount >= 1, "R12: бейдж в доке считает фоновые завершения")
        clearDockBadge()
        check(dockBadgeCount == 0, "R12: бейдж в доке сбрасывается при активации")

        // R13: syntax highlighting in the editor.
        let highlighted = SyntaxHighlighter.colorize("// comment\nlet x = 1\n", language: "swift")
        check(highlighted.string == "// comment\nlet x = 1\n", "R13: подсветка не меняет текст файла")
        let source = "// comment\nlet x = 1\n" as NSString
        let commentRange = source.range(of: "// comment")
        let keywordRange = source.range(of: "let")
        let commentColor = highlighted.attribute(.foregroundColor, at: commentRange.location, effectiveRange: nil) as? NSColor
        let keywordColor = highlighted.attribute(.foregroundColor, at: keywordRange.location, effectiveRange: nil) as? NSColor
        check(
            commentColor != nil && keywordColor != nil && !(commentColor?.isEqual(keywordColor) ?? true),
            "R13: подсветка различает комментарии и ключевые слова"
        )

        // R16: browser downloads get unique names.
        let dlDir = fm.temporaryDirectory.appendingPathComponent("melon-dl-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dlDir, withIntermediateDirectories: true)
        try? "one".write(to: dlDir.appendingPathComponent("report.pdf"), atomically: true, encoding: .utf8)
        let secondDestination = BrowserDownloads.destination(for: "report.pdf", in: dlDir)
        check(secondDestination.lastPathComponent == "report-2.pdf", "R16: скачанный файл не перезаписывает существующий")
        let cleanDestination = BrowserDownloads.destination(for: "fresh.txt", in: dlDir)
        check(cleanDestination.lastPathComponent == "fresh.txt", "R16: новое имя загрузки сохраняется")
        try? fm.removeItem(at: dlDir)

        // R17: provider profiles.
        let savedBase = config.baseURL
        let savedKey = config.apiKey
        let savedSelectedProvider = config.selectedProviderID
        let savedSelectedModel = config.selectedModel
        saveProviderProfile(name: "Selftest profile")
        let profile = config.providers.first(where: { $0.name == "Selftest profile" })
        check(profile?.baseURL == config.baseURL, "R17: профиль провайдера сохраняется")
        if let profile {
            saveProviderModels(id: profile.id, models: [ProviderModelConfig(id: "mock-profile-model", enabled: true)])
            await applyProviderProfile(profile.id)
            check(
                config.selectedProviderID == profile.id && config.selectedModel == "mock-profile-model"
                    && config.baseURL == savedBase && config.apiKey == savedKey,
                "R17: профиль выбирает модель провайдера без подмены Melon API"
            )
            deleteProviderProfile(profile.id)
        }
        check(config.providers.contains(where: { $0.name == "Selftest profile" }) == false, "R17: профиль удаляется")
        config.selectedProviderID = savedSelectedProvider
        config.selectedModel = savedSelectedModel
        config.baseURL = savedBase
        config.apiKey = savedKey
        save()

        // R18: diagnostics and backups.
        let diagnostics = diagnosticsText()
        check(diagnostics.contains("Melon Harness") && diagnostics.contains(CoreManifest.appVersion), "R18: диагностика содержит версии")
        check(!diagnostics.contains("test-key"), "R18: диагностика не печатает API-ключ")
        check(
            diagnostics.contains("Данные приложения: ")
                && diagnostics.contains("Резервные копии: harness.bak.1.json, harness.bak.2.json, harness.bak.3.json"),
            "S-09: диагностика показывает папку данных и резервные копии"
        )
        check(
            diagnostics.contains("Сеть: модель ") && diagnostics.contains("Подпись: "),
            "S-09: диагностика сообщает сетевые запросы и статус подписи"
        )
        check(
            errorAssistantText(for: URLError(.timedOut)).contains("таймаут 90"),
            "S-08: ошибка таймаута объясняет ожидание ответа"
        )
        check(
            errorAssistantText(for: URLError(.notConnectedToInternet)).contains("Соединение с API прервано"),
            "S-08: ошибка сети объясняет обрыв соединения"
        )

        // S-09: rotating backups and recovery from a corrupt harness.json.
        let rotationDir = fm.temporaryDirectory.appendingPathComponent("selftest-store-\(UUID().uuidString)", isDirectory: true)
        let rotationStore = Store(directory: rotationDir)
        for index in 1...4 {
            var payload = PersistedData()
            payload.state.projects = [Project(name: "p\(index)", path: "/tmp/p\(index)")]
            rotationStore.save(payload)
            rotationStore.flush()
        }
        func backupProjectName(_ number: Int) -> String? {
            let url = rotationDir.appendingPathComponent("harness.bak.\(number).json")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? decoder.decode(PersistedData.self, from: data) else { return nil }
            return decoded.state.projects.first?.name
        }
        check(
            backupProjectName(1) == "p3" && backupProjectName(2) == "p2" && backupProjectName(3) == "p1",
            "S-09: хранилище хранит три ротационные резервные копии"
        )
        try? Data("{broken".utf8).write(to: rotationDir.appendingPathComponent("harness.json"))
        let recoveredStore = Store(directory: rotationDir)
        let recoveredData = recoveredStore.load()
        check(recoveredData.state.projects.first?.name == "p3", "S-09: повреждённый harness.json восстанавливается из свежей копии")
        check(
            recoveredStore.recoveryNotice?.contains("Восстановлена резервная копия harness.bak.1.json") == true,
            "S-09: восстановление показывает уведомление"
        )
        let corruptFiles = (try? fm.contentsOfDirectory(atPath: rotationDir.path))?.filter { $0.hasPrefix("harness.corrupt-") } ?? []
        check(corruptFiles.count == 1, "S-09: повреждённый файл сохраняется рядом")
        try? fm.removeItem(at: rotationDir)
        let backupURL = fm.temporaryDirectory.appendingPathComponent("selftest-backup-\\(UUID().uuidString).zip")
        let preparedBackup = backupSettings(to: backupURL)
        check(preparedBackup && fm.fileExists(atPath: backupURL.path), "R18: резервная копия создаётся")
        let inspectDir = fm.temporaryDirectory.appendingPathComponent("selftest-backup-check-\\(UUID().uuidString)", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", backupURL.path, inspectDir.path]
        try? unzip.run()
        unzip.waitUntilExit()
        check(fm.fileExists(atPath: inspectDir.appendingPathComponent("harness.json").path), "R18: в архиве есть harness.json")
        try? fm.removeItem(at: backupURL)
        try? fm.removeItem(at: inspectDir)

        // Corrupted backup must not overwrite current projects and chats.
        let corruptSource = fm.temporaryDirectory.appendingPathComponent("selftest-corrupt-\(UUID().uuidString)", isDirectory: true)
        let corruptBackup = fm.temporaryDirectory.appendingPathComponent("selftest-corrupt-\(UUID().uuidString).zip")
        try? fm.createDirectory(at: corruptSource, withIntermediateDirectories: true)
        try? "{not valid harness".write(to: corruptSource.appendingPathComponent("harness.json"), atomically: true, encoding: .utf8)
        let corruptZip = Process()
        corruptZip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        corruptZip.arguments = ["-c", "-k", "--sequesterRsrc", corruptSource.path, corruptBackup.path]
        try? corruptZip.run()
        corruptZip.waitUntilExit()
        let threadsBeforeCorrupt = threads.count
        let projectsBeforeCorrupt = projects.count
        let restoredCorrupt = restoreBackup(from: corruptBackup)
        check(!restoredCorrupt && threads.count == threadsBeforeCorrupt && projects.count == projectsBeforeCorrupt, "R18: повреждённый архив не затирает текущие данные")
        try? fm.removeItem(at: corruptSource)
        try? fm.removeItem(at: corruptBackup)

        // Tolerant decoding: missing storage keys fall back to defaults.
        let minimalState = try? JSONDecoder().decode(StoredState.self, from: Data("{}".utf8))
        let minimalPersisted = try? JSONDecoder().decode(PersistedData.self, from: Data("{}".utf8))
        check(minimalState != nil && minimalPersisted != nil, "Хранилище: отсутствующие поля получают значения по умолчанию")

        // R19: quota errors offer «Чек Ин».
        check(isQuotaError("HTTP 402: Insufficient quota"), "R19: ошибка 402 распознаётся как лимит")
        check(isQuotaError("Лимит токенов исчерпан"), "R19: сообщение о лимите распознаётся")
        check(!isQuotaError("Обычная ошибка сети"), "R19: обычная ошибка не считается лимитом")

        // Rail chat badge: new answers only, not the number of chats.
        for index in threads.indices { threads[index].lastReadAt = Date() }
        let badgeThread = ChatThread(title: "Бейдж чата", projectID: nil)
        threads.insert(badgeThread, at: 0)
        selectThread(badgeThread.id)
        check(unreadChatBadge == nil && unreadMessageCount == 0, "Бейдж чата не показывается, когда новых ответов нет")
        if let badgeIndex = threads.firstIndex(where: { $0.id == badgeThread.id }) {
            threads[badgeIndex].lastReadAt = Date().addingTimeInterval(-5)
            var badgeAnswer = ChatMessage(role: .assistant, text: "Ответ в фоне")
            badgeAnswer.finishedAt = Date()
            threads[badgeIndex].messages.append(badgeAnswer)
        }
        check(unreadChatBadge == "1" && unreadMessageCount == 1, "Бейдж чата считает новые ответы, а не число чатов")
        selectThread(badgeThread.id)
        check(unreadChatBadge == nil, "Открытие чата снимает бейдж нового ответа")
        if let badgeIndex = threads.firstIndex(where: { $0.id == badgeThread.id }) {
            threads[badgeIndex].lastReadAt = Date().addingTimeInterval(-5)
            for number in 0..<10 {
                var extra = ChatMessage(role: .assistant, text: "Ответ \(number)")
                extra.finishedAt = Date()
                threads[badgeIndex].messages.append(extra)
            }
        }
        check(unreadMessageCount == 11 && unreadChatBadge == "9+", "Бейдж чата показывает 9+ при большом числе ответов")
        deleteThread(badgeThread.id)
        check(unreadChatBadge == nil, "Удаление чата убирает его ответы из бейджа")

        // Chat paging: the newest block loads first, older blocks on scroll.
        var pagedThread = ChatThread(title: "Страницы чата", projectID: nil)
        for number in 0..<95 {
            pagedThread.messages.append(
                ChatMessage(role: number % 2 == 0 ? .user : .assistant, text: "Сообщение \(number)")
            )
        }
        let pageMessages = AppModel.chatWindow(pagedThread.visibleMessages, visibleCount: AppModel.chatPageSize)
        check(
            pageMessages.count == AppModel.chatPageSize && pageMessages.last?.text == "Сообщение 94",
            "Чат: первым блоком показываются последние 40 сообщений"
        )
        check(
            AppModel.chatHasOlder(pagedThread.visibleMessages, visibleCount: AppModel.chatPageSize),
            "Чат: есть скрытые предыдущие сообщения"
        )
        check(
            AppModel.expandedChatWindow(pagedThread.visibleMessages, visibleCount: AppModel.chatPageSize) == 80,
            "Чат: прокрутка вверх загружает предыдущий блок"
        )
        check(
            AppModel.chatWindow(pagedThread.visibleMessages, visibleCount: 95).count == 95
                && AppModel.expandedChatWindow(pagedThread.visibleMessages, visibleCount: 95) == nil,
            "Чат: вся история загружена — дальше грузить нечего"
        )
        let revealCount = AppModel.chatWindow(
            revealing: pagedThread.visibleMessages[0].id,
            in: pagedThread.visibleMessages,
            visibleCount: AppModel.chatPageSize
        )
        check(revealCount == 95, "Чат: переход к старому сообщению расширяет окно до него")

        // Right-side request navigator: a mark per user request with a preview.
        var requestThread = ChatThread(title: "Запросы", projectID: nil)
        requestThread.messages = [
            ChatMessage(role: .user, text: "Первый запрос"),
            ChatMessage(role: .assistant, text: "Ответ"),
            ChatMessage(role: .user, text: "Второй запрос"),
            ChatMessage(role: .assistant, text: "Ответ"),
            ChatMessage(role: .user, text: "Третий запрос")
        ]
        let marks = AppModel.chatRequests(in: requestThread.visibleMessages)
        check(marks.count == 3 && marks.map(\.number) == [1, 2, 3], "Навигатор запросов: метка на каждый мой запрос")
        check(
            marks.first?.preview == "Первый запрос" && marks.last?.preview == "Третий запрос",
            "Навигатор запросов: превью моего запроса"
        )
        check(marks.first?.id == requestThread.messages[0].id, "Навигатор запросов: клик находит сообщение запроса")
        let cachedMarks = chatRequests(for: requestThread)
        var extendedRequestThread = requestThread
        extendedRequestThread.messages.append(ChatMessage(role: .user, text: "Четвёртый запрос"))
        let extendedMarks = chatRequests(for: extendedRequestThread)
        check(cachedMarks.count == 3 && extendedMarks.count == 4 && extendedMarks.last?.preview == "Четвёртый запрос", "Навигатор запросов: кэш обновляется при новом запросе")
        check(Formatting.cleanOneLine("  a\n\t b   c  ") == "a b c", "Formatting.cleanOneLine сворачивает пробелы и переводы строк")
        let numberedBlocks = GlassMarkdownParser.parse("1. Первый\n2) Второй\n\nОбычный текст")
        let numberedItems: [String] = {
            if case .numbered(let items) = numberedBlocks.first { return items }
            return []
        }()
        let hasParagraph = numberedBlocks.contains {
            if case .paragraph(let value) = $0 { return value == "Обычный текст" }
            return false
        }
        check(numberedItems == ["Первый", "Второй"] && hasParagraph, "Markdown: нумерованные списки разбираются без регэкспов")

        // Thought process and intermediate answers: the run stays one message
        // for the API, while rounds keep narration separate from the answer.
        let sampleTool = ToolCallRecord(
            id: "call_thought_sample",
            name: "edit",
            arguments: "{\"file_path\":\"GlassChatView.swift\"}",
            result: "Изменён файл",
            isError: false
        )
        let sampleMessage = ChatMessage(
            id: UUID(),
            role: .assistant,
            text: "Сначала посмотрю файл.\n\nГотово: правка внесена.",
            reasoning: "Сначала проверю содержимое.\n\nПотом внесу правку.",
            toolCalls: [sampleTool],
            rounds: [
                AssistantRound(
                    text: "Сначала посмотрю файл.",
                    reasoning: "Сначала проверю содержимое.",
                    toolCallCount: 1
                ),
                AssistantRound(
                    text: "Готово: правка внесена.",
                    reasoning: "Потом внесу правку.",
                    toolCallCount: 0
                )
            ]
        )
        let answerPresentation = sampleMessage.answerPresentation
        check(
            answerPresentation.intermediate.map(\.text) == ["Сначала посмотрю файл."]
                && answerPresentation.final == "Готово: правка внесена.",
            "Ответы: промежуточный ответ отделён от финального"
        )
        let legacyMessage = ChatMessage(role: .assistant, text: "Старый ответ целиком", toolCalls: [sampleTool])
        check(
            legacyMessage.answerPresentation.intermediate.isEmpty
                && legacyMessage.answerPresentation.final == "Старый ответ целиком",
            "Ответы: сообщение старого формата остаётся финальным ответом"
        )
        let mergedLegacy = AppModel.mergeAssistantRuns([
            ChatMessage(role: .assistant, text: "Промежуточно", reasoning: "r1", toolCalls: [sampleTool]),
            ChatMessage(role: .tool, text: "Изменён файл", toolCallID: sampleTool.id, name: sampleTool.name),
            ChatMessage(role: .assistant, text: "Финал", reasoning: "r2")
        ])
        check(
            mergedLegacy.first?.answerPresentation.intermediate.map(\.text) == ["Промежуточно"]
                && mergedLegacy.first?.answerPresentation.final == "Финал",
            "Ответы: старые отдельные сообщения раундов получают разделение"
        )

        let thoughtItems = ThoughtProcessBuilder.items(for: sampleMessage)
        let thoughtKinds: [String] = thoughtItems.map { item in
            switch item.kind {
            case .reasoning: return "r"
            case .answer(_, let intermediate): return intermediate ? "i" : "f"
            case .tool: return "t"
            case .error: return "e"
            }
        }
        check(
            thoughtKinds == ["r", "i", "t", "r", "f"],
            "Ход мыслей: раунды идут по порядку — рассуждение, промежуточный ответ, инструмент, финальный ответ"
        )
        var brokenThought = sampleMessage
        brokenThought.isError = true
        brokenThought.errorNotice = "Остановлено пользователем."
        check(brokenThought.answerPresentation.final == nil && brokenThought.answerPresentation.intermediate.count == 2, "Прерванный ответ не отмечается финальным")
        var emptyLastRound = sampleMessage
        emptyLastRound.rounds?[1].text = "  "
        check(emptyLastRound.answerPresentation.final == nil && emptyLastRound.answerPresentation.intermediate.count == 1, "Промежуточный текст не заменяет пустой финал")
        if case .error(let notice) = ThoughtProcessBuilder.items(for: brokenThought).last?.kind {
            check(notice == "Остановлено пользователем.", "Ход мыслей: ошибка показывается отдельным шагом")
        } else {
            check(false, "Ход мыслей: ошибка показывается отдельным шагом")
        }
        check(
            ThoughtProcessBuilder.title(for: sampleTool) == "Изменён GlassChatView.swift",
            "Ход мыслей: вызов edit назван человекочитаемо"
        )
        let runTool = ToolCallRecord(id: "call_run", name: "bash", arguments: "{\"command\":\"swift build\"}", result: "ok")
        check(
            ThoughtProcessBuilder.title(for: runTool) == "Запуск · swift build",
            "Ход мыслей: команда bash показывается строкой запуска"
        )
        let rootViewTool = ToolCallRecord(id: "call_view_root", name: "str_replace_editor", arguments: "{\"command\":\"view\",\"path\":\".\"}", result: "ok")
        check(
            ThoughtProcessBuilder.title(for: rootViewTool) == "Просмотрена папка проекта",
            "Ход мыслей: просмотр корня проекта назван по-человечески"
        )
        check(
            ThoughtProcessBuilder.reasoningTitle("Первая строка\nвторая строка") == "Первая строка вторая строка",
            "Ход мыслей: заголовок рассуждения сворачивается в одну строку"
        )

        var thoughtThread = ChatThread(title: "Размышления тест", projectID: selectedProjectID)
        thoughtThread.messages = [sampleMessage]
        threads.insert(thoughtThread, at: 0)
        let savedTabs = rightTabs
        let savedTabID = selectedRightTabID
        let savedRightVisible = rightBarVisible
        let savedPane = activePane
        openThoughtProcess(messageID: sampleMessage.id)
        check(
            selectedRightTabKind == .thoughtProcess
                && selectedRightTab?.refID == sampleMessage.id.uuidString
                && rightBarVisible,
            "Размышления открываются вкладкой в правом сайдбаре"
        )
        check(
            thoughtProcessContext(messageID: sampleMessage.id)?.message.id == sampleMessage.id,
            "Правая панель находит сообщение для хода мыслей"
        )
        threads.removeAll { $0.id == thoughtThread.id }
        rightTabs = savedTabs
        selectedRightTabID = savedTabID
        rightBarVisible = savedRightVisible
        activePane = savedPane

        // Image previews in the thought process panel come only from real image files.
        let previewDir = fm.temporaryDirectory.appendingPathComponent("melon-thought-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: previewDir, withIntermediateDirectories: true)
        let previewURL = previewDir.appendingPathComponent("preview image.png")
        try? Data([0x89, 0x50, 0x4E, 0x47]).write(to: previewURL)
        let readImageRecord = ToolCallRecord(
            id: "call_read_image",
            name: "read_image",
            arguments: "{\"file_path\":\"preview image.png\"}",
            result: "Изображение: preview image.png\nФормат: PNG",
            isError: false
        )
        let previews = ThoughtProcessBuilder.imageURLs(for: readImageRecord, projectRoot: previewDir)
        check(
            previews.count == 1 && previews.first?.lastPathComponent == "preview image.png",
            "Ход мыслей: изображение из read_image показывается в панели"
        )
        var failedReadImage = readImageRecord
        failedReadImage.isError = true
        check(
            ThoughtProcessBuilder.imageURLs(for: failedReadImage, projectRoot: previewDir).isEmpty,
            "Ход мыслей: неудачный вызов не показывает битую картинку"
        )
        let missingReadImage = ToolCallRecord(
            id: "call_missing_image",
            name: "read_image",
            arguments: "{\"file_path\":\"missing.png\"}",
            result: "Изображение: missing.png",
            isError: false
        )
        check(
            ThoughtProcessBuilder.imageURLs(for: missingReadImage, projectRoot: previewDir).isEmpty,
            "Ход мыслей: отсутствующий файл не даёт превью"
        )
        try? fm.removeItem(at: previewDir)
    }
}
