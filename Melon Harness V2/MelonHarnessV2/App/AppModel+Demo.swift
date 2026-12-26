import Foundation

extension AppModel {
    /// Seeds a local demo workspace. Only used with `--demo` / `--demo-empty`
    /// (for screenshots and smoke tests); normal launches never call this.
    func applyDemo(empty: Bool, projectPath: String?) {
        demoMode = true
        let rawPath = projectPath ?? FileManager.default.currentDirectoryPath
        var path = rawPath
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isDir) || !isDir.boolValue {
            path = FileManager.default.homeDirectoryForCurrentUser.path
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let name = url.lastPathComponent.isEmpty ? "Melon Harness" : url.lastPathComponent
        let project = Project(
            name: name,
            path: url.path,
            runCommand: RunCommandSuggester.suggest(at: url) ?? "",
            createdAt: Date().addingTimeInterval(-86_400),
            lastOpenedAt: Date()
        )

        config.apiKey = "demo"
        config.baseURL = "https://api.melon.su/v1"
        config.selectedModel = "deepseek-v4.1-flash-1214"
        config.models = ModelInfo.fallback
        config.onboarded = true
        config.toolsEnabled = true
        config.disabledPlugins = []
        connectionState = .connected(count: ModelInfo.fallback.count, latencyMs: 142, usingFallback: false)

        projects = [project]
        selectedProjectID = project.id
        activePane = .chat
        historyVisible = true
        showSettings = false
        settingsTab = .account
        changes.reset()
        changesRevision = 0
        filesRevision = 0
        draft = ""

        if empty {
            threads = []
            selectedThreadID = nil
            browser.loadStartPage()
            return
        }

        let topLevel = ProjectFiles.topLevelSummary(root: url, limit: 18)
        let readSnippet: String
        let sampleFile = url.appendingPathComponent("project.yml")
        if let data = try? Data(contentsOf: sampleFile),
           let text = String(data: data, encoding: .utf8) {
            let lines = text.components(separatedBy: "\n").prefix(16)
            let numbered = lines.enumerated().map { index, line in
                String(format: "%2d | %@", index + 1, line)
            }.joined(separator: "\n")
            readSnippet = "Файл: project.yml (строки 1–16 из \(text.components(separatedBy: "\n").count))\n" + numbered + "\n… [осталось строк: \(max(0, text.components(separatedBy: "\n").count - 16)); продолжите с start_line=17]"
        } else {
            readSnippet = "Файл: project.yml\n1 | # Project manifest\n2 | name: Example\n3 | targets:\n4 |   App:\n5 |     type: application"
        }

        let toolOne = ToolCallRecord(
            id: "call_demo_view",
            name: "str_replace_editor",
            arguments: "{\"command\":\"view\",\"path\":\".\"}",
            result: "Содержимое корня проекта:\n" + topLevel,
            isError: false,
            durationMs: 18
        )
        let toolTwo = ToolCallRecord(
            id: "call_demo_read",
            name: "read",
            arguments: "{\"file_path\":\"project.yml\",\"offset\":1,\"limit\":16}",
            result: readSnippet,
            isError: false,
            durationMs: 11
        )

        let userMessage = ChatMessage(
            role: .user,
            text: "Посмотри структуру проекта и предложи минимальный стартовый экран для V2: Frosted Glass, Pill UI и акцент Melon. Покажи короткий пример.",
            createdAt: Date().addingTimeInterval(-340)
        )
        let assistantIntro = "Сначала посмотрю структуру проекта и манифест `project.yml`, затем предложу минимальный стартовый экран."
        let assistantAnswer = """
        Изучил проект. Для V2 предлагаю не карточки, а **стекло и капсулы**:

        - **Фон** — графитовый `#212121`, полотно чата — `#121212`.
        - **Панели** — `#282828` с тонкой светлой кромкой.
        - **Pill UI** — все действия, вкладки, модели и статусы в капсулах.
        - **Акцент** `#FFDA6C` — для главного действия и выбранного состояния.

        Пример кнопки:

        ```swift
        GlassPillButton(
            title: "Подключить Melon API",
            icon: "key.fill",
            kind: .accent
        ) {
            model.openAPISettings()
        }
        ```

        Такой экран использует общую тему из `GlassTheme.swift` и автоматически совпадает с чатом, плагинами и настройками.
        """
        let assistantMessage = ChatMessage(
            role: .assistant,
            text: assistantIntro + "\n\n" + assistantAnswer,
            reasoning: "Сначала посмотрю список файлов и манифест проекта, затем соберу короткое предложение по стеклу, капсулам и акценту.",
            createdAt: Date().addingTimeInterval(-300),
            toolCalls: [toolOne, toolTwo],
            rounds: [
                AssistantRound(text: assistantIntro, reasoning: "Посмотрю список файлов и манифест проекта, затем соберу короткое предложение по стеклу, капсулам и акценту.", toolCallCount: 2),
                AssistantRound(text: assistantAnswer)
            ],
            usage: TokenUsage(promptTokens: 2418, completionTokens: 286, totalTokens: 2704),
            finishedAt: Date().addingTimeInterval(-288)
        )
        let toolMessageOne = ChatMessage(
            role: .tool,
            text: toolOne.result ?? "",
            createdAt: Date().addingTimeInterval(-320),
            toolCallID: toolOne.id,
            name: toolOne.name
        )
        let toolMessageTwo = ChatMessage(
            role: .tool,
            text: toolTwo.result ?? "",
            createdAt: Date().addingTimeInterval(-315),
            toolCallID: toolTwo.id,
            name: toolTwo.name
        )
        let followUp = ChatMessage(
            role: .user,
            text: "Отлично. Добавь плагины и подсказку про локальный сервер в браузере.",
            createdAt: Date().addingTimeInterval(-120)
        )
        let finalAssistant = ChatMessage(
            role: .assistant,
            text: """
            Готово. В V2 три слоя:

            1. **Плагины** — «Файлы», «Терминал», «Веб», «Браузер», «Изменения» и базовый плагин «Melon API». Выключение плагина убирает его инструменты и панель, настройки сохраняются на Mac.
            2. **Стеклянные панели** — чат, файлы, браузер, изменения и терминал открываются в одной большой панели с `ultraThinMaterial`, без тяжёлого сайдбара.
            3. **Pill UI** — модель, компилятор, статус API, Run и вкладки — всё в капсулах; яркий акцент только у главного действия.

            Если запустить проект кнопкой Run, локальный адрес из вывода автоматически откроется в панели браузера — если плагин «Браузер» включён.
            """,
            reasoning: "Соберу ответ по трём слоям — плагины, стеклянные панели и Pill UI — и проверю, что каждый из них уже реализован в V2.",
            createdAt: Date().addingTimeInterval(-60),
            usage: TokenUsage(promptTokens: 3180, completionTokens: 192, totalTokens: 3372),
            finishedAt: Date().addingTimeInterval(-52)
        )

        var thread = ChatThread(
            title: "Стеклянный старт V2",
            projectID: project.id,
            modelID: "deepseek-v4.1-flash-1214",
            messages: [userMessage, assistantMessage, toolMessageOne, toolMessageTwo, followUp, finalAssistant],
            createdAt: Date().addingTimeInterval(-420),
            updatedAt: Date().addingTimeInterval(-45),
            diffAdded: 128,
            diffRemoved: 14,
            totalUsage: TokenUsage(promptTokens: 5598, completionTokens: 478, totalTokens: 6076)
        )
        thread.updatedAt = Date().addingTimeInterval(-45)
        threads = [thread]
        selectedThreadID = thread.id
        browser.loadStartPage()
    }

