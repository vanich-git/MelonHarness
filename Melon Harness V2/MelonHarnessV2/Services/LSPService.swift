import Foundation

struct LSPError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct LSPServerConfig: Codable, Equatable, Identifiable {
    var id: String
    var extensions: [String] = []
    var command: String
    var arguments: [String]?
    var args: [String]?
    var environment: [String: String]?
    var env: [String: String]?
    var cwd: String?

    enum CodingKeys: String, CodingKey { case id, extensions, command, arguments, args, environment, env, cwd }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        extensions = (try c.decodeIfPresent([String].self, forKey: .extensions) ?? []).map { $0.lowercased().replacingOccurrences(of: ".", with: "") }
        command = try c.decode(String.self, forKey: .command)
        arguments = try c.decodeIfPresent([String].self, forKey: .arguments) ?? c.decodeIfPresent([String].self, forKey: .args)
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment) ?? c.decodeIfPresent([String: String].self, forKey: .env)
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(extensions, forKey: .extensions)
        try c.encode(command, forKey: .command)
        try c.encodeIfPresent(arguments, forKey: .arguments)
        try c.encodeIfPresent(environment, forKey: .environment)
        try c.encodeIfPresent(cwd, forKey: .cwd)
    }

    var resolvedArguments: [String] { arguments ?? args ?? [] }
}

private struct LSPConfigRoot: Codable { var servers: [LSPServerConfig]? }

/// Minimal LSP client over stdio with Content-Length framing: initialize,
/// didOpen, publishDiagnostics and hover. Enough for diagnostics and quick
/// lookups without turning the app into an editor.
final class LSPStdioSession {
    let server: LSPServerConfig
    let root: URL
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var buffer = Data()
    private var stderrData = Data()
    private var eof = false
    private var closed = false
    private var nextID = 1
    private var pendingNotifications: [[String: Any]] = []
    private var documents: [String: Int] = [:]

