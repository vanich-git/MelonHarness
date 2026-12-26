import Foundation

/// Runs the DeepSeek Harness host-side tools inside the app: task list,
/// user questions, deliverables, plugin manager, session discovery and the
/// inline subagent runner. The agent tool loop calls this extension through
/// the ToolExecutor host closure.
extension AppModel {
    // MARK: - Question bridge

    func requestUserAnswers(
        _ items: [UserQuestionItem],
        threadID: UUID? = nil,
        timeout: TimeInterval = 300
    ) async -> [String: Any] {
        finishQuestion(answers: [:], skipped: true)
        pendingQuestion = UserQuestionPrompt(items: items)
        pendingQuestionThreadID = threadID ?? runningThreadID ?? selectedThreadID
        bumpScroll(pendingQuestionThreadID)
        return await withCheckedContinuation { continuation in
            questionContinuation = continuation
            questionTimeoutTask?.cancel()
            questionTimeoutTask = Task { @MainActor [weak self] in
                let nanoseconds = UInt64(max(1, timeout) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
                guard !Task.isCancelled else { return }
                self?.finishQuestion(answers: [:], skipped: true)
            }
        }
    }

    func answerQuestions(_ answers: [String: Any]) {
        finishQuestion(answers: answers, skipped: false)
    }

    func skipPendingQuestion() {
        finishQuestion(answers: [:], skipped: true)
    }

    private func finishQuestion(answers: [String: Any], skipped: Bool) {
        questionTimeoutTask?.cancel()
        questionTimeoutTask = nil
        pendingQuestion = nil
        pendingQuestionThreadID = nil
        guard let continuation = questionContinuation else { return }
        questionContinuation = nil
        if skipped {
            continuation.resume(returning: ["skipped": true])
        } else {
            continuation.resume(returning: ["answers": answers, "skipped": false])
        }
    }

    // MARK: - Host dispatch

    func handleHostTool(
        name: String,
        arguments: [String: Any],
        threadID: UUID,
        accessMode: AccessMode? = nil,
        planModePending: Bool = false
    ) async -> ToolResult {
        let mode = accessMode ?? config.accessMode
        switch name {
        case "todo_write":
            return handleTodoWrite(arguments, threadID: threadID)
        case "ask_user_question":
            return await handleAskUserQuestion(arguments, threadID: threadID)
        case "present":
            return handlePresent(arguments, threadID: threadID, accessMode: mode)
        case "plugin_manager":
            return await handlePluginManager(arguments, accessMode: mode, planModePending: planModePending)
        case "list_subagent_models":
            return listSubagentModels()
        case "list_session":
            return listSession(arguments)
        case "list_workspace":
            return listWorkspace(arguments)
        case "list_agents":
            return listAgents(threadID: threadID)
        case "subagent":
            return await handleSubagent(arguments, threadID: threadID)
        case "im_list":
            return handleIMList()
        case "im_read":
            return handleIMRead(arguments)
        case "im_send":
            return await handleIMSend(arguments)
        case "im_mark_read":
            return handleIMMarkRead(arguments)
        case "im_create":
            return handleIMCreate(arguments)
        case "im_delete":
            return handleIMDelete(arguments)
        case "im_sync":
            return await handleIMSync(arguments)
        case "worktree_list":
            return await handleWorktreeList(arguments, threadID: threadID)
        case "worktree_create":
            return await handleWorktreeCreate(arguments, threadID: threadID)
        case "worktree_remove":
            return await handleWorktreeRemove(arguments, threadID: threadID)
        case "workspace_dependencies":
            return handleWorkspaceDependencies(arguments, threadID: threadID)
        case "mcp_list":
            return await handleMCPList(arguments)
        case "mcp_call":
            return await handleMCPCall(arguments)
        case "mcp_resources":
            return await handleMCPResources(arguments)
        case "mcp_read_resource":
            return await handleMCPReadResource(arguments)
        case "team_tasks":
            return handleTeamTasks(arguments, accessMode: mode, planModePending: planModePending)
        case "schedule_list":
            return handleScheduleList()
        case "schedule_create":
            return handleScheduleCreate(arguments, threadID: threadID)
        case "schedule_delete":
            return handleScheduleDelete(arguments)
        default:
            return await handleUpstreamHostTool(
                name: name,
                arguments: arguments,
                threadID: threadID,
                accessMode: mode,
                planModePending: planModePending
            )
        }
    }

    // MARK: - MCP client

    private func runOffMain(_ work: @escaping () -> ToolResult) async -> ToolResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: work())
            }
        }
    }

    private func handleMCPList(_ args: [String: Any]) async -> ToolResult {
        let timeoutMs = min(30_000, max(1_000, int(args, "timeout_ms") ?? 10_000))
        let filter = (args["server"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = mcp
        let cwd = dataDirectory
        return await runOffMain {
            do {
                var servers = try service.servers()
                if let filter, !filter.isEmpty {
                    servers = [try service.server(matching: filter)]
                }
                guard !servers.isEmpty else {
                    return ToolResult(
                        content: "MCP-серверы не настроены: добавьте объекты в массив servers в \(service.fileURL.path). Пример: {\"servers\":[{\"id\":\"fs\",\"command\":\"npx\",\"args\":[\"-y\",\"@modelcontextprotocol/server-filesystem\",\"/path\"]}]}",
                        isError: false,
                        summary: ""
                    )
                }
                var lines = ["MCP-серверы из \(service.fileURL.path): \(servers.count)"]
                for server in servers {
                    let endpoint = server.isHTTP ? (server.url ?? "") : ([server.command] + (server.arguments ?? [])).joined(separator: " ")
                    let header = "- \(server.id) · \(server.isEnabled ? "включён" : "выключен") · \(server.isHTTP ? "HTTP" : "stdio") · \(Formatting.truncated(endpoint, limit: 160))"
                    guard server.isEnabled else {
                        lines.append(header + " (включите enabled: true, чтобы использовать)")
                        continue
                    }
                    lines.append(header)
                    do {
                        let result = try service.perform(server: server, operation: .tools, timeoutMs: timeoutMs, defaultCWD: cwd)
                        lines.append(result.content)
                    } catch {
                        lines.append("  ошибка: " + Formatting.errorText(error))
                    }
                    if let prompts = try? service.perform(server: server, operation: .prompts, timeoutMs: timeoutMs, defaultCWD: cwd),
                       !prompts.content.contains("промптов нет") {
                        lines.append(prompts.content)
                    }
                }
                return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
            } catch {
                return ToolResult(content: "Ошибка: " + Formatting.errorText(error), isError: true, summary: "")
            }
        }
    }

    private func handleMCPCall(_ args: [String: Any]) async -> ToolResult {
        let rawServer = args["server"] as? String ?? ""
        let tool = args["tool"] as? String ?? ""
        let timeoutMs = min(30_000, max(1_000, int(args, "timeout_ms") ?? 15_000))
        var argumentsJSON = "{}"
        if let dict = args["arguments"] as? [String: Any], JSONSerialization.isValidJSONObject(dict),
           let data = try? JSONSerialization.data(withJSONObject: dict),
           let text = String(data: data, encoding: .utf8) {
            argumentsJSON = text
        } else if let text = args["arguments"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            argumentsJSON = text
        }
        let service = mcp
        let cwd = dataDirectory
        return await runOffMain {
            do {
                let server = try service.server(matching: rawServer)
                return try service.perform(
                    server: server,
                    operation: .call(tool: tool, argumentsJSON: argumentsJSON),
                    timeoutMs: timeoutMs,
                    defaultCWD: cwd
                )
            } catch {
                return ToolResult(content: "Ошибка: " + Formatting.errorText(error), isError: true, summary: "")
            }
        }
    }

    private func handleMCPResources(_ args: [String: Any]) async -> ToolResult {
        let rawServer = args["server"] as? String ?? ""
        let timeoutMs = min(30_000, max(1_000, int(args, "timeout_ms") ?? 10_000))
        let service = mcp
        let cwd = dataDirectory
        return await runOffMain {
            do {
                let server = try service.server(matching: rawServer)
                return try service.perform(server: server, operation: .resources, timeoutMs: timeoutMs, defaultCWD: cwd)
            } catch {
                return ToolResult(content: "Ошибка: " + Formatting.errorText(error), isError: true, summary: "")
            }
        }
    }

    private func handleMCPReadResource(_ args: [String: Any]) async -> ToolResult {
        let rawServer = args["server"] as? String ?? ""
        let uri = args["uri"] as? String ?? ""
        let timeoutMs = min(30_000, max(1_000, int(args, "timeout_ms") ?? 15_000))
        let service = mcp
        let cwd = dataDirectory
        return await runOffMain {
            do {
                let server = try service.server(matching: rawServer)
                return try service.perform(server: server, operation: .readResource(uri: uri), timeoutMs: timeoutMs, defaultCWD: cwd)
            } catch {
                return ToolResult(content: "Ошибка: " + Formatting.errorText(error), isError: true, summary: "")
            }
        }
    }

    // MARK: - Team tasks

    private func handleTeamTasks(_ args: [String: Any], accessMode: AccessMode, planModePending: Bool = false) -> ToolResult {
        let action = (args["action"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if accessMode == .readOnly, ["create", "update", "claim"].contains(action) {
            return errorResult("Режим «Только чтение» не разрешает менять общие задачи (create/update/claim).")
        }
        if planModePending, ["create", "update", "claim"].contains(action) {
            return errorResult("Plan Mode: план ещё не утверждён — нельзя менять общие задачи до кнопки «Утвердить план».")
        }
        do {
            switch action {
            case "list":
                let limit = min(200, max(1, int(args, "limit") ?? 50))
                return ok(try teamTasks.list(status: args["status"] as? String, limit: limit))
            case "create":
                guard let title = args["title"] as? String else { return errorResult("Не указан title задачи.") }
                return ok(try teamTasks.create(
                    title: title,
                    detail: args["description"] as? String,
                    owner: args["owner"] as? String,
                    status: args["status"] as? String
                ))
            case "update":
                guard let id = args["id"] as? String else { return errorResult("Не указан id задачи для update.") }
                return ok(try teamTasks.update(
                    id: id,
                    title: args["title"] as? String,
                    detail: args["description"] as? String,
                    owner: args["owner"] as? String,
                    status: args["status"] as? String
                ))
            case "claim":
                guard let id = args["id"] as? String else { return errorResult("Не указан id задачи для claim.") }
                guard let owner = args["owner"] as? String else { return errorResult("Не указан owner для claim.") }
                return ok(try teamTasks.claim(id: id, owner: owner))
            default:
                return errorResult("Неизвестное действие team_tasks: «\(action)». Допустимо: list, create, update, claim.")
            }
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    // MARK: - Schedules

    private func scheduleProjectName(_ id: UUID?) -> String {
        guard let id else { return "рабочая область по умолчанию" }
        if let project = projects.first(where: { $0.id == id }) { return "проект «\(project.name)»" }
        return "работа по умолчанию (проект не найден)"
    }

    private func handleScheduleList() -> ToolResult {
        do {
            let items = try schedules.all().sorted { $0.nextRunAt < $1.nextRunAt }
            guard !items.isEmpty else {
                return ok("Расписаний нет · файл: \(schedules.fileURL.path). Создайте: schedule_create(title, prompt, every_minutes).")
            }
            let formatter = ISO8601DateFormatter()
            var lines = ["Расписания (\(items.count)) · файл: \(schedules.fileURL.path)"]
            for item in items {
                var line = "- \(item.id) · \(item.enabled ? "включено" : "выключено") · каждые \(item.everyMinutes) мин · \(scheduleProjectName(item.projectID)) · «\(item.title)»"
                line += "\n  следующее: \(formatter.string(from: item.nextRunAt))"
                if let last = item.lastRunAt { line += " · последнее: \(formatter.string(from: last))" }
                line += "\n  промпт: " + Formatting.truncated(Formatting.cleanOneLine(item.prompt), limit: 160)
                lines.append(line)
            }
            lines.append("Расписания срабатывают, пока Melon Harness открыт и агент свободен.")
            return ok(lines.joined(separator: "\n"))
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleScheduleCreate(_ args: [String: Any], threadID: UUID) -> ToolResult {
        guard let title = args["title"] as? String else { return errorResult("Не указан title расписания.") }
        guard let prompt = args["prompt"] as? String else { return errorResult("Не указан prompt расписания.") }
        guard let every = int(args, "every_minutes") else { return errorResult("Не указано every_minutes (1–10080).") }
        var projectID: UUID?
        if let raw = (args["project_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if isDefaultWorkspaceAlias(raw) {
                projectID = nil
            } else {
                guard let project = projects.first(where: {
                    $0.id.uuidString.lowercased() == raw.lowercased() || $0.name.caseInsensitiveCompare(raw) == .orderedSame
                }) else {
                    return errorResult("Проект «\(raw)» не найден. Список: list_workspace.")
                }
                projectID = project.id
            }
        } else {
            // Опущенный project_id — рабочая область текущего чата.
            let chatWorkspace = workspace(for: threads.first(where: { $0.id == threadID }))
            projectID = chatWorkspace.id == AppModel.defaultWorkspaceID ? nil : chatWorkspace.id
        }
        do {
            let item = try schedules.create(title: title, prompt: prompt, everyMinutes: every, projectID: projectID)
            let formatter = ISO8601DateFormatter()
            return ok("Расписание создано: \(item.id) · «\(item.title)» · каждые \(item.everyMinutes) мин · \(scheduleProjectName(item.projectID)) · следующее: \(formatter.string(from: item.nextRunAt))")
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleScheduleDelete(_ args: [String: Any]) -> ToolResult {
        guard let id = args["id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return errorResult("Не указан id расписания. Список: schedule_list.")
        }
        do {
            let removed = try schedules.delete(id: id)
            return ok("Расписание \(removed.id) «\(removed.title)» удалено.")
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    // MARK: - IM bridge

    private func handleIMList() -> ToolResult {
        do {
            return ok(try im.list())
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleIMRead(_ args: [String: Any]) -> ToolResult {
        let chatID = (args["chat_id"] as? String) ?? (args["chat"] as? String)
        if let message = args["message"] as? String, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do { return ok(try im.readMessage(chatID: chatID, message: message)) }
            catch { return errorResult(Formatting.errorText(error)) }
        }
        guard let chatID = chatID?.trimmingCharacters(in: .whitespacesAndNewlines), !chatID.isEmpty else {
            return errorResult("Не указан chat_id (или chat). Используйте im_list, чтобы увидеть чаты.")
        }
        let limit = min(200, max(1, int(args, "limit") ?? 50))
        do {
            return ok(try im.read(chatID: chatID, limit: limit))
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleIMSend(_ args: [String: Any]) async -> ToolResult {
        var chatID = ((args["chat_id"] as? String) ?? (args["chat"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if chatID.isEmpty {
            chatID = (try? im.allChatIDs().first?.id) ?? ""
        }
        guard !chatID.isEmpty else {
            return errorResult("Не указан chat_id (или chat). Используйте im_list, чтобы увидеть чаты.")
        }
        guard let text = args["text"] as? String else {
            return errorResult("Не указан text сообщения.")
        }
        do {
            let info = try im.transportInfo(chatID: chatID)
            let local = try im.send(chatID: chatID, text: text)
            if info.transport == "telegram", let external = info.externalID, !external.isEmpty {
                let directory = dataDirectory
                let remote = try await runIMTransport {
                    try TelegramTransport.send(directory: directory, chatID: external, text: text)
                }
                return ok(remote + " " + local)
            }
            return ok(local)
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func runIMTransport(_ work: @escaping () throws -> String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func handleIMSync(_ args: [String: Any]) async -> ToolResult {
        let limit = min(100, max(1, int(args, "limit") ?? 50))
        let directory = dataDirectory
        let service = im
        do {
            let text = try await runIMTransport {
                try TelegramTransport.sync(directory: directory, im: service, limit: limit)
            }
            return ok(text)
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleIMMarkRead(_ args: [String: Any]) -> ToolResult {
        guard let chatID = (args["chat_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !chatID.isEmpty else {
            return errorResult("Не указан chat_id. Используйте im_list, чтобы увидеть чаты.")
        }
        do {
            return ok(try im.markRead(chatID: chatID))
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleIMCreate(_ args: [String: Any]) -> ToolResult {
        guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return errorResult("Не указан title нового IM-чата.")
        }
        do {
            return ok(try im.create(title: title))
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func handleIMDelete(_ args: [String: Any]) -> ToolResult {
        guard let chatID = (args["chat_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !chatID.isEmpty else {
            return errorResult("Не указан chat_id. Используйте im_list, чтобы увидеть чаты.")
        }
        do {
            return ok(try im.delete(chatID: chatID))
        } catch {
            return errorResult(Formatting.errorText(error))
        }
    }

    private func ok(_ content: String) -> ToolResult {
        ToolResult(content: content, isError: false, summary: "")
    }

    private func errorResult(_ message: String) -> ToolResult {
        ToolResult(content: "Ошибка: \(message)", isError: true, summary: "")
    }

    // MARK: - todo_write

    private func handleTodoWrite(_ args: [String: Any], threadID: UUID) -> ToolResult {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else {
            return errorResult("Чат не найден.")
        }
        guard let raw = args["todos"] as? [[String: Any]] else {
            return errorResult("Не указан массив todos.")
        }
        guard raw.count <= 100 else {
            return errorResult("Слишком много задач (максимум 100).")
        }
        var items: [TodoItem] = []
        for (number, entry) in raw.enumerated() {
            guard let content = entry["content"] as? String,
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return errorResult("Задача \(number + 1): пустой content.")
            }
            guard let statusRaw = entry["status"] as? String else {
                return errorResult("Задача \(number + 1): не указан status.")
            }
            guard let status = TodoStatus(rawValue: statusRaw) else {
                return errorResult("Задача \(number + 1): неизвестный status «\(statusRaw)». Допустимо: pending, in_progress, completed.")
            }
            var id = UUID()
            if let rawID = entry["id"] as? String, let parsed = UUID(uuidString: rawID) {
                id = parsed
            }
            items.append(
                TodoItem(
                    id: id,
                    content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                    status: status
                )
            )
        }
        threads[index].todos = items.isEmpty ? nil : items
        threads[index].updatedAt = Date()
        bumpScroll(threadID)
        save()
        let done = items.filter { $0.status == .completed }.count
        let active = items.filter { $0.status == .inProgress }.count
        let pending = items.filter { $0.status == .pending }.count
        var parts = ["выполнено \(done) из \(items.count)"]
        if active > 0 { parts.append("в работе \(active)") }
        if pending > 0 { parts.append("ожидает \(pending)") }
        return ok("Список задач обновлён: " + parts.joined(separator: ", ") + ". Панель задач над композером обновлена.")
    }

    // MARK: - ask_user_question

    private func handleAskUserQuestion(_ args: [String: Any], threadID: UUID) async -> ToolResult {
        guard let rawQuestions = args["questions"] as? [[String: Any]], !rawQuestions.isEmpty else {
            return errorResult("Не указан непустой массив questions.")
        }
        guard rawQuestions.count <= 8 else {
            return errorResult("Слишком много вопросов (максимум 8).")
        }
        var items: [UserQuestionItem] = []
        var usedIDs = Set<String>()
        for (number, raw) in rawQuestions.enumerated() {
            let question = (raw["question"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty else {
                return errorResult("Вопрос \(number + 1): пустой question.")
            }
            let header = (raw["header"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let requestedID = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let baseID = requestedID.isEmpty ? "q\(number + 1)" : requestedID
            var uniqueID = baseID
            var suffix = 2
            while usedIDs.contains(uniqueID) {
                uniqueID = "\(baseID)_\(suffix)"
                suffix += 1
            }
            usedIDs.insert(uniqueID)
            var options: [UserQuestionOption] = []
            if let rawOptions = raw["options"] as? [[String: Any]] {
                guard rawOptions.count <= 12 else {
                    return errorResult("Вопрос \(number + 1): слишком много вариантов (максимум 12).")
                }
                for option in rawOptions {
                    guard let label = (option["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !label.isEmpty else {
                        return errorResult("Вопрос \(number + 1): вариант без label.")
                    }
                    let detail = (option["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    options.append(
                        UserQuestionOption(
                            label: label,
                            detail: detail?.isEmpty == true ? nil : detail
                        )
                    )
                }
            }
            items.append(
                UserQuestionItem(
                    id: uniqueID,
                    header: header?.isEmpty == true ? nil : header,
                    question: question,
                    options: options,
                    multiSelect: raw["multi_select"] as? Bool ?? false
                )
            )
        }
        if Task.isCancelled {
            return errorResult("Вопрос отменён: агент остановлен.")
        }
        let response = await requestUserAnswers(items, threadID: threadID)
        if response["skipped"] as? Bool == true {
            return ok("Пользователь пропустил вопрос и не дал ответа. Продолжай, опираясь на разумные предположения, и коротко скажи, что выбрал.")
        }
        let answers = response["answers"] as? [String: Any] ?? [:]
        var lines: [String] = []
        for item in items {
            guard let value = answers[item.id] else { continue }
            if let array = value as? [String] {
                lines.append("\(item.id): " + array.joined(separator: ", "))
            } else if let text = value as? String {
                lines.append("\(item.id): \(text)")
            }
        }
        let payload: [String: Any] = ["answers": answers]
        let json: String
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            json = text
        } else {
            json = lines.joined(separator: "\n")
        }
        return ok("Ответы пользователя:\n" + json)
    }

    // MARK: - present

    private func handlePresent(_ args: [String: Any], threadID: UUID, accessMode: AccessMode) -> ToolResult {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }) else {
            return errorResult("Чат не найден.")
        }
        let project = workspace(for: threads[threadIndex])
        guard let rawFiles = args["files"] as? [[String: Any]], !rawFiles.isEmpty else {
            return errorResult("Не указан непустой массив files.")
        }
        guard rawFiles.count <= 4 else {
            return errorResult("Можно показать не больше 4 файлов за вызов.")
        }
        let fm = FileManager.default
        let root = project.url.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var paths: [String] = []
        var lines: [String] = []
        for raw in rawFiles {
            guard let rawPath = (raw["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawPath.isEmpty else {
                return errorResult("В files есть элемент без path.")
            }
            let expanded = (rawPath as NSString).expandingTildeInPath
            let candidate = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : root.appendingPathComponent(expanded)
            let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
            let inside = resolved.path.hasPrefix(rootPath)
            guard inside || accessMode == .fullAccess else {
                return errorResult("Файл «\(rawPath)» выходит за пределы рабочей папки \(root.path). Включите «Полный доступ», чтобы показывать файлы вне неё.")
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else {
                return errorResult("Файл не найден или это папка: \(rawPath)")
            }
            let rel = inside ? String(resolved.path.dropFirst(rootPath.count)) : resolved.path
            if !paths.contains(rel) { paths.append(rel) }
            let description = (raw["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            lines.append("- \(rel)" + (description.isEmpty ? "" : " — \(description)"))
        }
        threads[threadIndex].presentedFiles = paths
        threads[threadIndex].updatedAt = Date()
        bumpScroll(threadID)
        save()
        return ok("Файлы-результаты показаны пользователю пилюлями под чатом (открываются в Finder):\n" + lines.joined(separator: "\n"))
    }

    func clearPresentedFiles() {
        guard let index = activeThreadIndex else { return }
        threads[index].presentedFiles = nil
        save()
    }

    func presentedFileURL(_ path: String) -> URL? {
        let workspace = workspace(for: activeThread)
        let root = workspace.url.standardizedFileURL
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - plugin_manager

    private func handlePluginManager(_ args: [String: Any], accessMode: AccessMode, planModePending: Bool = false) async -> ToolResult {
        let action = (args["action"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let offset = max(0, int(args, "offset") ?? 0)
        let limit = min(100, max(1, int(args, "limit") ?? 25))
        if accessMode == .readOnly,
           ["set_plugin", "set_bundle", "install_bundle", "remove_bundle", "set_version_exemption"].contains(action) {
            return errorResult("Режим «Только чтение» не разрешает менять плагины и бандлы (\(action)).")
        }
        if planModePending,
           ["set_plugin", "set_bundle", "install_bundle", "remove_bundle", "set_version_exemption"].contains(action) {
            return errorResult("Plan Mode: план ещё не утверждён — нельзя менять плагины и бандлы (\(action)) до кнопки «Утвердить план».")
        }
        switch action {
        case "list_plugins":
            let all = PluginID.allCases
            let page = Array(all.dropFirst(min(offset, all.count)).prefix(limit))
            if page.isEmpty {
                return ok("Плагинов больше нет (всего \(all.count), смещение \(offset)).")
            }
            var lines = ["Плагины Melon Harness (показано \(page.count) из \(all.count), смещение \(offset)):"]
            for plugin in page {
                let state = plugin.isRequired ? "обязательный" : (isPluginEnabled(plugin) ? "включён" : "выключен")
                let tools = plugin.tools
                lines.append(
                    "- \(plugin.rawValue) · \(plugin.title) · \(state)" +
                    (tools.isEmpty ? " · инструментов нет" : " · инструменты: " + tools.joined(separator: ", "))
                )
            }
            return ok(lines.joined(separator: "\n"))
        case "set_plugin":
            guard let target = (args["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty else {
                return errorResult("Для set_plugin нужен target.")
            }
            guard let enabled = args["enabled"] as? Bool else {
                return errorResult("Для set_plugin нужен enabled (true/false).")
            }
            guard let plugin = PluginID.allCases.first(where: { $0.rawValue == target || $0.title.caseInsensitiveCompare(target) == .orderedSame }) else {
                return errorResult("Плагин «\(target)» не найден. Список: " + PluginID.allCases.map(\.rawValue).joined(separator: ", "))
            }
            if plugin.isRequired {
                return ok("Плагин «\(plugin.title)» обязательный и всегда включён.")
            }
            setPluginEnabled(plugin, enabled: enabled)
            return ok("Плагин «\(plugin.title)» \(enabled ? "включён" : "выключен"). Панель и инструменты обновлены.")
        case "list_bundles":
            let bundles = BundleService(directory: dataDirectory).installed()
            var lines = ["Установленные бандлы: \(bundles.count + 1)"]
            lines.append("- melon-core · встроенный бандл · версия \(coreUpdates.installedVersion) · плагинов \(PluginID.allCases.count) · приложение \(CoreManifest.appVersion)")
            for bundle in bundles {
                var line = "- \(bundle.id) · «\(bundle.title)» · v\(bundle.version) · MCP-серверов: \(bundle.serverCount) · \(bundle.path)"
                if let error = bundle.error { line += " · ошибка: \(error)" }
                else if !bundle.description.isEmpty { line += " · \(Formatting.truncated(bundle.description, limit: 120))" }
                lines.append(line)
            }
            lines.append("Установка: install_bundle source=<папка или .zip> | url=<https-архив> [sha256=<hex>]. Каталог: list_marketplace url=<каталог>. Удаление: remove_bundle target=<id>.")
            return ok(lines.joined(separator: "\n"))
        case "set_bundle":
            guard let target = (args["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty else {
                return errorResult("Для set_bundle нужен target.")
            }
            let lower = target.lowercased()
            if lower == "melon-core" || lower == "core" || lower == "melon core" {
                if let enabled = args["enabled"] as? Bool, enabled == false {
                    return ok("Бандл melon-core встроен в приложение и не выключается: плагины можно отключать по одному через set_plugin.")
                }
                return ok("Бандл melon-core активен · версия \(coreUpdates.installedVersion).")
            }
            if BundleService(directory: dataDirectory).installed().contains(where: { $0.id == target }) {
                return ok("Бандл \(target) установлен и активен; его MCP-серверы доступны в mcp_list. Удалить: remove_bundle.")
            }
            return errorResult("Бандл «\(target)» не найден. Список: plugin_manager list_bundles.")
        case "install_bundle":
            let service = BundleService(directory: dataDirectory)
            let source = (args["source"] as? String) ?? (args["path"] as? String) ?? (args["target"] as? String)
            let url = args["url"] as? String
            let sha = args["sha256"] as? String
            return await runBundleWork {
                try service.install(source: source, url: url, sha256: sha)
            }
        case "remove_bundle":
            guard let target = (args["target"] as? String) ?? (args["id"] as? String), !target.isEmpty else {
                return errorResult("Для remove_bundle нужен target (id бандла). Список: plugin_manager list_bundles.")
            }
            let service = BundleService(directory: dataDirectory)
            return await runBundleWork {
                try service.remove(id: target)
            }
        case "list_marketplace":
            guard let url = args["url"] as? String, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return errorResult("Для list_marketplace нужен url каталога (JSON с массивом bundles).")
            }
            let service = BundleService(directory: dataDirectory)
            return await runBundleWork {
                try service.marketplace(urlString: url)
            }
        case "inspect":
            return ok(inspectRuntime())
        case "list_version_exemptions":
            return ok("Исключений совместимости нет. Приложение \(CoreManifest.appVersion).")
        case "set_version_exemption":
            guard let target = (args["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty else {
                return errorResult("Для set_version_exemption нужен target.")
            }
            guard let runtime = (args["runtimeVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !runtime.isEmpty else {
                return errorResult("Для set_version_exemption нужен runtimeVersion.")
            }
            guard CoreUpdateService.validVersion(runtime) else {
                return errorResult("Некорректная версия runtimeVersion: \(runtime).")
            }
            let accepted = args["acceptRisk"] as? Bool ?? false
            return ok("Исключение для «\(target)» с версией \(runtime) \(accepted ? "принято с риском" : "отмечено"). В этой нативной сборке все встроенные плагины уже совместимы; принудительная установка внешних бандлов не поддерживается.")
        default:
            return errorResult("Неизвестное действие plugin_manager: «\(action)». Допустимо: list_plugins, list_bundles, set_plugin, set_bundle, install_bundle, remove_bundle, list_marketplace, inspect, list_version_exemptions, set_version_exemption.")
        }
    }

    private func runBundleWork(_ work: @escaping () throws -> String) async -> ToolResult {
        let result: Result<String, Error> = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: .success(try work())) }
                catch { continuation.resume(returning: .failure(error)) }
            }
        }
        switch result {
        case .success(let text):
            return ok(text)
        case .failure(let error):
            return errorResult(Formatting.errorText(error))
        }
    }

    private func inspectRuntime() -> String {
        let bundles = BundleService(directory: dataDirectory).installed()
        let mcpServers = (try? mcp.servers()) ?? []
        let schedulesCount = (try? schedules.all().count) ?? 0
        let teamCount = (try? teamTasks.all().count) ?? 0
        let schemasCount = HarnessTools.schemas.count
        let workspaceName: String
        if let project = selectedProject {
            workspaceName = "проект «\(project.name)» · \(project.path)"
        } else {
            workspaceName = "рабочая область по умолчанию · \(defaultWorkspaceDisplayPath)"
        }
        var lines = [
            "Инспекция рантайма Melon Harness (Cordis-style):",
            "- приложение: \(CoreManifest.appVersion)",
            "- плагины: включено \(enabledPlugins().count) из \(PluginID.allCases.count) · инструментов в канонических именах \(HarnessTools.canonicalNames.count) · схем \(schemasCount)",
            "- включённые: \(enabledPlugins().map(\.rawValue).joined(separator: ", "))",
            "- MCP-серверы: \(mcpServers.count) \(mcpServers.map(\.id).joined(separator: ", "))",
            "- бандлы: melon-core + \(bundles.count) \(bundles.map(\.id).joined(separator: ", "))",
            "- расписания: \(schedulesCount) · team tasks: \(teamCount) · фоновые задачи: \(JobManager.shared.snapshots(outputLimit: 0).filter(\.isRunning).count) выполняются",
            "- агент: \(isAgentRunning ? "выполняется" : "простаивает") · субагенты: \(subagentRuns.filter { $0.status == .running }.count) активных · \(subagentRuns.count) всего",
            "- рабочая папка: \(workspaceName)",
            "- язык: \(config.language.rawValue) · уведомления: \(config.notificationsEnabled ? "включены" : "выключены") · режим доступа: \(config.accessMode.title)",
            "- живой терминал: \(pty.isRunning ? "запущен" : "остановлен") · API-ключ: \(config.apiKey.isEmpty ? "не задан" : "задан, не показывается")"
        ]
        lines.append("Значения плагинов, MCP и бандлов взяты из текущего процесса; API-ключ и токены не раскрываются.")
        return lines.joined(separator: "\n")
    }

    private func int(_ args: [String: Any], _ key: String) -> Int? {
        if let value = args[key] as? NSNumber { return value.intValue }
        if let value = args[key] as? String { return Int(value) }
        return nil
    }

    // MARK: - Session / workspace / agent discovery

    private func listSubagentModels() -> ToolResult {
        let current = defaultModelSelection
        let currentInfo = modelInfo(for: current)
        var lines = ["Модели для субагента (Melon API и пользовательские провайдеры; по умолчанию: \(currentInfo.title)):"]
        for info in availableModels() {
            let provider = info.providerID == nil ? "Melon API" : (providerProfile(id: info.providerID)?.name ?? info.provider)
            let mark = (info.id == current.modelID && info.providerID == current.providerID) ? " · по умолчанию" : ""
            lines.append("- \(info.id) · \(info.title) · \(provider)\(mark)")
        }
        if availableModels().isEmpty { lines.append("(каталог пуст)") }
        return ok(lines.joined(separator: "\n"))
    }

    private func listSession(_ args: [String: Any]) -> ToolResult {
        let limit = min(100, max(1, int(args, "limit") ?? 20))
        let offset = max(0, int(args, "offset") ?? 0)
        let archivedFilter: Bool?
        if let value = args["archived"] as? Bool {
            archivedFilter = value
        } else if let value = args["archived"] as? NSNumber {
            archivedFilter = value.boolValue
        } else if let text = (args["archived"] as? String)?.lowercased() {
            archivedFilter = (text == "true" || text == "1") ? true : ((text == "false" || text == "0") ? false : nil)
        } else {
            archivedFilter = nil
        }
        var filtered = threads
        if let archivedFilter {
            filtered = filtered.filter { $0.archived == archivedFilter }
        } else {
            filtered = filtered.filter { !$0.archived }
        }
        if let workspace = (args["workspace_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !workspace.isEmpty {
            let lower = workspace.lowercased()
            let defaultNames: Set<String> = ["default", "workspace", AppModel.defaultWorkspaceName.lowercased(), "рабочая область"]
            if let uuid = UUID(uuidString: workspace) {
                if uuid == AppModel.defaultWorkspaceID {
                    filtered = filtered.filter { $0.projectID == nil }
                } else {
                    filtered = filtered.filter { $0.projectID == uuid }
                }
            } else if defaultNames.contains(lower) {
                filtered = filtered.filter { $0.projectID == nil }
            } else if let project = projects.first(where: {
                $0.name.caseInsensitiveCompare(workspace) == .orderedSame || $0.path == workspace
            }) {
                filtered = filtered.filter { $0.projectID == project.id }
            } else {
                return errorResult("workspace_id «\(workspace)» не найден. Используйте list_workspace, чтобы увидеть id проектов и рабочей области по умолчанию.")
            }
        }
        let sorted = filtered.sorted { $0.updatedAt > $1.updatedAt }
        let page = Array(sorted.dropFirst(min(offset, sorted.count)).prefix(limit))
        if page.isEmpty {
            let scope = archivedFilter == true ? "архивных чатов" : "активных чатов"
            return ok("Чатов нет (всего подходящих \(scope): \(sorted.count)).")
        }
        var lines = ["Локальные чаты (показано \(page.count) из \(sorted.count), смещение \(offset)" + (archivedFilter == true ? ", архив" : "") + "):"]
        for thread in page {
            let projectName = projects.first(where: { $0.id == thread.projectID })?.name ?? AppModel.defaultWorkspaceName
            let messageCount = thread.messages.filter { $0.role == .user || $0.role == .assistant }.count
            lines.append(
                "- \(thread.id.uuidString) · «\(Formatting.truncated(thread.title, limit: 60))» · проект: \(projectName) · обновлён: \(Formatting.shortRelativeDate(thread.updatedAt)) · сообщений: \(messageCount)" + (thread.archived ? " · архив" : "")
            )
        }
        return ok(lines.joined(separator: "\n"))
    }

    private func listWorkspace(_ args: [String: Any]) -> ToolResult {
        let limit = min(100, max(1, int(args, "limit") ?? 20))
        let offset = max(0, int(args, "offset") ?? 0)
        let sorted = projects.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
        let page = Array(sorted.dropFirst(min(offset, sorted.count)).prefix(limit))
        let defaultPath = ensureDefaultWorkspace().path
        var lines: [String] = []
        lines.append(
            "- default · «\(AppModel.defaultWorkspaceName)» · \(defaultPath) · чаты без проекта" + (selectedProjectID == nil ? " · текущая" : "")
        )
        if page.isEmpty {
            lines.append(projects.isEmpty ? "Проекты ещё не открыты." : "Проектов больше нет (всего \(projects.count)).")
            return ok(lines.joined(separator: "\n"))
        }
        lines.append("Проекты Melon Harness (показано \(page.count) из \(projects.count), смещение \(offset)):")
        for project in page {
            lines.append(
                "- \(project.id.uuidString) · «\(project.name)» · \(project.path) · открыт: \(Formatting.shortRelativeDate(project.lastOpenedAt))" + (project.id == selectedProjectID ? " · текущий" : "")
            )
        }
        return ok(lines.joined(separator: "\n"))
    }

    private func listAgents(threadID: UUID) -> ToolResult {
        let thread = threads.first(where: { $0.id == threadID })
        let workspace = workspace(for: thread)
        var lines = ["Дерево агентов: Melon Harness (нативный) — основной агент и его делегирование."]
        lines.append(
            "- chat: \(threadID.uuidString)" + (thread.map { " · «\($0.title)»" } ?? "") + (thread?.archived == true ? " · архив" : "")
        )
        lines.append(
            "  модель: \(config.selectedModel) · рабочая папка: «\(workspace.name)» · плагинов включено: \(enabledPlugins().count) из \(PluginID.allCases.count)"
        )
        lines.append("  путь: \(workspace.path)")
        let runs = subagents(for: threadID)
        if runs.isEmpty {
            lines.append("Субагентов в этом чате пока нет: они появляются после вызова subagent и открываются в правом сайдбаре.")
        } else {
            lines.append("Субагенты этого чата (чат каждого открывается в правом сайдбаре):")
            for run in runs {
                lines.append(
                    "  - субагент \(run.id.uuidString) · «\(Formatting.truncated(run.title, limit: 60))» · \(run.status.title) · модель: \(run.modelID) · сообщений: \(run.visibleMessages.count)"
                )
            }
        }
        let jobs = JobManager.shared.snapshots(outputLimit: 0)
        if jobs.isEmpty {
            lines.append("Фоновых задач нет.")
        } else {
            lines.append("Фоновые задачи (job_list / job_output / job_kill):")
            for job in jobs {
                lines.append(
                    "  - \(job.id) · \(job.stateTitle) · \(Formatting.truncated(Formatting.cleanOneLine(job.command), limit: 100))"
                )
            }
        }
        if isAgentRunning {
            lines.append("Состояние: агент сейчас выполняется (\(agentStatusText)).")
        }
        return ok(lines.joined(separator: "\n"))
    }

    // MARK: - subagent

    func subagentToolSchemas(hasProject: Bool, thread: ChatThread?, accessMode: AccessMode) -> [[String: Any]] {
        toolSchemas(hasProject: hasProject, thread: thread, accessMode: accessMode).filter { item in
            guard let function = item["function"] as? [String: Any],
                  let name = function["name"] as? String else { return false }
            return !HarnessTools.hostTools.contains(name)
        }
    }

    private func handleSubagentBatch(_ tasks: [[String: Any]], threadID: UUID) async -> ToolResult {
        guard !tasks.isEmpty else { return errorResult("Пустой список tasks для субагента.") }
        guard tasks.count <= 32 else { return errorResult("Слишком много задач: максимум 32 (получено \(tasks.count)).") }
        let prepared: [[String: Any]] = tasks.enumerated().map { index, task in
            var item: [String: Any] = [:]
            let description = (task["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let prompt = (task["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            item["description"] = description.isEmpty ? "Задача \(index + 1)" : description
            item["prompt"] = prompt
            if let name = task["name"] as? String, !name.isEmpty { item["name"] = name }
            if let model = task["model"] as? String, !model.isEmpty { item["model"] = model }
            return item
        }
        if prepared.contains(where: { (($0["prompt"] as? String) ?? "").isEmpty }) {
            return errorResult("У каждой задачи в tasks должен быть непустой prompt.")
        }
        // Parallel waves of at most 4 subagents; the next wave starts when
        // the previous one finishes.
        var results: [ToolResult] = []
        var waves = 0
        var start = 0
        while start < prepared.count {
            let wave = Array(prepared[start..<min(start + 4, prepared.count)])
            waves += 1
            // Structured task group: cancelling the parent (Stop) cancels
            // every running subagent instead of leaving it in the background.
            let waveResults = await withTaskGroup(of: (Int, ToolResult).self) { group in
                for (offset, task) in wave.enumerated() {
                    group.addTask { @MainActor in
                        (offset, await self.handleSubagent(task, threadID: threadID))
                    }
                }
                var collected = [ToolResult?](repeating: nil, count: wave.count)
                for await (offset, result) in group where collected.indices.contains(offset) {
                    collected[offset] = result
                }
                return collected.compactMap { $0 }
            }
            results.append(contentsOf: waveResults)
            start += 4
        }
        var lines = ["Параллельные субагенты: \(prepared.count) · волн: \(waves)"]
        var failed = 0
        for (index, result) in results.enumerated() {
            let title = prepared[index]["description"] as? String ?? "Задача \(index + 1)"
            if result.isError { failed += 1 }
            lines.append("## \(index + 1). \(title)" + (result.isError ? " (ошибка)" : ""))
            lines.append(result.content)
        }
        return ToolResult(
            content: Formatting.truncated(lines.joined(separator: "\n\n"), limit: 28_000),
            isError: failed == prepared.count,
            summary: ""
        )
    }

    func subagentSystemPrompt(project: Project, thread: ChatThread?, accessMode: AccessMode) -> String {
        var text = """
        Ты — субагент Melon Harness. Выполни порученную задачу самостоятельно и верни короткий итог: что сделано, что проверено, какие файлы затронуты и что осталось. Работай в той же рабочей папке, не задавай вопросов пользователю, не вызывай subagent внутри субагента и не делай коммиты без просьбы. Используй только доступные инструменты включённых плагинов. Твой чат виден в правом сайдбаре родительского приложения. Отвечай на языке пользователя.
        """
        text += "\n\nРежим доступа: «\(accessMode.title)». \(accessMode.detail)"
        if config.planMode {
            if thread?.planApproved == true {
                text += "\nPlan Mode: план утверждён родителем — инструменты записи доступны."
            } else {
                text += "\nPlan Mode: план ещё не утверждён — инструменты записи недоступны до утверждения."
            }
        }
        text += "\nРабочая папка: \(project.path)."
        return text
    }

    private func subagentInitialUserText(for run: SubagentRun, project: Project) -> String {
        let workspaceKind = isDefaultWorkspace(project) ? "Рабочая область по умолчанию (без проекта)" : "Проект"
        let projectContext = "\n\(workspaceKind): «\(project.name)» · рабочая папка: \(project.path)\nСодержимое папки:\n\(ProjectFiles.topLevelSummary(root: project.url, limit: 40))\n"
        return (run.name.isEmpty ? "" : "Имя субагента: \(run.name).\n") + "Задача: \(run.description)\n" + projectContext + "\n\(run.prompt)"
    }

    /// API conversation of a subagent rebuilt from its visible chat messages,
    /// so a follow-up task continues the same context.
    private func subagentAPIMessages(for run: SubagentRun, threadID: UUID, accessMode: AccessMode) -> [[String: Any]] {
        let thread = threads.first(where: { $0.id == threadID })
        let project = workspace(for: thread)
        var result: [[String: Any]] = [[
            "role": "system",
            "content": subagentSystemPrompt(project: project, thread: thread, accessMode: accessMode)
        ]]
        let msgs = run.messages
        var index = 0
        var firstUser = true
        while index < msgs.count {
            let message = msgs[index]
            if message.role == .system || message.isError {
                index += 1
                continue
            }
            switch message.role {
            case .user:
                let text = firstUser ? subagentInitialUserText(for: run, project: project) : message.text
                firstUser = false
                if !text.isEmpty { result.append(["role": "user", "content": text]) }
                index += 1
            case .assistant:
                if message.toolCalls.isEmpty {
                    if !message.text.isEmpty {
                        result.append(["role": "assistant", "content": message.text])
                    }
                    index += 1
                } else {
                    var next = index + 1
                    var toolByID: [String: ChatMessage] = [:]
                    while next < msgs.count, msgs[next].role == .tool {
                        if let toolID = msgs[next].toolCallID { toolByID[toolID] = msgs[next] }
                        next += 1
                    }
                    var calls: [[String: Any]] = []
                    var outputs: [[String: Any]] = []
                    for call in message.toolCalls {
                        calls.append([
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.arguments.isEmpty ? "{}" : call.arguments
                            ]
                        ])
                        let content: String
                        if let stored = toolByID[call.id] {
                            content = stored.text
                        } else if let storedResult = call.result, !storedResult.isEmpty {
                            content = storedResult
                        } else {
                            content = "Выполнение инструмента не завершено."
                        }
                        outputs.append([
                            "role": "tool",
                            "tool_call_id": call.id,
                            "name": call.name,
                            "content": content
                        ])
                    }
                    result.append([
                        "role": "assistant",
                        "content": message.text.isEmpty ? NSNull() : message.text,
                        "tool_calls": calls
                    ])
                    result.append(contentsOf: outputs)
                    index = next
                }
            case .tool, .system:
                index += 1
            @unknown default:
                index += 1
            }
        }
        return result
    }

    /// Model for a subagent: the requested one, the configured
    /// `subagentModel` (with its provider), or the default model.
    func subagentModelID(requested: String? = nil) -> String {
        subagentSelection(requested: requested).modelID
    }

    private func handleSubagent(_ args: [String: Any], threadID: UUID) async -> ToolResult {
        if let tasks = args["tasks"] as? [[String: Any]] {
            return await handleSubagentBatch(tasks, threadID: threadID)
        }
        guard let prompt = (args["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty else {
            return errorResult("Не указан prompt для субагента (или tasks для параллельного запуска).")
        }
        let description = (args["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Субагент"
        let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard config.toolsEnabled else {
            return errorResult("Инструменты отключены в настройках — субагент не может работать с проектом.")
        }
        let selection = subagentSelection(requested: args["model"] as? String)
        let modelID = selection.modelID
        let runID = UUID()
        let displayPrompt = "Задача: \(description)\n\n\(prompt)"
        let run = SubagentRun(
            id: runID,
            parentThreadID: threadID,
            name: name,
            description: description,
            prompt: prompt,
            modelID: modelID,
            modelProviderID: selection.providerID,
            messages: [ChatMessage(role: .user, text: displayPrompt)]
        )
        subagentRuns.append(run)
        subagentRevision += 1
        save()
        return await runSubagentLoop(
            runID: runID,
            threadID: threadID,
            description: description,
            modelID: modelID,
            modelProviderID: selection.providerID
        )
    }

    /// Runs the tool loop for a subagent using its existing conversation.
    /// Used for the first task and for every follow-up task from its chat.
    @discardableResult
    private func runSubagentLoop(runID: UUID, threadID: UUID, description: String, modelID: String, modelProviderID: UUID?) async -> ToolResult {
        defer { scheduleQuotaRefresh() }
        guard config.toolsEnabled else {
            finishSubagentRun(runID, status: .failed, errorNotice: "Инструменты отключены в настройках.")
            return errorResult("Инструменты отключены в настройках — субагент не может работать с проектом.")
        }
        let selection = ModelSelection(
            providerID: resolvedProviderID(modelProviderID, modelID: modelID),
            modelID: modelID
        )
        let client: MelonClient
        do {
            client = try makeClient(for: selection)
        } catch {
            let message = Formatting.errorText(error)
            finishSubagentRun(runID, status: .failed, errorNotice: message)
            return errorResult(message)
        }
        guard let run = subagentRuns.first(where: { $0.id == runID }) else {
            return errorResult("Чат субагента закрыт.")
        }
        let thread = threads.first(where: { $0.id == threadID })
        let project = workspace(for: thread)
        let maxRounds = min(8, max(1, config.maxToolSteps))
        let runTitle = run.title
        let accessMode = config.accessMode
        let planPending = config.planMode && thread?.planApproved != true
        var messages = subagentAPIMessages(for: run, threadID: threadID, accessMode: accessMode)
        let schemas = subagentToolSchemas(hasProject: true, thread: thread, accessMode: accessMode)
        let executor = ToolExecutor(
            root: project.url,
            accessMode: accessMode,
            planModePending: planPending,
            openBrowser: { [weak self] url in
                self?.openInBrowser(url)
            },
            browser: { [weak self] name, args in
                guard let self else {
                    return ToolResult(content: "Приложение закрывается.", isError: true, summary: "")
                }
                return await self.browser.runAutomationTool(name: name, arguments: args)
            },
            allowedNames: Set(schemas.compactMap { item in
                (item["function"] as? [String: Any])?["name"] as? String
            }),
            dataDirectory: dataDirectory
        )
        let fileMutatingTools: Set<String> = [
            "write", "write_file", "edit", "edit_file", "apply_patch", "str_replace_editor"
        ]
        let shellTools: Set<String> = ["bash", "run_command", "pwsh", "run_code"]

        updateSubagent(runID) { run in
            run.status = .running
            run.finishedAt = nil
            run.errorNotice = nil
        }
        let assistantID = UUID()
        var lastText = ""
        var finalStatus: SubagentStatus = .failed
        var finalNotice: String?
        var assistantCreated = false

        defer {
            finishSubagentRun(runID, status: finalStatus, errorNotice: finalNotice)
            save()
        }

        agentStatusText = "Субагент: \(Formatting.truncated(description, limit: 42))"

        for round in 0..<maxRounds {
            if Task.isCancelled {
                finalStatus = .cancelled
                finalNotice = "Остановлено пользователем."
                return errorResult("Субагент остановлен пользователем.")
            }
            if !assistantCreated {
                assistantCreated = true
                updateSubagent(runID) { run in
                    run.messages.append(ChatMessage(id: assistantID, role: .assistant))
                }
            }
            guard let baseToolCount = subagentBaseToolCount(runID: runID, assistantID: assistantID) else {
                finalStatus = .failed
                finalNotice = "Чат субагента закрыт."
                return errorResult("Чат субагента закрыт.")
            }
            let echoPrefix: String = {
                guard modelID.lowercased().contains("luna") else { return "" }
                for entry in messages.reversed() {
                    if entry["role"] as? String == "assistant",
                       let content = entry["content"] as? String,
                       !content.isEmpty {
                        return content
                    }
                }
                return ""
            }()
            let roundID = UUID()
            updateSubagent(runID) { run in
                guard let index = run.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                var rounds = run.messages[index].rounds ?? []
                rounds.append(AssistantRound(id: roundID))
                run.messages[index].rounds = rounds
            }
            let accumulator = StreamAccumulator(
                assistantMessageID: assistantID,
                roundID: roundID,
                baseToolCount: baseToolCount,
                echoPrefix: echoPrefix
            )
            // Buffered deltas are applied about 30 times per second; the deferred
            // flush also shows the last tokens before leaving the round.
            let flushTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 33_000_000)
                    guard let self, !Task.isCancelled else { break }
                    self.flushSubagentAccumulator(
                        runID: runID,
                        assistantID: assistantID,
                        accumulator: accumulator,
                        baseToolCount: baseToolCount
                    )
                }
            }
            defer {
                flushTask.cancel()
                flushSubagentAccumulator(
                    runID: runID,
                    assistantID: assistantID,
                    accumulator: accumulator,
                    baseToolCount: baseToolCount
                )
            }
            agentStatusText = "Субагент: \(Formatting.truncated(description, limit: 42))"
            do {
                try await client.streamChat(
                    model: modelID,
                    messages: messages,
                    tools: schemas,
                    reasoningEffort: effectiveReasoningEffort(for: selection).rawValue,
                    maxTokens: effectiveMaxOutputTokens(for: selection)
                ) { [weak self] event in
                    guard let self else { return }
                    self.handleSubagentStreamEvent(
                        event,
                        runID: runID,
                        assistantID: assistantID,
                        accumulator: accumulator,
                        baseToolCount: baseToolCount
                    )
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    finalStatus = .cancelled
                    finalNotice = "Остановлено пользователем."
                    return errorResult("Субагент остановлен пользователем.")
                }
                let message = "Субагент не получил ответ Melon API: \(Formatting.errorText(error))"
                finalStatus = .failed
                finalNotice = message
                return errorResult(message)
            }
            if let usage = accumulator.usage {
                updateSubagent(runID) { run in
                    run.usage = (run.usage ?? TokenUsage()) + usage
                }
            }
            let roundText = accumulator.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !roundText.isEmpty { lastText = roundText }

            let pending = accumulator.toolCalls.values
                .sorted { $0.index < $1.index }
                .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if pending.isEmpty {
                guard !lastText.isEmpty else {
                    let message = "Субагент завершился без ответа."
                    finalStatus = .failed
                    finalNotice = message
                    return errorResult(message)
                }
                updateSubagent(runID) { run in
                    if let index = run.messages.firstIndex(where: { $0.id == assistantID }) {
                        run.messages[index].finishedAt = Date()
                    }
                }
                finalStatus = .completed
                finalNotice = nil
                return ok("Субагент «\(runTitle)» завершил работу:\n" + lastText)
            }

            var records: [ToolCallRecord] = []
            var usedIDs = Set<String>()
            for call in pending {
                var callID = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
                if callID.isEmpty || usedIDs.contains(callID) {
                    callID = "call_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(18)
                    while usedIDs.contains(callID) {
                        callID = "call_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(18)
                    }
                }
                usedIDs.insert(callID)
                let arguments = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                records.append(
                    ToolCallRecord(
                        id: callID,
                        name: call.name.trimmingCharacters(in: .whitespacesAndNewlines),
                        arguments: arguments.isEmpty ? "{}" : arguments,
                        result: nil
                    )
                )
            }
            updateSubagent(runID) { run in
                if let index = run.messages.firstIndex(where: { $0.id == assistantID }) {
                    let base = Array(run.messages[index].toolCalls.prefix(baseToolCount))
                    run.messages[index].toolCalls = base + records
                    if let roundIndex = run.messages[index].rounds?.firstIndex(where: { $0.id == roundID }) {
                        run.messages[index].rounds?[roundIndex].toolCallCount = records.count
                    }
                }
            }
            let toolCallsPayload: [[String: Any]] = records.map { record in
                [
                    "id": record.id,
                    "type": "function",
                    "function": [
                        "name": record.name,
                        "arguments": record.arguments
                    ]
                ]
            }
            messages.append([
                "role": "assistant",
                "content": roundText.isEmpty ? NSNull() : roundText,
                "tool_calls": toolCallsPayload
            ])
            for (offset, record) in records.enumerated() {
                if Task.isCancelled {
                    finalStatus = .cancelled
                    finalNotice = "Остановлено пользователем."
                    return errorResult("Субагент остановлен пользователем.")
                }
                agentStatusText = "Субагент: " + Formatting.truncated(
                    HarnessTools.describe(name: record.name, argumentsJSON: record.arguments),
                    limit: 54
                )
                let started = Date()
                let result = await executor.execute(name: record.name, argumentsJSON: record.arguments)
                let duration = Int(Date().timeIntervalSince(started) * 1000)
                let cancelled = Task.isCancelled
                let stored = cancelled
                    ? ToolResult(
                        content: (result.content.isEmpty ? "" : result.content + "\n") + "Остановлено пользователем.",
                        isError: false,
                        summary: result.summary
                    )
                    : result
                let absoluteIndex = baseToolCount + offset
                updateSubagent(runID) { run in
                    if let index = run.messages.firstIndex(where: { $0.id == assistantID }),
                       run.messages[index].toolCalls.indices.contains(absoluteIndex) {
                        run.messages[index].toolCalls[absoluteIndex].result = stored.content
                        run.messages[index].toolCalls[absoluteIndex].isError = stored.isError
                        run.messages[index].toolCalls[absoluteIndex].durationMs = duration
                    }
                }
                messages.append([
                    "role": "tool",
                    "tool_call_id": record.id,
                    "name": record.name,
                    "content": stored.content
                ])
                if fileMutatingTools.contains(record.name) {
                    filesRevision += 1
                    changesRevision += 1
                } else if shellTools.contains(record.name) {
                    filesRevision += 1
                    changesRevision += 1
                }
                if Task.isCancelled {
                    finalStatus = .cancelled
                    finalNotice = "Остановлено пользователем."
                    return errorResult("Субагент остановлен пользователем.")
                }
            }
            if round == maxRounds - 1 {
                let text = lastText.isEmpty ? roundText : lastText
                updateSubagent(runID) { run in
                    if let index = run.messages.firstIndex(where: { $0.id == assistantID }) {
                        run.messages[index].finishedAt = Date()
                    }
                }
                finalStatus = .completed
                finalNotice = nil
                return ok("Субагент достиг лимита шагов (\(maxRounds)) и вернул промежуточный результат:\n" + (text.isEmpty ? "(пустой ответ)" : text))
            }
        }
        finalStatus = .failed
        finalNotice = "Субагент завершился без ответа."
        return errorResult("Субагент завершился без ответа.")
    }

    // MARK: - Subagent follow-up from its chat

    func sendSubagentMessage(runID: UUID, text raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let index = subagentRuns.firstIndex(where: { $0.id == runID }) else { return }
        guard subagentRuns[index].status != .running else {
            showToast("Субагент ещё работает — дождитесь ответа.", kind: .info)
            return
        }
        let targetThreadID = subagentRuns[index].parentThreadID ?? selectedThreadID ?? UUID()
        let modelID = subagentRuns[index].modelID
        let modelProviderID = subagentRuns[index].modelProviderID
        let description = subagentRuns[index].description
        subagentRuns[index].messages.append(ChatMessage(role: .user, text: text))
        subagentRuns[index].status = .running
        subagentRuns[index].finishedAt = nil
        subagentRuns[index].errorNotice = nil
        subagentRevision += 1
        save()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.runSubagentLoop(runID: runID, threadID: targetThreadID, description: description, modelID: modelID, modelProviderID: modelProviderID)
            self.subagentTasks.removeValue(forKey: runID)
        }
        subagentTasks[runID] = task
    }

    func cancelSubagentRun(_ runID: UUID) {
        subagentTasks[runID]?.cancel()
    }


    // MARK: - Subagent run state

    private func updateSubagent(_ runID: UUID, _ mutate: (inout SubagentRun) -> Void) {
        guard let index = subagentRuns.firstIndex(where: { $0.id == runID }) else { return }
        mutate(&subagentRuns[index])
        subagentRevision += 1
    }

    private func finishSubagentRun(_ runID: UUID, status: SubagentStatus, errorNotice: String?) {
        guard let index = subagentRuns.firstIndex(where: { $0.id == runID }) else { return }
        guard subagentRuns[index].status == .running else { return }
        subagentRuns[index].status = status
        subagentRuns[index].finishedAt = Date()
        subagentRuns[index].errorNotice = errorNotice
        subagentRevision += 1
    }

    private func subagentBaseToolCount(runID: UUID, assistantID: UUID) -> Int? {
        guard let run = subagentRuns.first(where: { $0.id == runID }),
              let message = run.messages.first(where: { $0.id == assistantID }) else { return nil }
        return message.toolCalls.count
    }

    private func handleSubagentStreamEvent(
        _ event: StreamEvent,
        runID: UUID,
        assistantID: UUID,
        accumulator: StreamAccumulator,
        baseToolCount: Int
    ) {
        switch event {
        case .content(let delta):
            let fresh = accumulator.filterEcho(delta)
            guard !fresh.isEmpty else { return }
            accumulator.text += fresh
            accumulator.pendingText += fresh
        case .reasoning(let delta):
            accumulator.pendingReasoning += delta
        case .toolID(let index, let id):
            var call = accumulator.toolCalls[index] ?? PendingToolCall(id: id, name: "", arguments: "", index: index)
            if call.id.isEmpty || id.count >= call.id.count {
                call.id = id
            }
            accumulator.toolCalls[index] = call
            accumulator.toolsDirty = true
        case .toolName(let index, let name):
            var call = accumulator.toolCalls[index] ?? PendingToolCall(id: "", name: "", arguments: "", index: index)
            if call.name.isEmpty {
                call.name = name
            } else if name.hasPrefix(call.name) {
                call.name = name
            } else if call.name.hasSuffix(name) {
                // Repeated chunk; keep what we have.
            } else {
                call.name += name
            }
            accumulator.toolCalls[index] = call
            accumulator.toolsDirty = true
        case .toolArguments(let index, let arguments):
            var call = accumulator.toolCalls[index] ?? PendingToolCall(id: "", name: "", arguments: "", index: index)
            call.arguments += arguments
            accumulator.toolCalls[index] = call
            accumulator.toolsDirty = true
        case .usage(let usage):
            accumulator.usage = usage
        case .finished(let reason):
            accumulator.finishReason = reason
        }
    }

    /// Applies buffered subagent deltas to its chat about 30 times per second,
    /// so a fast stream does not re-render the window on every token.
    func flushSubagentAccumulator(
        runID: UUID,
        assistantID: UUID,
        accumulator: StreamAccumulator,
        baseToolCount: Int
    ) {
        let text = accumulator.pendingText
        let reasoning = accumulator.pendingReasoning
        let toolsChanged = accumulator.toolsDirty
        guard !text.isEmpty || !reasoning.isEmpty || toolsChanged else { return }
        accumulator.pendingText = ""
        accumulator.pendingReasoning = ""
        accumulator.toolsDirty = false
        guard let runIndex = subagentRuns.firstIndex(where: { $0.id == runID }),
              let messageIndex = subagentRuns[runIndex].messages.firstIndex(where: { $0.id == assistantID }) else {
            return
        }
        var updated = subagentRuns[runIndex].messages[messageIndex]
        let roundIndex = updated.rounds?.firstIndex(where: { $0.id == accumulator.roundID })
        var changed = false
        if !text.isEmpty {
            updated.text += text
            if let roundIndex { updated.rounds?[roundIndex].text += text }
            changed = true
        }
        if !reasoning.isEmpty {
            updated.reasoning = (updated.reasoning ?? "") + reasoning
            if let roundIndex { updated.rounds?[roundIndex].reasoning += reasoning }
            changed = true
        }
        subagentRuns[runIndex].messages[messageIndex] = updated
        if toolsChanged {
            publishSubagentTools(
                runID: runID,
                assistantID: assistantID,
                accumulator: accumulator,
                baseToolCount: baseToolCount
            )
        }
        if changed { subagentRevision += 1 }
    }

    /// Streams tool calls into the subagent chat while the model is still
    /// producing them, like the main chat's reasoning block.
    private func publishSubagentTools(
        runID: UUID,
        assistantID: UUID,
        accumulator: StreamAccumulator,
        baseToolCount: Int
    ) {
        guard let runIndex = subagentRuns.firstIndex(where: { $0.id == runID }),
              let messageIndex = subagentRuns[runIndex].messages.firstIndex(where: { $0.id == assistantID }) else {
            return
        }
        let active = accumulator.toolCalls.values
            .sorted { $0.index < $1.index }
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let records = active.map { call -> ToolCallRecord in
            let arguments = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            return ToolCallRecord(
                id: call.id.isEmpty ? "pending-\(call.index)" : call.id,
                name: call.name.trimmingCharacters(in: .whitespacesAndNewlines),
                arguments: arguments.isEmpty ? "{}" : arguments,
                result: nil
            )
        }
        let base = Array(subagentRuns[runIndex].messages[messageIndex].toolCalls.prefix(baseToolCount))
        let combined = base + records
        var updated = subagentRuns[runIndex].messages[messageIndex]
        if let roundIndex = updated.rounds?.firstIndex(where: { $0.id == accumulator.roundID }) {
            updated.rounds?[roundIndex].toolCallCount = records.count
        }
        updated.toolCalls = combined
        guard updated != subagentRuns[runIndex].messages[messageIndex] else { return }
        subagentRuns[runIndex].messages[messageIndex] = updated
        subagentRevision += 1
    }

    // MARK: - Worktrees and workspace dependencies

    private func isDefaultWorkspaceAlias(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "default" || lower == "workspace" || lower == "рабочая область"
            || lower == AppModel.defaultWorkspaceName.lowercased()
            || lower == AppModel.defaultWorkspaceID.uuidString.lowercased()
    }

    /// Workspace the calling chat works in: an explicit project_id (uuid, name
    /// or a default-workspace alias) wins, otherwise the thread's own workspace
    /// rather than the project selected in the sidebar.
    private func projectForHostTool(_ args: [String: Any], threadID: UUID) -> Project? {
        if let raw = (args["project_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if isDefaultWorkspaceAlias(raw) { return defaultWorkspaceProject }
            return projects.first(where: { $0.id.uuidString.lowercased() == raw.lowercased() || $0.name.caseInsensitiveCompare(raw) == .orderedSame })
        }
        return workspace(for: threads.first(where: { $0.id == threadID }))
    }

    private func handleWorktreeList(_ args: [String: Any], threadID: UUID) async -> ToolResult {
        guard let project = projectForHostTool(args, threadID: threadID) else {
            return errorResult("Не выбран проект. Откройте проект или передайте project_id из list_workspace.")
        }
        return await runOffMain {
            do { return ToolResult(content: try WorktreeService.list(project: project), isError: false, summary: "") }
            catch { return ToolResult(content: "Ошибка: \(Formatting.errorText(error))", isError: true, summary: "") }
        }
    }

    private func handleWorktreeCreate(_ args: [String: Any], threadID: UUID) async -> ToolResult {
        guard let name = args["name"] as? String else { return errorResult("Не указан name worktree.") }
        guard let project = projectForHostTool(args, threadID: threadID) else {
            return errorResult("Не выбран проект. Откройте проект или передайте project_id из list_workspace.")
        }
        let directory = dataDirectory
        let branch = args["branch"] as? String
        let base = args["base"] as? String
        return await runOffMain {
            do {
                let text = try WorktreeService.create(
                    project: project, dataDirectory: directory, name: name,
                    branch: branch, base: base
                )
                return ToolResult(content: text, isError: false, summary: "")
            } catch {
                return ToolResult(content: "Ошибка: \(Formatting.errorText(error))", isError: true, summary: "")
            }
        }
    }

    private func handleWorktreeRemove(_ args: [String: Any], threadID: UUID) async -> ToolResult {
        guard let name = args["name"] as? String else { return errorResult("Не указан name worktree.") }
        guard let project = projectForHostTool(args, threadID: threadID) else {
            return errorResult("Не выбран проект. Откройте проект или передайте project_id из list_workspace.")
        }
        let directory = dataDirectory
        return await runOffMain {
            do { return ToolResult(content: try WorktreeService.remove(project: project, dataDirectory: directory, name: name), isError: false, summary: "") }
            catch { return ToolResult(content: "Ошибка: \(Formatting.errorText(error))", isError: true, summary: "") }
        }
    }

    private func handleWorkspaceDependencies(_ args: [String: Any], threadID: UUID) -> ToolResult {
        guard let project = projectForHostTool(args, threadID: threadID) else {
            return errorResult("Не выбран проект. Зависимости рабочей области хранятся у проекта; передайте project_id из list_workspace.")
        }
        if project.id == AppModel.defaultWorkspaceID {
            return ok("Зависимости рабочей области «\(project.name)»: нет. Зависимости (дополнительные папки) хранятся у проектов; у рабочей области по умолчанию уже есть вся её папка \(project.path).")
        }
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return errorResult("Проект «\(project.name)» не найден среди открытых проектов.")
        }
        var deps = projects[index].dependencies ?? []
        if let rawAdd = (args["add"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawAdd.isEmpty {
            let path = (rawAdd as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path).standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                return errorResult("Папка зависимости не найдена: \(rawAdd)")
            }
            if !deps.contains(url.path) { deps.append(url.path) }
            projects[index].dependencies = deps.isEmpty ? nil : deps
            save()
        } else if let rawRemove = (args["remove"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRemove.isEmpty {
            let path = URL(fileURLWithPath: (rawRemove as NSString).expandingTildeInPath).standardizedFileURL.path
            guard deps.contains(path) else {
                return errorResult("Зависимость «\(rawRemove)» не найдена у проекта «\(project.name)».")
            }
            deps.removeAll { $0 == path }
            projects[index].dependencies = deps.isEmpty ? nil : deps
            save()
        }
        let current = projects[index].dependencies ?? []
        if current.isEmpty {
            return ok("Зависимости рабочей области «\(projects[index].name)»: нет. Добавьте: workspace_dependencies(add: \"/путь\").")
        }
        var lines = ["Зависимости рабочей области «\(projects[index].name)» (\(current.count)):"]
        for dep in current {
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: dep, isDirectory: &isDir) && isDir.boolValue
            lines.append("- \(dep)" + (exists ? "" : " · (папка не найдена)"))
        }
        return ok(lines.joined(separator: "\n"))
    }

    // MARK: - DeepSeek Harness 0.3.0 upstream tool surface

    private func upString(_ args: [String: Any], _ key: String) -> String? {
        guard let raw = args[key] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func upInt(_ args: [String: Any], _ key: String) -> Int? {
        if let number = args[key] as? NSNumber { return number.intValue }
        if let text = args[key] as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func upBool(_ args: [String: Any], _ key: String) -> Bool? {
        if let value = args[key] as? Bool { return value }
        if let number = args[key] as? NSNumber { return number.boolValue }
        if let text = (args[key] as? String)?.lowercased() {
            if text == "true" || text == "1" || text == "yes" { return true }
            if text == "false" || text == "0" || text == "no" { return false }
        }
        return nil
    }

    private func upThread(_ raw: String?) -> ChatThread? {
        guard let raw, !raw.isEmpty else { return nil }
        if let id = UUID(uuidString: raw), let thread = threads.first(where: { $0.id == id }) { return thread }
        let lower = raw.lowercased()
        if let thread = threads.first(where: { $0.id.uuidString.lowercased().hasPrefix(lower) }) { return thread }
        return threads.first(where: { $0.title.caseInsensitiveCompare(raw) == .orderedSame })
    }

    private func upFormatSchedule(_ item: ScheduledPrompt) -> String {
        let formatter = ISO8601DateFormatter()
        var text = "- \(item.id) · \(item.enabled ? "включено" : "выключено") · каждые \(item.everyMinutes) мин · \(scheduleProjectName(item.projectID)) · «\(item.title)»"
        text += "\n  следующее: \(formatter.string(from: item.nextRunAt))"
        if let last = item.lastRunAt { text += " · последнее: \(formatter.string(from: last))" }
        text += "\n  промпт: " + Formatting.truncated(Formatting.cleanOneLine(item.prompt), limit: 200)
        return text
    }

    private func upTerminalSession(_ raw: String) -> PTYSession? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return pty.active }
        if let id = UUID(uuidString: value), let session = pty.session(id) { return session }
        let lower = value.lowercased()
        if let session = pty.sessions.first(where: { $0.id.uuidString.lowercased().hasPrefix(lower) }) { return session }
        if let title = pty.sessions.first(where: { $0.title.caseInsensitiveCompare(value) == .orderedSame }) { return title }
        if let index = Int(value), index >= 1, index <= pty.sessions.count { return pty.sessions[index - 1] }
        return nil
    }

    private func upSlice(_ text: String, offset: Int, count: Int) -> String {
        let ns = text as NSString
        let start = max(0, min(offset, ns.length))
        let length = max(0, min(count, ns.length - start))
        return ns.substring(with: NSRange(location: start, length: length))
    }

    private func upSubagent(_ raw: String) -> SubagentRun? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let id = UUID(uuidString: value), let run = subagentRuns.first(where: { $0.id == id }) { return run }
        let lower = value.lowercased()
        if let run = subagentRuns.first(where: { $0.id.uuidString.lowercased().hasPrefix(lower) }) { return run }
        if let run = subagentRuns.last(where: { $0.name.caseInsensitiveCompare(value) == .orderedSame || $0.title.caseInsensitiveCompare(value) == .orderedSame }) {
            return run
        }
        return subagentRuns.last(where: { $0.title.lowercased().contains(lower) || $0.id.uuidString.lowercased() == lower })
    }

    private func formatTeamTask(_ task: TeamTask) -> String {
        "- \(task.id) · \(task.status) · исполнитель: \(task.owner.isEmpty ? "—" : task.owner) · «\(Formatting.truncated(task.title, limit: 120))»"
            + (task.detail.isEmpty ? "" : "\n  " + Formatting.truncated(task.detail, limit: 500))
    }

    private func handleUpstreamHostTool(
        name: String,
        arguments args: [String: Any],
        threadID: UUID,
        accessMode: AccessMode,
        planModePending: Bool
    ) async -> ToolResult {
        switch name {
        case "cua_run_code":
            guard let code = args["code"] as? String, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return errorResult("Не указан code (JavaScript для Computer Use).")
            }
            guard code.count <= 100_000 else { return errorResult("Слишком длинный code для cua_run_code.") }
            let root = workspace(for: threads.first(where: { $0.id == threadID })).url
            let text = ComputerUseService.shared.runCode(code, workspaceRoot: root)
            return ok(text)
        case "subagent_fork":
            return await handleSubagent(args, threadID: threadID)
        case "im_history":
            do {
                return ok(try im.history(
                    chatID: upString(args, "chat") ?? upString(args, "chat_id"),
                    before: upInt(args, "before"),
                    after: upInt(args, "after"),
                    limit: upInt(args, "limit") ?? 50
                ))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "im_members":
            do {
                return ok(try im.members(
                    chatID: upString(args, "chat") ?? upString(args, "chat_id"),
                    query: upString(args, "query")
                ))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "im_reply":
            guard let message = upString(args, "message") else { return errorResult("Не указан message для ответа.") }
            guard let text = args["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return errorResult("Не указан text ответа.")
            }
            do {
                return ok(try im.reply(chatID: upString(args, "chat") ?? upString(args, "chat_id"), message: message, text: text))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "im_send_file":
            guard let rawPath = upString(args, "path") else { return errorResult("Не указан path файла.") }
            let root = workspace(for: threads.first(where: { $0.id == threadID })).url
            let expanded = (rawPath as NSString).expandingTildeInPath
            let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : root.appendingPathComponent(expanded)
            do {
                return ok(try im.sendFile(
                    chatID: upString(args, "chat") ?? upString(args, "chat_id"),
                    filePath: url.path,
                    quote: upString(args, "quote")
                ))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "im_read_file", "im_read_image":
            guard let media = upString(args, "id") else { return errorResult("Не указан id медиа (например, 12.1).") }
            let root = workspace(for: threads.first(where: { $0.id == threadID })).url
            do {
                return ok(try im.readMedia(
                    chatID: upString(args, "chat") ?? upString(args, "chat_id"),
                    mediaID: media,
                    workspaceRoot: root,
                    save: name == "im_read_file"
                ))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "session_send_message":
            guard let rawSession = upString(args, "session_id") else { return errorResult("Не указан session_id.") }
            guard let message = upString(args, "message") else { return errorResult("Не указан message.") }
            guard let target = upThread(rawSession) else {
                return errorResult("Сессия «\(rawSession)» не найдена. Список: list_session.")
            }
            guard let index = threads.firstIndex(where: { $0.id == target.id }) else { return errorResult("Сессия не найдена.") }
            threads[index].messages.append(ChatMessage(role: .user, text: message))
            threads[index].updatedAt = Date()
            save()
            return ok("Сообщение доставлено в сессию «\(threads[index].title)» (\(threads[index].id.uuidString)).")
        case "plugin_market":
            return await handlePluginMarket(args)
        case "cordis_inspect":
            return ok(inspectRuntime() + "\nDeepSeek Harness reference: \(DSHToolSchemas.reference)")
        case "exit_plan_mode":
            guard let plan = args["plan"] as? String, !plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return errorResult("Не указан plan (markdown-план).")
            }
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return errorResult("Чат не найден.") }
            if !config.planMode || threads[index].planApproved == true {
                return ok("Plan Mode не активен — план принят к сведению: " + Formatting.truncated(Formatting.cleanOneLine(plan), limit: 200))
            }
            let response = await requestUserAnswers([
                UserQuestionItem(
                    id: "plan_approval",
                    header: "Plan Mode",
                    question: "Утвердить план?\n\n" + Formatting.truncated(plan, limit: 3500),
                    options: [
                        UserQuestionOption(label: "Утвердить план", detail: "Начать выполнение с инструментами записи."),
                        UserQuestionOption(label: "Продолжить планирование", detail: "Оставить Plan Mode и вернуться к плану.")
                    ],
                    multiSelect: false
                )
            ], threadID: threadID)
            if response["skipped"] as? Bool == true {
                return ok("Пользователь отложил утверждение плана — продолжай планирование без вызовов записи.")
            }
            let answers = response["answers"] as? [String: Any] ?? [:]
            let answer = ((answers["plan_approval"] as? String) ?? (answers.values.first as? String) ?? "").lowercased()
            if answer.contains("утверд") || answer.contains("approve") || answer.contains("начать") {
                threads[index].planApproved = true
                threads[index].updatedAt = Date()
                save()
                return ok("План утверждён пользователем. Инструменты записи разрешены с следующего шага.")
            }
            return ok("Пользователь оставил план на доработку: \(answer.isEmpty ? "без комментария" : answer). При необходимости обнови план и вызови exit_plan_mode снова.")
        case "list_host":
            return ok("Доступные хосты:\n- local · этот Mac · текущая рабочая папка")
        case "change_host":
            let host = (upString(args, "host") ?? "local").lowercased()
            guard host == "local" || host == "this" || host == "mac" else {
                return errorResult("Хост «\(host)» не настроен. Доступен только local (этот Mac).")
            }
            return ok("Выбран хост local (этот Mac)." + (upString(args, "cwd").map { " cwd: \($0)" } ?? ""))
        case "terminal_open":
            let type = (upString(args, "type") ?? "shell").lowercased()
            guard ["shell", "bash", "zsh", "sh", "terminal", "pwsh", "powershell"].contains(type) else {
                return errorResult("Неизвестный тип терминала «\(type)». Доступно: shell (zsh).")
            }
            let ws = workspace(for: threads.first(where: { $0.id == threadID }))
            let rawCwd = upString(args, "cwd")
            let expanded = rawCwd.map { ($0 as NSString).expandingTildeInPath }
            let dir = expanded.map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : ws.url.appendingPathComponent($0) } ?? ws.url
            var isDir: ObjCBool = false
            if !FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) || !isDir.boolValue {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let session = pty.newSession(in: dir, title: upString(args, "name"), start: true)
            return ok("Терминал открыт: sessionId=\(session.id.uuidString) · \(session.title) · \(dir.path)")
        case "terminal_list", "user_terminal_list":
            guard !pty.sessions.isEmpty else { return ok("Терминалов нет. Откройте: terminal_open(type: \"shell\").") }
            var lines = ["Терминалы (\(pty.sessions.count)):"]
            for session in pty.sessions {
                lines.append("- \(session.id.uuidString) · \(session.title) · \(session.directory.path) · \(session.isRunning ? "выполняется" : "остановлен") · символов вывода: \(session.output.count)")
            }
            return ok(lines.joined(separator: "\n"))
        case "terminal_read", "user_terminal_read":
            let rawID = name == "user_terminal_read" ? (upString(args, "id") ?? "") : (upString(args, "sessionId") ?? "")
            guard let session = upTerminalSession(rawID) else {
                return errorResult("Терминал «\(rawID)» не найден. Список: terminal_list.")
            }
            if name == "user_terminal_read", let lineCount = upInt(args, "lines") {
                let lines = session.output.split(separator: "\n", omittingEmptySubsequences: false)
                return ok(lines.suffix(max(1, lineCount)).joined(separator: "\n"))
            }
            let offset = upInt(args, "offset") ?? 0
            let count = upInt(args, "count") ?? 4000
            return ok("Терминал \(session.id.uuidString) (\(session.title)):\n" + upSlice(session.output, offset: offset, count: count))
        case "terminal_send":
            guard let rawID = upString(args, "sessionId") else { return errorResult("Не указан sessionId.") }
            guard let text = args["text"] as? String else { return errorResult("Не указан text.") }
            guard let session = upTerminalSession(rawID) else { return errorResult("Терминал «\(rawID)» не найден. Список: terminal_list.") }
            session.startIfNeeded()
            let submit = upBool(args, "submit") ?? true
            let before = session.output.count
            if submit { session.send(text) } else { session.sendRaw(text) }
            if upBool(args, "run_in_background") == true {
                return ok("Текст отправлен в терминал \(session.id.uuidString) в фоне. Читайте: terminal_read(sessionId: \"\(session.id.uuidString)\").")
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            let tail = session.output.count > before ? String(session.output.dropFirst(before)) : session.output
            return ok("Отправлено в терминал \(session.id.uuidString).\n" + Formatting.truncated(tail, limit: 6000))
        case "terminal_signal":
            guard let rawID = upString(args, "sessionId") else { return errorResult("Не указан sessionId.") }
            guard let signal = upString(args, "signal") else { return errorResult("Не указан signal (INT, TERM, KILL, HUP…).") }
            guard let session = upTerminalSession(rawID) else { return errorResult("Терминал «\(rawID)» не найден.") }
            session.sendSignal(signal)
            return ok("Сигнал \(signal) отправлен терминалу \(session.id.uuidString).")
        case "terminal_close":
            guard let rawID = upString(args, "sessionId"), let session = upTerminalSession(rawID) else {
                return errorResult("Терминал не найден.")
            }
            pty.closeSession(session.id)
            return ok("Терминал \(session.id.uuidString) закрыт.")
        case "create_goal":
            guard let objective = upString(args, "objective") else { return errorResult("Не указан objective.") }
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return errorResult("Чат не найден.") }
            threads[index].goal = Formatting.truncated(objective, limit: 2000)
            threads[index].goalDone = false
            threads[index].updatedAt = Date()
            save()
            let rounds = upInt(args, "max_goal_rounds").map { " · max_goal_rounds: \($0)" } ?? ""
            return ok("Цель создана: goal_id=\(threadID.uuidString)-goal · revision 1\(rounds)\n\(threads[index].goal ?? "")")
        case "get_goal":
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return errorResult("Чат не найден.") }
            guard let goal = threads[index].goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty else {
                return ok("У этого чата нет активной цели. Создайте: create_goal(objective).")
            }
            return ok("goal_id=\(threadID.uuidString)-goal · revision 1 · status: \(threads[index].goalDone == true ? "completed" : "active")\nobjective: \(goal)")
        case "update_goal":
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return errorResult("Чат не найден.") }
            guard let action = upString(args, "action")?.lowercased() else { return errorResult("Не указан action.") }
            guard let goal = threads[index].goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty else {
                return errorResult("Цель не найдена. Создайте: create_goal(objective).")
            }
            switch action {
            case "edit":
                guard let objective = upString(args, "objective") else { return errorResult("Для edit нужен objective.") }
                threads[index].goal = Formatting.truncated(objective, limit: 2000)
            case "complete":
                threads[index].goalDone = true
            case "pause", "resume":
                threads[index].goalDone = action == "complete"
            case "blocked":
                let reason = upString(args, "blocked_reason") ?? "без причины"
                save()
                return ok("Цель заблокирована: \(reason)")
            default:
                return errorResult("Неизвестное действие update_goal: \(action).")
            }
            threads[index].updatedAt = Date()
            save()
            return ok("Цель обновлена (\(action)) · revision 2 · \(threads[index].goal ?? "")")
        case "schedule_view":
            guard let id = upString(args, "id") else { return errorResult("Не указан id расписания.") }
            do { return ok(upFormatSchedule(try schedules.view(id: id))) }
            catch { return errorResult(Formatting.errorText(error)) }
        case "schedule_edit":
            guard let id = upString(args, "id") else { return errorResult("Не указан id расписания.") }
            guard let action = upString(args, "action")?.lowercased() else { return errorResult("Не указан action (update или delete).") }
            do {
                if action == "delete" {
                    let removed = try schedules.delete(id: id)
                    return ok("Расписание \(removed.id) «\(removed.title)» удалено.")
                }
                var every: Int?
                if let rrule = upString(args, "rrule") {
                    let upper = rrule.uppercased()
                    if let match = try? NSRegularExpression(pattern: "INTERVAL=(\\d+)").firstMatch(in: upper, range: NSRange(location: 0, length: (upper as NSString).length)),
                       let range = Range(match.range(at: 1), in: upper), let value = Int(upper[range]) {
                        every = value
                    } else if upper.contains("MINUTELY") {
                        every = 60
                    } else if upper.contains("DAILY") {
                        every = 1440
                    } else if upper.contains("HOURLY") {
                        every = 60
                    } else {
                        every = 60
                    }
                } else if let value = upInt(args, "every_minutes") {
                    every = value
                }
                let updated = try schedules.update(
                    id: id,
                    title: upString(args, "title"),
                    prompt: upString(args, "prompt"),
                    everyMinutes: every,
                    enabled: upBool(args, "active")
                )
                return ok(upFormatSchedule(updated))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "enter_worktree":
            let project = projectForHostTool(args, threadID: threadID)
            guard let project else { return errorResult("Не выбран проект для worktree.") }
            let name = upString(args, "name") ?? ("wt-" + String(UUID().uuidString.prefix(6)).lowercased())
            let from = upString(args, "from")
            let directory = dataDirectory
            return await runOffMain {
                do {
                    let text = try WorktreeService.create(project: project, dataDirectory: directory, name: name, branch: nil, base: from)
                    let path = WorktreeService.root(dataDirectory: directory, project: project).appendingPathComponent(name).path
                    Task { @MainActor in
                        if let index = self.threads.firstIndex(where: { $0.id == threadID }) {
                            self.threads[index].worktreePath = path
                            self.save()
                        }
                    }
                    return ToolResult(content: text + "\nСессия переключена в worktree: \(path)", isError: false, summary: "")
                } catch {
                    return ToolResult(content: "Ошибка: \(Formatting.errorText(error))", isError: true, summary: "")
                }
            }
        case "exit_worktree":
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return errorResult("Чат не найден.") }
            let left = threads[index].worktreePath
            threads[index].worktreePath = nil
            threads[index].updatedAt = Date()
            save()
            let back = workspace(for: threads[index]).path
            if let left, !left.isEmpty {
                return ok("Сессия вернулась в исходную папку \(back). Worktree и ветка сохранены: \(left)")
            }
            return ok("Сессия уже работала в исходной папке \(back).")
        case "team_task_create":
            guard let subject = upString(args, "subject") else { return errorResult("Не указан subject.") }
            guard let description = args["description"] as? String else { return errorResult("Не указан description.") }
            var detail = description
            if let blocked = args["blocked_by"] as? [String], !blocked.isEmpty { detail += "\nblocked_by: " + blocked.joined(separator: ", ") }
            if let scopes = args["write_scopes"] as? [String], !scopes.isEmpty { detail += "\nwrite_scopes: " + scopes.joined(separator: ", ") }
            do { return ok(try teamTasks.create(title: subject, detail: detail, owner: nil, status: "pending")) }
            catch { return errorResult(Formatting.errorText(error)) }
        case "team_task_get":
            guard let id = upString(args, "task_id") else { return errorResult("Не указан task_id.") }
            do { return ok(formatTeamTask(try teamTasks.get(id: id))) }
            catch { return errorResult(Formatting.errorText(error)) }
        case "team_task_list":
            do {
                let status = upString(args, "status")
                let owner = upString(args, "owner")
                let unowned = upBool(args, "unowned") ?? false
                let limit = min(200, max(1, upInt(args, "limit") ?? 50))
                var tasks = try teamTasks.all()
                if let status { tasks = tasks.filter { $0.status == status.lowercased() } }
                if let owner { tasks = tasks.filter { $0.owner.caseInsensitiveCompare(owner) == .orderedSame } }
                if unowned { tasks = tasks.filter { $0.owner.isEmpty } }
                guard !tasks.isEmpty else { return ok("Общие задачи: подходящих задач нет.") }
                let shown = Array(tasks.prefix(limit))
                return ok("Общие задачи (\(shown.count) из \(tasks.count)):\n" + shown.map(formatTeamTask).joined(separator: "\n"))
            } catch { return errorResult(Formatting.errorText(error)) }
        case "team_task_update":
            guard let taskID = upString(args, "task_id") else { return errorResult("Не указан task_id.") }
            guard let action = upString(args, "action")?.lowercased() else { return errorResult("Не указан action.") }
            do {
                switch action {
                case "claim":
                    return ok(try teamTasks.claim(id: taskID, owner: upString(args, "owner") ?? "agent"))
                case "complete":
                    return ok(try teamTasks.update(id: taskID, title: nil, detail: nil, owner: nil, status: "completed"))
                case "reopen", "release":
                    return ok(try teamTasks.update(id: taskID, title: nil, detail: nil, owner: action == "release" ? "" : nil, status: "pending"))
                case "edit":
                    return ok(try teamTasks.update(id: taskID, title: upString(args, "subject"), detail: args["description"] as? String, owner: nil, status: nil))
                case "reassign":
                    return ok(try teamTasks.update(id: taskID, title: nil, detail: nil, owner: upString(args, "owner") ?? "", status: nil))
                case "delete":
                    return ok(try teamTasks.delete(id: taskID))
                case "set_dependencies":
                    let blocked = (args["blocked_by"] as? [String] ?? []).joined(separator: ", ")
                    return ok(try teamTasks.update(id: taskID, title: nil, detail: "blocked_by: \(blocked)", owner: nil, status: nil))
                default:
                    return errorResult("Неизвестное действие team_task_update: \(action).")
                }
            } catch { return errorResult(Formatting.errorText(error)) }
        case "session_event_read":
            guard let seq = upInt(args, "seq"), seq >= 1 else { return errorResult("Не указан seq ≥ 1.") }
            let thread = upThread(upString(args, "session_id")) ?? threads.first(where: { $0.id == threadID })
            guard let thread else { return errorResult("Сессия не найдена.") }
            let messages = thread.messages
            guard seq <= messages.count else { return errorResult("Событие #\(seq) вне диапазона (в сессии \(messages.count) сообщений).") }
            let message = messages[seq - 1]
            var lines = ["Сессия «\(thread.title)» (\(thread.id.uuidString)) · событие #\(seq) · роль: \(message.role.rawValue)"]
            let beforeCount = upInt(args, "before") ?? 0
            let afterCount = upInt(args, "after") ?? 0
            if beforeCount > 0 {
                for index in max(0, seq - 1 - beforeCount)..<(seq - 1) {
                    lines.append("  до #\(index + 1): \(messages[index].role.rawValue) · \(Formatting.truncated(Formatting.cleanOneLine(messages[index].text), limit: 120))")
                }
            }
            lines.append(Formatting.truncated(message.text.isEmpty ? "(без текста)" : message.text, limit: 8000))
            if !message.toolCalls.isEmpty {
                lines.append("Инструменты: " + message.toolCalls.map { "\($0.name)(\(Formatting.truncated($0.arguments, limit: 120)))" }.joined(separator: "; "))
            }
            if afterCount > 0 {
                for index in (seq)..<min(messages.count, seq + afterCount) {
                    lines.append("  после #\(index + 1): \(messages[index].role.rawValue) · \(Formatting.truncated(Formatting.cleanOneLine(messages[index].text), limit: 120))")
                }
            }
            return ok(lines.joined(separator: "\n"))
        case "session_event_search":
            guard let query = upString(args, "query") else { return errorResult("Не указан query.") }
            let thread = upThread(upString(args, "session_id")) ?? threads.first(where: { $0.id == threadID })
            guard let thread else { return errorResult("Сессия не найдена.") }
            let matches = thread.messages.enumerated().filter { index, message in
                let seq = index + 1
                if let from = upInt(args, "seq_from"), seq < from { return false }
                if let to = upInt(args, "seq_to"), seq > to { return false }
                return message.text.localizedCaseInsensitiveContains(query) || message.toolCalls.contains(where: { $0.name.localizedCaseInsensitiveContains(query) || $0.arguments.localizedCaseInsensitiveContains(query) })
            }
            guard !matches.isEmpty else { return ok("В сессии «\(thread.title)» совпадений по «\(query)» нет.") }
            var lines = ["Совпадения в «\(thread.title)»: \(matches.count)"]
            for (index, message) in matches.prefix(30) {
                lines.append("#\(index + 1) [\(message.role.rawValue)] " + Formatting.truncated(Formatting.cleanOneLine(message.text), limit: 300))
            }
            return ok(lines.joined(separator: "\n"))
        case "session_event_trace":
            guard let seq = upInt(args, "seq"), seq >= 1 else { return errorResult("Не указан seq.") }
            let thread = upThread(upString(args, "session_id")) ?? threads.first(where: { $0.id == threadID })
            guard let thread, seq <= thread.messages.count else { return errorResult("Событие не найдено.") }
            let message = thread.messages[seq - 1]
            var lines = ["Трассировка события #\(seq) сессии «\(thread.title)»:"]
            lines.append("- роль: \(message.role.rawValue) · время: \(Formatting.shortRelativeDate(message.createdAt))")
            for call in message.toolCalls {
                lines.append("- вызов \(call.id): \(call.name) · ошибка: \(call.isError ? "да" : "нет") · результат: \(call.result == nil ? "нет" : "есть")")
            }
            if message.role == .tool, let id = message.toolCallID {
                let parents = thread.messages.filter { $0.toolCalls.contains(where: { $0.id == id }) }
                lines.append("- родительский вызов: " + (parents.isEmpty ? "не найден" : "найдено сообщений: \(parents.count)"))
            }
            return ok(lines.joined(separator: "\n"))
        case "session_search":
            guard let query = upString(args, "query") else { return errorResult("Не указан query.") }
            let ids = (args["session_ids"] as? [String]) ?? []
            var candidates = threads
            if !ids.isEmpty {
                let allowed = ids.map { $0.lowercased() }
                candidates = candidates.filter { thread in
                    let id = thread.id.uuidString.lowercased()
                    return allowed.contains(id) || allowed.contains(where: { $0.count >= 4 && id.hasPrefix($0) })
                }
            } else {
                candidates = candidates.filter { !$0.archived }
            }
            var results: [String] = []
            for thread in candidates {
                if let match = thread.messages.first(where: { $0.text.localizedCaseInsensitiveContains(query) || $0.toolCalls.contains(where: { $0.arguments.localizedCaseInsensitiveContains(query) }) }) {
                    results.append("- \(thread.id.uuidString) · «\(Formatting.truncated(thread.title, limit: 60))» · \(match.role.rawValue): \(Formatting.truncated(Formatting.cleanOneLine(match.text), limit: 220))")
                }
            }
            guard !results.isEmpty else { return ok("Совпадений по «\(query)» в сессиях нет.") }
            return ok("Найдено сессий: \(results.count)\n" + results.prefix(20).joined(separator: "\n"))
        case "session_trace":
            let thread = upThread(upString(args, "session_id")) ?? threads.first(where: { $0.id == threadID })
            guard let thread else { return errorResult("Сессия не найдена.") }
            var lines = ["Сессия «\(thread.title)» (\(thread.id.uuidString))"]
            lines.append("- проект/область: \(workspace(for: thread).name) · \(workspace(for: thread).path)")
            if let parent = thread.sideParentID, let parentThread = threads.first(where: { $0.id == parent }) {
                lines.append("- родительская сессия (side): \(parentThread.id.uuidString) «\(parentThread.title)»")
            } else {
                lines.append("- родительская сессия: нет (корневая)")
            }
            let children = threads.filter { $0.sideParentID == thread.id }
            lines.append("- дочерние side-сессии: \(children.isEmpty ? "нет" : children.map(\.title).joined(separator: ", "))")
            let subs = subagentRuns.filter { $0.parentThreadID == thread.id }
            lines.append("- субагенты: " + (subs.isEmpty ? "нет" : subs.map { "\($0.title) [\($0.status.title)]" }.joined(separator: ", ")))
            return ok(lines.joined(separator: "\n"))
        case "subagent_oar":
            let runtime = upString(args, "runtime") ?? "external"
            guard let prompt = upString(args, "prompt") else { return errorResult("Не указан prompt.") }
            let description = upString(args, "description") ?? "Внешний агент \(runtime)"
            var payload: [String: Any] = [
                "description": description,
                "prompt": "[runtime: \(runtime)]\n" + prompt
            ]
            if let name = upString(args, "name") { payload["name"] = name }
            return await handleSubagent(payload, threadID: threadID)
        case "interrupt_agent":
            guard let raw = upString(args, "agent") else { return errorResult("Не указан agent.") }
            guard let run = upSubagent(raw) else { return errorResult("Агент «\(raw)» не найден.") }
            cancelSubagentRun(run.id)
            return ok("Агенту «\(run.title)» отправлена просьба остановиться.")
        case "send_message":
            guard let raw = upString(args, "agent") else { return errorResult("Не указан agent.") }
            guard let message = upString(args, "message") else { return errorResult("Не указан message.") }
            guard let run = upSubagent(raw) else { return errorResult("Агент «\(raw)» не найден.") }
            if run.status == .running {
                if let index = subagentRuns.firstIndex(where: { $0.id == run.id }) {
                    subagentRuns[index].messages.append(ChatMessage(role: .user, text: message))
                    subagentRevision += 1
                    save()
                }
                return ok("Сообщение доставлено работающему агенту «\(run.title)» на следующий шаг.")
            }
            sendSubagentMessage(runID: run.id, text: message)
            return ok("Сообщение доставлено агенту «\(run.title)» — начат новый ход.")
        case "wait_agent":
            let timeoutMs = min(300_000, max(100, upInt(args, "timeout_ms") ?? 30_000))
            let deadline = Date().addingTimeInterval(TimeInterval(timeoutMs) / 1000)
            while Date() < deadline {
                let running = subagentRuns.filter { $0.parentThreadID == threadID && $0.status == .running }
                if running.isEmpty {
                    let recent = subagentRuns.filter { $0.parentThreadID == threadID }.suffix(8)
                    let summary = recent.map { "\($0.title): \($0.status.title)" }.joined(separator: ", ")
                    return ok("timedOut: false\nАктивных агентов нет." + (summary.isEmpty ? "" : " Последние: \(summary)"))
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            let running = subagentRuns.filter { $0.parentThreadID == threadID && $0.status == .running }
            return ok("timedOut: true\nВыполняются: " + (running.isEmpty ? "нет" : running.map(\.title).joined(separator: ", ")))
        case "ralph":
            guard let objective = upString(args, "objective") else { return errorResult("Не указан objective.") }
            let maxRounds = min(8, max(1, upInt(args, "maxRounds") ?? 3))
            var blocks: [String] = []
            for round in 1...maxRounds {
                let result = await handleSubagent([
                    "description": "Ralph \(round)/\(maxRounds)",
                    "prompt": "Раунд \(round) из \(maxRounds). Цель (неизменяемая): \(objective). Работай самостоятельно, проверь результат и верни краткий отчёт."
                ], threadID: threadID)
                blocks.append("Раунд \(round): " + Formatting.truncated(result.content, limit: 4000))
                if result.isError { break }
            }
            return ok("Ralph loop завершён (\(maxRounds) раундов максимум):\n\n" + blocks.joined(separator: "\n\n"))
        case "workflow":
            let script = args["script"] as? String ?? ""
            let meta = args["meta"] as? [String: Any] ?? [:]
            let workflowName = (meta["name"] as? String) ?? "workflow"
            let regex = try? NSRegularExpression(pattern: "agent\\s*\\(\\s*[\"']([^\"']{1,4000})[\"']")
            let ns = script as NSString
            let prompts = (regex?.matches(in: script, range: NSRange(location: 0, length: ns.length)) ?? []).compactMap { match -> String? in
                guard match.numberOfRanges > 1 else { return nil }
                return ns.substring(with: match.range(at: 1))
            }
            guard !prompts.isEmpty else {
                return ok("Workflow «\(workflowName)»: в script не найдено простых вызовов agent(\"…\"). Выполните скрипт вручную или упростите его до вызовов agent(…).")
            }
            var blocks: [String] = []
            for (index, prompt) in prompts.prefix(16).enumerated() {
                if Task.isCancelled { break }
                let result = await handleSubagent([
                    "description": "\(workflowName) · шаг \(index + 1)",
                    "prompt": prompt
                ], threadID: threadID)
                blocks.append("Шаг \(index + 1): " + Formatting.truncated(result.content, limit: 3000))
            }
            return ok("Workflow «\(workflowName)» выполнен: шагов \(blocks.count)\n\n" + blocks.joined(separator: "\n\n"))
        case "load_workspace_dependencies":
            let project = projectForHostTool(args, threadID: threadID)
            var lines = ["Зависимости рабочей области:"]
            if let project {
                lines.append("- рабочая папка: \(workspace(for: threads.first(where: { $0.id == threadID })).path)")
                let deps = project.dependencies ?? []
                if deps.isEmpty {
                    lines.append("- дополнительные папки: нет")
                } else {
                    for dep in deps { lines.append("- папка: \(dep)") }
                }
            }
            let python = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) }
            lines.append("- Python: " + (python ?? "не найден"))
            let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }
            lines.append("- Node.js: " + (node ?? "не найден"))
            lines.append("- встроенных Python-библиотек (numpy/pandas/python-docx/openpyxl) приложение не поставляет; используйте системный Python или LibreOffice.")
            return ok(lines.joined(separator: "\n"))
        default:
            return errorResult("Хост-инструмент «\(name)» не поддерживается.")
        }
    }

    private func handlePluginMarket(_ args: [String: Any]) async -> ToolResult {
        let action = upString(args, "action")?.lowercased() ?? ""
        let defaultsKey = "melonHarness.pluginMarket.indexes"
        let indexes = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? ["https://melon.su/apps/melon-harness/plugins.json"]
        switch action {
        case "list_indexes":
            return ok("Индексы маркетплейса плагинов:\n" + indexes.map { "- \($0)" }.joined(separator: "\n"))
        case "list_plugins", "list_versions":
            let target = upString(args, "target") ?? indexes.first ?? ""
            guard !target.isEmpty else { return errorResult("Не указан target (URL индекса из list_indexes).") }
            let service = BundleService(directory: dataDirectory)
            let query = action == "list_versions" ? upString(args, "name").map { $0.lowercased() } : upString(args, "query")?.lowercased()
            return await runBundleWork {
                let listing = try service.marketplace(urlString: target)
                guard let query, !query.isEmpty else { return listing }
                let filtered = listing.split(separator: "\n").filter { line in
                    line.hasPrefix("- ") && line.lowercased().contains(query)
                }
                return filtered.isEmpty ? "В маркетплейсе \(target) нет совпадений по «\(query)»." : filtered.joined(separator: "\n")
            }
        default:
            return errorResult("Неизвестное действие plugin_market: «\(action)». Допустимо: list_indexes, list_plugins, list_versions.")
        }
    }
}

