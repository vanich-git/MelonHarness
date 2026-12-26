import Foundation
import AppKit
import UniformTypeIdentifiers

/// DeepSeek Harness 0.3.0 feature layer: read/unread, chat mode, side
/// conversations, DeepSeek chat import, voice input, read aloud, auto-resume,
/// remote connection hooks and Computer Use entry point.
@MainActor
extension AppModel {
    // MARK: - Wiring

    func configureDSHFeatures() {
        SpeechInputService.shared.onTranscript = { [weak self] text in
            guard let self else { return }
            let base = self.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            self.draft = base.isEmpty ? text : base + " " + text
            self.save()
            self.showToast("Голосовой ввод вставлен в черновик", kind: .success)
        }
        let remote = RemoteConnectionService.shared
        remote.statusProvider = { [weak self] in
            guard let self else { return [:] }
            let thread = self.activeThread
            return [
                "thread": thread?.title ?? "Новый чат",
                "model": self.currentModel.title,
                "project": self.activeProject?.name ?? AppModel.defaultWorkspaceName,
                "messages": String(thread?.messages.count ?? 0),
                "agent": self.isAgentRunning ? "running" : "idle"
            ]
        }
        remote.onMessage = { [weak self] text in
            guard let self else { return }
            if self.loginRequired {
                self.showToast("Удалённое сообщение: сначала войдите в аккаунт", kind: .info)
                return
            }
            self.activePane = .chat
            self.draft = text
            self.send()
        }
        remote.onPair = { [weak self] name in
            self?.showToast("Подключено устройство: \(name)", kind: .success)
        }
    }

    // MARK: - Read / unread

    func markThreadUnread(_ threadID: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[index].markedUnread = true
        if selectedThreadID == threadID {
            // The user can mark the open chat unread; it stays unread until
            // they select it again or send a new message.
            threads[index].lastReadAt = Date().addingTimeInterval(-1)
        }
        save()
        showToast("Чат отмечен непрочитанным", kind: .info)
    }

    func toggleThreadUnread(_ threadID: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        if threads[index].markedUnread == true || threads[index].unreadCount > 0 {
            threads[index].markedUnread = nil
            threads[index].lastReadAt = Date()
            if let last = threads[index].messages.last(where: { $0.role == .assistant }),
               let arrival = ChatThread.arrivalDate(of: last) {
                threads[index].lastReadAt = max(Date(), arrival.addingTimeInterval(0.001))
            }
            save()
            showToast("Чат отмечен прочитанным", kind: .success)
        } else {
            markThreadUnread(threadID)
        }
    }

    func clearMarkedUnreadOnOpen(_ threadID: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[index].markedUnread = nil
    }

    // MARK: - Chat mode

    func isChatMode(_ thread: ChatThread?) -> Bool {
        thread?.chatMode == true
    }

    func toggleChatMode(threadID: UUID? = nil) {
        let target = threadID ?? selectedThreadID
        guard let id = target, let index = threads.firstIndex(where: { $0.id == id }) else {
            showToast("Режим чата доступен внутри открытого чата", kind: .info)
            return
        }
        let next = threads[index].chatMode != true
        threads[index].chatMode = next ? true : nil
        threads[index].updatedAt = Date()
        save()
        showToast(next ? "Режим чата: инструменты отключены" : "Режим агента: инструменты включены", kind: .info)
    }

    // MARK: - Side conversations

    func startSideConversation(prompt rawPrompt: String = "") {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = activeThread
        let baseTitle = parent?.title ?? "Чат"
        var side = ChatThread(
            title: "Боковой: " + Formatting.truncated(baseTitle, limit: 48),
            projectID: parent?.projectID ?? selectedProjectID,
            modelID: parent?.modelID,
            modelProviderID: parent?.modelProviderID
        )
        side.sideParentID = parent?.id
        side.messages = parent?.messages ?? []
        side.lastReadAt = Date()
        side.createdAt = Date()
        side.updatedAt = Date()
        threads.insert(side, at: 0)
        save()
        presentRightTab(kind: .sideChat, refID: side.id.uuidString, title: side.title)
        if !prompt.isEmpty {
            sendSideMessage(threadID: side.id, text: prompt)
        } else {
            showToast("Боковой чат создан в правой панели", kind: .success)
        }
    }