    /// Extra demo state for screenshots of the top-bar chips, the archive
    /// section and the subagent chat in the right sidebar (`--demo-agents`).
    func applyAgentDemo() {
        guard let project = activeProject ?? projects.first else { return }

        let oldDate = Date().addingTimeInterval(-86_400)
        if !threads.contains(where: { $0.title == "Старый эксперимент с вёрсткой" }) {
            var archived = ChatThread(
                title: "Старый эксперимент с вёрсткой",
                projectID: project.id,
                createdAt: oldDate,
                updatedAt: oldDate.addingTimeInterval(3_600)
            )
            archived.isArchived = true
            threads.append(archived)
        }

        let parentID = selectedThreadID
        let capturedTool = ToolCallRecord(
            id: "call_demo_subagent_read",
            name: "read",
            arguments: "{\"file_path\":\"project.yml\"}",
            result: "Файл: project.yml (строки 1–24 из 38)\n 1 | name: MelonHarnessV2\n 2 | options:\n 3 |   bundleIdPrefix: su.melon\n…",
            isError: false,
            durationMs: 14
        )
        let subagentTask = "Проверь манифест проекта и коротко опиши его настройки."
        let subagentUser = ChatMessage(
            role: .user,
            text: subagentTask,
            createdAt: Date().addingTimeInterval(-50)
        )
        let subagentAssistant = ChatMessage(
            role: .assistant,
            text: "Готово. В `project.yml` описаны приложение **Melon Harness** (bundle id `su.melon.harness.v2`), macOS 14+, цель сборки `MelonHarnessV2` и генерация проекта через xcodegen. Ключевое: Swift 5, минимальная строгость конкурентности и entitlements из `Support/MelonHarnessV2.entitlements`.",
            reasoning: "Прочитаю project.yml, выделю имя цели, bundle id, версию macOS и настройки сборки.",
            createdAt: Date().addingTimeInterval(-48),
            toolCalls: [capturedTool],
            usage: TokenUsage(promptTokens: 1420, completionTokens: 118, totalTokens: 1538),
            finishedAt: Date().addingTimeInterval(-40)
        )
        var run = SubagentRun(
            parentThreadID: parentID,
            name: "Проверка манифеста",
            description: "Проверка манифеста проекта",
            prompt: subagentTask,
            modelID: config.selectedModel,
            status: .completed,
            messages: [subagentUser, subagentAssistant],
            startedAt: Date().addingTimeInterval(-52),
            finishedAt: Date().addingTimeInterval(-40),
            usage: TokenUsage(promptTokens: 1420, completionTokens: 118, totalTokens: 1538)
        )
        if let existing = subagentRuns.first(where: { $0.name == run.name && $0.parentThreadID == parentID }) {
            run = existing
        } else {
            subagentRuns.append(run)
            subagentRevision += 1
        }

        if !JobManager.shared.snapshots(outputLimit: 0).contains(where: { $0.isRunning && $0.description == "Демо-задача в фоне" }) {
            _ = JobManager.shared.start(
                command: "sleep 180",
                cwd: project.url,
                description: "Демо-задача в фоне"
            )
        }
        openSubagentChat(run.id)
    }
}