    init(server: LSPServerConfig, root: URL, timeout: TimeInterval) throws {
        self.server = server
        self.root = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [server.command] + (server.arguments ?? [])
        process.currentDirectoryURL = root
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in server.environment ?? [:] { environment[key] = value }
        process.environment = environment
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        signal(SIGPIPE, SIG_IGN)
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.lock.lock()
            if data.isEmpty { self.eof = true } else { self.buffer.append(data) }
            self.lock.unlock()
            self.ready.signal()
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.lock.lock()
            if !data.isEmpty, self.stderrData.count < 2000 { self.stderrData.append(data) }
            self.lock.unlock()
        }
        do { try process.run() } catch {
            throw LSPError("LSP-сервер «\(server.id)» не запустился (\(server.command)): \(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(max(1, timeout - 0.5))
        do {
            _ = try request(method: "initialize", params: [
                "processId": NSNull(),
                "rootUri": root.absoluteString,
                "capabilities": [String: Any]()
            ], timeout: deadline.timeIntervalSinceNow)
            try notify(method: "initialized", params: [:])
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    func didOpen(uri: String, languageId: String, text: String) throws {
        // Drop stale diagnostics for this document before refreshing its text.
        pendingNotifications.removeAll { note in
            guard note["method"] as? String == "textDocument/publishDiagnostics" else { return false }
            let params = note["params"] as? [String: Any] ?? [:]
            return params["uri"] as? String == uri
        }
        if let previous = documents[uri] {
            let version = previous + 1
            documents[uri] = version
            try notify(method: "textDocument/didChange", params: [
                "textDocument": ["uri": uri, "version": version],
                "contentChanges": [["text": text]]
            ])
        } else {
            documents[uri] = 1
            try notify(method: "textDocument/didOpen", params: [
                "textDocument": ["uri": uri, "languageId": languageId, "version": 1, "text": text]
            ])
        }
    }

    func waitDiagnostics(uri: String, timeout: TimeInterval) throws -> [[String: Any]] {
        let deadline = Date().addingTimeInterval(timeout)
        for note in pendingNotifications where note["method"] as? String == "textDocument/publishDiagnostics" {
            let params = note["params"] as? [String: Any] ?? [:]
            if params["uri"] as? String == uri {
                return params["diagnostics"] as? [[String: Any]] ?? []
            }
        }
        pendingNotifications.removeAll()
        while true {
            guard let message = try nextMessage(deadline: deadline) else {
                throw LSPError("LSP «\(server.id)» не прислал диагностику за \(Int(timeout)) с.")
            }
            if message["method"] as? String == "textDocument/publishDiagnostics" {
                let params = message["params"] as? [String: Any] ?? [:]
                if params["uri"] as? String == uri {
                    return params["diagnostics"] as? [[String: Any]] ?? []
                }
            }
        }
    }

    func hover(uri: String, line: Int, character: Int, timeout: TimeInterval = 10) throws -> String {
        let result = try request(
            method: "textDocument/hover",
            params: [
                "textDocument": ["uri": uri],
                "position": ["line": line, "character": character]
            ],
            timeout: timeout
        )
        if let contents = result["contents"] as? String { return contents }
        if let contents = result["contents"] as? [String: Any] {
            if let value = contents["value"] as? String { return value }
            if let kind = contents["kind"] as? String { return "[" + kind + "]" }
        }
        if let contents = result["contents"] as? [[String: Any]] {
            return contents.compactMap { $0["value"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    func definitions(uri: String, line: Int, character: Int, timeout: TimeInterval = 10) throws -> [[String: Any]] {
        let result = try requestRaw(
            method: "textDocument/definition",
            params: [
                "textDocument": ["uri": uri],
                "position": ["line": line, "character": character]
            ],
            timeout: timeout
        )
        if let item = result as? [String: Any] { return [item] }
        return result as? [[String: Any]] ?? []
    }

    func documentSymbols(uri: String, timeout: TimeInterval = 10) throws -> [[String: Any]] {
        let result = try requestRaw(
            method: "textDocument/documentSymbol",
            params: ["textDocument": ["uri": uri]],
            timeout: timeout
        )
        return result as? [[String: Any]] ?? []
    }

    func completions(uri: String, line: Int, character: Int, timeout: TimeInterval = 10) throws -> [[String: Any]] {
        let result = try requestRaw(
            method: "textDocument/completion",
            params: [
                "textDocument": ["uri": uri],
                "position": ["line": line, "character": character]
            ],
            timeout: timeout
        )
        if let object = result as? [String: Any] { return object["items"] as? [[String: Any]] ?? [] }
        return result as? [[String: Any]] ?? []
    }

    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        _ = try? request(method: "shutdown", params: [:], timeout: 0.6)
        try? notify(method: "exit", params: nil)
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(0.4)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        if !process.isRunning { process.waitUntilExit() }
    }

    // MARK: - JSON-RPC framing

    private func writeMessage(_ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        var frame = Data("Content-Length: \(data.count)\r\n\r\n".utf8)
        frame.append(data)
        do { try stdinPipe.fileHandleForWriting.write(contentsOf: frame) } catch {
            throw LSPError("LSP «\(server.id)» не принимает запрос: \(error.localizedDescription)" + stderrSuffix())
        }
    }

    private func notify(method: String, params: [String: Any]?) throws {
        var object: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params { object["params"] = params }
        try writeMessage(object)
    }

    private func request(method: String, params: [String: Any], timeout: TimeInterval) throws -> [String: Any] {
        return (try requestRaw(method: method, params: params, timeout: timeout) as? [String: Any]) ?? [:]
    }

    /// Raw JSON-RPC `result` (object, array, string or null) so array results
    /// of definition/documentSymbol/completion are not lost.
    private func requestRaw(method: String, params: [String: Any], timeout: TimeInterval) throws -> Any? {
        let id = nextID
        nextID += 1
        try writeMessage(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let deadline = Date().addingTimeInterval(max(0.2, timeout))
        while true {
            guard let message = try nextMessage(deadline: deadline) else {
                if method == "shutdown" { return nil }
                throw LSPError("LSP «\(server.id)»: таймаут ответа на \(method)." + stderrSuffix())
            }
            if let responseID = message["id"] as? NSNumber, responseID.intValue == id {
                if let error = message["error"] as? [String: Any] {
                    throw LSPError("LSP «\(server.id)» \(method): \(error["message"] as? String ?? "ошибка")")
                }
                return message["result"]
            }
            if message["id"] == nil, let methodName = message["method"] as? String {
                if methodName == "textDocument/publishDiagnostics" {
                    pendingNotifications.append(message)
                }
            }
        }
    }

    private func nextMessage(deadline: Date) throws -> [String: Any]? {
        while true {
            lock.lock()
            if let (body, rest) = Self.extractFrame(buffer) {
                buffer = rest
                lock.unlock()
                if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    return object
                }
                continue
            }
            let finished = eof
            lock.unlock()
            if finished { return nil }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }
            _ = ready.wait(timeout: .now() + remaining)
        }
    }

    private static func extractFrame(_ data: Data) -> (Data, Data)? {
        let separator = Data([13, 10, 13, 10])
        guard let headerRange = data.range(of: separator) else { return nil }
        let headerData = data.subdata(in: data.startIndex..<headerRange.lowerBound)
        let header = String(decoding: headerData, as: UTF8.self)
        var length: Int?
        for line in header.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                length = Int(parts[1].trimmingCharacters(in: .whitespaces))
            }
        }
        guard let length, length >= 0 else { return nil }
        let bodyStart = headerRange.upperBound
        let available = data.distance(from: bodyStart, to: data.endIndex)
        guard available >= length else { return nil }
        let bodyEnd = data.index(bodyStart, offsetBy: length)
        let body = data.subdata(in: bodyStart..<bodyEnd)
        return (body, data.subdata(in: bodyEnd..<data.endIndex))
    }

    private func stderrSuffix() -> String {
        lock.lock()
        let data = stderrData
        lock.unlock()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "" : "\n" + Formatting.truncated(text, limit: 500)
    }
}

enum LSPService {
    private final class PoolEntry {
        let key: String
        let serverID: String
        let session: LSPStdioSession
        let lock = NSLock()
        var lastUsed = Date()
        var timer: DispatchSourceTimer?

        init(key: String, serverID: String, session: LSPStdioSession) {
            self.key = key
            self.serverID = serverID
            self.session = session
        }
    }

    private static let poolLock = NSLock()
    private static var pool: [String: PoolEntry] = [:]
    private static let sessionTTL: TimeInterval = 180

    private static func poolKey(_ server: LSPServerConfig, root: URL) -> String {
        [
            server.id, server.command,
            (server.resolvedArguments).joined(separator: "\u{1F}"),
            root.standardizedFileURL.path,
            server.cwd ?? ""
        ].joined(separator: "|")
    }

    private static func armTimerLocked(_ entry: PoolEntry) {
        entry.timer?.cancel()
        let key = entry.key
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + sessionTTL)
        timer.setEventHandler { [weak entry] in
            guard let entry else { return }
            dropEntry(key: key, session: entry.session)
        }
        entry.timer = timer
        timer.resume()
    }

    private static func dropEntry(key: String, session: LSPStdioSession? = nil) {
        poolLock.lock()
        var removed: PoolEntry?
        if let entry = pool[key], session == nil || entry.session === session {
            removed = entry
            pool.removeValue(forKey: key)
        }
        poolLock.unlock()
        if let removed {
            removed.timer?.cancel()
            removed.session.close()
        }
    }

    static func invalidate(serverID: String? = nil) {
        poolLock.lock()
        var removed: [PoolEntry] = []
        for (key, entry) in pool where serverID == nil || entry.serverID == serverID {
            removed.append(entry)
            pool.removeValue(forKey: key)
        }
        poolLock.unlock()
        for entry in removed {
            entry.timer?.cancel()
            entry.session.close()
        }
    }

    static func closeAll() {
        invalidate(serverID: nil)
    }

    static func pooledSessionCount() -> Int {
        poolLock.lock()
        defer { poolLock.unlock() }
        return pool.count
    }

    static func pooledSessionIdentity(serverID: String) -> ObjectIdentifier? {
        poolLock.lock()
        defer { poolLock.unlock() }
        return pool.values.first(where: { $0.serverID == serverID }).map { ObjectIdentifier($0.session) }
    }

    private static func acquireSession(server: LSPServerConfig, root: URL, timeout: TimeInterval) throws -> (LSPStdioSession, NSLock, String) {
        let key = poolKey(server, root: root)
        poolLock.lock()
        if let entry = pool[key] {
            entry.lastUsed = Date()
            armTimerLocked(entry)
            poolLock.unlock()
            return (entry.session, entry.lock, key)
        }
        poolLock.unlock()
        let created = try LSPStdioSession(server: server, root: root, timeout: timeout)
        let entry = PoolEntry(key: key, serverID: server.id, session: created)
        poolLock.lock()
        if let existing = pool[key] {
            armTimerLocked(existing)
            poolLock.unlock()
            created.close()
            return (existing.session, existing.lock, key)
        }
        pool[key] = entry
        armTimerLocked(entry)
        poolLock.unlock()
        return (created, entry.lock, key)
    }

    private static func withPooledSession<T>(server: LSPServerConfig, root: URL, timeout: TimeInterval, _ body: (LSPStdioSession) throws -> T) throws -> T {
        func runOnce() throws -> T {
            let (session, entryLock, key) = try acquireSession(server: server, root: root, timeout: timeout)
            entryLock.lock()
            defer { entryLock.unlock() }
            do {
                return try body(session)
            } catch {
                dropEntry(key: key, session: session)
                throw error
            }
        }
        do {
            return try runOnce()
        } catch {
            // A crashed language server is restarted once for the same call.
            return try runOnce()
        }
    }

    static func loadServers(directory: URL) throws -> [LSPServerConfig] {
        let url = directory.appendingPathComponent("lsp.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw LSPError("Не удалось прочитать \(url.path): \(error.localizedDescription)")
        }
        if let array = try? JSONDecoder().decode([LSPServerConfig].self, from: data) { return array }
        do { return try JSONDecoder().decode(LSPConfigRoot.self, from: data).servers ?? [] } catch {
            throw LSPError("lsp.json повреждён: \(error.localizedDescription). Ожидается {\"servers\":[{\"id\",\"extensions\",\"command\",\"args\"}]}.")
        }
    }

    static func server(for ext: String, id: String?, directory: URL?) throws -> LSPServerConfig {
        guard let directory else {
            throw LSPError("Каталог данных приложения недоступен для lsp.json.")
        }
        let servers = try loadServers(directory: directory)
        if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let target = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = servers.first(where: { $0.id == target || $0.id.caseInsensitiveCompare(target) == .orderedSame }) {
                return match
            }
            throw LSPError("LSP-сервер «\(target)» не найден в lsp.json. Доступные: " + (servers.map(\.id).joined(separator: ", ").isEmpty ? "нет" : servers.map(\.id).joined(separator: ", ")))
        }
        let normalized = ext.lowercased().replacingOccurrences(of: ".", with: "")
        if let match = servers.first(where: { $0.extensions.contains(normalized) }) { return match }
        throw LSPError("LSP-сервер для .\(normalized) не настроен: добавьте его в lsp.json (id, extensions: [\"\(normalized)\"], command, args).")
    }

    static func languageId(for ext: String) -> String {
        switch ext.lowercased() {
        case "swift": return "swift"
        case "py": return "python"
        case "ts", "tsx": return "typescript"
        case "js", "jsx": return "javascript"
        case "json": return "json"
        case "md": return "markdown"
        case "c", "h": return "c"
        case "cpp", "cc", "hpp": return "cpp"
        case "go": return "go"
        case "rs": return "rust"
        case "sh", "zsh": return "shellscript"
        case "html": return "html"
        case "css": return "css"
        case "yaml", "yml": return "yaml"
        default: return ext.lowercased()
        }
    }

    static func diagnostics(fileURL: URL, relative: String, text: String, server: LSPServerConfig, root: URL, timeoutMs: Int) throws -> String {
        let timeout = TimeInterval(min(30_000, max(500, timeoutMs))) / 1000
        return try withPooledSession(server: server, root: root, timeout: timeout) { session in
        let uri = fileURL.absoluteString
        try session.didOpen(uri: uri, languageId: languageId(for: fileURL.pathExtension), text: text)
        let items = try session.waitDiagnostics(uri: uri, timeout: timeout)
        if items.isEmpty {
            return "LSP-диагностика · \(relative) · сервер \(server.id): ошибок и предупреждений нет."
        }
        var lines = ["LSP-диагностика · \(relative) · сервер \(server.id) · сообщений: \(items.count)"]
        for item in items {
            let severity = (item["severity"] as? Int) ?? 3
            let label: String
            switch severity {
            case 1: label = "error"
            case 2: label = "warning"
            case 3: label = "info"
            default: label = "hint"
            }
            let range = item["range"] as? [String: Any] ?? [:]
            let start = range["start"] as? [String: Any] ?? [:]
            let line = (start["line"] as? Int ?? 0) + 1
            let column = (start["character"] as? Int ?? 0) + 1
            let source = item["source"] as? String ?? ""
            let message = Formatting.cleanOneLine(item["message"] as? String ?? "")
            lines.append("- \(label) \(line):\(column)" + (source.isEmpty ? "" : " [\(source)]") + " — " + Formatting.truncated(message, limit: 400))
        }
        return lines.joined(separator: "\n")
        }
    }

    static func hover(fileURL: URL, relative: String, text: String, line: Int, character: Int, server: LSPServerConfig, root: URL, timeoutMs: Int) throws -> String {
        let timeout = TimeInterval(min(30_000, max(500, timeoutMs))) / 1000
        return try withPooledSession(server: server, root: root, timeout: timeout) { session in
        let uri = fileURL.absoluteString
        try session.didOpen(uri: uri, languageId: languageId(for: fileURL.pathExtension), text: text)
        let content = try session.hover(uri: uri, line: max(0, line - 1), character: max(0, character - 1), timeout: timeout)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return "LSP hover · \(relative) · \(line):\(character) · сервер \(server.id)\n\n" + (trimmed.isEmpty ? "(подсказки нет)" : Formatting.truncated(trimmed, limit: 8000))
        }
    }

    static func definition(fileURL: URL, relative: String, text: String, line: Int, character: Int, server: LSPServerConfig, root: URL, timeoutMs: Int) throws -> String {
        let timeout = TimeInterval(min(30_000, max(500, timeoutMs))) / 1000
        return try withPooledSession(server: server, root: root, timeout: timeout) { session in
        let uri = fileURL.absoluteString
        try session.didOpen(uri: uri, languageId: languageId(for: fileURL.pathExtension), text: text)
        let items = try session.definitions(uri: uri, line: max(0, line - 1), character: max(0, character - 1), timeout: timeout)
        let header = "LSP definition · \(relative) · \(line):\(character) · сервер \(server.id)"
        if items.isEmpty { return header + "\n\n(определение не найдено)" }
        var lines = [header]
        for item in items {
            let target = item["uri"] as? String ?? item["targetUri"] as? String ?? ""
            let range = item["range"] as? [String: Any] ?? item["targetSelectionRange"] as? [String: Any] ?? [:]
            let start = range["start"] as? [String: Any] ?? [:]
            let targetLine = (start["line"] as? Int ?? 0) + 1
            let targetColumn = (start["character"] as? Int ?? 0) + 1
            lines.append("- \(displayPath(target, root: root)):\(targetLine):\(targetColumn)")
        }
        return lines.joined(separator: "\n")
        }
    }

    static func symbols(fileURL: URL, relative: String, text: String, server: LSPServerConfig, root: URL, timeoutMs: Int) throws -> String {
        let timeout = TimeInterval(min(30_000, max(500, timeoutMs))) / 1000
        return try withPooledSession(server: server, root: root, timeout: timeout) { session in
        let uri = fileURL.absoluteString
        try session.didOpen(uri: uri, languageId: languageId(for: fileURL.pathExtension), text: text)
        let items = try session.documentSymbols(uri: uri, timeout: timeout)
        let header = "LSP-символы · \(relative) · сервер \(server.id)"
        if items.isEmpty { return header + "\n\n(символов нет)" }
        var lines = [header + " · символов: \(items.count)"]
        for item in items {
            let name = item["name"] as? String ?? "?"
            let kind = (item["kind"] as? Int).map(symbolKindName) ?? "?"
            let range = item["range"] as? [String: Any] ?? [:]
            let start = range["start"] as? [String: Any] ?? [:]
            let lineNumber = (start["line"] as? Int ?? 0) + 1
            let column = (start["character"] as? Int ?? 0) + 1
            lines.append("- \(kind) \(name) · \(lineNumber):\(column)")
        }
        return lines.joined(separator: "\n")
        }
    }

    static func completion(fileURL: URL, relative: String, text: String, line: Int, character: Int, server: LSPServerConfig, root: URL, timeoutMs: Int) throws -> String {
        let timeout = TimeInterval(min(30_000, max(500, timeoutMs))) / 1000
        return try withPooledSession(server: server, root: root, timeout: timeout) { session in
        let uri = fileURL.absoluteString
        try session.didOpen(uri: uri, languageId: languageId(for: fileURL.pathExtension), text: text)
        let items = try session.completions(uri: uri, line: max(0, line - 1), character: max(0, character - 1), timeout: timeout)
        let header = "LSP автодополнение · \(relative) · \(line):\(character) · сервер \(server.id)"
        if items.isEmpty { return header + "\n\n(подсказок нет)" }
        var lines = [header + " · вариантов: \(items.count)"]
        for item in items {
            let label = item["label"] as? String ?? "?"
            let kind = (item["kind"] as? Int).map(symbolKindName) ?? ""
            let detail = Formatting.cleanOneLine(item["detail"] as? String ?? "")
            lines.append("- \(label)" + (kind.isEmpty ? "" : " · \(kind)") + (detail.isEmpty ? "" : " — " + Formatting.truncated(detail, limit: 120)))
        }
        return lines.joined(separator: "\n")
        }
    }

    static func symbolKindName(_ kind: Int) -> String {
        switch kind {
        case 1: return "file"
        case 2: return "module"
        case 3: return "namespace"
        case 4: return "package"
        case 5: return "class"
        case 6: return "method"
        case 7: return "property"
        case 8: return "field"
        case 9: return "constructor"
        case 10: return "enum"
        case 11: return "interface"
        case 12: return "function"
        case 13: return "variable"
        case 14: return "constant"
        case 15: return "string"
        case 16: return "number"
        case 17: return "boolean"
        case 18: return "array"
        case 19: return "object"
        case 20: return "key"
        case 21: return "null"
        case 22: return "enumMember"
        case 23: return "struct"
        case 24: return "event"
        case 25: return "operator"
        case 26: return "typeParameter"
        default: return "symbol"
        }
    }

    private static func displayPath(_ uri: String, root: URL) -> String {
        guard let url = URL(string: uri), url.isFileURL else { return uri.isEmpty ? "?" : uri }
        let path = url.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        if path.hasPrefix(rootPath + "/") { return String(path.dropFirst(rootPath.count + 1)) }
        return path
    }
}
