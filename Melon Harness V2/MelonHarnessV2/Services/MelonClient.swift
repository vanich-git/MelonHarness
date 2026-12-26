import Foundation

struct MelonAPIError: LocalizedError {
    let message: String
    let statusCode: Int?

    init(_ message: String, statusCode: Int? = nil) {
        self.message = message
        self.statusCode = statusCode
    }

    var errorDescription: String? { message }
}

@MainActor
final class MelonClient {
    let baseURL: URL
    let apiKey: String

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 90
        // Hard upper bound for one streamed answer (15 min), in addition to
        // the 90 s idle/request timeout.
        configuration.timeoutIntervalForResource = 900
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    init(baseURL: String, apiKey: String) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw MelonAPIError("Укажите API-ключ.")
        }
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") { raw.removeLast() }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else {
            throw MelonAPIError("Некорректный Base URL. Пример: https://api.melon.su/v1")
        }
        self.baseURL = url
        self.apiKey = key
    }

    // MARK: - Models

    func fetchModels() async throws -> [ModelInfo] {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MelonHarness/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MelonAPIError("Сервер не вернул HTTP-ответ.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.apiError(data: data, status: http.statusCode)
        }
        let object = try? JSONSerialization.jsonObject(with: data)
        let rawModels: [[String: Any]]
        if let dict = object as? [String: Any] {
            if let array = dict["data"] as? [[String: Any]] {
                rawModels = array
            } else if let array = dict["models"] as? [[String: Any]] {
                rawModels = array
            } else if let dataObject = dict["data"] as? [String: Any],
                      let array = dataObject["models"] as? [[String: Any]] {
                rawModels = array
            } else if let names = dict["data"] as? [String] {
                rawModels = names.map { ["id": $0] }
            } else if let names = dict["models"] as? [String] {
                rawModels = names.map { ["id": $0] }
            } else {
                rawModels = []
            }
        } else if let array = object as? [[String: Any]] {
            rawModels = array
        } else {
            throw MelonAPIError("Сервер вернул неожиданный ответ каталога моделей.")
        }

        var seen = Set<String>()
        var models: [ModelInfo] = []
        for raw in rawModels {
            guard let id = raw["id"] as? String, !id.isEmpty, !seen.contains(id) else { continue }
            seen.insert(id)
            let owned = raw["owned_by"] as? String
            models.append(
                ModelInfo(
                    id: id,
                    ownedBy: owned ?? ModelInfo.inferredOwner(for: id),
                    displayName: ModelInfo.curatedNames[id],
                    contextWindow: (raw["context_length"] as? NSNumber)?.intValue ?? (raw["context_window"] as? NSNumber)?.intValue,
                    isFallback: false
                )
            )
        }
        return models
    }

    // MARK: - Chat completions

    func streamChat(
        model: String,
        messages: [[String: Any]],
        tools: [[String: Any]],
        reasoningEffort: String? = nil,
        maxTokens: Int? = nil,
        onRetry: (() -> Void)? = nil,
        onEvent: @escaping (StreamEvent) -> Void
    ) async throws {
        var body: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": true
        ]
        if !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        if let reasoningEffort, !reasoningEffort.isEmpty {
            body["reasoning_effort"] = reasoningEffort
        }
        // Ask for a usage chunk when the gateway supports it. Some upstreams reject it,
        // so retry once without it if the server complains.
        body["stream_options"] = ["include_usage": true]
        // Leave room for the final answer after long reasoning; per-model
        // output token limits override this default.
        let outputLimit = max(1, min(200_000, maxTokens ?? 16_384))
        body["max_tokens"] = outputLimit

        // Retries are safe until the first event: nothing has been shown yet.
        var emitted = false
        let forward: (StreamEvent) -> Void = { event in
            emitted = true
            onEvent(event)
        }
        var attempt = 0
        while true {
            do {
                try await performStream(body: body, onEvent: forward)
                return
            } catch let error as MelonAPIError where error.statusCode == 400 && attempt < 4 && !emitted {
                // Some upstreams reject optional parameters; drop the one the
                // error mentions and try again (stream_options, max_tokens,
                // tools/tool_choice, reasoning_effort).
                let message = error.message.lowercased()
                var changed = false
                if message.contains("stream_options"), body["stream_options"] != nil {
                    body.removeValue(forKey: "stream_options")
                    changed = true
                }
                if message.contains("max_tokens"), body["max_tokens"] != nil {
                    body.removeValue(forKey: "max_tokens")
                    changed = true
                }
                if message.contains("tool") || message.contains("function") {
                    if body["tools"] != nil || body["tool_choice"] != nil {
                        body.removeValue(forKey: "tools")
                        body.removeValue(forKey: "tool_choice")
                        changed = true
                    }
                }
                if message.contains("reasoning"), body["reasoning_effort"] != nil {
                    body.removeValue(forKey: "reasoning_effort")
                    changed = true
                }
                guard changed else { throw error }
                onRetry?()
                attempt += 1
                continue
            } catch let error as MelonAPIError where (error.statusCode == 429 || (error.statusCode ?? 0) >= 500) && attempt < 3 && !emitted && !Task.isCancelled {
                onRetry?()
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                if Task.isCancelled { throw CancellationError() }
                continue
            } catch let error as URLError where !emitted && !Task.isCancelled && attempt < 3 {
                let retryable: Set<URLError.Code> = [
                    .timedOut, .networkConnectionLost, .notConnectedToInternet,
                    .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                    .secureConnectionFailed
                ]
                guard retryable.contains(error.code) else { throw error }
                onRetry?()
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                if Task.isCancelled { throw CancellationError() }
                continue
            }
        }
    }

    private func performStream(body: [String: Any], onEvent: @escaping (StreamEvent) -> Void) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("MelonHarness/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        // Stable key order keeps the system+tools prefix byte-identical
        // between requests so provider prompt caching can hit.
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        if LaunchOptions.current.dumpRequest {
            let pretty = (try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])) ?? Data()
            let dumpURL = URL(fileURLWithPath: "/tmp/melon-request.json")
            try? pretty.write(to: dumpURL, options: .atomic)
            // The dump contains the whole conversation: keep it private.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dumpURL.path)
        }

        let (bytes, response) = try await Self.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MelonAPIError("Сервер не вернул HTTP-ответ.")
        }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= 65_536 { break }
                }
            } catch {
                // The error status is more useful than a failed read of the error body.
            }
            throw Self.apiError(data: data, status: http.statusCode)
        }

        var sawSSE = false
        var rawBody = ""
        var finishReason: String?
        var receivedDone = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            if !sawSSE {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    if !rawBody.isEmpty { rawBody += "\n" }
                    continue
                }
                if trimmed.hasPrefix("data:") || trimmed.hasPrefix("event:") || trimmed.hasPrefix("id:") || trimmed.hasPrefix(":") {
                    sawSSE = true
                    if trimmed.hasPrefix("data:") {
                        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" {
                            receivedDone = true
                            break
                        }
                        if let reason = try Self.handleSSEPayload(payload, onEvent: onEvent) {
                            finishReason = reason
                        }
                    }
                } else {
                    rawBody += line + "\n"
                }
            } else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" {
                    receivedDone = true
                    break
                }
                if payload.isEmpty { continue }
                if let reason = try Self.handleSSEPayload(payload, onEvent: onEvent) {
                    finishReason = reason
                }
            }
        }

        if !sawSSE {
            let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                guard let data = trimmed.data(using: .utf8) else {
                    throw MelonAPIError("Сервер вернул некорректный ответ.")
                }
                let reason = try Self.handleNonStreaming(data: data, onEvent: onEvent)
                finishReason = reason ?? finishReason
            }
        }

        if sawSSE && !receivedDone {
            try Task.checkCancellation()
        }
        onEvent(.finished(reason: finishReason))
    }

    private static func handleSSEPayload(_ payload: String, onEvent: @escaping (StreamEvent) -> Void) throws -> String? {
        guard let data = payload.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else {
            return nil
        }
        return try handleChunk(object, onEvent: onEvent)
    }

    private static func handleChunk(_ object: [String: Any], onEvent: @escaping (StreamEvent) -> Void) throws -> String? {
        if let error = object["error"] as? [String: Any] {
            let message = error["message"] as? String ?? error["code"] as? String ?? "Ошибка потока Melon API."
            throw MelonAPIError(message)
        }
        if let error = object["error"] as? String, !error.isEmpty {
            throw MelonAPIError(error)
        }
        if let usage = object["usage"] as? [String: Any], let parsed = parseUsage(usage) {
            onEvent(.usage(parsed))
        }
        guard let choices = object["choices"] as? [[String: Any]], let first = choices.first else {
            return nil
        }
        if let delta = first["delta"] as? [String: Any] {
            if let text = textContent(delta["content"]), !text.isEmpty {
                onEvent(.content(text))
            }
            if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                onEvent(.reasoning(reasoning))
            } else if let reasoning = delta["reasoning"] as? String, !reasoning.isEmpty {
                onEvent(.reasoning(reasoning))
            }
            if let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                for call in toolCalls {
                    let index = (call["index"] as? NSNumber)?.intValue ?? 0
                    if let id = call["id"] as? String, !id.isEmpty {
                        onEvent(.toolID(index: index, id: id))
                    }
                    if let function = call["function"] as? [String: Any] {
                        if let name = function["name"] as? String, !name.isEmpty {
                            onEvent(.toolName(index: index, name: name))
                        }
                        if let arguments = function["arguments"] as? String, !arguments.isEmpty {
                            onEvent(.toolArguments(index: index, arguments: arguments))
                        }
                    }
                }
            }
        }
        if let finish = first["finish_reason"] as? String, !finish.isEmpty {
            return finish
        }
        return nil
    }

    private static func handleNonStreaming(data: Data, onEvent: @escaping (StreamEvent) -> Void) throws -> String? {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else {
            throw MelonAPIError("Сервер вернул некорректный JSON.")
        }
        if let error = object["error"] as? [String: Any] {
            let message = error["message"] as? String ?? error["code"] as? String ?? "Ошибка Melon API."
            throw MelonAPIError(message)
        }
        if let usage = object["usage"] as? [String: Any], let parsed = parseUsage(usage) {
            onEvent(.usage(parsed))
        }
        guard let choices = object["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw MelonAPIError("Сервер вернул пустой ответ.")
        }
        if let text = textContent(message["content"]), !text.isEmpty {
            onEvent(.content(text))
        }
        if let reasoning = message["reasoning_content"] as? String, !reasoning.isEmpty {
            onEvent(.reasoning(reasoning))
        } else if let reasoning = message["reasoning"] as? String, !reasoning.isEmpty {
            onEvent(.reasoning(reasoning))
        }
        if let toolCalls = message["tool_calls"] as? [[String: Any]] {
            for (index, call) in toolCalls.enumerated() {
                if let id = call["id"] as? String, !id.isEmpty {
                    onEvent(.toolID(index: index, id: id))
                }
                if let function = call["function"] as? [String: Any] {
                    if let name = function["name"] as? String, !name.isEmpty {
                        onEvent(.toolName(index: index, name: name))
                    }
                    if let arguments = function["arguments"] as? String, !arguments.isEmpty {
                        onEvent(.toolArguments(index: index, arguments: arguments))
                    }
                }
            }
        }
        return first["finish_reason"] as? String
    }

    private static func textContent(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let parts = value as? [[String: Any]] {
            let joined = parts.compactMap { part -> String? in
                if let text = part["text"] as? String { return text }
                return nil
            }.joined()
            return joined
        }
        return nil
    }

    private static func parseUsage(_ dict: [String: Any]) -> TokenUsage? {
        let prompt = (dict["prompt_tokens"] as? NSNumber)?.intValue ?? (dict["input_tokens"] as? NSNumber)?.intValue ?? 0
        let completion = (dict["completion_tokens"] as? NSNumber)?.intValue ?? (dict["output_tokens"] as? NSNumber)?.intValue ?? 0
        let total = (dict["total_tokens"] as? NSNumber)?.intValue ?? (prompt + completion)
        guard prompt > 0 || completion > 0 || total > 0 else { return nil }
        return TokenUsage(promptTokens: prompt, completionTokens: completion, totalTokens: total)
    }

    static func apiError(data: Data, status: Int) -> MelonAPIError {
        var serverMessage: String?
        if let raw = try? JSONSerialization.jsonObject(with: data),
           let object = raw as? [String: Any] {
            if let error = object["error"] as? [String: Any] {
                serverMessage = (error["message"] as? String) ?? (error["code"] as? String) ?? (error["type"] as? String)
            } else if let error = object["error"] as? String {
                serverMessage = error
            } else if let message = object["message"] as? String {
                serverMessage = message
            } else if let detail = object["detail"] as? String {
                serverMessage = detail
            } else if let detail = object["detail"] as? [[String: Any]] {
                let parts = detail.compactMap { $0["msg"] as? String }
                if !parts.isEmpty { serverMessage = parts.joined(separator: "; ") }
            }
        }
        if serverMessage == nil, let raw = String(data: data.prefix(600), encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !trimmed.hasPrefix("<") { serverMessage = trimmed }
        }

        let base: String
        switch status {
        case 400: base = "Некорректный запрос (400)."
        case 401: base = "Неверный API-ключ (401)."
        case 402: base = "Недостаточно средств или исчерпана квота (402)."
        case 403: base = "Доступ запрещён (403)."
        case 404: base = "Модель или эндпоинт не найдены (404)."
        case 408: base = "Сервер не дождался запроса (408)."
        case 409: base = "Конфликт запроса (409)."
        case 413: base = "Слишком большой запрос (413)."
        case 429: base = "Слишком много запросов или закончилась квота (429)."
        case 500...599: base = "Ошибка на стороне сервера (\(status))."
        default: base = "Ошибка API (\(status))."
        }
        if let serverMessage, !serverMessage.isEmpty {
            return MelonAPIError(base + " " + Formatting.truncated(Formatting.cleanOneLine(serverMessage), limit: 400), statusCode: status)
        }
        return MelonAPIError(base, statusCode: status)
    }
}
