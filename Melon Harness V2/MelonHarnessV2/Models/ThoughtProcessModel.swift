import Foundation

/// One item in the assistant's structured thought process, shown in the
/// right sidebar when the «Размышления» header is clicked.
struct ThoughtActivityItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case reasoning(String)
        case answer(String, intermediate: Bool)
        case tool(ToolCallRecord)
        case error(String)
    }

    let id: String
    let kind: Kind

    var isRunningTool: Bool {
        if case .tool(let record) = kind { return record.result == nil }
        return false
    }

    var isTool: Bool {
        if case .tool = kind { return true }
        return false
    }
}

/// Presentation of an assistant run: intermediate answers (text from rounds
/// that went on to call tools) are separate from the final answer. Legacy
/// messages without rounds keep showing their stored text as the final answer.
struct AssistantAnswerPresentation: Equatable {
    struct Block: Identifiable, Equatable {
        let id: String
        let text: String
    }

    let intermediate: [Block]
    let final: String?

    var hasIntermediate: Bool { !intermediate.isEmpty }
}

extension ChatMessage {
    func isFinalAnswerRound(_ index: Int) -> Bool {
        guard !isError, let rounds, index == rounds.count - 1, rounds.indices.contains(index) else { return false }
        return rounds[index].toolCallCount == 0
    }

    var answerPresentation: AssistantAnswerPresentation {
        guard let rounds, !rounds.isEmpty else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return AssistantAnswerPresentation(intermediate: [], final: trimmed.isEmpty ? nil : text)
        }
        var intermediate: [AssistantAnswerPresentation.Block] = []
        var final: String?
        for (index, round) in rounds.enumerated() {
            let trimmed = round.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if isFinalAnswerRound(index) {
                final = round.text
            } else {
                intermediate.append(.init(id: round.id.uuidString, text: round.text))
            }
        }
        return AssistantAnswerPresentation(intermediate: intermediate, final: final)
    }

    /// A message whose whole text is an error notice (no partial run to keep).
    var isPureErrorMessage: Bool {
        isError && errorNotice == nil && (rounds ?? []).isEmpty
    }
}

