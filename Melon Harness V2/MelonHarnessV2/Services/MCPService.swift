import Foundation

struct MCPError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct MCPOAuthConfig: Codable, Equatable {
    var tokenURL: String
    var clientID: String
    var clientSecret: String
    var scope: String?

    enum CodingKeys: String, CodingKey {
        case tokenURL = "token_url", tokenURLAlt = "tokenUrl", clientID = "client_id", clientIDAlt = "clientId",
             clientSecret = "client_secret", clientSecretAlt = "clientSecret", scope
    }

    init(tokenURL: String, clientID: String, clientSecret: String, scope: String? = nil) {
        self.tokenURL = tokenURL
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.scope = scope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tokenURL = try c.decodeIfPresent(String.self, forKey: .tokenURL) ?? c.decode(String.self, forKey: .tokenURLAlt)
        clientID = try c.decodeIfPresent(String.self, forKey: .clientID) ?? c.decode(String.self, forKey: .clientIDAlt)
        clientSecret = try c.decodeIfPresent(String.self, forKey: .clientSecret) ?? c.decode(String.self, forKey: .clientSecretAlt)
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tokenURL, forKey: .tokenURL)
        try c.encode(clientID, forKey: .clientID)
        try c.encode(clientSecret, forKey: .clientSecret)
        try c.encodeIfPresent(scope, forKey: .scope)
    }
}

/// One MCP server from `mcp.json` or a bundle. Both the MCP spelling (`args`,
/// `env`) and the long spelling (`arguments`, `environment`) are accepted.
/// `command` selects stdio transport; `url` selects HTTP (JSON or SSE reply).
struct MCPServerConfig: Codable, Equatable, Identifiable {
    var id: String
    var name: String?
    var command: String
    var arguments: [String]?
    var environment: [String: String]?
    var cwd: String?
    var enabled: Bool?
    var url: String?
    var token: String?
    var oauth: MCPOAuthConfig?

    enum CodingKeys: String, CodingKey {
        case id, name, command, arguments, args, environment, env, cwd, enabled, url, token, oauth
    }

    init(id: String, name: String? = nil, command: String = "", arguments: [String]? = nil, environment: [String: String]? = nil, cwd: String? = nil, enabled: Bool? = nil, url: String? = nil, token: String? = nil, oauth: MCPOAuthConfig? = nil) {
        self.id = id
        self.name = name
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.cwd = cwd
        self.enabled = enabled
        self.url = url
        self.token = token
        self.oauth = oauth
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        if let long = try c.decodeIfPresent([String].self, forKey: .arguments) {
            arguments = long
        } else {
            arguments = try c.decodeIfPresent([String].self, forKey: .args)
        }
        if let long = try c.decodeIfPresent([String: String].self, forKey: .environment) {
            environment = long
        } else {
            environment = try c.decodeIfPresent([String: String].self, forKey: .env)
        }
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        token = try c.decodeIfPresent(String.self, forKey: .token)
        oauth = try c.decodeIfPresent(MCPOAuthConfig.self, forKey: .oauth)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(command, forKey: .command)
        try c.encodeIfPresent(arguments, forKey: .arguments)
        try c.encodeIfPresent(environment, forKey: .environment)
        try c.encodeIfPresent(cwd, forKey: .cwd)
        try c.encodeIfPresent(enabled, forKey: .enabled)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(token, forKey: .token)
        try c.encodeIfPresent(oauth, forKey: .oauth)
    }

