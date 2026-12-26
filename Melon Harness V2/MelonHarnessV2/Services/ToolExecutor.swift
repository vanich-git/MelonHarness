import Foundation
import Darwin
import ImageIO

struct ToolResult: Sendable {
    var content: String
    var isError: Bool
    var summary: String
}

struct ToolFailure: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// UI-side tools (todo list, questions, deliverables, plugins, sessions,
/// subagents) are executed by the app model. The executor calls this closure
/// for them, so the tool loop and the model-facing schemas stay one surface.
typealias ToolHostHandler = @MainActor (String, [String: Any]) async -> ToolResult

/// Stagehand-style browser automation on the built-in WKWebView. AppModel
/// supplies this closure; headless executors leave it nil.
typealias BrowserAutomationHandler = @MainActor (String, [String: Any]) async -> ToolResult

final class ToolExecutor {
    let root: URL?
    let accessMode: AccessMode
    /// Plan Mode with an unapproved plan: mutating tools are still blocked
    /// even if the model tries to call one that is not in its schema list.
    let planModePending: Bool
    private let openBrowser: @MainActor (URL) -> Void
    private let host: ToolHostHandler?
    private let browser: BrowserAutomationHandler?
    private let jobs: JobManager
    /// Tool names available to the current chat (enabled plugins, core list,
    /// access mode and workspace). `run_code` checks it for nested calls.
    let allowedNames: Set<String>?
    /// App data folder (for lsp.json). Nil in headless contexts that do not
    /// need LSP; the LSP tools then explain that the folder is unavailable.
    let dataDirectory: URL?

    init(
        root: URL?,
        accessMode: AccessMode = .workspaceWrite,
        planModePending: Bool = false,
        openBrowser: @escaping @MainActor (URL) -> Void,
        host: ToolHostHandler? = nil,
        browser: BrowserAutomationHandler? = nil,
        jobs: JobManager = .shared,
        allowedNames: Set<String>? = nil,
        dataDirectory: URL? = nil
    ) {
        self.root = root
        self.accessMode = accessMode
        self.planModePending = planModePending
        self.openBrowser = openBrowser
        self.host = host
        self.browser = browser
        self.jobs = jobs
        self.allowedNames = allowedNames
        self.dataDirectory = dataDirectory
    }

    func execute(name: String, argumentsJSON: String) async -> ToolResult {
        let summary = HarnessTools.describe(name: name, argumentsJSON: argumentsJSON)
        guard HarnessTools.isAllowed(name: name, accessMode: accessMode) else {
            return ToolResult(
                content: "Ошибка: режим доступа «\(accessMode.title)» не разрешает инструмент \(name).",
                isError: true,
                summary: summary
            )
        }
        if planModePending && HarnessTools.mutatingTools.contains(name) {
            return ToolResult(
                content: "Ошибка: Plan Mode — план ещё не утверждён, инструмент \(name) недоступен до кнопки «Утвердить план».",
                isError: true,
                summary: summary
            )
        }
        do {
            let args = try parseArguments(argumentsJSON)
            let result = try await run(name: name, args: args)
            return ToolResult(content: result.content, isError: result.isError, summary: summary)
        } catch {
            let message: String
            if let failure = error as? ToolFailure {
                message = failure.message
            } else {
                message = error.localizedDescription
            }
            return ToolResult(content: "Ошибка: \(message)", isError: true, summary: summary)
        }
    }

    static func describe(name: String, argumentsJSON: String) -> String {
        HarnessTools.describe(name: name, argumentsJSON: argumentsJSON)
    }

    // MARK: - Dispatch

    private func run(name: String, args: [String: Any]) async throws -> ToolResult {
        switch name {
        case "glob":
            return try await detachedFileWork { try self.globFiles(args) }
        case "grep", "search_files":
            return try await detachedFileWork { try self.grepFiles(args) }
        case "read", "read_file":
            return try await detachedFileWork { try self.readTextFile(args) }
        case "read_image":
            return try await detachedFileWork { try self.readImage(args) }
        case "office_read":
            return try await officeRead(args)
        case "document_convert", "document_recalculate", "document_render":
            return try await documentTool(name: name, args: args)
        case "write", "write_file":
            return try await detachedFileWork { try self.writeTextFile(args) }
        case "edit", "edit_file":
            return try await detachedFileWork { try self.editTextFile(args) }
        case "apply_patch":
            return try await detachedFileWork { try self.applyPatch(args) }
        case "str_replace_editor":
            return try await detachedFileWork { try self.strReplaceEditor(args) }
        case "bash", "run_command":
            return try await runBash(args)
        case "pwsh":
            return try await runPwsh(args)
        case "run_code":
            return try await runCodeTool(args)
        case "lsp_diagnostics":
            return try await lspDiagnostics(args)
        case "lsp_hover":
            return try await lspHover(args)
        case "lsp_definition":
            return try await lspDefinition(args)
        case "lsp_symbols":
            return try await lspSymbols(args)
        case "lsp_completion":
            return try await lspCompletion(args)
        case "lsp":
            return try await lspTool(args)
        case "job_list":
            return ToolResult(content: jobs.list(), isError: false, summary: "")
        case "job_output":
            return await jobOutput(args)
        case "job_kill":
            return jobKill(args)
        case "web_fetch", "fetch_url":
            return try await fetchURL(args)
        case "web_search":
            return try await webSearch(args)
        case "show_in_browser":
            return try await showInBrowser(args)
        case "browser_open", "browser_snapshot", "browser_click", "browser_type", "browser_press",
             "browser_scroll", "browser_screenshot", "browser_wait":
            return try await runBrowserTool(name: name, args: args)
        case "stagehand_act", "stagehand_extract", "stagehand_navigate",
             "stagehand_observe", "stagehand_screenshot", "stagehand_tabs":
            return try await runStagehandTool(name: name, args: args)
        case "skill":
            return try await detachedFileWork { try self.loadSkill(args) }
        case "todo_write", "ask_user_question", "present", "plugin_manager",
             "subagent", "list_subagent_models", "list_session", "list_workspace",
             "list_agents", "im_list", "im_read", "im_send", "im_mark_read",
             "im_create", "im_delete":
            return try await runHostTool(name: name, args: args)
        default:
            if HarnessTools.hostTools.contains(name) {
                return try await runHostTool(name: name, args: args)
            }
            if HarnessTools.canonicalNames.contains(name) {
                throw ToolFailure("Инструмент «\(name)» заявлен в манифесте, но эта версия приложения его не поддерживает. Обновите приложение Melon Harness.")
            }
            throw ToolFailure("Неизвестный инструмент: \(name)")
        }
    }

    /// Runs disk-heavy synchronous tool work off the main actor so streaming
    /// and UI input stay responsive while a large search or document job runs.
    private func detachedFileWork(_ work: @escaping () throws -> ToolResult) async throws -> ToolResult {
        try await Task.detached(priority: .userInitiated) {
            try work()
        }.value
    }

    private func runHostTool(name: String, args: [String: Any]) async throws -> ToolResult {
        guard let host else {
            throw ToolFailure("Инструмент «\(name)» работает только внутри приложения Melon Harness.")
        }
        return await host(name, args)
    }

    private func runBrowserTool(name: String, args: [String: Any]) async throws -> ToolResult {
        guard let browser else {
            throw ToolFailure("browser-инструменты работают только внутри приложения Melon Harness.")
        }
        return await browser(name, args)
    }

    // MARK: - Paths

    private func projectRoot() throws -> URL {
        guard let root else {
            throw ToolFailure("Проект не выбран. Файловые инструменты работают внутри открытой папки проекта — попросите пользователя открыть проект.")
        }
        let resolved = root.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue else {
            throw ToolFailure("Рабочая папка недоступна: \(resolved.path). Папка не найдена или к ней нет доступа — для рабочей области по умолчанию проверьте, что она существует, для проекта откройте его заново.")
        }
        return resolved
    }

