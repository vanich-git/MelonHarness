import Foundation

struct IMError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Local IM bridge for the `im_*` tools. Chats and messages live in a
/// human-editable `im.json` next to the app store, so another script or the
/// user can drop incoming messages there and the agent can answer through
/// `im_send` without any external service or key.
final class IMService {
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("im.json") }

    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Tool operations

    /// Lists chats, creating the local bridge template on first use.
    func list() throws -> String {
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        var prefix = ""
        if !loaded.existed {
            let chats = Self.templateChats()
            loaded.root["chats"] = chats
            try write(loaded.root)
            loaded.chats = chats
            prefix = "IM-мост создан: \(fileURL.path)\n"
        }
        let chats = loaded.chats.sorted { Self.updatedSortKey($0) > Self.updatedSortKey($1) }
        guard !chats.isEmpty else {
            return prefix + "IM-чаты (\(fileURL.path)):\n(чатов пока нет — добавьте объект в массив chats в im.json)"
        }
        var lines = ["IM-чаты (\(chats.count)) · файл: \(fileURL.path)"]
        for chat in chats {
            let id = Self.chatID(chat)
            let title = Self.chatTitle(chat)
            let unread = Self.chatUnread(chat)
            let updated = Self.chatUpdated(chat)
            let messages = Self.messages(chat)
            var line = "- \(id) · «\(Formatting.truncated(title, limit: 60))» · непрочитанных: \(unread)"
            if !updated.isEmpty { line += " · обновлён: \(updated)" }
            if let last = messages.last {
                let sender = Self.messageSender(last)
                let preview = Formatting.truncated(Formatting.cleanOneLine(Self.messageText(last)), limit: 80)
                line += " · последнее: \(sender): \(preview)"
            }
            lines.append(line)
        }
        return prefix + lines.joined(separator: "\n")
    }

    func read(chatID rawID: String, limit: Int = 50) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        let chat = try findChat(in: loaded, matching: rawID)
        let id = Self.chatID(chat)
        let title = Self.chatTitle(chat)
        let all = Self.messages(chat)
        let count = min(200, max(1, limit))
        let shown = Array(all.suffix(count))
        var lines = [
            "Чат «\(title)» (\(id)) · сообщений: \(all.count) · непрочитанных: \(Self.chatUnread(chat)) · файл: \(fileURL.path)"
        ]
        if shown.count < all.count {
            lines.append("… показаны последние \(shown.count) из \(all.count); увеличьте limit, чтобы увидеть больше.")
        }
        if shown.isEmpty {
            lines.append("(сообщений нет)")
        } else {
            for message in shown {
                let sender = Self.messageSender(message)
                let time = Self.messageTime(message)
                let flag = Self.messageUnread(message) ? " · непрочитано" : ""
                let text = Formatting.truncated(Self.messageText(message), limit: 4000)
                lines.append("[\(time.isEmpty ? "—" : time)] \(sender): \(text)\(flag)")
            }
        }
        return lines.joined(separator: "\n")
    }

    func send(chatID rawID: String, text rawText: String) throws -> String {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw IMError("Пустой текст сообщения.") }
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        guard let index = indexOfChat(in: loaded.chats, matching: rawID) else {
            throw IMError(chatNotFoundMessage(rawID, chats: loaded.chats))
        }
        var chat = loaded.chats[index]
        var messages = Self.messages(chat)
        let now = Self.timestamp(Date())
        let messageID = "out-\(UUID().uuidString.prefix(8).lowercased())"
        messages.append([
            "id": messageID,
            "from": "Melon Harness",
            "text": text,
            "at": now,
            "unread": false
        ])
        chat["messages"] = messages
        chat["updated_at"] = now
        loaded.chats[index] = chat
        loaded.root["chats"] = loaded.chats
        try write(loaded.root)
        let title = Self.chatTitle(chat)
        let id = Self.chatID(chat)
        return "Сообщение отправлено в чат «\(title)» (\(id)) · id: \(messageID) · записано в исходящие \(fileURL.path)"
    }

    func markRead(chatID rawID: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        guard let index = indexOfChat(in: loaded.chats, matching: rawID) else {
            throw IMError(chatNotFoundMessage(rawID, chats: loaded.chats))
        }
        var chat = loaded.chats[index]
        let previous = Self.chatUnread(chat)
        chat["unread"] = 0
        var messages = Self.messages(chat)
        for messageIndex in messages.indices {
            messages[messageIndex]["unread"] = false
            messages[messageIndex]["is_read"] = true
        }
        chat["messages"] = messages
        loaded.chats[index] = chat
        loaded.root["chats"] = loaded.chats
        try write(loaded.root)
        let title = Self.chatTitle(chat)
        let id = Self.chatID(chat)
        return "Чат «\(title)» (\(id)) отмечен прочитанным · снято непрочитанных: \(previous)."
    }

    func create(title rawTitle: String) throws -> String {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw IMError("Пустой заголовок чата.") }
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        let now = Self.timestamp(Date())
        var id = "chat-\(UUID().uuidString.prefix(8).lowercased())"
        while loaded.chats.contains(where: { Self.chatID($0) == id || Self.chatTitle($0).caseInsensitiveCompare(title) == .orderedSame }) {
            id = "chat-\(UUID().uuidString.prefix(8).lowercased())"
        }
        let chat: [String: Any] = [
            "id": id,
            "title": title,
            "unread": 0,
            "updated_at": now,
            "messages": [[String: Any]]()
        ]
        loaded.chats.append(chat)
        loaded.root["chats"] = loaded.chats
        try write(loaded.root)
        return "IM-чат «\(title)» создан · id: \(id) · файл: \(fileURL.path)"
    }

    func delete(chatID rawID: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        guard let index = indexOfChat(in: loaded.chats, matching: rawID) else {
            throw IMError(chatNotFoundMessage(rawID, chats: loaded.chats))
        }
        let chat = loaded.chats[index]
        let title = Self.chatTitle(chat)
        let id = Self.chatID(chat)
        loaded.chats.remove(at: index)
        loaded.root["chats"] = loaded.chats
        try write(loaded.root)
        return "IM-чат «\(title)» (\(id)) удалён."
    }

    // MARK: - External transport helpers

    func transportInfo(chatID rawID: String) throws -> (transport: String?, externalID: String?) {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        guard loaded.existed, let index = indexOfChat(in: loaded.chats, matching: rawID) else {
            return (nil, nil)
        }
        let chat = loaded.chats[index]
        let transport = (chat["transport"] as? String)?.lowercased()
        let external = (chat["external_id"] as? String) ?? (chat["external_id"] as? NSNumber)?.stringValue
        return (transport, external)
    }

    /// Adds an incoming message from an external transport (Telegram). The
    /// chat is found by `external_id` or created as `telegram-<externalID>`;
    /// messages with the same id are ignored, so repeated syncs do not
    /// duplicate text. Returns true when a new message was added.
    func upsertIncoming(externalID rawExternal: String, title rawTitle: String, text: String, messageID: String, at date: Date = Date()) throws -> Bool {
        let external = rawExternal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !external.isEmpty else { throw IMError("Пустой external_id для входящего сообщения.") }
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        let now = Self.timestamp(date)
        let incomingID = "tg-" + messageID
        var chats = loaded.chats
        var index = chats.firstIndex(where: { ($0["external_id"] as? String) == external })
        if index == nil {
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            chats.append([
                "id": "telegram-" + external,
                "title": title.isEmpty ? "Telegram " + external : title,
                "transport": "telegram",
                "external_id": external,
                "unread": 0,
                "updated_at": now,
                "messages": [[String: Any]]()
            ])
            index = chats.count - 1
        }
        guard let chatIndex = index else { return false }
        var chat = chats[chatIndex]
        var messages = Self.messages(chat)
        if messages.contains(where: { ($0["id"] as? String) == incomingID }) {
            return false
        }
        let sender = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        messages.append([
            "id": incomingID,
            "from": sender.isEmpty ? "Telegram " + external : sender,
            "text": text,
            "at": now,
            "unread": true
        ])
        chat["messages"] = messages
        chat["unread"] = Self.chatUnread(chat) + 1
        chat["updated_at"] = now
        chats[chatIndex] = chat
        loaded.root["chats"] = chats
        try write(loaded.root)
        return true
    }

    func allChatIDs() throws -> [(id: String, title: String, transport: String?, externalID: String?)] {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        return loaded.chats.map { chat in
            (
                Self.chatID(chat),
                Self.chatTitle(chat),
                (chat["transport"] as? String)?.lowercased(),
                (chat["external_id"] as? String) ?? (chat["external_id"] as? NSNumber)?.stringValue
            )
        }
    }

    // MARK: - 0.3.0 IM surface

    private func chatForRead(in loaded: Loaded, raw: String?) throws -> ([String: Any], Int) {
        let query = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            guard let first = loaded.chats.first else {
                throw IMError("IM-чаты пусты. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
            }
            return (first, 0)
        }
        guard let index = indexOfChat(in: loaded.chats, matching: query) else {
            throw IMError(chatNotFoundMessage(query, chats: loaded.chats))
        }
        return (loaded.chats[index], index)
    }

    private func messageSeq(_ messages: [[String: Any]], at index: Int) -> Int {
        if let seq = Self.intValue(messages[index]["seq"]) { return seq }
        return index + 1
    }

    func readMessage(chatID rawChat: String?, message rawMessage: String) throws -> String {
        let target = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw IMError("Не указан message (id сообщения или #seq).") }
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        let (chat, _) = try chatForRead(in: loaded, raw: rawChat)
        let messages = Self.messages(chat)
        guard let index = findMessageIndex(in: messages, target: target, chatID: rawChat) else {
            throw IMError("Сообщение «\(target)» не найдено в чате «\(Self.chatTitle(chat))».")
        }
        let message = messages[index]
        let seq = messageSeq(messages, at: index)
        var lines = [
            "Чат «\(Self.chatTitle(chat))» (\(Self.chatID(chat))) · сообщение #\(seq)",
            "От: \(Self.messageSender(message)) · время: \(Self.messageTime(message).isEmpty ? "—" : Self.messageTime(message))"
        ]
        let media = message["media"] as? [[String: Any]] ?? []
        if !media.isEmpty {
            lines.append("Медиа: " + media.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                return "#\(id) " + (item["name"] as? String ?? "") + " (" + (item["kind"] as? String ?? "file") + ")"
            }.joined(separator: ", "))
        }
        if let reply = message["reply_to"] as? String { lines.append("Ответ на: \(reply)") }
        lines.append("")
        lines.append(Formatting.truncated(Self.messageText(message), limit: 8000))
        return lines.joined(separator: "\n")
    }

    func history(chatID rawChat: String?, before: Int?, after: Int?, limit: Int = 50) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        let (chat, _) = try chatForRead(in: loaded, raw: rawChat)
        let all = Self.messages(chat)
        var indexed = Array(all.enumerated()).map { (seq: messageSeq(all, at: $0.offset), message: $0.element) }
        if let before { indexed = indexed.filter { $0.seq < before } }
        if let after { indexed = indexed.filter { $0.seq > after } }
        let count = min(200, max(1, limit))
        let shown = Array(indexed.suffix(count))
        var lines = ["Чат «\(Self.chatTitle(chat))» (\(Self.chatID(chat))) · история: \(shown.count) из \(all.count)"]
        if shown.isEmpty { lines.append("(сообщений нет)") }
        for item in shown {
            let message = item.message
            let media = (message["media"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            lines.append("#\(item.seq) [\(Self.messageTime(message).isEmpty ? "—" : Self.messageTime(message))] \(Self.messageSender(message)): \(Formatting.truncated(Self.messageText(message), limit: 2000))" + (media.isEmpty ? "" : " · медиа: " + media.joined(separator: ", ")))
        }
        return lines.joined(separator: "\n")
    }

    func members(chatID rawChat: String?, query rawQuery: String?) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        let (chat, _) = try chatForRead(in: loaded, raw: rawChat)
        let query = (rawQuery ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var names: [String] = []
        for message in Self.messages(chat) {
            let sender = Self.messageSender(message)
            if query.isEmpty || sender.lowercased().contains(query) {
                if !names.contains(sender) { names.append(sender) }
            }
        }
        if let explicit = chat["members"] as? [[String: Any]] {
            for member in explicit {
                let name = (member["name"] as? String) ?? (member["id"] as? String) ?? ""
                if !name.isEmpty, query.isEmpty || name.lowercased().contains(query), !names.contains(name) {
                    names.append(name)
                }
            }
        }
        guard !names.isEmpty else { return "В чате «\(Self.chatTitle(chat))» участников не найдено." }
        var lines = ["Участники «\(Self.chatTitle(chat))»: \(names.count)"]
        for name in names {
            let mention = name.hasPrefix("@") ? name : "@" + name.replacingOccurrences(of: " ", with: "_")
            lines.append("- \(name) · упоминание: \(mention)")
        }
        return lines.joined(separator: "\n")
    }

    func reply(chatID rawChat: String?, message rawMessage: String, text rawText: String) throws -> String {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw IMError("Пустой текст ответа.") }
        let target = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw IMError("Не указан message для ответа.") }
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        let (chat, chatIndex) = try chatForRead(in: loaded, raw: rawChat)
        var messages = Self.messages(chat)
        guard let targetIndex = findMessageIndex(in: messages, target: target, chatID: rawChat) else {
            throw IMError("Сообщение «\(target)» не найдено в чате «\(Self.chatTitle(chat))».")
        }
        let targetSeq = messageSeq(messages, at: targetIndex)
        let targetID = (messages[targetIndex]["id"] as? String) ?? "#\(targetSeq)"
        let now = Self.timestamp(Date())
        let outID = "out-\(UUID().uuidString.prefix(8).lowercased())"
        messages.append([
            "id": outID,
            "from": "Melon Harness",
            "text": text,
            "at": now,
            "unread": false,
            "reply_to": targetID,
            "reply_seq": targetSeq
        ])
        var updated = chat
        updated["messages"] = messages
        updated["updated_at"] = now
        loaded.chats[chatIndex] = updated
        loaded.root["chats"] = loaded.chats
        try write(loaded.root)
        return "Ответ отправлен в «\(Self.chatTitle(updated))» (реплай на #\(targetSeq) · \(targetID)) · id: \(outID) · \(fileURL.path)"
    }

    func sendFile(chatID rawChat: String?, filePath rawPath: String, quote rawQuote: String?) throws -> String {
        let expanded = (rawPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard !expanded.isEmpty, FileManager.default.fileExists(atPath: expanded) else {
            throw IMError("Файл не найден: \(rawPath)")
        }
        let source = URL(fileURLWithPath: expanded)
        let attachments = directory.appendingPathComponent("im_attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
        let mediaID = "m-\(UUID().uuidString.prefix(8).lowercased())"
        let stored = attachments.appendingPathComponent(mediaID + "-" + source.lastPathComponent)
        try? FileManager.default.removeItem(at: stored)
        try FileManager.default.copyItem(at: source, to: stored)
        let kind: String
        switch source.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp": kind = "image"
        case "mp4", "mov", "m4v": kind = "video"
        case "mp3", "wav", "m4a", "aac", "ogg": kind = "audio"
        default: kind = "file"
        }
        lock.lock()
        defer { lock.unlock() }
        var loaded = load()
        guard loaded.existed else {
            throw IMError("IM-мост ещё не создан. Вызовите im_list, чтобы создать шаблон \(fileURL.path).")
        }
        let (chat, chatIndex) = try chatForRead(in: loaded, raw: rawChat)
        var messages = Self.messages(chat)
        let seq = messages.count + 1
        let label = kind == "image" ? "图片" : "文件"
        let text = "[\(label) #\(seq).1 \(source.lastPathComponent)]" + ((rawQuote ?? "").isEmpty ? "" : "\n> \(rawQuote ?? "")")
        let now = Self.timestamp(Date())
        let messageID = "out-\(UUID().uuidString.prefix(8).lowercased())"
        messages.append([
            "id": messageID,
            "seq": seq,
            "from": "Melon Harness",
            "text": text,
            "at": now,
            "unread": false,
            "media": [[
                "id": "\(seq).1",
                "name": source.lastPathComponent,
                "kind": kind,
                "path": stored.path
            ]]
        ])
        var updated = chat
        updated["messages"] = messages
        updated["updated_at"] = now
        loaded.chats[chatIndex] = updated
        loaded.root["chats"] = loaded.chats
        try write(loaded.root)
        return "Файл «\(source.lastPathComponent)» опубликован в чат «\(Self.chatTitle(updated))» · медиа #\(seq).1 · id: \(mediaID)"
    }

    func readMedia(chatID rawChat: String?, mediaID rawMedia: String, workspaceRoot: URL?, save: Bool) throws -> String {
        let target = rawMedia.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw IMError("Не указан id медиа (например, 12.1).") }
        lock.lock()
        let loaded = load()
        let (chat, _) : ([String: Any], Int)
        do {
            (chat, _) = try chatForRead(in: loaded, raw: rawChat)
        } catch {
            lock.unlock()
            throw error
        }
        let messages = Self.messages(chat)
        lock.unlock()
        var found: (message: [String: Any], media: [String: Any])?
        for message in messages.reversed() {
            let mediaList = message["media"] as? [[String: Any]] ?? []
            if let item = mediaList.first(where: { ($0["id"] as? String) == target || ($0["name"] as? String) == target }) {
                found = (message, item)
                break
            }
        }
        guard let found else {
            throw IMError("Медиа «\(target)» не найдено в чате «\(Self.chatTitle(chat))».")
        }
        let name = (found.media["name"] as? String) ?? target
        var path = (found.media["path"] as? String) ?? ""
        if path.isEmpty, let body = found.message["text"] as? String {
            // A local bridge user can attach a path in text: [file path].
            if let start = body.firstIndex(of: "/"), let end = body.lastIndex(where: { $0 == "]" }), start < end {
                path = String(body[start..<end])
            }
        }
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            throw IMError("Файл медиа «\(name)» не сохранён на диске (path пуст или недоступен).")
        }
        let source = URL(fileURLWithPath: path)
        var resultPath = source
        if let workspaceRoot, save {
            let destDir = workspaceRoot.appendingPathComponent("im-attachments", isDirectory: true)
            try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let dest = destDir.appendingPathComponent(name.isEmpty ? source.lastPathComponent : name)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: source, to: dest)
            resultPath = dest
        }
        let preview = (try? OfficeDocuments.extractText(at: resultPath, limit: 4000)) ?? ""
        return "Файл медиа #\(target): \(resultPath.path)\n\n" + (preview.isEmpty ? "(текст не извлечён)" : preview)
    }

    private func findMessageIndex(in messages: [[String: Any]], target: String, chatID: String?) -> Int? {
        let clean = target.replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = messages.lastIndex(where: { ($0["id"] as? String) == target }) { return exact }
        if let seq = Int(clean) {
            for index in messages.indices.reversed() where messageSeq(messages, at: index) == seq {
                return index
            }
            if seq >= 1, seq <= messages.count { return seq - 1 }
        }
        return messages.lastIndex(where: { Self.messageText($0).localizedCaseInsensitiveContains(clean) })
    }

    // MARK: - File state

    private struct Loaded {
        var root: [String: Any]
        var chats: [[String: Any]]
        var existed: Bool
    }

    private func load() -> Loaded {
        guard let data = try? Data(contentsOf: fileURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Loaded(root: ["chats": []], chats: [], existed: false)
        }
        var root = object
        var chats: [[String: Any]] = []
        if let raw = root["chats"] as? [Any] {
            for item in raw {
                if let chat = item as? [String: Any] { chats.append(chat) }
            }
        }
        root["chats"] = chats
        return Loaded(root: root, chats: chats, existed: true)
    }

    private func write(_ root: [String: Any]) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            throw IMError("Не удалось записать \(fileURL.path): \(error.localizedDescription)")
        }
    }

    private func findChat(in loaded: Loaded, matching rawID: String) throws -> [String: Any] {
        guard let index = indexOfChat(in: loaded.chats, matching: rawID) else {
            throw IMError(chatNotFoundMessage(rawID, chats: loaded.chats))
        }
        return loaded.chats[index]
    }

    private func indexOfChat(in chats: [[String: Any]], matching rawID: String) -> Int? {
        let query = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        if let exact = chats.firstIndex(where: { Self.chatID($0) == query }) { return exact }
        if let caseInsensitive = chats.firstIndex(where: { Self.chatID($0).caseInsensitiveCompare(query) == .orderedSame }) {
            return caseInsensitive
        }
        return chats.firstIndex(where: { Self.chatTitle($0).caseInsensitiveCompare(query) == .orderedSame })
    }

    private func chatNotFoundMessage(_ rawID: String, chats: [[String: Any]]) -> String {
        let available = chats.prefix(12).map { Self.chatID($0) }.joined(separator: ", ")
        return "IM-чат «\(rawID)» не найден." + (available.isEmpty ? " Список чатов пуст." : " Доступные чаты: \(available).")
    }

    // MARK: - Flexible field access

    private static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func templateChats() -> [[String: Any]] {
        let now = timestamp(Date())
        return [[
            "id": "melon",
            "title": "Melon",
            "unread": 1,
            "updated_at": now,
            "messages": [[
                "id": "welcome",
                "from": "Melon",
                "text": "Локальный IM-мост Melon Harness. Чаты и сообщения хранятся в im.json в папке данных приложения: агент читает их через im_list и im_read, отвечает через im_send и снимает непрочитанные через im_mark_read.",
                "at": now,
                "unread": true
            ]]
        ]]
    }

    private static func chatID(_ chat: [String: Any]) -> String {
        if let id = trimmed(chat["id"]), !id.isEmpty { return id }
        if let title = trimmed(chat["title"]), !title.isEmpty { return title }
        return "chat"
    }

    private static func chatTitle(_ chat: [String: Any]) -> String {
        if let title = trimmed(chat["title"]), !title.isEmpty { return title }
        if let name = trimmed(chat["name"]), !name.isEmpty { return name }
        return chatID(chat)
    }

    private static func messages(_ chat: [String: Any]) -> [[String: Any]] {
        guard let raw = chat["messages"] as? [Any] else { return [] }
        return raw.compactMap { $0 as? [String: Any] }
    }

    private static func chatUnread(_ chat: [String: Any]) -> Int {
        if let value = intValue(chat["unread"]) { return max(0, value) }
        if let value = intValue(chat["unread_count"]) { return max(0, value) }
        return messages(chat).filter { messageUnread($0) }.count
    }

    private static func chatUpdated(_ chat: [String: Any]) -> String {
        trimmed(chat["updated_at"]) ?? trimmed(chat["updatedAt"]) ?? trimmed(chat["updated"]) ?? ""
    }

    private static func updatedSortKey(_ chat: [String: Any]) -> String {
        chatUpdated(chat)
    }

    private static func messageSender(_ message: [String: Any]) -> String {
        if let from = trimmed(message["from"]), !from.isEmpty { return from }
        if let sender = trimmed(message["sender"]), !sender.isEmpty { return sender }
        if let author = trimmed(message["author"]), !author.isEmpty { return author }
        return "Неизвестно"
    }

    private static func messageText(_ message: [String: Any]) -> String {
        if let text = message["text"] as? String { return text }
        if let text = message["body"] as? String { return text }
        if let text = message["message"] as? String { return text }
        return ""
    }

    private static func messageTime(_ message: [String: Any]) -> String {
        trimmed(message["at"]) ?? trimmed(message["created_at"]) ?? trimmed(message["createdAt"]) ?? trimmed(message["time"]) ?? ""
    }

    private static func messageUnread(_ message: [String: Any]) -> Bool {
        if let flag = message["unread"] as? Bool { return flag }
        if let number = message["unread"] as? NSNumber { return number.boolValue }
        if let flag = message["is_read"] as? Bool { return !flag }
        return false
    }

    private static func trimmed(_ value: Any?) -> String? {
        if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}