    var isEnabled: Bool { enabled ?? true }
    var isHTTP: Bool { !(url?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return id
    }
}

private struct MCPConfigRoot: Codable {
    var servers: [MCPServerConfig]?
}

enum MCPOperation {
    case tools
    case call(tool: String, argumentsJSON: String)
    case resources
    case resourceTemplates
    case prompts
    case readResource(uri: String)
}

protocol MCPClientSession: AnyObject {
    func listTools() throws -> [[String: Any]]
    func callTool(name: String, argumentsJSON: String) throws -> ToolResult
    func listResources() throws -> [[String: Any]]
    func listResourceTemplates() throws -> [[String: Any]]
    func listPrompts() throws -> [[String: Any]]
    func readResource(uri: String) throws -> String
    func close()
}

enum MCPFormat {
    static func parseArguments(_ json: String, serverID: String, tool: String) throws -> [String: Any] {
        if json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [:] }
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MCPError("MCP «\(serverID)»: arguments для \(tool) должны быть JSON-объектом.")
        }
        return object
    }

    static func tools(_ tools: [[String: Any]], serverID: String) -> ToolResult {
        if tools.isEmpty { return ToolResult(content: "MCP «\(serverID)»: инструментов нет.", isError: false, summary: "") }
        var lines = ["MCP-сервер «\(serverID)» · инструментов: \(tools.count)"]
        for tool in tools {
            let name = tool["name"] as? String ?? "?"
            let description = Formatting.cleanOneLine(tool["description"] as? String ?? "")
            let input = tool["inputSchema"] as? [String: Any]
            let properties = (input?["properties"] as? [String: Any])?.keys.sorted().joined(separator: ", ") ?? ""
            lines.append("- \(name)" + (description.isEmpty ? "" : " — " + Formatting.truncated(description, limit: 140)) + (properties.isEmpty ? "" : " · аргументы: " + properties))
        }
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    static func prompts(_ prompts: [[String: Any]], serverID: String) -> ToolResult {
        if prompts.isEmpty { return ToolResult(content: "MCP «\(serverID)»: промптов нет.", isError: false, summary: "") }
        var lines = ["MCP-сервер «\(serverID)» · промптов: \(prompts.count)"]
        for prompt in prompts {
            let name = prompt["name"] as? String ?? "?"
            let description = Formatting.cleanOneLine(prompt["description"] as? String ?? "")
            let arguments = (prompt["arguments"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            lines.append("- \(name)" + (description.isEmpty ? "" : " — " + Formatting.truncated(description, limit: 140)) + (arguments.isEmpty ? "" : " · аргументы: " + arguments.joined(separator: ", ")))
        }
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    static func callResult(_ result: [String: Any], serverID: String) -> ToolResult {
        var parts: [String] = []
        if let content = result["content"] as? [[String: Any]] {
            for item in content {
                if let text = item["text"] as? String {
                    parts.append(text)
                } else if let type = item["type"] as? String {
                    if type == "resource", let resource = item["resource"] as? [String: Any] {
                        let uri = resource["uri"] as? String ?? ""
                        let text = resource["text"] as? String ?? ""
                        parts.append("Ресурс \(uri)" + (text.isEmpty ? "" : ":\n" + text))
                    } else {
                        parts.append("[\(type)] " + String(decoding: (try? JSONSerialization.data(withJSONObject: item)) ?? Data(), as: UTF8.self))
                    }
                }
            }
        }
        if parts.isEmpty, let structured = result["structuredContent"], JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.sortedKeys]) {
            parts.append(String(decoding: data, as: UTF8.self))
        }
        let text = parts.isEmpty ? "(MCP-инструмент не вернул текстовый результат)" : parts.joined(separator: "\n")
        let isError = (result["isError"] as? Bool) ?? false
        _ = serverID
        return ToolResult(content: Formatting.truncated(text, limit: 28_000), isError: isError, summary: "")
    }

    static func resources(_ resources: [[String: Any]], serverID: String) -> ToolResult {
        if resources.isEmpty { return ToolResult(content: "MCP «\(serverID)»: ресурсов нет.", isError: false, summary: "") }
        var lines = ["MCP-сервер «\(serverID)» · ресурсов: \(resources.count)"]
        for resource in resources {
            let uri = resource["uri"] as? String ?? "?"
            let name = resource["name"] as? String ?? ""
            let mime = resource["mimeType"] as? String ?? ""
            let description = Formatting.cleanOneLine(resource["description"] as? String ?? "")
            var line = "- \(uri)" + (name.isEmpty ? "" : " · " + name) + (mime.isEmpty ? "" : " · " + mime)
            if !description.isEmpty { line += " — " + Formatting.truncated(description, limit: 120) }
            lines.append(line)
        }
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    static func resourceTemplates(_ templates: [[String: Any]], serverID: String) -> ToolResult {
        if templates.isEmpty { return ToolResult(content: "MCP «\(serverID)»: шаблонов ресурсов нет.", isError: false, summary: "") }
        var lines = ["MCP-сервер «\(serverID)» · шаблонов ресурсов: \(templates.count)"]
        for template in templates {
            let uri = template["uriTemplate"] as? String ?? template["uri"] as? String ?? "?"
            let name = template["name"] as? String ?? ""
            let mime = template["mimeType"] as? String ?? ""
            let description = Formatting.cleanOneLine(template["description"] as? String ?? "")
            var line = "- \(uri)" + (name.isEmpty ? "" : " · " + name) + (mime.isEmpty ? "" : " · " + mime)
            if !description.isEmpty { line += " — " + Formatting.truncated(description, limit: 120) }
            lines.append(line)
        }
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    static func resourceContents(_ result: [String: Any], uri: String, serverID: String) throws -> String {
        let contents = result["contents"] as? [[String: Any]] ?? []
        guard !contents.isEmpty else { throw MCPError("MCP «\(serverID)»: ресурс \(uri) пуст.") }
        var blocks: [String] = []
        for item in contents {
            let itemURI = item["uri"] as? String ?? uri
            let mime = item["mimeType"] as? String ?? ""
            let header = "URI: \(itemURI)" + (mime.isEmpty ? "" : " · \(mime)")
            if let text = item["text"] as? String {
                blocks.append(header + "\n\n" + text)
            } else if let blob = item["blob"] as? String {
                if let decoded = Data(base64Encoded: blob), let text = String(data: decoded, encoding: .utf8),
                   mime.isEmpty || mime.lowercased().hasPrefix("text/") || mime.lowercased().contains("json") {
                    blocks.append(header + "\n\n" + text)
                } else {
                    blocks.append(header + "\n\n[blob base64, \(blob.count) симв.]")
                }
            } else {
                blocks.append(header + "\n\n(ресурс без текста и blob)")
            }
        }
        return Formatting.truncated(blocks.joined(separator: "\n\n"), limit: 28_000)
    }
}

/// Newline-delimited JSON-RPC 2.0 over a child process's stdio (MCP stdio
/// transport). A fresh process is started per call and closed afterwards.
final class MCPStdioSession: MCPClientSession {
    let server: MCPServerConfig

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
    private var watchdog: DispatchWorkItem?

    init(server: MCPServerConfig, defaultCWD: URL, timeout: TimeInterval) throws {
        self.server = server
        let command = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else {
            throw MCPError("MCP-сервер «\(server.id)»: пустая command в mcp.json (или укажите url для HTTP-транспорта).")
        }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + (server.arguments ?? [])
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in server.environment ?? [:] { environment[key] = value }
        process.environment = environment
        if let cwd = server.cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty {
            process.currentDirectoryURL = URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            process.currentDirectoryURL = defaultCWD
        }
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
            if !data.isEmpty, self.stderrData.count < 4000 { self.stderrData.append(data) }
            self.lock.unlock()
        }
        do { try process.run() } catch {
            throw MCPError("MCP-сервер «\(server.id)» не запустился (\(command)): \(error.localizedDescription)")
        }
        let pid = process.processIdentifier
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let finished = self.closed
            self.lock.unlock()
            if !finished {
                kill(pid, SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { kill(pid, SIGKILL) }
            }
        }
        watchdog = item
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
        let requestTimeout = max(1, timeout - 0.5)
        do {
            _ = try sendRequest(method: "initialize", params: [
                "protocolVersion": "2024-11-05",
                "capabilities": [String: Any](),
                "clientInfo": ["name": "Melon Harness", "version": CoreManifest.appVersion]
            ], timeout: requestTimeout)
            try sendNotification(method: "notifications/initialized")
            // Pooled sessions stay alive across calls; per-request timeouts
            // guard each operation, so the startup watchdog is no longer needed.
            watchdog?.cancel()
            watchdog = nil
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    func listTools() throws -> [[String: Any]] {
        let result = try sendRequest(method: "tools/list", params: [:])
        return result["tools"] as? [[String: Any]] ?? []
    }

    func callTool(name: String, argumentsJSON: String) throws -> ToolResult {
        let parsedArgs = try MCPFormat.parseArguments(argumentsJSON, serverID: server.id, tool: name)
        let result = try sendRequest(method: "tools/call", params: ["name": name, "arguments": parsedArgs])
        return MCPFormat.callResult(result, serverID: server.id)
    }

    func listResources() throws -> [[String: Any]] {
        let result = try sendRequest(method: "resources/list", params: [:])
        return result["resources"] as? [[String: Any]] ?? []
    }

    func listResourceTemplates() throws -> [[String: Any]] {
        let result = try sendRequest(method: "resources/templates/list", params: [:])
        return result["resourceTemplates"] as? [[String: Any]] ?? []
    }

    func listPrompts() throws -> [[String: Any]] {
        let result = try sendRequest(method: "prompts/list", params: [:])
        return result["prompts"] as? [[String: Any]] ?? []
    }

    func readResource(uri: String) throws -> String {
        let result = try sendRequest(method: "resources/read", params: ["uri": uri])
        return try MCPFormat.resourceContents(result, uri: uri, serverID: server.id)
    }

    func close() {
        lock.lock()
        if closed { lock.unlock(); return }
        closed = true
        lock.unlock()
        watchdog?.cancel()
        watchdog = nil
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(0.4)
            while process.isRunning && Date() < deadline { usleep(20_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        if !process.isRunning { process.waitUntilExit() }
    }

    private func sendNotification(method: String) throws {
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "method": method])
        try writeLine(data)
    }

    private func sendRequest(method: String, params: [String: Any], timeout: TimeInterval? = nil) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        let message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        try writeLine(try JSONSerialization.data(withJSONObject: message))
        let wait = timeout ?? 12
        while true {
            guard let line = try readLine(method: method, timeout: wait) else {
                throw MCPError("MCP-сервер «\(server.id)» закрыл соединение до ответа на \(method)." + stderrSuffix())
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any] else { continue }
            guard let responseID = object["id"] as? NSNumber, responseID.intValue == id else { continue }
            if let error = object["error"] as? [String: Any] {
                throw MCPError("MCP «\(server.id)» \(method): \(error["message"] as? String ?? "неизвестная ошибка")")
            }
            return object["result"] as? [String: Any] ?? [:]
        }
    }

    private func writeLine(_ data: Data) throws {
        var line = data
        line.append(0x0A)
        do { try stdinPipe.fileHandleForWriting.write(contentsOf: line) } catch {
            throw MCPError("MCP-сервер «\(server.id)» не принимает запрос: \(error.localizedDescription)" + stderrSuffix())
        }
    }

    private func readLine(method: String, timeout: TimeInterval) throws -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            if let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                lock.unlock()
                return String(decoding: lineData, as: UTF8.self)
            }
            let finished = eof
            lock.unlock()
            if finished { return nil }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw MCPError("MCP «\(server.id)»: таймаут ответа на \(method)." + stderrSuffix()) }
            if ready.wait(timeout: .now() + remaining) == .timedOut {
                throw MCPError("MCP «\(server.id)»: таймаут ответа на \(method)." + stderrSuffix())
            }
        }
    }

    private func stderrSuffix() -> String {
        lock.lock()
        let data = stderrData
        let isRunning = process.isRunning
        lock.unlock()
        var parts: [String] = []
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { parts.append("stderr: " + Formatting.truncated(text, limit: 600)) }
        if !isRunning {
            let status = process.terminationStatus
            if status != 0 { parts.append("код выхода \(status)") }
        }
        return parts.isEmpty ? "" : "\n" + parts.joined(separator: " · ")
    }
}