    private func resolve(_ raw: String, root: URL) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolFailure("Пустой путь.") }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let candidate: URL
        if expanded.hasPrefix("/") {
            candidate = URL(fileURLWithPath: expanded)
        } else {
            candidate = root.appendingPathComponent(expanded)
        }
        let standardized = candidate.standardizedFileURL
        let fm = FileManager.default

        let resolved: URL
        if fm.fileExists(atPath: standardized.path) {
            resolved = standardized.resolvingSymlinksInPath()
        } else {
            var parent = standardized.deletingLastPathComponent()
            while !fm.fileExists(atPath: parent.path), parent.path != "/" {
                parent = parent.deletingLastPathComponent()
            }
            let resolvedParent = parent.resolvingSymlinksInPath()
            // Keep every missing component (a/b/new.txt), not only the last one.
            let parentPath = parent.path.hasSuffix("/") ? parent.path : parent.path + "/"
            let tail = standardized.path.hasPrefix(parentPath) ? String(standardized.path.dropFirst(parentPath.count)) : standardized.lastPathComponent
            resolved = tail.split(separator: "/").reduce(resolvedParent) { url, component in
                url.appendingPathComponent(String(component))
            }.standardizedFileURL
        }

        let rootResolved = root.standardizedFileURL.resolvingSymlinksInPath()
        // Full access allows file tools and bash workdir outside the workspace.
        if accessMode == .fullAccess { return resolved }
        let rootPath = rootResolved.path.hasSuffix("/") ? rootResolved.path : rootResolved.path + "/"
        guard resolved.path == rootResolved.path || resolved.path.hasPrefix(rootPath) else {
            throw ToolFailure("Путь «\(raw)» выходит за пределы рабочей папки. Используйте пути внутри \(rootResolved.path) или включите «Полный доступ».")
        }
        return resolved
    }

    private func relativePath(_ url: URL, root: URL) -> String {
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if url.path == root.path { return "." }
        if url.path.hasPrefix(rootPath) { return String(url.path.dropFirst(rootPath.count)) }
        return url.lastPathComponent
    }

    // MARK: - Arguments

    private func parseArguments(_ json: String) throws -> [String: Any] {
        guard !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [:] }
        guard let data = json.data(using: .utf8) else { throw ToolFailure("Аргументы инструмента не в UTF-8.") }
        guard let object = try? JSONSerialization.jsonObject(with: data), let dict = object as? [String: Any] else {
            throw ToolFailure("Аргументы инструмента должны быть JSON-объектом.")
        }
        return dict
    }

    private func string(_ args: [String: Any], _ key: String) -> String? {
        if let value = args[key] as? String { return value }
        if let value = args[key] as? NSNumber { return value.stringValue }
        return nil
    }

    private func int(_ args: [String: Any], _ key: String) -> Int? {
        if let value = args[key] as? NSNumber { return value.intValue }
        if let value = args[key] as? String { return Int(value) }
        return nil
    }

    private func bool(_ args: [String: Any], _ key: String) -> Bool? {
        if let value = args[key] as? NSNumber { return value.boolValue }
        if let value = args[key] as? String {
            if value.lowercased() == "true" { return true }
            if value.lowercased() == "false" { return false }
        }
        return nil
    }

    private func pathArgument(_ args: [String: Any]) -> String? {
        string(args, "file_path") ?? string(args, "path")
    }

    private func loadText(url: URL, rel: String, maxBytes: Int = 8_000_000) throws -> String {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ToolFailure("Файл не найден: \(rel)")
        }
        guard !isDir.boolValue else {
            throw ToolFailure("\(rel) — это папка. Используйте glob или список файлов.")
        }
        let attrs = try fm.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxBytes else {
            throw ToolFailure("Файл слишком большой (\(Formatting.bytes(Int64(size)))). Используйте read с offset/limit или bash.")
        }
        let data = try Data(contentsOf: url)
        if data.prefix(8192).contains(0) {
            throw ToolFailure("\(rel) — бинарный или не-UTF-8 файл; текстовый просмотр недоступен.")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ToolFailure("\(rel) не удалось декодировать как UTF-8.")
        }
        return text
    }

    private func writeText(_ text: String, to url: URL, rel: String) throws {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            throw ToolFailure("Не удалось записать \(rel): \(error.localizedDescription)")
        }
    }

    private func directoryListing(url: URL, root: URL, limit: Int = 200) -> String {
        let rel = relativePath(url, root: root)
        let children = ProjectFiles.children(root: root, relative: rel == "." ? "" : rel, limit: limit)
        let title = rel == "." ? "корня проекта" : rel
        guard !children.isEmpty else { return "Содержимое \(title):\n(пусто)" }
        return "Содержимое \(title):\n" + children.map { $0.name + ($0.isDirectory ? "/" : "") }.joined(separator: "\n")
    }

    private func slice(rel: String, text rawText: String, start requestedStart: Int, count requestedCount: Int, maxChars: Int = 60_000) -> String {
        var text = rawText
        if text.hasSuffix("\n") { text.removeLast() }
        let allLines = text.components(separatedBy: "\n")
        let total = allLines.count
        let start = min(max(1, requestedStart), max(1, total))
        let count = min(2000, max(1, requestedCount))
        let end = min(total, start + count - 1)
        let width = String(total).count
        var output = "Файл: \(rel) (строки \(start)–\(end) из \(total))\n"
        var used = 0
        var cut = false
        for number in start...end {
            let line = allLines[number - 1]
            let digits = String(number)
            let padded = String(repeating: " ", count: max(0, width - digits.count)) + digits
            let row = "\(padded) | \(line)"
            if used + row.count > maxChars {
                cut = true
                break
            }
            output += row + "\n"
            used += row.count + 1
        }
        if cut {
            output += "… [вывод сокращён по размеру; запросите следующий диапазон через offset]\n"
        } else if end < total {
            output += "… [осталось строк: \(total - end); продолжите с offset=\(end + 1)]\n"
        }
        return output
    }

    // MARK: - glob helpers

    private static func globBody(_ pattern: String) -> String {
        var result = ""
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let ch = pattern[index]
            if ch == "*" {
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    let after = pattern.index(after: next)
                    if after < pattern.endIndex, pattern[after] == "/" {
                        result += "(?:.*/)?"
                        index = pattern.index(after: after)
                    } else {
                        result += ".*"
                        index = after
                    }
                } else {
                    result += "[^/]*"
                    index = next
                }
            } else if ch == "?" {
                result += "[^/]"
                index = pattern.index(after: index)
            } else if ch == "[" {
                if let close = pattern[index...].firstIndex(of: "]") {
                    result += String(pattern[index...close])
                    index = pattern.index(after: close)
                } else {
                    result += "\\["
                    index = pattern.index(after: index)
                }
            } else if ch == "{" {
                if let close = pattern[index...].firstIndex(of: "}") {
                    let inner = String(pattern[pattern.index(after: index)..<close])
                    let parts = inner.split(separator: ",", omittingEmptySubsequences: false).map { globBody(String($0)) }
                    result += "(?:" + parts.joined(separator: "|") + ")"
                    index = pattern.index(after: close)
                } else {
                    result += "\\{"
                    index = pattern.index(after: index)
                }
            } else {
                result += NSRegularExpression.escapedPattern(for: String(ch))
                index = pattern.index(after: index)
            }
        }
        return result
    }

    private func enumerateFiles(base: URL, root: URL, limit: Int = 50_000, _ visit: (URL, String, String) -> Void) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: base.path, isDirectory: &isDir) else { return false }
        let baseRel = relativePath(base, root: root)
        if !isDir.boolValue {
            let rel = relativePath(base, root: root)
            visit(base, rel, base.lastPathComponent)
            return true
        }
        guard let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else { return false }
        var visited = 0
        while let url = enumerator.nextObject() as? URL {
            if visited >= limit { break }
            let name = url.lastPathComponent
            if name == ".DS_Store" || name.hasPrefix("._") {
                if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]), values.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values?.isDirectory == true {
                if ProjectFiles.isIgnoredDirectoryName(name) { enumerator.skipDescendants() }
                continue
            }
            let rel = relativePath(url, root: root)
            var relFromBase = rel
            if baseRel != "." {
                let prefix = baseRel + "/"
                if rel.hasPrefix(prefix) {
                    relFromBase = String(rel.dropFirst(prefix.count))
                } else {
                    continue
                }
            }
            visited += 1
            visit(url, rel, relFromBase)
        }
        return true
    }

    // MARK: - glob

    private func globFiles(_ args: [String: Any]) throws -> ToolResult {
        guard let pattern = string(args, "pattern")?.trimmingCharacters(in: .whitespacesAndNewlines), !pattern.isEmpty else {
            throw ToolFailure("Не указан pattern.")
        }
        let root = try projectRoot()
        let rawPath = string(args, "path") ?? "."
        let base = try resolve(rawPath, root: root)
        let hasSlash = pattern.contains("/")
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(
                pattern: "^" + (hasSlash ? Self.globBody(pattern) : "(?:.*/)?" + Self.globBody(pattern)) + "$",
                options: [.caseInsensitive]
            )
        } catch {
            throw ToolFailure("Некорректная маска glob: \(error.localizedDescription)")
        }

        var found: [(rel: String, date: Date)] = []
        var visited = 0
        func matches(_ candidate: String) -> Bool {
            let ns = candidate as NSString
            return regex.firstMatch(in: candidate, options: [], range: NSRange(location: 0, length: ns.length)) != nil
        }
        _ = enumerateFiles(base: base, root: root) { url, rel, relFromBase in
            visited += 1
            guard matches(relFromBase) || (relFromBase != rel && matches(rel)) else { return }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            found.append((rel, values?.contentModificationDate ?? .distantPast))
        }

        guard !found.isEmpty else {
            return ToolResult(content: "Файлы не найдены по маске «\(pattern)». Просмотрено файлов: \(visited).", isError: false, summary: "")
        }
        found.sort { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.rel.localizedStandardCompare(rhs.rel) == .orderedAscending
        }
        let limit = 100
        let shown = Array(found.prefix(limit))
        var output = "Найдено файлов: \(found.count)" + (found.count > limit ? " (показаны первые \(limit) в порядке изменения)" : "") + "\n"
        output += shown.map(\.rel).joined(separator: "\n")
        return ToolResult(content: output, isError: false, summary: "")
    }

    // MARK: - grep

    private func grepFiles(_ args: [String: Any]) throws -> ToolResult {
        guard let pattern = string(args, "pattern"), !pattern.isEmpty else {
            throw ToolFailure("Не указан pattern.")
        }
        let root = try projectRoot()
        let rawPath = string(args, "path") ?? "."
        let baseURL = try resolve(rawPath, root: root)
        let include = string(args, "include")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let caseSensitive = bool(args, "case_sensitive") ?? false
        let maxMatches = 250

        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
        } catch {
            throw ToolFailure("Некорректное регулярное выражение: \(error.localizedDescription)")
        }
        let includeRegex: NSRegularExpression?
        if let include, !include.isEmpty {
            let body = include.contains("/") ? Self.globBody(include) : "(?:.*/)?" + Self.globBody(include)
            includeRegex = try? NSRegularExpression(pattern: "^" + body + "$", options: [.caseInsensitive])
        } else {
            includeRegex = nil
        }

        func included(_ rel: String, _ relFromBase: String) -> Bool {
            guard let includeRegex else { return true }
            for candidate in [rel, relFromBase] {
                let ns = candidate as NSString
                if includeRegex.firstMatch(in: candidate, options: [], range: NSRange(location: 0, length: ns.length)) != nil {
                    return true
                }
            }
            return false
        }

        let fm = FileManager.default
        var groups: [(rel: String, rows: [String])] = []
        var totalMatches = 0
        var scanned = 0
        var skippedBinary = 0
        var stop = false

        func searchFile(_ url: URL, _ rel: String, _ relFromBase: String) {
            guard !stop, included(rel, relFromBase) else { return }
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber, size.intValue <= 2_000_000 else { return }
            scanned += 1
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
            if data.prefix(4096).contains(0) {
                skippedBinary += 1
                return
            }
            guard let text = String(data: data, encoding: .utf8) else {
                skippedBinary += 1
                return
            }
            var rows: [String] = []
            let lines = text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let ns = line as NSString
                let range = NSRange(location: 0, length: ns.length)
                if regex.firstMatch(in: line, options: [], range: range) != nil {
                    let trimmed = Formatting.truncated(line.trimmingCharacters(in: .whitespaces), limit: 220)
                    rows.append("  \(index + 1) | \(trimmed)")
                    totalMatches += 1
                    if totalMatches >= maxMatches {
                        stop = true
                        break
                    }
                }
            }
            if !rows.isEmpty {
                groups.append((rel, rows))
            }
        }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: baseURL.path, isDirectory: &isDir) else {
            throw ToolFailure("Путь не найден: \(rawPath)")
        }
        if !isDir.boolValue {
            let rel = relativePath(baseURL, root: root)
            searchFile(baseURL, rel, baseURL.lastPathComponent)
        } else {
            _ = enumerateFiles(base: baseURL, root: root) { url, rel, relFromBase in
                if stop { return }
                searchFile(url, rel, relFromBase)
            }
        }

        if groups.isEmpty {
            return ToolResult(
                content: "Совпадений не найдено. Проверено файлов: \(scanned)." + (skippedBinary > 0 ? "\n… пропущено бинарных/не-UTF-8 файлов: \(skippedBinary)." : ""),
                isError: false,
                summary: ""
            )
        }
        var output = "Найдено совпадений: \(totalMatches) в \(groups.count) файлах" + (stop ? " (достигнут лимит \(maxMatches))" : "") + "\n"
        for group in groups {
            output += group.rel + "\n" + group.rows.joined(separator: "\n") + "\n"
        }
        if skippedBinary > 0 { output += "… пропущено бинарных/не-UTF-8 файлов: \(skippedBinary).\n" }
        return ToolResult(content: output.trimmingCharacters(in: .newlines), isError: false, summary: "")
    }

    // MARK: - read

    private func readTextFile(_ args: [String: Any]) throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let text = try loadText(url: url, rel: rel)
        let start = int(args, "offset") ?? int(args, "start_line") ?? 1
        let count = int(args, "limit") ?? int(args, "line_count") ?? 600
        return ToolResult(content: slice(rel: rel, text: text, start: start, count: count), isError: false, summary: "")
    }

    private func readImage(_ args: [String: Any]) throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ToolFailure("Файл не найден: \(rel)")
        }
        guard !isDir.boolValue else { throw ToolFailure("\(rel) — это папка, а не изображение.") }
        let attrs = try fm.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 40_000_000 else {
            throw ToolFailure("Изображение слишком большое (\(Formatting.bytes(Int64(size)))).")
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ToolFailure("\(rel) — не удалось открыть как PNG, JPEG, WebP или GIF.")
        }
        let uti = (CGImageSourceGetType(source) as String?) ?? ""
        let formatPart = uti.split(separator: ".").last.map { String($0).uppercased() } ?? ""
        let format = formatPart.isEmpty ? url.pathExtension.uppercased() : formatPart
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?
        let width = (props?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        let dimensions = width > 0 && height > 0 ? "\(width)×\(height)" : "неизвестно"
        let content = """
        Изображение: \(rel)
        Формат: \(format.isEmpty ? "неизвестно" : format)
        Размер: \(dimensions)
        Байт: \(size)
        Пиксели в текстовую модель не передаются; файл показан в панели предпросмотра, а агенту возвращены путь и метаданные.
        """
        return ToolResult(content: content, isError: false, summary: "")
    }

    // MARK: - write / edit

    private func writeTextFile(_ args: [String: Any]) throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        guard let content = string(args, "content") else {
            throw ToolFailure("Не указан content.")
        }
        guard content.utf8.count <= 1_500_000 else {
            throw ToolFailure("Слишком большой content (> 1.5 МБ). Запишите файл по частям через bash.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if exists && isDir.boolValue {
            throw ToolFailure("\(rel) — это папка, а не файл.")
        }
        try writeText(content, to: url, rel: rel)
        let lines = content.isEmpty ? 0 : content.components(separatedBy: "\n").count
        let action = exists ? "Файл обновлён" : "Файл создан"
        return ToolResult(
            content: "\(action): \(rel)\nСтрок: \(lines), байт: \(content.utf8.count).",
            isError: false,
            summary: ""
        )
    }

    private func editTextFile(_ args: [String: Any]) throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        guard let oldText = string(args, "old_string") ?? string(args, "old_text"), !oldText.isEmpty else {
            throw ToolFailure("Не указан old_string.")
        }
        guard let newText = string(args, "new_string") ?? string(args, "new_text") else {
            throw ToolFailure("Не указан new_string.")
        }
        let replaceAll = bool(args, "replace_all") ?? false
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw ToolFailure("Файл не найден: \(rel)")
        }
        let original = try loadText(url: url, rel: rel, maxBytes: 5_000_000)
        let count = original.components(separatedBy: oldText).count - 1
        guard count > 0 else {
            throw ToolFailure("old_string не найден в \(rel). Прочитайте файл заново и скопируйте нужный фрагмент точно, включая пробелы.")
        }
        guard count == 1 || replaceAll else {
            throw ToolFailure("old_string встречается \(count) раз в \(rel). Добавьте соседние строки для уникальности или установите replace_all=true.")
        }
        let updated: String
        if replaceAll {
            updated = original.replacingOccurrences(of: oldText, with: newText, options: .literal)
        } else if let range = original.range(of: oldText, options: .literal) {
            updated = original.replacingCharacters(in: range, with: newText)
        } else {
            throw ToolFailure("Не удалось найти old_string в \(rel).")
        }
        try writeText(updated, to: url, rel: rel)
        let replaced = replaceAll ? count : 1
        return ToolResult(
            content: "Файл изменён: \(rel)\nЗаменено вхождений: \(replaced).",
            isError: false,
            summary: ""
        )
    }

    // MARK: - apply_patch

    private struct PatchHunk {
        var anchor: String = ""
        var oldLines: [String] = []
        var newLines: [String] = []
    }

    private static func findLineChunk(_ chunk: String, in text: String, from start: String.Index) -> Range<String.Index>? {
        guard !chunk.isEmpty, start < text.endIndex else { return nil }
        var search = start
        while search < text.endIndex, let range = text.range(of: chunk, options: .literal, range: search..<text.endIndex) {
            let beforeOK = range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)] == "\n"
            let afterOK = range.upperBound == text.endIndex || text[range.upperBound] == "\n"
            if beforeOK && afterOK { return range }
            if range.upperBound >= text.endIndex { break }
            search = text.index(after: range.lowerBound)
        }
        return nil
    }

    private static func patchAnchor(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "" }
        if let regex = try? NSRegularExpression(pattern: "^[-+]?\\d+(?:,\\d+)?\\s+\\+\\d+(?:,\\d+)?$") {
            let ns = trimmed as NSString
            if regex.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: ns.length)) != nil {
                return ""
            }
        }
        return trimmed
    }

    private func applyPatch(_ args: [String: Any]) throws -> ToolResult {
        guard let input = string(args, "input"), !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolFailure("Не указан input патча.")
        }
        let root = try projectRoot()
        var lines = input.components(separatedBy: "\n")
        if let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            lines = Array(lines[first...])
        }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "*** Begin Patch" else {
            throw ToolFailure("Патч должен начинаться строкой *** Begin Patch.")
        }
        lines.removeFirst()
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        guard let endIndex = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "*** End Patch" }),
              endIndex == lines.count - 1 else {
            throw ToolFailure("Патч должен заканчиваться строкой *** End Patch.")
        }
        lines.removeLast()

        var changes: [String] = []
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }
            if trimmed.hasPrefix("*** Add File:") {
                let rawPath = String(trimmed.dropFirst("*** Add File:".count)).trimmingCharacters(in: .whitespaces)
                guard !rawPath.isEmpty else { throw ToolFailure("*** Add File без пути.") }
                index += 1
                var contentLines: [String] = []
                while index < lines.count {
                    let line = lines[index]
                    let marker = line.trimmingCharacters(in: .whitespaces)
                    if marker.hasPrefix("*** Add File:") || marker.hasPrefix("*** Update File:") || marker.hasPrefix("*** Delete File:") {
                        break
                    }
                    if line.hasPrefix("+") {
                        contentLines.append(String(line.dropFirst()))
                    } else if line.isEmpty {
                        contentLines.append("")
                    } else {
                        throw ToolFailure("В *** Add File: \(rawPath) строки должны начинаться с +: \(line)")
                    }
                    index += 1
                }
                let url = try resolve(rawPath, root: root)
                let rel = relativePath(url, root: root)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                    if isDir.boolValue { throw ToolFailure("\(rel) — папка, её нельзя добавить как файл.") }
                    throw ToolFailure("Файл уже существует: \(rel). Используйте *** Update File или *** Delete File.")
                }
                let text = contentLines.isEmpty ? "" : contentLines.joined(separator: "\n") + "\n"
                try writeText(text, to: url, rel: rel)
                changes.append("A \(rel)")
                continue
            }
            if trimmed.hasPrefix("*** Delete File:") {
                let rawPath = String(trimmed.dropFirst("*** Delete File:".count)).trimmingCharacters(in: .whitespaces)
                guard !rawPath.isEmpty else { throw ToolFailure("*** Delete File без пути.") }
                index += 1
                let url = try resolve(rawPath, root: root)
                let rel = relativePath(url, root: root)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
                    throw ToolFailure("Файл не найден: \(rel)")
                }
                guard !isDir.boolValue else { throw ToolFailure("\(rel) — папка; патч удаляет только файлы.") }
                try FileManager.default.removeItem(at: url)
                changes.append("D \(rel)")
                continue
            }
            if trimmed.hasPrefix("*** Update File:") {
                let rawPath = String(trimmed.dropFirst("*** Update File:".count)).trimmingCharacters(in: .whitespaces)
                guard !rawPath.isEmpty else { throw ToolFailure("*** Update File без пути.") }
                index += 1
                var moveRaw: String?
                if index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    if next.hasPrefix("*** Move to:") {
                        moveRaw = String(next.dropFirst("*** Move to:".count)).trimmingCharacters(in: .whitespaces)
                        index += 1
                    }
                }
                var hunks: [PatchHunk] = []
                var current: PatchHunk?
                while index < lines.count {
                    let line = lines[index]
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("*** Add File:") || t.hasPrefix("*** Update File:") || t.hasPrefix("*** Delete File:") {
                        break
                    }
                    if t == "*** End of File" {
                        index += 1
                        continue
                    }
                    if t.hasPrefix("@@") {
                        if let current { hunks.append(current) }
                        let anchorRaw = String(t.dropFirst(2))
                        var hunk = PatchHunk()
                        hunk.anchor = Self.patchAnchor(anchorRaw)
                        current = hunk
                        index += 1
                        continue
                    }
                    if var hunk = current {
                        if line.hasPrefix("+") {
                            hunk.newLines.append(String(line.dropFirst()))
                        } else if line.hasPrefix("-") {
                            hunk.oldLines.append(String(line.dropFirst()))
                        } else if line.hasPrefix(" ") {
                            let context = String(line.dropFirst())
                            hunk.oldLines.append(context)
                            hunk.newLines.append(context)
                        } else if line.isEmpty {
                            hunk.oldLines.append("")
                            hunk.newLines.append("")
                        } else {
                            throw ToolFailure("Неожиданная строка в hunk файла \(rawPath): \(line). Строки контекста должны начинаться с пробела.")
                        }
                        current = hunk
                    } else if !t.isEmpty {
                        throw ToolFailure("В *** Update File: \(rawPath) нет строки @@ перед изменениями: \(line)")
                    }
                    index += 1
                }
                if let current { hunks.append(current) }
                guard !hunks.isEmpty else {
                    throw ToolFailure("В *** Update File: \(rawPath) нет hunks (@@).")
                }
                let url = try resolve(rawPath, root: root)
                let rel = relativePath(url, root: root)
                var text = try loadText(url: url, rel: rel, maxBytes: 5_000_000)
                var cursorOffset = 0
                for (number, hunk) in hunks.enumerated() {
                    let oldChunk = hunk.oldLines.joined(separator: "\n")
                    let newChunk = hunk.newLines.joined(separator: "\n")
                    if oldChunk.isEmpty {
                        let insertText = newChunk.isEmpty ? "" : newChunk + "\n"
                        var anchorRange: Range<String.Index>?
                        if !hunk.anchor.isEmpty {
                            let from = text.index(text.startIndex, offsetBy: min(cursorOffset, text.count))
                            anchorRange = Self.findLineChunk(hunk.anchor, in: text, from: from)
                        }
                        if let anchorRange {
                            var insertOffset = text.distance(from: text.startIndex, to: anchorRange.upperBound)
                            if insertOffset < text.count {
                                let idx = text.index(text.startIndex, offsetBy: insertOffset)
                                if text[idx] == "\n" { insertOffset += 1 }
                            }
                            let needsNewline = insertOffset >= text.count && !text.isEmpty && !text.hasSuffix("\n")
                            let payload = (needsNewline ? "\n" : "") + insertText
                            let insertIndex = text.index(text.startIndex, offsetBy: min(insertOffset, text.count))
                            text.insert(contentsOf: payload, at: insertIndex)
                            cursorOffset = insertOffset + payload.count
                        } else {
                            if text.isEmpty {
                                text = insertText
                            } else if text.hasSuffix("\n") {
                                text += insertText
                            } else {
                                text += "\n" + insertText
                            }
                            cursorOffset = text.count
                        }
                        continue
                    }
                    var matchRange: Range<String.Index>?
                    if !hunk.anchor.isEmpty {
                        let from = text.index(text.startIndex, offsetBy: min(cursorOffset, text.count))
                        if let anchorRange = Self.findLineChunk(hunk.anchor, in: text, from: from) {
                            var after = anchorRange.upperBound
                            if after < text.endIndex, text[after] == "\n" { after = text.index(after: after) }
                            matchRange = Self.findLineChunk(oldChunk, in: text, from: after)
                            if matchRange == nil {
                                matchRange = Self.findLineChunk(oldChunk, in: text, from: anchorRange.lowerBound)
                            }
                        }
                    } else {
                        let from = text.index(text.startIndex, offsetBy: min(cursorOffset, text.count))
                        matchRange = Self.findLineChunk(oldChunk, in: text, from: from)
                    }
                    if matchRange == nil {
                        matchRange = Self.findLineChunk(oldChunk, in: text, from: text.startIndex)
                    }
                    guard let range = matchRange else {
                        let preview = Formatting.truncated(Formatting.cleanOneLine(hunk.oldLines.first ?? oldChunk), limit: 60)
                        throw ToolFailure("Hunk \(number + 1) не найден в \(rel): «\(preview)». Прочитайте файл и уточните контекст патча.")
                    }
                    let startOffset = text.distance(from: text.startIndex, to: range.lowerBound)
                    let start = text.index(text.startIndex, offsetBy: startOffset)
                    let end = text.index(start, offsetBy: oldChunk.count)
                    text.replaceSubrange(start..<end, with: newChunk)
                    cursorOffset = startOffset + newChunk.count
                }
                try writeText(text, to: url, rel: rel)
                if let moveRaw, !moveRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let destination = try resolve(moveRaw, root: root)
                    let destRel = relativePath(destination, root: root)
                    var destIsDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: destination.path, isDirectory: &destIsDir) {
                        if destIsDir.boolValue { throw ToolFailure("\(destRel) — папка; перенести файл на неё нельзя.") }
                        throw ToolFailure("Файл уже существует: \(destRel).")
                    }
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    do {
                        try FileManager.default.moveItem(at: url, to: destination)
                    } catch {
                        throw ToolFailure("Не удалось перенести \(rel) в \(destRel): \(error.localizedDescription)")
                    }
                    changes.append("R \(rel) → \(destRel)")
                } else {
                    changes.append("M \(rel)")
                }
                continue
            }
            throw ToolFailure("Неожиданная строка патча: \(trimmed)")
        }
        guard !changes.isEmpty else { throw ToolFailure("В патче нет ни одного файла.") }
        return ToolResult(content: "Патч применён:\n" + changes.joined(separator: "\n"), isError: false, summary: "")
    }

    // MARK: - str_replace_editor

    private func strReplaceEditor(_ args: [String: Any]) throws -> ToolResult {
        guard let command = string(args, "command")?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else {
            throw ToolFailure("Не указан command.")
        }
        guard let rawPath = string(args, "path"), !rawPath.isEmpty else {
            throw ToolFailure("Не указан path.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let fm = FileManager.default
        var isDir: ObjCBool = false

        switch command {
        case "view":
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                throw ToolFailure("Путь не найден: \(rel)")
            }
            if isDir.boolValue {
                return ToolResult(content: directoryListing(url: url, root: root), isError: false, summary: "")
            }
            let text = try loadText(url: url, rel: rel)
            var start = 1
            var end: Int?
            if let rawRange = args["view_range"] as? [Any], !rawRange.isEmpty {
                if let first = (rawRange[0] as? NSNumber)?.intValue { start = max(1, first) }
                if rawRange.count >= 2, let second = (rawRange[1] as? NSNumber)?.intValue { end = second }
            }
            let count: Int
            if let end {
                count = end == -1 ? 2000 : max(1, end - start + 1)
            } else {
                count = 2000
            }
            return ToolResult(content: slice(rel: rel, text: text, start: start, count: count), isError: false, summary: "")
        case "create":
            guard let fileText = string(args, "file_text") else {
                throw ToolFailure("Для create нужен file_text.")
            }
            if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue { throw ToolFailure("\(rel) — это папка.") }
                throw ToolFailure("Файл уже существует: \(rel). Используйте str_replace или write.")
            }
            guard fileText.utf8.count <= 1_500_000 else {
                throw ToolFailure("Слишком большой file_text (> 1.5 МБ).")
            }
            try writeText(fileText, to: url, rel: rel)
            let lineCount = fileText.isEmpty ? 0 : fileText.components(separatedBy: "\n").count
            return ToolResult(
                content: "Файл создан: \(rel)\nСтрок: \(lineCount), байт: \(fileText.utf8.count).",
                isError: false,
                summary: ""
            )
        case "str_replace":
            guard let oldStr = string(args, "old_str"), !oldStr.isEmpty else {
                throw ToolFailure("Для str_replace нужен old_str.")
            }
            let newStr = string(args, "new_str") ?? ""
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                throw ToolFailure("Файл не найден: \(rel)")
            }
            let original = try loadText(url: url, rel: rel, maxBytes: 5_000_000)
            let count = original.components(separatedBy: oldStr).count - 1
            guard count > 0 else {
                throw ToolFailure("old_str не найден в \(rel).")
            }
            guard count == 1 else {
                throw ToolFailure("old_str встречается \(count) раз в \(rel). Добавьте соседние строки для уникальности.")
            }
            guard let range = original.range(of: oldStr, options: .literal) else {
                throw ToolFailure("old_str не найден в \(rel).")
            }
            let updated = original.replacingCharacters(in: range, with: newStr)
            try writeText(updated, to: url, rel: rel)
            return ToolResult(content: "Файл изменён: \(rel)\nЗаменено вхождений: 1.", isError: false, summary: "")
        case "insert":
            guard let insertLine = int(args, "insert_line") else {
                throw ToolFailure("Для insert нужен insert_line.")
            }
            guard let newStr = string(args, "new_str") else {
                throw ToolFailure("Для insert нужен new_str.")
            }
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                throw ToolFailure("Файл не найден: \(rel)")
            }
            let original = try loadText(url: url, rel: rel, maxBytes: 5_000_000)
            let hadTrailing = original.hasSuffix("\n")
            let body = hadTrailing ? String(original.dropLast()) : original
            var lines = body.isEmpty ? [] : body.components(separatedBy: "\n")
            guard insertLine >= 0, insertLine <= lines.count else {
                throw ToolFailure("insert_line \(insertLine) вне диапазона 0…\(lines.count) для \(rel).")
            }
            let inserted = newStr.components(separatedBy: "\n")
            lines.insert(contentsOf: inserted, at: insertLine)
            var updated = lines.joined(separator: "\n")
            if hadTrailing { updated += "\n" }
            try writeText(updated, to: url, rel: rel)
            return ToolResult(content: "Файл изменён: \(rel)\nВставлено строк: \(inserted.count) после строки \(insertLine).", isError: false, summary: "")
        default:
            throw ToolFailure("Неизвестная команда str_replace_editor: «\(command)». Допустимо: view, create, str_replace, insert.")
        }
    }

    // MARK: - bash / jobs

    private func runBash(_ args: [String: Any]) async throws -> ToolResult {
        guard let command = string(args, "command"), !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolFailure("Не указана command.")
        }
        let root = try projectRoot()
        let workdir = try resolve(string(args, "workdir") ?? ".", root: root)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: workdir.path, isDirectory: &isDir), isDir.boolValue else {
            throw ToolFailure("Рабочая папка не найдена: \(relativePath(workdir, root: root))")
        }
        if bool(args, "run_in_background") ?? false {
            let description = string(args, "description")
            let text = jobs.start(command: command, cwd: workdir, description: description)
            return ToolResult(content: text, isError: text.hasPrefix("Ошибка"), summary: "")
        }
        let timeoutMs = min(600_000, max(100, int(args, "timeoutMs") ?? int(args, "timeout_seconds").map { $0 * 1000 } ?? 60_000))
        let result = await ShellRunner.shell(command: command, cwd: workdir.path, timeout: TimeInterval(timeoutMs) / 1000)
        let output = ShellRunner.truncateOutput(result.output, limit: 30_000)
        let content: String
        if !result.launched {
            content = output
        } else if result.timedOut {
            content = "Команда остановлена по таймауту \(timeoutMs) мс.\n" + (output.isEmpty ? "(нет вывода)" : output)
        } else {
            content = "Код выхода: \(result.exitCode)\n" + (output.isEmpty ? "(нет вывода)" : output)
        }
        return ToolResult(
            content: content,
            isError: !result.launched || result.timedOut || result.exitCode != 0,
            summary: ""
        )
    }

    private static func findExecutable(_ name: String) -> String? {
        let fm = FileManager.default
        let currentPath = getenv("PATH").map { String(cString: $0) } ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        var directories = currentPath
            .split(separator: ":")
            .map(String.init)
        directories += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        for directory in directories where !directory.isEmpty {
            let candidate = (directory as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    private func runPwsh(_ args: [String: Any]) async throws -> ToolResult {
        guard let command = string(args, "command"), !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolFailure("Не указана command.")
        }
        let root = try projectRoot()
        let workdir = try resolve(string(args, "workdir") ?? ".", root: root)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: workdir.path, isDirectory: &isDir), isDir.boolValue else {
            throw ToolFailure("Рабочая папка не найдена: \(relativePath(workdir, root: root))")
        }
        guard let executable = Self.findExecutable("pwsh") else {
            throw ToolFailure("pwsh не установлен: команда pwsh не найдена в PATH. Установите PowerShell (например, brew install --cask powershell) или используйте bash.")
        }
        let timeoutMs = min(600_000, max(100, int(args, "timeoutMs") ?? int(args, "timeout_seconds").map { $0 * 1000 } ?? 60_000))
        let result = await ShellRunner.capture(
            executable: executable,
            arguments: ["-NoLogo", "-NoProfile", "-Command", command],
            cwd: workdir.path,
            timeout: TimeInterval(timeoutMs) / 1000
        )
        let output = ShellRunner.truncateOutput(result.output, limit: 30_000)
        let content: String
        if !result.launched {
            content = output
        } else if result.timedOut {
            content = "Команда остановлена по таймауту \(timeoutMs) мс.\n" + (output.isEmpty ? "(нет вывода)" : output)
        } else {
            content = "Код выхода: \(result.exitCode)\n" + (output.isEmpty ? "(нет вывода)" : output)
        }
        return ToolResult(
            content: content,
            isError: !result.launched || result.timedOut || result.exitCode != 0,
            summary: ""
        )
    }

    private func officeRead(_ args: [String: Any]) async throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ToolFailure("Файл не найден: \(rel)")
        }
        guard !isDir.boolValue else { throw ToolFailure("\(rel) — это папка, а не документ.") }
        let ext = url.pathExtension.lowercased()
        do {
            if ["docx", "xlsx", "pptx"].contains(ext) {
                let content = try await Task.detached(priority: .userInitiated) {
                    try OfficeDocuments.extractText(at: url)
                }.value
                return ToolResult(content: content, isError: false, summary: "")
            }
            // PDFKit and Vision are kept on the main actor: moving PDFDocument
            // off main previously crashed AppKit registration in headless runs.
            return try await MainActor.run {
                ToolResult(content: try OfficeDocuments.extractText(at: url), isError: false, summary: "")
            }
        } catch let error as OfficeDocumentError {
            throw ToolFailure(error.message)
        }
    }

    private func documentTool(name: String, args: [String: Any]) async throws -> ToolResult {
        guard let rawInput = (args["input"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawInput.isEmpty else {
            throw ToolFailure("Не указан input (путь к документу).")
        }
        let root = try projectRoot()
        let url = try resolve(rawInput, root: root)
        do {
            switch name {
            case "document_convert":
                guard let format = args["format"] as? String, !format.isEmpty else {
                    throw ToolFailure("Не указан format (pdf, docx, odt, txt, xlsx, ods, csv, pptx, odp).")
                }
                return ToolResult(content: try await DocumentTools.convert(input: url, format: format, sheet: args["sheet"] as? String), isError: false, summary: "")
            case "document_recalculate":
                guard let format = args["format"] as? String, !format.isEmpty else {
                    throw ToolFailure("Не указан format (xlsx или ods).")
                }
                return ToolResult(content: try await DocumentTools.recalculate(input: url, format: format), isError: false, summary: "")
            default:
                let pages = (args["pages"] as? [Any] ?? []).compactMap { value -> Int? in
                    if let number = value as? NSNumber { return number.intValue }
                    if let text = value as? String { return Int(text) }
                    return nil
                }
                let dpi = int(args, "dpi") ?? 144
                return ToolResult(content: try await DocumentTools.render(input: url, pages: pages, dpi: dpi), isError: false, summary: "")
            }
        } catch let error as DocumentTools.DocumentError {
            throw ToolFailure(error.message)
        }
    }

    private func runStagehandTool(name: String, args: [String: Any]) async throws -> ToolResult {
        guard let browser else {
            throw ToolFailure("Stagehand-инструменты работают только внутри приложения Melon Harness.")
        }
        switch name {
        case "stagehand_navigate":
            guard let url = (args["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else {
                throw ToolFailure("Не указан url.")
            }
            var call: [String: Any] = ["url": url, "timeout_ms": 20_000]
            if let pageId = args["pageId"] as? String, !pageId.isEmpty { call["pageId"] = pageId }
            let result = await browser("browser_open", call)
            return ToolResult(content: result.isError ? result.content : "Открыта вкладка tab-1 (\(url)).\n" + result.content, isError: result.isError, summary: result.summary)
        case "stagehand_observe":
            let result = await browser("browser_snapshot", [:])
            let instruction = (args["instruction"] as? String) ?? ""
            return ToolResult(content: (instruction.isEmpty ? "" : "Наблюдение по запросу «\(instruction)»:\n") + result.content, isError: result.isError, summary: result.summary)
        case "stagehand_extract":
            let result = await browser("browser_snapshot", [:])
            let instruction = (args["instruction"] as? String) ?? ""
            return ToolResult(content: "Извлечение данных" + (instruction.isEmpty ? "" : " («\(instruction)»)") + ":\n" + result.content, isError: result.isError, summary: result.summary)
        case "stagehand_screenshot":
            let result = await browser("browser_screenshot", [:])
            return result
        case "stagehand_tabs":
            let action = (args["action"] as? String ?? "list").lowercased()
            if action == "new", let url = args["url"] as? String, !url.isEmpty {
                let result = await browser("browser_open", ["url": url, "timeout_ms": 20_000])
                return ToolResult(content: "Создана вкладка tab-1 (\(url)).\n" + result.content, isError: result.isError, summary: result.summary)
            }
            if action == "close" || action == "select" {
                return ToolResult(content: "Вкладка \(args["pageId"] as? String ?? "tab-1") активна (встроенный браузер использует одну страницу).", isError: false, summary: "")
            }
            return ToolResult(content: "Вкладки Stagehand:\n- tab-1 · активная", isError: false, summary: "")
        case "stagehand_act":
            let instruction = (args["instruction"] as? String) ?? ""
            let snapshot = await browser("browser_snapshot", [:])
            if snapshot.isError { return snapshot }
            if instruction.lowercased().contains("type") || instruction.contains("введ") || instruction.contains("напиш") {
                var value = ""
                if let range = instruction.range(of: "\"([^\"]+)\"", options: .regularExpression) {
                    value = String(instruction[range]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                }
                if !value.isEmpty {
                    let result = await browser("browser_type", ["selector": "input, textarea", "text": value])
                    return result.isError ? result : ToolResult(content: "Введено «\(value)».\n" + result.content, isError: false, summary: result.summary)
                }
            }
            let words = instruction.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 }
            for line in snapshot.content.split(separator: "\n") {
                let text = String(line)
                guard text.hasPrefix("- "), text.contains("→") else { continue }
                let lower = text.lowercased()
                let wantsClick = instruction.lowercased().contains("click") || instruction.contains("нажми") || instruction.contains("открой") || instruction.contains("выбер")
                let matches = words.contains(where: { lower.contains($0) })
                guard matches || wantsClick else { continue }
                let ref = text.dropFirst(2).split(separator: " ").first.map(String.init) ?? ""
                guard !ref.isEmpty else { continue }
                let result = await browser("browser_click", ["ref": ref])
                if !result.isError {
                    return ToolResult(content: "Выполнено действие: \(instruction).\n" + result.content, isError: false, summary: result.summary)
                }
            }
            return ToolResult(content: "Не удалось сопоставить инструкцию «\(instruction)» с элементом снимка; используйте browser_click/browser_type для точного выбора.\n" + snapshot.content, isError: false, summary: "")
        default:
            throw ToolFailure("Неизвестный stagehand-инструмент: \(name)")
        }
    }

    private func lspTool(_ args: [String: Any]) async throws -> ToolResult {
        let operation = (args["operation"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch operation.lowercased() {
        case "hover": return try await lspHover(args)
        case "gotodefinition", "findreferences", "gotoimplementation": return try await lspDefinition(args)
        case "documentsymbols", "symbols": return try await lspSymbols(args)
        case "completion": return try await lspCompletion(args)
        default:
            if operation.isEmpty { return try await lspDiagnostics(args) }
            throw ToolFailure("Неизвестная операция lsp: «\(operation)». Допустимо: goToDefinition, findReferences, goToImplementation, hover.")
        }
    }

    private func runCodeTool(_ args: [String: Any]) async throws -> ToolResult {
        guard let code = string(args, "code"), !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolFailure("Не указан code (JavaScript).")
        }
        guard code.count <= 200_000 else {
            throw ToolFailure("Слишком длинный code: \(code.count) символов (максимум 200000).")
        }
        let requested = int(args, "timeout_ms") ?? int(args, "timeoutMs") ?? 15_000
        let timeoutMs = min(60_000, max(100, requested))
        return try await RunCodeRunner.run(code: code, executor: self, allowedNames: allowedNames, timeoutMs: timeoutMs)
    }

    private func lspDiagnostics(_ args: [String: Any]) async throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let text = try loadText(url: url, rel: rel)
        let server = try LSPService.server(for: url.pathExtension, id: string(args, "server"), directory: dataDirectory)
        let timeoutMs = min(30_000, max(500, int(args, "timeout_ms") ?? 10_000))
        do {
            let content = try await Task.detached(priority: .userInitiated) {
                try LSPService.diagnostics(fileURL: url, relative: rel, text: text, server: server, root: root, timeoutMs: timeoutMs)
            }.value
            return ToolResult(content: content, isError: false, summary: "")
        } catch let error as LSPError {
            throw ToolFailure(error.message)
        }
    }

    private func lspHover(_ args: [String: Any]) async throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        guard let line = int(args, "line"), line >= 1 else { throw ToolFailure("Укажите line ≥ 1 (нумерация с 1).") }
        guard let character = int(args, "character"), character >= 1 else { throw ToolFailure("Укажите character ≥ 1 (нумерация с 1).") }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let text = try loadText(url: url, rel: rel)
        let server = try LSPService.server(for: url.pathExtension, id: string(args, "server"), directory: dataDirectory)
        let timeoutMs = min(30_000, max(500, int(args, "timeout_ms") ?? 10_000))
        do {
            let content = try await Task.detached(priority: .userInitiated) {
                try LSPService.hover(fileURL: url, relative: rel, text: text, line: line, character: character, server: server, root: root, timeoutMs: timeoutMs)
            }.value
            return ToolResult(content: content, isError: false, summary: "")
        } catch let error as LSPError {
            throw ToolFailure(error.message)
        }
    }

    private func lspDefinition(_ args: [String: Any]) async throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        guard let line = int(args, "line"), line >= 1 else { throw ToolFailure("Укажите line ≥ 1 (нумерация с 1).") }
        guard let character = int(args, "character"), character >= 1 else { throw ToolFailure("Укажите character ≥ 1 (нумерация с 1).") }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let text = try loadText(url: url, rel: rel)
        let server = try LSPService.server(for: url.pathExtension, id: string(args, "server"), directory: dataDirectory)
        let timeoutMs = min(30_000, max(500, int(args, "timeout_ms") ?? 10_000))
        do {
            let content = try await Task.detached(priority: .userInitiated) {
                try LSPService.definition(fileURL: url, relative: rel, text: text, line: line, character: character, server: server, root: root, timeoutMs: timeoutMs)
            }.value
            return ToolResult(content: content, isError: false, summary: "")
        } catch let error as LSPError {
            throw ToolFailure(error.message)
        }
    }

    private func lspSymbols(_ args: [String: Any]) async throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let text = try loadText(url: url, rel: rel)
        let server = try LSPService.server(for: url.pathExtension, id: string(args, "server"), directory: dataDirectory)
        let timeoutMs = min(30_000, max(500, int(args, "timeout_ms") ?? 10_000))
        do {
            let content = try await Task.detached(priority: .userInitiated) {
                try LSPService.symbols(fileURL: url, relative: rel, text: text, server: server, root: root, timeoutMs: timeoutMs)
            }.value
            return ToolResult(content: content, isError: false, summary: "")
        } catch let error as LSPError {
            throw ToolFailure(error.message)
        }
    }

    private func lspCompletion(_ args: [String: Any]) async throws -> ToolResult {
        guard let rawPath = pathArgument(args), !rawPath.isEmpty else {
            throw ToolFailure("Не указан file_path.")
        }
        guard let line = int(args, "line"), line >= 1 else { throw ToolFailure("Укажите line ≥ 1 (нумерация с 1).") }
        guard let character = int(args, "character"), character >= 1 else { throw ToolFailure("Укажите character ≥ 1 (нумерация с 1).") }
        let root = try projectRoot()
        let url = try resolve(rawPath, root: root)
        let rel = relativePath(url, root: root)
        let text = try loadText(url: url, rel: rel)
        let server = try LSPService.server(for: url.pathExtension, id: string(args, "server"), directory: dataDirectory)
        let timeoutMs = min(30_000, max(500, int(args, "timeout_ms") ?? 10_000))
        do {
            let content = try await Task.detached(priority: .userInitiated) {
                try LSPService.completion(fileURL: url, relative: rel, text: text, line: line, character: character, server: server, root: root, timeoutMs: timeoutMs)
            }.value
            return ToolResult(content: content, isError: false, summary: "")
        } catch let error as LSPError {
            throw ToolFailure(error.message)
        }
    }

    private func jobOutput(_ args: [String: Any]) async -> ToolResult {
        guard let jobID = string(args, "job_id")?.trimmingCharacters(in: .whitespacesAndNewlines), !jobID.isEmpty else {
            return ToolResult(content: "Ошибка: не указан job_id.", isError: true, summary: "")
        }
        let wait = bool(args, "wait") ?? false
        let timeoutMs = min(600_000, max(100, int(args, "timeout_ms") ?? 30_000))
        let content = await jobs.output(jobID: jobID, wait: wait, timeoutMs: timeoutMs)
        return ToolResult(content: content, isError: content.hasPrefix("Ошибка"), summary: "")
    }

    private func jobKill(_ args: [String: Any]) -> ToolResult {
        guard let jobID = string(args, "job_id")?.trimmingCharacters(in: .whitespacesAndNewlines), !jobID.isEmpty else {
            return ToolResult(content: "Ошибка: не указан job_id.", isError: true, summary: "")
        }
        let content = jobs.kill(jobID: jobID, reason: string(args, "reason"))
        return ToolResult(content: content, isError: content.hasPrefix("Ошибка"), summary: "")
    }

    // MARK: - web_fetch

    private func fetchURL(_ args: [String: Any]) async throws -> ToolResult {
        guard let raw = string(args, "url")?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            throw ToolFailure("Не указан url.")
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else {
            throw ToolFailure("Некорректный http(s) URL: \(raw)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("MelonHarness/2.0 (macOS; +https://melon.su)", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/json,text/plain;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ToolFailure("Сервер не вернул HTTP-ответ.")
        }
        guard (200..<400).contains(http.statusCode) else {
            let preview = String(data: data.prefix(1500), encoding: .utf8) ?? ""
            let message = "HTTP \(http.statusCode) для \(url.absoluteString)" + (preview.isEmpty ? "" : "\n" + Formatting.truncated(preview, limit: 600))
            throw ToolFailure(message)
        }
        let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let rawText: String
        if mime.contains("text/html") || mime.contains("application/xhtml") {
            let html = String(data: data.prefix(800_000), encoding: .utf8) ?? String(decoding: data.prefix(800_000), as: UTF8.self)
            rawText = ToolExecutor.htmlToPlainText(html)
        } else if let text = String(data: data.prefix(800_000), encoding: .utf8) {
            rawText = text
        } else {
            throw ToolFailure("Ответ не является текстом (Content-Type: \(mime.isEmpty ? "неизвестно" : mime)).")
        }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = Formatting.truncated(trimmed, limit: 28_000)
        let content = "URL: \(url.absoluteString)\nContent-Type: \(mime.isEmpty ? "неизвестно" : mime)\n\n" + (output.isEmpty ? "(пустой ответ)" : output)
        return ToolResult(content: content, isError: false, summary: "")
    }

    // MARK: - web_search

    static func duckDuckGoSearchURL(query: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "html.duckduckgo.com"
        components.path = "/html/"
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url
    }

    static func duckDuckGoLiteSearchURL(query: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "lite.duckduckgo.com"
        components.path = "/lite/"
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url
    }

    static func parseDuckDuckGoResults(html: String, limit: Int = 8) -> [(title: String, url: String, snippet: String)] {
        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        guard let anchorRegex = try? NSRegularExpression(pattern: "(?is)<a\\b([^>]*)>(.*?)</a>"),
              let snippetRegex = try? NSRegularExpression(pattern: "(?is)<(?:a|div|td)\\b[^>]*class=[\"'][^\"']*(?:result__snippet|result-snippet)[^\"']*[\"'][^>]*>(.*?)</(?:a|div|td)>"),
              let classRegex = try? NSRegularExpression(pattern: "(?is)class=[\"']([^\"']*)[\"']"),
              let hrefRegex = try? NSRegularExpression(pattern: "(?is)href=[\"']([^\"']*)[\"']") else { return [] }
        var results: [(title: String, url: String, snippet: String)] = []
        var seen = Set<String>()
        for anchor in anchorRegex.matches(in: html, range: fullRange) {
            if results.count >= limit { break }
            let attrs = ns.substring(with: anchor.range(at: 1))
            let attrsNS = attrs as NSString
            let attrsRange = NSRange(location: 0, length: attrsNS.length)
            guard let classMatch = classRegex.firstMatch(in: attrs, range: attrsRange) else { continue }
            let classValue = attrsNS.substring(with: classMatch.range(at: 1))
            guard classValue.contains("result__a") else { continue }
            guard let hrefMatch = hrefRegex.firstMatch(in: attrs, range: attrsRange) else { continue }
            let rawHref = decodeHTMLEntities(attrsNS.substring(with: hrefMatch.range(at: 1)))
            guard let url = normalizedSearchURL(rawHref), !seen.contains(url) else { continue }
            let title = plainText(ns.substring(with: anchor.range(at: 2)))
            guard !title.isEmpty else { continue }
            var snippet = ""
            let snippetSearch = NSRange(location: anchor.range.upperBound, length: max(0, ns.length - anchor.range.upperBound))
            if let snippetMatch = snippetRegex.firstMatch(in: html, range: snippetSearch) {
                snippet = plainText(ns.substring(with: snippetMatch.range(at: 1)))
            }
            seen.insert(url)
            results.append((title, url, snippet))
        }
        return results
    }

    static func parseDuckDuckGoLiteResults(html: String, limit: Int = 8) -> [(title: String, url: String, snippet: String)] {
        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        guard let anchorRegex = try? NSRegularExpression(pattern: "(?is)<a\\b([^>]*)>(.*?)</a>"),
              let snippetRegex = try? NSRegularExpression(pattern: "(?is)<(?:td|div|a)\\b[^>]*class=[\"'][^\"']*result-snippet[^\"']*[\"'][^>]*>(.*?)</(?:td|div|a)>"),
              let classRegex = try? NSRegularExpression(pattern: "(?is)class=[\"']([^\"']*)[\"']"),
              let hrefRegex = try? NSRegularExpression(pattern: "(?is)href=[\"']([^\"']*)[\"']") else { return [] }
        var results: [(title: String, url: String, snippet: String)] = []
        var seen = Set<String>()
        for anchor in anchorRegex.matches(in: html, range: fullRange) {
            if results.count >= limit { break }
            let attrs = ns.substring(with: anchor.range(at: 1))
            let attrsNS = attrs as NSString
            let attrsRange = NSRange(location: 0, length: attrsNS.length)
            guard let classMatch = classRegex.firstMatch(in: attrs, range: attrsRange) else { continue }
            let classValue = attrsNS.substring(with: classMatch.range(at: 1))
            guard classValue.contains("result-link") else { continue }
            guard let hrefMatch = hrefRegex.firstMatch(in: attrs, range: attrsRange) else { continue }
            let rawHref = decodeHTMLEntities(attrsNS.substring(with: hrefMatch.range(at: 1)))
            guard let url = normalizedSearchURL(rawHref), !seen.contains(url) else { continue }
            let title = plainText(ns.substring(with: anchor.range(at: 2)))
            guard !title.isEmpty else { continue }
            var snippet = ""
            let snippetSearch = NSRange(location: anchor.range.upperBound, length: max(0, ns.length - anchor.range.upperBound))
            if let snippetMatch = snippetRegex.firstMatch(in: html, range: snippetSearch) {
                snippet = plainText(ns.substring(with: snippetMatch.range(at: 1)))
            }
            seen.insert(url)
            results.append((title, url, snippet))
        }
        return results
    }

    private static func normalizedSearchURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var absolute = trimmed
        if absolute.hasPrefix("//") {
            absolute = "https:" + absolute
        } else if absolute.hasPrefix("/") {
            absolute = "https://duckduckgo.com" + absolute
        }
        guard let components = URLComponents(string: absolute) else { return nil }
        if let host = components.host?.lowercased(), host.contains("duckduckgo.com"), components.path.hasPrefix("/l/") {
            if let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value, !target.isEmpty {
                return target
            }
        }
        if let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https", components.host != nil {
            return components.url?.absoluteString ?? absolute
        }
        return nil
    }

    private static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "(?is)<[^>]+>", with: " ", options: .regularExpression)
        text = decodeHTMLEntities(text)
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func fetchDuckDuckGoHTML(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("ru-RU,ru;q=0.8,en-US;q=0.6", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ToolFailure("DuckDuckGo не вернул HTTP-ответ.")
        }
        guard (200..<400).contains(http.statusCode) else {
            throw ToolFailure("DuckDuckGo вернул HTTP \(http.statusCode).")
        }
        guard let html = String(data: data.prefix(1_500_000), encoding: .utf8) else {
            throw ToolFailure("DuckDuckGo вернул не-UTF-8 ответ.")
        }
        return html
    }

    private func searchDuckDuckGo(query: String) async throws -> [(title: String, url: String, snippet: String)] {
        guard let url = Self.duckDuckGoSearchURL(query: query) else {
            throw ToolFailure("Не удалось собрать URL поиска.")
        }
        let html = try await fetchDuckDuckGoHTML(url)
        let results = Self.parseDuckDuckGoResults(html: html, limit: 8)
        if !results.isEmpty { return results }
        // HTML-выдача бывает пустой из-за капчи или изменившейся разметки —
        // пробуем облегчённую страницу Lite.
        guard let liteURL = Self.duckDuckGoLiteSearchURL(query: query) else { return [] }
        let liteHTML = try await fetchDuckDuckGoHTML(liteURL)
        return Self.parseDuckDuckGoLiteResults(html: liteHTML, limit: 8)
    }

    private func webSearch(_ args: [String: Any]) async throws -> ToolResult {
        let rawQueries: [String]
        if let array = args["queries"] as? [Any] {
            rawQueries = array.compactMap {
                ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        } else if let single = string(args, "query")?.trimmingCharacters(in: .whitespacesAndNewlines), !single.isEmpty {
            rawQueries = [single]
        } else {
            rawQueries = []
        }
        guard !rawQueries.isEmpty else {
            throw ToolFailure("Не указан queries (массив строк).")
        }
        let queries = Array(rawQueries.prefix(10))
        var blocks: [String] = []
        var failed = 0
        for query in queries {
            do {
                let results = try await searchDuckDuckGo(query: query)
                if results.isEmpty {
                    blocks.append("Запрос: «\(query)»\nРезультатов не найдено.")
                } else {
                    var lines = ["Запрос: «\(query)»"]
                    for (offset, result) in results.enumerated() {
                        lines.append("\(offset + 1). \(Formatting.truncated(result.title, limit: 180))")
                        lines.append("   \(result.url)")
                        if !result.snippet.isEmpty {
                            lines.append("   \(Formatting.truncated(result.snippet, limit: 280))")
                        }
                    }
                    blocks.append(lines.joined(separator: "\n"))
                }
            } catch {
                failed += 1
                blocks.append("Запрос: «\(query)»\nОшибка: \(Formatting.errorText(error))")
            }
        }
        let allFailed = failed == queries.count
        var content = blocks.joined(separator: "\n\n")
        if failed > 0, !allFailed {
            content += "\n\n(Не удалось выполнить запросов: \(failed) из \(queries.count).)"
        }
        return ToolResult(content: content, isError: allFailed, summary: "")
    }

    // MARK: - show_in_browser

    private func showInBrowser(_ args: [String: Any]) async throws -> ToolResult {
        guard let raw = string(args, "url")?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            throw ToolFailure("Не указан url.")
        }
        var normalized = raw
        if !normalized.contains("://") { normalized = "http://" + normalized }
        guard let url = URL(string: normalized), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else {
            throw ToolFailure("Некорректный URL: \(raw)")
        }
        let action = openBrowser
        await MainActor.run { action(url) }
        return ToolResult(
            content: "URL открыт в панели «Браузер»: \(url.absoluteString)",
            isError: false,
            summary: ""
        )
    }

    // MARK: - skill

    private func loadSkill(_ args: [String: Any]) throws -> ToolResult {
        guard let name = string(args, "name")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw ToolFailure("Не указан name навыка.")
        }
        let projectURL = try? projectRoot()
        let skills = SkillRegistry.scan(projectRoot: projectURL)
        guard let skill = skills.first(where: { $0.name == name })
            ?? skills.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            let available = skills.prefix(12).map(\.name).joined(separator: ", ")
            throw ToolFailure("Навык «\(name)» не найден." + (available.isEmpty ? " Каталог навыков пуст: добавьте SKILL.md в skills/, .agents/skills, .claude/skills или .codex/skills." : " Доступные навыки: \(available)."))
        }
        if let file = string(args, "file")?.trimmingCharacters(in: .whitespacesAndNewlines), !file.isEmpty {
            return try SkillRegistry.loadResource(skill, file: file)
        }
        let body = Formatting.truncated(SkillRegistry.fullContent(of: skill), limit: 60_000)
        return ToolResult(
            content: "Навык «\(skill.name)»\nПапка: \(skill.directory.path)\n\n\(body)",
            isError: false,
            summary: ""
        )
    }

    // MARK: - HTML→text

    static func htmlToPlainText(_ html: String) -> String {
        var text = html
        let stripPatterns = [
            "(?is)<script[^>]*>.*?</script>",
            "(?is)<style[^>]*>.*?</style>",
            "(?is)<noscript[^>]*>.*?</noscript>",
            "(?is)<svg[^>]*>.*?</svg>",
            "(?is)<!--.*?-->"
        ]
        for pattern in stripPatterns {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        let blocks = ["p", "div", "section", "article", "header", "footer", "main", "aside", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote", "table"]
        for tag in blocks {
            text = text.replacingOccurrences(of: "(?i)</\(tag)\\s*>", with: "\n", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "(?i)<li[^>]*>", with: "- ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)</t[dh]\\s*>", with: " | ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?s)<[^>]+>", with: " ", options: .regularExpression)
        text = decodeHTMLEntities(text)
        text = text.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n[ \\t]+", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeHTMLEntities(_ input: String) -> String {
        var text = input
        let named: [String: String] = [
            "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
            "&apos;": "'", "&#39;": "'", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…",
            "&laquo;": "«", "&raquo;": "»", "&copy;": "©", "&middot;": "·", "&bull;": "•"
        ]
        for (key, value) in named {
            text = text.replacingOccurrences(of: key, with: value, options: .caseInsensitive)
        }
        guard let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            guard match.numberOfRanges == 3 else { continue }
            let hexFlag = ns.substring(with: match.range(at: 1))
            let number = ns.substring(with: match.range(at: 2))
            let scalarValue = hexFlag.isEmpty ? UInt32(number, radix: 10) : UInt32(number, radix: 16)
            guard let value = scalarValue, let scalar = UnicodeScalar(value) else { continue }
            text = (text as NSString).replacingCharacters(in: match.range, with: String(Character(scalar)))
        }
        return text
    }
}