enum ThoughtProcessBuilder {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "bmp", "tif", "tiff"
    ]
    private static let resultImageTools: Set<String> = [
        "read_image", "present", "bash", "run_command", "pwsh", "run_code",
        "browser_screenshot", "browser_snapshot"
    ]
    private static let maxImagePreviews = 4
    private static let maxImageBytes = 25_000_000

    /// Builds the chronological activity list for a message. New runs use
    /// per-round reasoning, intermediate answer and tool calls; legacy merged
    /// messages fall back to reasoning first, then tools and the stored answer.
    static func items(for message: ChatMessage) -> [ThoughtActivityItem] {
        guard message.role == .assistant else { return [] }
        var items: [ThoughtActivityItem] = []
        if message.isPureErrorMessage {
            if !message.text.isEmpty {
                items.append(ThoughtActivityItem(id: "error", kind: .error(message.text)))
            }
            return items
        }

        let rounds = message.rounds ?? []
        if !rounds.isEmpty {
            var toolOffset = 0
            for (roundIndex, round) in rounds.enumerated() {
                appendReasoning(
                    round.reasoning,
                    idPrefix: "\(round.id.uuidString)-r",
                    to: &items
                )
                let trimmed = round.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let isFinal = message.isFinalAnswerRound(roundIndex)
                    items.append(ThoughtActivityItem(
                        id: "\(round.id.uuidString)-a",
                        kind: .answer(round.text, intermediate: !isFinal)
                    ))
                }
                let available = max(0, message.toolCalls.count - toolOffset)
                let count = min(max(0, round.toolCallCount), available)
                for offset in 0..<count {
                    let call = message.toolCalls[toolOffset + offset]
                    items.append(ThoughtActivityItem(
                        id: "tool-\(roundIndex)-\(offset)-\(call.id)",
                        kind: .tool(call)
                    ))
                }
                toolOffset += count
            }
            if toolOffset < message.toolCalls.count {
                for (offset, call) in message.toolCalls[toolOffset...].enumerated() {
                    items.append(ThoughtActivityItem(
                        id: "tool-tail-\(offset)-\(call.id)",
                        kind: .tool(call)
                    ))
                }
            }
        } else {
            appendReasoning(message.reasoning ?? "", idPrefix: "legacy-r", to: &items)
            for (offset, call) in message.toolCalls.enumerated() {
                items.append(ThoughtActivityItem(id: "tool-legacy-\(offset)-\(call.id)", kind: .tool(call)))
            }
            if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(ThoughtActivityItem(id: "legacy-answer", kind: .answer(message.text, intermediate: false)))
            }
        }
        if message.isError, let notice = message.errorNotice, !notice.isEmpty {
            items.append(ThoughtActivityItem(id: "error", kind: .error(notice)))
        }
        return items
    }

    private static func appendReasoning(
        _ raw: String,
        idPrefix: String,
        to items: inout [ThoughtActivityItem]
    ) {
        let paragraphs = reasoningParagraphs(raw)
        for (index, paragraph) in paragraphs.enumerated() {
            items.append(ThoughtActivityItem(id: "\(idPrefix)\(index)", kind: .reasoning(paragraph)))
        }
    }

    static func reasoningParagraphs(_ raw: String) -> [String] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var paragraphs: [String] = []
        var current: [String] = []
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    paragraphs.append(current.joined(separator: "\n"))
                    current = []
                }
            } else {
                current.append(String(line))
            }
        }
        if !current.isEmpty { paragraphs.append(current.joined(separator: "\n")) }
        return paragraphs
    }

    /// Short row title for a paragraph of the model's reasoning.
    static func reasoningTitle(_ text: String, limit: Int = 110) -> String {
        let plain = text
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "**", with: "")
        return Formatting.truncated(Formatting.cleanOneLine(plain), limit: limit)
    }

    /// Human-readable activity title for a tool row, e.g. «Изменён GlassRootView.swift».
    static func title(for record: ToolCallRecord, projectRoot: URL? = nil) -> String {
        let args = HarnessTools.parseArguments(record.arguments)
        switch record.name.lowercased() {
        case "read", "read_file":
            return "Прочитан " + displayPath(args["file_path"] as? String ?? args["path"] as? String ?? "файл", root: projectRoot)
        case "read_image":
            return "Просмотрено изображение " + displayPath(args["file_path"] as? String ?? args["path"] as? String ?? "файл", root: projectRoot)
        case "office_read":
            return "Прочитан документ " + displayPath(args["file_path"] as? String ?? "файл", root: projectRoot)
        case "write", "write_file":
            return "Записан " + displayPath(args["file_path"] as? String ?? args["path"] as? String ?? "файл", root: projectRoot)
        case "edit", "edit_file":
            return "Изменён " + displayPath(args["file_path"] as? String ?? args["path"] as? String ?? "файл", root: projectRoot)
        case "apply_patch":
            return "Изменены файлы · " + patchTitle(args["input"] as? String ?? "")
        case "str_replace_editor":
            let rawPath = args["path"] as? String ?? "файл"
            let command = (args["command"] as? String ?? "view").lowercased()
            if rawPath == "." || rawPath == "./" {
                switch command {
                case "view": return "Просмотрена папка проекта"
                case "create": return "Создана папка проекта"
                default: return "Редактор · папка проекта"
                }
            }
            let path = displayPath(rawPath, root: projectRoot)
            switch command {
            case "view": return "Прочитан " + path
            case "create": return "Создан " + path
            case "str_replace", "insert": return "Изменён " + path
            case "undo_edit": return "Отменена правка " + path
            default: return "Редактор · " + path
            }
        case "glob":
            let pattern = args["pattern"] as? String ?? ""
            return "Поиск файлов · " + Formatting.truncated(pattern.isEmpty ? "*" : pattern, limit: 56)
        case "list_files":
            let raw = args["path"] as? String ?? "."
            return raw == "." || raw == "./" ? "Просмотрены файлы проекта" : "Просмотрены файлы · " + displayPath(raw, root: projectRoot)
        case "grep", "search_files":
            let pattern = Formatting.cleanOneLine(args["pattern"] as? String ?? "")
            return "Поиск · " + Formatting.truncated(pattern, limit: 56)
        case "bash", "run_command", "pwsh":
            if let description = args["description"] as? String, !description.isEmpty {
                return "Запуск · " + Formatting.truncated(Formatting.cleanOneLine(description), limit: 72)
            }
            let command = Formatting.cleanOneLine(args["command"] as? String ?? "")
            return "Запуск · " + Formatting.truncated(command, limit: 72)
        case "run_code":
            if let description = args["description"] as? String, !description.isEmpty {
                return "Выполнен код · " + Formatting.truncated(Formatting.cleanOneLine(description), limit: 64)
            }
            let firstLine = (args["code"] as? String ?? "").split(separator: "\n").first.map(String.init) ?? ""
            return "Выполнен код · " + Formatting.truncated(Formatting.cleanOneLine(firstLine), limit: 64)
        case "web_fetch", "fetch_url":
            return "Запрошен " + urlTitle(args["url"] as? String ?? "")
        case "web_search":
            let queries = args["queries"] as? [String] ?? []
            return "Поиск в интернете · " + Formatting.truncated(queries.first ?? "запрос", limit: 52)
        case "show_in_browser", "browser_open":
            return "Открыт " + urlTitle(args["url"] as? String ?? "")
        case "browser_screenshot":
            return "Сделан скриншот страницы"
        case "browser_snapshot":
            return "Прочитана страница браузера"
        case "present":
            let files = args["files"] as? [[String: Any]] ?? []
            let first = files.first?["path"] as? String ?? "файлы"
            let suffix = files.count > 1 ? " и ещё \(files.count - 1)" : ""
            return "Показаны результаты · " + displayPath(first, root: projectRoot) + suffix
        case "subagent":
            return "Запущен субагент · " + Formatting.truncated(args["description"] as? String ?? "", limit: 52)
        case "skill":
            return "Загружен навык · " + (args["name"] as? String ?? "")
        case "todo_write":
            let todos = args["todos"] as? [[String: Any]] ?? []
            let done = todos.filter { ($0["status"] as? String) == "completed" }.count
            return "Обновлён план задач · \(done)/\(todos.count) выполнено"
        case "mcp_call":
            return "MCP · " + Formatting.truncated((args["server"] as? String ?? "?") + " / " + (args["tool"] as? String ?? "?"), limit: 48)
        case "lsp_diagnostics":
            return "Проверен " + displayPath(args["file_path"] as? String ?? "файл", root: projectRoot)
        default:
            return HarnessTools.describe(name: record.name, argumentsJSON: record.arguments)
        }
    }

    private static func displayPath(_ raw: String, root: URL?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "файл" }
        var relative = trimmed
        if let root {
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            if trimmed.hasPrefix(prefix) {
                relative = String(trimmed.dropFirst(prefix.count))
            }
        }
        let components = relative.split(separator: "/").map(String.init)
        if trimmed.hasPrefix("/"), components.count > 2 {
            return components.suffix(2).joined(separator: "/")
        }
        return relative
    }

    private static func patchTitle(_ input: String) -> String {
        for line in input.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            for prefix in ["*** Update File:", "*** Add File:", "*** Delete File:"] where text.hasPrefix(prefix) {
                let path = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                return displayPath(path, root: nil)
            }
        }
        return "изменения"
    }

    private static func urlTitle(_ raw: String) -> String {
        if let url = URL(string: raw), let host = url.host {
            return url.path.isEmpty || url.path == "/" ? host : host + url.path
        }
        return Formatting.truncated(raw, limit: 64)
    }

    /// Existing local image files referenced by a successful tool call. Used
    /// for inline previews in the thought process panel (read_image, present,
    /// screenshots, commands that write an image). Missing or non-image paths
    /// are ignored, so ordinary text tools never show placeholders.
    static func imageURLs(for record: ToolCallRecord, projectRoot: URL?) -> [URL] {
        guard record.result != nil, !record.isError else { return [] }
        var candidates: [String] = []
        let args = HarnessTools.parseArguments(record.arguments)
        collectStrings(from: args, into: &candidates)
        if resultImageTools.contains(record.name.lowercased()), let result = record.result {
            collectResultCandidates(result, into: &candidates)
        }
        var urls: [URL] = []
        for candidate in candidates {
            if urls.count >= maxImagePreviews { break }
            guard let url = resolveImage(candidate, root: projectRoot) else { continue }
            if !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    private static func collectStrings(from value: Any, into candidates: inout [String]) {
        switch value {
        case let string as String:
            candidates.append(string)
            addTokens(from: string, into: &candidates)
        case let array as [Any]:
            for item in array { collectStrings(from: item, into: &candidates) }
        case let dict as [String: Any]:
            for item in dict.values { collectStrings(from: item, into: &candidates) }
        default:
            break
        }
    }

    private static func collectResultCandidates(_ result: String, into candidates: inout [String]) {
        for line in result.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(line).trimmingCharacters(in: .whitespaces)
            for prefix in ["Изображение:", "Файл:", "Скриншот сохранён:", "Скриншот:", "Сохранено:"] where raw.hasPrefix(prefix) {
                let value = raw.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                candidates.append(value)
            }
        }
        addTokens(from: result, into: &candidates)
    }

    private static func addTokens(from text: String, into candidates: inout [String]) {
        let pattern = #"!\[[^\]]*\]\(([^)]+)\)|`([^`\n]+)`|"([^"\n]+)"|'([^'\n]+)'|[^\s"'<>()]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            for group in 1..<match.numberOfRanges {
                let range = match.range(at: group)
                guard range.location != NSNotFound else { continue }
                let token = ns.substring(with: range)
                if token.lowercased().hasSuffix(")") { continue }
                candidates.append(token)
            }
        }
    }

    static func resolveImage(_ raw: String, root: URL?) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let trims = CharacterSet(charactersIn: "«»\"'`()[]{}<>.,;:")
        value = value.trimmingCharacters(in: trims)
        guard !value.isEmpty else { return nil }
        // Text lines such as «Изображение: file.png» may carry a trailing note.
        if let newline = value.firstIndex(of: "\n") {
            value = String(value[..<newline]).trimmingCharacters(in: trims)
        }
        let ext = (value as NSString).pathExtension.lowercased()
        guard imageExtensions.contains(ext) else { return nil }
        let expanded = (value as NSString).expandingTildeInPath
        let url: URL
        if expanded.hasPrefix("/") {
            url = URL(fileURLWithPath: expanded)
        } else if let root {
            url = root.appendingPathComponent(expanded)
        } else {
            return nil
        }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        guard let attrs = try? fm.attributesOfItem(atPath: resolved.path),
              let size = (attrs[.size] as? NSNumber)?.intValue,
              size > 0, size <= maxImageBytes else { return nil }
        return resolved
    }
}