/// MCP Streamable HTTP transport: JSON-RPC over POST. Responses may be a
/// plain JSON body or an SSE stream (`data:` lines); the matching response id
/// is awaited. OAuth client_credentials tokens are cached per token endpoint.
final class MCPHTTPSession: MCPClientSession {
    let server: MCPServerConfig
    private let endpoint: URL
    private let timeout: TimeInterval
    private let bearer: String?
    private var nextID = 1

    private static let tokenLock = NSLock()
    private struct CachedOAuthToken {
        let token: String
        let expiresAt: Date
    }
    private static var tokenCache: [String: CachedOAuthToken] = [:]

    init(server: MCPServerConfig, timeout: TimeInterval) throws {
        self.server = server
        self.timeout = timeout
        guard let raw = server.url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw MCPError("MCP-сервер «\(server.id)»: некорректный url.")
        }
        endpoint = url
        bearer = try Self.resolveToken(server: server, timeout: timeout)
        _ = try sendRequest(method: "initialize", params: [
            "protocolVersion": "2024-11-05",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "Melon Harness", "version": CoreManifest.appVersion]
        ])
        try sendNotification(method: "notifications/initialized")
    }

    func listTools() throws -> [[String: Any]] {
        let result = try sendRequest(method: "tools/list", params: [:])
        return result["tools"] as? [[String: Any]] ?? []
    }

    func callTool(name: String, argumentsJSON: String) throws -> ToolResult {
        let parsedArgs = try MCPFormat.parseArguments(argumentsJSON, serverID: server.id, tool: name)
        let result = try sendRequest(method: "tools/call", params: ["name": name, "arguments": parsedArgs])
        return MCPFormat.callResult(result, serverID: server.id)
    }

    func listResources() throws -> [[String: Any]] {
        let result = try sendRequest(method: "resources/list", params: [:])
        return result["resources"] as? [[String: Any]] ?? []
    }

    func listResourceTemplates() throws -> [[String: Any]] {
        let result = try sendRequest(method: "resources/templates/list", params: [:])
        return result["resourceTemplates"] as? [[String: Any]] ?? []
    }

    func listPrompts() throws -> [[String: Any]] {
        let result = try sendRequest(method: "prompts/list", params: [:])
        return result["prompts"] as? [[String: Any]] ?? []
    }

    func readResource(uri: String) throws -> String {
        let result = try sendRequest(method: "resources/read", params: ["uri": uri])
        return try MCPFormat.resourceContents(result, uri: uri, serverID: server.id)
    }

    func close() {}

    // MARK: - OAuth

    private static func resolveToken(server: MCPServerConfig, timeout: TimeInterval) throws -> String? {
        if let token = server.token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            return token
        }
        guard let oauth = server.oauth else { return nil }
        let key = oauth.tokenURL + "|" + oauth.clientID
        tokenLock.lock()
        if let cached = tokenCache[key], cached.expiresAt > Date() {
            tokenLock.unlock()
            return cached.token
        }
        tokenLock.unlock()
        guard let url = URL(string: oauth.tokenURL), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw MCPError("MCP «\(server.id)»: некорректный oauth.token_url.")
        }
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "client_credentials"),
            URLQueryItem(name: "client_id", value: oauth.clientID),
            URLQueryItem(name: "client_secret", value: oauth.clientSecret)
        ]
        if let scope = oauth.scope, !scope.isEmpty { components.queryItems?.append(URLQueryItem(name: "scope", value: scope)) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)
        let (status, _, data) = try perform(request, label: "OAuth-токен «\(server.id)»", apiKeyLike: false)
        guard (200..<400).contains(status) else {
            throw MCPError("MCP «\(server.id)»: OAuth-сервер вернул HTTP \(status): " + Formatting.truncated(String(decoding: data.prefix(400), as: UTF8.self), limit: 300))
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object["access_token"] as? String, !token.isEmpty else {
            throw MCPError("MCP «\(server.id)»: OAuth-ответ без access_token.")
        }
        let expiresIn = (object["expires_in"] as? NSNumber)?.doubleValue
            ?? (object["expires_in"] as? String).flatMap(Double.init)
            ?? 300
        let ttl = max(5, min(expiresIn, 86_400))
        let expiresAt = Date().addingTimeInterval(max(5, ttl - min(30, ttl / 4)))
        tokenLock.lock()
        tokenCache[key] = CachedOAuthToken(token: token, expiresAt: expiresAt)
        tokenLock.unlock()
        return token
    }

    // MARK: - JSON-RPC over HTTP

    private func headers() -> [String: String] {
        var result = [
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "MCP-Protocol-Version": "2024-11-05"
        ]
        if let bearer { result["Authorization"] = "Bearer " + bearer }
        return result
    }

    private func sendNotification(method: String) throws {
        let payload: [String: Any] = ["jsonrpc": "2.0", "method": method]
        let data = try JSONSerialization.data(withJSONObject: payload)
        _ = try postJSON(data, label: "notifications/initialized")
    }

    private func sendRequest(method: String, params: [String: Any]) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        let payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let (status, contentType, body) = try postJSON(data, label: method)
        guard (200..<400).contains(status) else {
            throw MCPError("MCP «\(server.id)» \(method): HTTP \(status): " + Formatting.truncated(String(decoding: body.prefix(400), as: UTF8.self), limit: 300))
        }
        let messages = Self.parseMessages(body: body, contentType: contentType)
        for message in messages {
            if let responseID = message["id"] as? NSNumber, responseID.intValue == id {
                if let error = message["error"] as? [String: Any] {
                    throw MCPError("MCP «\(server.id)» \(method): \(error["message"] as? String ?? "неизвестная ошибка")")
                }
                return message["result"] as? [String: Any] ?? [:]
            }
        }
        throw MCPError("MCP «\(server.id)» \(method): ответ с id \(id) не найден (HTTP \(status), \(contentType.isEmpty ? "без Content-Type" : contentType)).")
    }

    private func postJSON(_ body: Data, label: String) throws -> (Int, String, Data) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.httpBody = body
        for (key, value) in headers() { request.setValue(value, forHTTPHeaderField: key) }
        return try Self.perform(request, label: "MCP «\(server.id)» \(label)", apiKeyLike: true)
    }

    private static func perform(_ request: URLRequest, label: String, apiKeyLike: Bool) throws -> (Int, String, Data) {
        let semaphore = DispatchSemaphore(value: 0)
        var status = 0
        var contentType = ""
        var data = Data()
        var errorText: String?
        let task = URLSession.shared.dataTask(with: request) { body, response, error in
            defer { semaphore.signal() }
            if let error { errorText = error.localizedDescription; return }
            guard let http = response as? HTTPURLResponse else { errorText = "нет HTTP-ответа"; return }
            status = http.statusCode
            contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            data = body ?? Data()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + max(2, min(35, request.timeoutInterval + 2))) == .timedOut {
            task.cancel()
            throw MCPError("\(label): таймаут HTTP-запроса.")
        }
        if let errorText { throw MCPError("\(label): \(errorText)") }
        _ = apiKeyLike
        return (status, contentType, data)
    }

    /// Accepts a plain JSON body (object or batch array) and SSE streams with
    /// `data:` events; in both cases returns every JSON-RPC message found.
    static func parseMessages(body: Data, contentType: String) -> [[String: Any]] {
        if contentType.contains("text/event-stream") || (contentType.isEmpty && String(decoding: body.prefix(64), as: UTF8.self).hasPrefix("data:")) {
            var messages: [[String: Any]] = []
            let text = String(decoding: body, as: UTF8.self)
            for event in text.components(separatedBy: "\n\n") {
                let dataLines = event.split(whereSeparator: \.isNewline)
                    .map { String($0) }
                    .filter { $0.hasPrefix("data:") }
                    .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }
                guard !dataLines.isEmpty else { continue }
                let joined = dataLines.joined(separator: "\n")
                if joined == "[DONE]" { continue }
                if let object = try? JSONSerialization.jsonObject(with: Data(joined.utf8)) as? [String: Any] {
                    messages.append(object)
                } else if let batch = try? JSONSerialization.jsonObject(with: Data(joined.utf8)) as? [[String: Any]] {
                    messages.append(contentsOf: batch)
                }
            }
            return messages
        }
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] { return [object] }
        if let batch = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]] { return batch }
        return []
    }
}

