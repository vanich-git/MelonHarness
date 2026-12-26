import Foundation

struct IMTransportError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Optional real transport for the local IM bridge. v1 supports Telegram Bot
/// API: `im_sync` pulls getUpdates into `im.json`, and `im_send` posts to
/// sendMessage for chats marked `"transport": "telegram"`. The token lives in
/// `im_transport.json` (mode 600) and is never printed.
enum TelegramTransport {
    static func configURL(directory: URL) -> URL {
        directory.appendingPathComponent("im_transport.json")
    }

    static func stateURL(directory: URL) -> URL {
        directory.appendingPathComponent("im_transport_state.json")
    }

    struct Config {
        var token: String
        var apiBase: String
    }

    static func loadConfig(directory: URL) throws -> Config {
        let url = configURL(directory: directory)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw IMTransportError("IM-транспорт не настроен: создайте \(url.path) вида {\"type\":\"telegram\",\"token\":\"<token>\"}.")
        }
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IMTransportError("im_transport.json повреждён или не JSON-объект.")
        }
        let type = ((object["type"] as? String) ?? "telegram").lowercased()
        guard type == "telegram" else {
            throw IMTransportError("Неизвестный тип IM-транспорта «\(type)». Поддерживается: telegram.")
        }
        let token = ((object["token"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw IMTransportError("В im_transport.json не указан token.") }
        let base = ((object["api_base"] as? String) ?? (object["apiBase"] as? String) ?? "https://api.telegram.org")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Config(token: token, apiBase: base.isEmpty ? "https://api.telegram.org" : base.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    private static func request(_ url: URL, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 20) throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let semaphore = DispatchSemaphore(value: 0)
        var resultData: Data?
        var errorText: String?
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error { errorText = error.localizedDescription; return }
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                errorText = "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"; return
            }
            resultData = data
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw IMTransportError("Telegram не ответил за \(Int(timeout)) с.")
        }
        if let errorText { throw IMTransportError("Ошибка транспорта Telegram: \(errorText)") }
        guard let resultData,
              let object = try? JSONSerialization.jsonObject(with: resultData) as? [String: Any] else {
            throw IMTransportError("Telegram вернул не-JSON ответ.")
        }
        if (object["ok"] as? Bool) != true {
            let description = (object["description"] as? String) ?? "ok=false"
            throw IMTransportError("Telegram отклонил запрос: \(Formatting.truncated(description, limit: 200))")
        }
        return object
    }

    /// Pulls new updates from Telegram into the local `im.json` bridge.
    static func sync(directory: URL, im: IMService, limit: Int = 50) throws -> String {
        let config = try loadConfig(directory: directory)
        let stateFile = stateURL(directory: directory)
        var lastUpdateID = 0
        if let data = try? Data(contentsOf: stateFile),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let value = object["last_update_id"] as? NSNumber {
            lastUpdateID = value.intValue
        }
        var components = URLComponents(string: config.apiBase + "/bot" + config.token + "/getUpdates")
        components?.queryItems = [
            URLQueryItem(name: "offset", value: String(lastUpdateID + 1)),
            URLQueryItem(name: "timeout", value: "0"),
            URLQueryItem(name: "limit", value: String(max(1, min(100, limit))))
        ]
        guard let url = components?.url else { throw IMTransportError("Не удалось собрать URL getUpdates.") }
        let object = try request(url)
        let updates = object["result"] as? [[String: Any]] ?? []
        var added = 0
        var skipped = 0
        var newest = lastUpdateID
        for update in updates {
            if let updateID = (update["update_id"] as? NSNumber)?.intValue, updateID > newest { newest = updateID }
            guard let message = update["message"] as? [String: Any] ?? update["channel_post"] as? [String: Any] else { continue }
            let chat = message["chat"] as? [String: Any] ?? [:]
            let external = (chat["id"] as? NSNumber)?.stringValue ?? (chat["id"] as? String ?? "")
            let from = message["from"] as? [String: Any] ?? [:]
            let title = (chat["title"] as? String) ?? (from["username"] as? String) ?? (from["first_name"] as? String) ?? ("Telegram " + external)
            let text = (message["text"] as? String) ?? (message["caption"] as? String) ?? ""
            let messageID = (message["message_id"] as? NSNumber)?.stringValue ?? String(UUID().uuidString.prefix(8))
            if text.isEmpty || external.isEmpty { skipped += 1; continue }
            if try im.upsertIncoming(externalID: external, title: title, text: text, messageID: messageID) {
                added += 1
            } else {
                skipped += 1
            }
        }
        if newest > lastUpdateID || !FileManager.default.fileExists(atPath: stateFile.path) {
            let state: [String: Any] = ["last_update_id": newest]
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted]) {
                try? data.write(to: stateFile, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateFile.path)
            }
        }
        return "IM-синхронизация Telegram: новых сообщений \(added), пропущено \(skipped), обновлений \(updates.count)."
    }

    static func send(directory: URL, chatID: String, text: String) throws -> String {
        let config = try loadConfig(directory: directory)
        guard let url = URL(string: config.apiBase + "/bot" + config.token + "/sendMessage") else {
            throw IMTransportError("Не удалось собрать URL sendMessage.")
        }
        let object = try request(url, method: "POST", body: ["chat_id": chatID, "text": text])
        let result = object["result"] as? [String: Any] ?? [:]
        let messageID = (result["message_id"] as? NSNumber)?.stringValue ?? "?"
        return "Сообщение отправлено в Telegram (chat \(chatID), message_id \(messageID))."
    }
}