    func sendSideMessage(threadID: UUID, text raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[index].messages.append(ChatMessage(role: .user, text: text))
        threads[index].updatedAt = Date()
        threads[index].lastReadAt = Date()
        save()
        if isAgentRunning {
            showToast("Агент занят в другом чате — сообщение добавлено в боковой чат", kind: .info)
        } else {
            startAgent(for: threadID)
        }
    }

    func openSideChat(_ threadID: UUID) {
        selectThread(threadID)
        activePane = .chat
    }

    func sideConversations(for threadID: UUID?) -> [ChatThread] {
        threads.filter { $0.sideParentID == threadID && !$0.archived }
    }

    // MARK: - DeepSeek import

    func importDeepSeekChatsFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Импортировать диалоги DeepSeek"
        panel.message = "Выберите JSON-экспорт диалогов DeepSeek (conversations.json или файл с массивом чатов)"
        panel.prompt = "Импортировать"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importDeepSeekChats(from: url)
    }

    @discardableResult
    func importDeepSeekChats(from url: URL) -> Int {
        do {
            let data = try Data(contentsOf: url)
            let imported = try Self.parseDeepSeekExport(data, projectID: selectedProjectID)
            guard !imported.isEmpty else {
                showToast("В файле не найдено диалогов DeepSeek", kind: .error)
                return 0
            }
            threads.insert(contentsOf: imported, at: 0)
            selectedThreadID = threads.first?.id
            selectedProjectID = threads.first?.projectID
            loadDraftForSelection()
            save()
            showToast("Импортировано чатов: \(imported.count)", kind: .success)
            return imported.count
        } catch {
            showToast("Не удалось импортировать: \(Formatting.errorText(error))", kind: .error)
            return 0
        }
    }

    static func parseDeepSeekExport(_ data: Data, projectID: UUID?) throws -> [ChatThread] {
        let json = try JSONSerialization.jsonObject(with: data)
        var rawConversations: [[String: Any]] = []
        if let array = json as? [[String: Any]] {
            rawConversations = array
        } else if let dict = json as? [String: Any] {
            for key in ["conversations", "chats", "data", "items", "history"] {
                if let array = dict[key] as? [[String: Any]] {
                    rawConversations = array
                    break
                }
            }
            if rawConversations.isEmpty, dict["title"] != nil || dict["messages"] != nil || dict["mapping"] != nil {
                rawConversations = [dict]
            }
        }
        var result: [ChatThread] = []
        for raw in rawConversations.prefix(200) {
            let title = ((raw["title"] as? String) ?? (raw["name"] as? String) ?? "DeepSeek чат").trimmingCharacters(in: .whitespacesAndNewlines)
            var messages: [ChatMessage] = []
            if let list = (raw["messages"] as? [[String: Any]]) ?? (raw["chat_messages"] as? [[String: Any]]) ?? (raw["items"] as? [[String: Any]]) {
                for item in list {
                    let roleRaw = ((item["role"] as? String) ?? (item["sender"] as? String) ?? (item["from"] as? String) ?? "").lowercased()
                    let role: MessageRole?
                    if roleRaw.contains("user") || roleRaw.contains("human") { role = .user }
                    else if roleRaw.contains("assistant") || roleRaw.contains("ai") || roleRaw.contains("bot") { role = .assistant }
                    else { role = nil }
                    guard let role else { continue }
                    let text: String
                    if let direct = item["text"] as? String {
                        text = direct
                    } else if let content = item["content"] as? String {
                        text = content
                    } else if let parts = item["content"] as? [[String: Any]] {
                        text = parts.compactMap { $0["text"] as? String ?? $0["content"] as? String }.joined(separator: "\n")
                    } else {
                        text = ""
                    }
                    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { messages.append(ChatMessage(role: role, text: cleaned)) }
                }
            } else if let mapping = raw["mapping"] as? [String: Any] {
                let nodes = mapping.values.compactMap { $0 as? [String: Any] }
                func nodeTime(_ node: [String: Any]) -> Double {
                    if let value = node["create_time"] as? NSNumber { return value.doubleValue }
                    if let message = node["message"] as? [String: Any],
                       let value = message["create_time"] as? NSNumber { return value.doubleValue }
                    return 0
                }
                let sorted = nodes.sorted { lhs, rhs in
                    let l = nodeTime(lhs)
                    let r = nodeTime(rhs)
                    if l != r { return l < r }
                    let lid = ((lhs["message"] as? [String: Any])?["id"] as? String) ?? (lhs["id"] as? String) ?? ""
                    let rid = ((rhs["message"] as? [String: Any])?["id"] as? String) ?? (rhs["id"] as? String) ?? ""
                    return lid < rid
                }
                var seen = Set<String>()
                for node in sorted {
                    guard let message = node["message"] as? [String: Any] else { continue }
                    if let id = message["id"] as? String, !seen.insert(id).inserted { continue }
                    let roleRaw = ((message["author"] as? [String: Any])?["role"] as? String ?? (message["role"] as? String) ?? "").lowercased()
                    let role: MessageRole?
                    if roleRaw == "user" { role = .user }
                    else if roleRaw == "assistant" { role = .assistant }
                    else { role = nil }
                    guard let role else { continue }
                    var text = ""
                    if let content = message["content"] as? [String: Any] {
                        if let parts = content["parts"] as? [[String: Any]] {
                            text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                        } else if let value = content["text"] as? String {
                            text = value
                        }
                    } else if let direct = message["text"] as? String {
                        text = direct
                    }
                    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { messages.append(ChatMessage(role: role, text: cleaned)) }
                }
            }
            guard !messages.isEmpty else { continue }
            let created = (raw["create_time"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                ?? (raw["created_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                ?? Date()
            var thread = ChatThread(title: Formatting.truncated(title.isEmpty ? "DeepSeek чат" : title, limit: 80), projectID: projectID, messages: messages)
            thread.createdAt = created
            thread.updatedAt = Date()
            thread.lastReadAt = Date()
            result.append(thread)
        }
        return result
    }

    // MARK: - Voice input and read aloud

    func toggleVoiceInput() {
        let speech = SpeechInputService.shared
        if speech.isRecording {
            speech.stop()
            showToast("Голосовой ввод остановлен", kind: .info)
            return
        }
        speech.onTranscript = { [weak self] text in
            guard let self else { return }
            let base = self.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            self.draft = base.isEmpty ? text : base + " " + text
            self.save()
            self.showToast("Голосовой ввод вставлен в черновик", kind: .success)
        }
        speech.start()
        showToast("Голосовой ввод: говорите…", kind: .info)
    }

    func speakMessage(id: UUID?, text: String) {
        SpeechOutputService.shared.toggle(messageID: id ?? UUID(), text: text)
    }

    func speakLastAssistant() {
        guard let message = activeThread?.visibleMessages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) else {
            showToast("Нет ответа для озвучивания", kind: .info)
            return
        }
        speakMessage(id: message.id, text: message.text)
    }

    func stopSpeaking() {
        SpeechOutputService.shared.stop()
    }

    // MARK: - Auto-resume interrupted sessions

    var autoResumeEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "melonHarness.autoResume") }
        set { UserDefaults.standard.set(newValue, forKey: "melonHarness.autoResume") }
    }

    func resumeInterruptedIfEnabled() async {
        guard autoResumeEnabled, !isAgentRunning, !loginRequired else { return }
        guard let candidate = threads.first(where: { thread in
            guard !thread.archived else { return false }
            return thread.messages.last(where: { $0.role == .assistant })?.errorNotice == AppModel.interruptedRunNotice
                || thread.messages.last?.role == .user
        }) else { return }
        guard hasCredentials(for: currentModelSelection) else { return }
        selectThread(candidate.id)
        retryLastTurn()
    }

    // MARK: - /office command

    func handleOfficeCommand(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text == "/office" || text.hasPrefix("/office ") else { return false }
        let rest = String(text.dropFirst("/office".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty {
            showToast("Office: добавьте файл в композер или напишите «/office <задача>». Инструменты: office_read, document_convert, document_recalculate, document_render.", kind: .info)
            applyDraft("")
            return true
        }
        applyDraft("/office-запрос: " + rest + "\nИспользуй инструменты office_read/document_convert/document_recalculate/document_render для файлов Word, Excel, PowerPoint и PDF; для PDF при необходимости можно использовать системный Python с pypdf, если он доступен.")
        return false
    }
}