/// Local MCP client: reads `mcp.json` from the app data folder, merges MCP
/// servers from installed bundles and runs one request per call, over stdio or
/// HTTP/SSE. No long-lived server processes remain after a call.
final class MCPService {
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("mcp.json") }

    private final class PoolEntry {
        let key: String
        let serverID: String
        let session: MCPClientSession
        let lock = NSLock()
        var lastUsed = Date()
        var timer: DispatchSourceTimer?

        init(key: String, serverID: String, session: MCPClientSession) {
            self.key = key
            self.serverID = serverID
            self.session = session
        }
    }

    private let poolLock = NSLock()
    private var pool: [String: PoolEntry] = [:]
    private let sessionTTL: TimeInterval = 180
    private let secrets: SecretStore

    init(directory: URL) {
        self.directory = directory
        self.secrets = SecretStore(directory: directory)
    }

    private func hydrateSecrets(_ servers: [MCPServerConfig]) -> [MCPServerConfig] {
        servers.map { server in
            var copy = server
            if copy.token?.isEmpty != false, let stored = secrets.get("mcp.\(copy.id).token"), !stored.isEmpty {
                copy.token = stored
            } else if let token = copy.token, !token.isEmpty {
                _ = secrets.set("mcp.\(copy.id).token", token)
            }
            if copy.oauth != nil {
                if copy.oauth?.clientSecret.isEmpty != false, let stored = secrets.get("mcp.\(copy.id).oauth.clientSecret"), !stored.isEmpty {
                    copy.oauth?.clientSecret = stored
                } else if let secret = copy.oauth?.clientSecret, !secret.isEmpty {
                    _ = secrets.set("mcp.\(copy.id).oauth.clientSecret", secret)
                }
            }
            return copy
        }
    }

    private func redactedServers(_ servers: [MCPServerConfig]) -> [MCPServerConfig] {
        servers.map { server in
            var copy = server
            if let token = copy.token, !token.isEmpty {
                if secrets.set("mcp.\(copy.id).token", token) { copy.token = nil }
            }
            if let secret = copy.oauth?.clientSecret, !secret.isEmpty {
                if secrets.set("mcp.\(copy.id).oauth.clientSecret", secret) {
                    copy.oauth?.clientSecret = ""
                }
            }
            return copy
        }
    }

    func forgetSecrets(serverID: String) {
        secrets.remove("mcp.\(serverID).token")
        secrets.remove("mcp.\(serverID).oauth.clientSecret")
    }

    private func poolKey(_ server: MCPServerConfig, defaultCWD: URL) -> String {
        let cwd = (server.cwd?.isEmpty == false) ? server.cwd! : defaultCWD.path
        return [
            server.id, server.url ?? "", server.command,
            (server.arguments ?? []).joined(separator: "\u{1F}"),
            (server.environment ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\u{1F}"),
            cwd, server.token ?? "", server.oauth?.tokenURL ?? "", server.oauth?.clientID ?? ""
        ].joined(separator: "|")
    }

    private func armTimerLocked(_ entry: PoolEntry) {
        entry.timer?.cancel()
        let key = entry.key
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + sessionTTL)
        timer.setEventHandler { [weak self, weak entry] in
            guard let self, let entry else { return }
            self.dropEntry(key: key, session: entry.session)
        }
        entry.timer = timer
        timer.resume()
    }

    private func dropEntry(key: String, session: MCPClientSession? = nil) {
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

    func invalidate(serverID: String? = nil) {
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

    func closeAll() {
        invalidate(serverID: nil)
    }

    /// Pool introspection for self-test and diagnostics (sessions are pooled
    /// by server id + config and reused until idle TTL or invalidation).
    func pooledSessionCount() -> Int {
        poolLock.lock()
        defer { poolLock.unlock() }
        return pool.count
    }

    func pooledSessionIdentity(serverID: String) -> ObjectIdentifier? {
        poolLock.lock()
        defer { poolLock.unlock() }
        return pool.values.first(where: { $0.serverID == serverID }).map { ObjectIdentifier($0.session) }
    }

    private func acquireSession(server: MCPServerConfig, timeout: TimeInterval, defaultCWD: URL) throws -> (MCPClientSession, NSLock, String) {
        let key = poolKey(server, defaultCWD: defaultCWD)
        poolLock.lock()
        if let entry = pool[key] {
            entry.lastUsed = Date()
            armTimerLocked(entry)
            poolLock.unlock()
            return (entry.session, entry.lock, key)
        }
        poolLock.unlock()
        let created: MCPClientSession
        if server.isHTTP {
            created = try MCPHTTPSession(server: server, timeout: timeout)
        } else {
            created = try MCPStdioSession(server: server, defaultCWD: defaultCWD, timeout: timeout)
        }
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

    func fileServers() throws -> [MCPServerConfig] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch {
            throw MCPError("Не удалось прочитать \(fileURL.path): \(error.localizedDescription)")
        }
        if let array = try? JSONDecoder().decode([MCPServerConfig].self, from: data) {
            return hydrateSecrets(array)
        }
        do {
            return hydrateSecrets(try JSONDecoder().decode(MCPConfigRoot.self, from: data).servers ?? [])
        } catch {
            throw MCPError("mcp.json повреждён: \(error.localizedDescription). Ожидается {\"servers\":[{\"id\",\"command\",\"args\"}]}.")
        }
    }

    func bundledServers() -> [MCPServerConfig] {
        BundleService(directory: directory).bundleServers()
    }

    func servers() throws -> [MCPServerConfig] {
        var result = try fileServers()
        let bundled = bundledServers()
        let existing = Set(result.map(\.id))
        result += bundled.filter { !existing.contains($0.id) }
        return result
    }

    static func validate(_ server: MCPServerConfig) throws {
        let id = server.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            throw MCPError("Укажите ID MCP-сервера.")
        }
        let url = server.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let command = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty || !command.isEmpty else {
            throw MCPError("MCP «\(id)»: укажите команду для stdio или URL для HTTP.")
        }
        if !url.isEmpty {
            guard let parsed = URL(string: url),
                  let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  parsed.host != nil else {
                throw MCPError("MCP «\(id)»: некорректный URL. Пример: https://example.com/mcp")
            }
        }
    }

    /// Writes the editable server list to `mcp.json` atomically with 600 rights.
    func saveServers(_ servers: [MCPServerConfig]) throws {
        var seen = Set<String>()
        for server in servers {
            try Self.validate(server)
            guard seen.insert(server.id).inserted else {
                throw MCPError("MCP-сервер «\(server.id)» указан дважды.")
            }
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(MCPConfigRoot(servers: redactedServers(servers)))
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            invalidate()
        } catch let error as MCPError {
            throw error
        } catch {
            throw MCPError("Не удалось сохранить \(fileURL.path): \(error.localizedDescription)")
        }
    }

    func server(matching raw: String) throws -> MCPServerConfig {
        let target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            throw MCPError("Не указан server. Используйте mcp_list, чтобы увидеть серверы из mcp.json и бандлов.")
        }
        let all = try servers()
        if let match = all.first(where: { $0.id == target })
            ?? all.first(where: { $0.id.caseInsensitiveCompare(target) == .orderedSame })
            ?? all.first(where: { $0.displayName.caseInsensitiveCompare(target) == .orderedSame }) {
            return match
        }
        let available = all.map(\.id).joined(separator: ", ")
        throw MCPError("MCP-сервер «\(target)» не найден." + (available.isEmpty ? " mcp.json пуст: добавьте серверы в массив servers или установите бандл." : " Доступные серверы: \(available)."))
    }

    func perform(server: MCPServerConfig, operation: MCPOperation, timeoutMs: Int, defaultCWD: URL) throws -> ToolResult {
        guard server.isEnabled else {
            throw MCPError("MCP-сервер «\(server.id)» выключен (enabled: false).")
        }
        switch operation {
        case .call(let tool, _):
            guard !tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MCPError("Не указан tool для mcp_call. Список инструментов: mcp_list(server: \"\(server.id)\").")
            }
        case .readResource(let uri):
            guard !uri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MCPError("Не указан uri для mcp_read_resource. Список ресурсов: mcp_resources(server: \"\(server.id)\").")
            }
        default:
            break
        }
        let seconds = TimeInterval(min(30_000, max(1_000, timeoutMs))) / 1000
        func runOnce() throws -> ToolResult {
            let (session, entryLock, key) = try acquireSession(server: server, timeout: seconds, defaultCWD: defaultCWD)
            entryLock.lock()
            defer { entryLock.unlock() }
            do {
                switch operation {
                case .tools:
                    return MCPFormat.tools(try session.listTools(), serverID: server.id)
                case .call(let tool, let argumentsJSON):
                    return try session.callTool(name: tool.trimmingCharacters(in: .whitespacesAndNewlines), argumentsJSON: argumentsJSON)
                case .resources:
                    return MCPFormat.resources(try session.listResources(), serverID: server.id)
                case .resourceTemplates:
                    return MCPFormat.resourceTemplates(try session.listResourceTemplates(), serverID: server.id)
                case .prompts:
                    return MCPFormat.prompts(try session.listPrompts(), serverID: server.id)
                case .readResource(let uri):
                    return ToolResult(content: try session.readResource(uri: uri.trimmingCharacters(in: .whitespacesAndNewlines)), isError: false, summary: "")
                }
            } catch {
                dropEntry(key: key, session: session)
                throw error
            }
        }
        do {
            return try runOnce()
        } catch {
            // A crashed stdio session is re-created once and the call retried;
            // HTTP sessions keep no process state, so their errors surface.
            guard !server.isHTTP else { throw error }
            return try runOnce()
        }
    }
}
