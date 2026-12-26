import Foundation

/// Connector presets and importers for MCP server configurations from Codex
/// (`~/.codex/config.toml`) and Claude (`~/.claude.json`). Parsing is pure and
/// does not start any servers; imported entries land in `mcp.json`.
struct MCPConnectorPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let command: String
    let arguments: [String]
    let url: String?

    func server(workspacePath: String) -> MCPServerConfig {
        let args = arguments.map { $0 == "{WORKSPACE}" ? workspacePath : $0 }
        return MCPServerConfig(
            id: id,
            name: title,
            command: command,
            arguments: args.isEmpty ? nil : args,
            enabled: true,
            url: url
        )
    }
}

struct MCPImportSummary {
    var added: Int = 0
    var skipped: Int = 0
    var errors: [String] = []

    var message: String {
        var text = "Импортировано MCP-серверов: \(added)"
        if skipped > 0 { text += " · уже были: \(skipped)" }
        if !errors.isEmpty { text += " · ошибок: \(errors.count)" }
        return text
    }
}

enum MCPConfigImport {
    static let presets: [MCPConnectorPreset] = [
        MCPConnectorPreset(
            id: "filesystem",
            title: "Filesystem",
            subtitle: "Файлы рабочей папки проекта",
            command: "npx",
            arguments: ["-y", "@modelcontextprotocol/server-filesystem", "{WORKSPACE}"],
            url: nil
        ),
        MCPConnectorPreset(
            id: "context7",
            title: "Context7",
            subtitle: "Документация библиотек и API",
            command: "",
            arguments: [],
            url: "https://mcp.context7.com/mcp"
        ),
        MCPConnectorPreset(
            id: "sequential-thinking",
            title: "Sequential Thinking",
            subtitle: "Пошаговое рассуждение для сложных задач",
            command: "npx",
            arguments: ["-y", "@modelcontextprotocol/server-sequential-thinking"],
            url: nil
        ),
        MCPConnectorPreset(
            id: "memory",
            title: "Memory",
            subtitle: "Постоянная память агента в графе знаний",
            command: "npx",
            arguments: ["-y", "@modelcontextprotocol/server-memory"],
            url: nil
        ),
        MCPConnectorPreset(
            id: "playwright",
            title: "Playwright",
            subtitle: "Автоматизация браузера через Playwright MCP",
            command: "npx",
            arguments: ["-y", "@playwright/mcp@latest"],
            url: nil
        )
    ]

    static func codexConfigPath() -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".codex/config.toml")
    }

    static func claudeConfigPath() -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".claude.json")
    }

    // MARK: - Codex config.toml

    static func parseCodexTOML(_ text: String) -> [MCPServerConfig] {
        struct Builder {
            var id: String
            var name: String?
            var command: String = ""
            var arguments: [String] = []
            var environment: [String: String] = [:]
            var url: String?
            var enabled: Bool = true
        }
        var builders: [String: Builder] = [:]
        var order: [String] = []
        var currentID: String?
        var envMode = false

        let lines = text.components(separatedBy: .newlines)
        var index = 0
        while index < lines.count {
            let rawLine = lines[index]
            index += 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                if let close = line.firstIndex(of: "]") {
                    let inside = String(line[line.index(after: line.startIndex)..<close])
                    let parts = inside.split(separator: ".").map { unquoteBare(String($0)) }
                    if parts.count >= 2, parts[0] == "mcp_servers" {
                        let id = parts[1]
                        if builders[id] == nil {
                            builders[id] = Builder(id: id)
                            order.append(id)
                        }
                        currentID = id
                        envMode = parts.count >= 3 && parts[2] == "env"
                    } else {
                        currentID = nil
                        envMode = false
                    }
                }
                continue
            }
            guard let currentID, var builder = builders[currentID],
                  let eq = line.firstIndex(of: "=") else { continue }
            let key = unquoteBare(String(line[..<eq]).trimmingCharacters(in: .whitespaces))
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            // Support arrays and inline tables split over several lines.
            while (bracketBalance(value) > 0 || braceBalance(value) > 0), index < lines.count {
                value += "\n" + lines[index]
                index += 1
            }
            if envMode {
                if let parsed = parseTOMLString(value) { builder.environment[key] = parsed }
            } else {
                switch key {
                case "command":
                    builder.command = parseTOMLString(value) ?? ""
                case "args":
                    builder.arguments = parseTOMLArray(value)
                case "env":
                    for (envKey, envValue) in parseTOMLInlineTable(value) {
                        builder.environment[envKey] = envValue
                    }
                case "url":
                    builder.url = parseTOMLString(value)
                case "name":
                    builder.name = parseTOMLString(value)
                case "enabled":
                    builder.enabled = !["false", "0", "no"].contains(value.lowercased())
                default:
                    break
                }
            }
            builders[currentID] = builder
        }

        return order.compactMap { id in
            guard let builder = builders[id] else { return nil }
            let command = builder.command.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = builder.url?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty || !(url ?? "").isEmpty else { return nil }
            return MCPServerConfig(
                id: sanitizeID(id),
                name: builder.name,
                command: command,
                arguments: builder.arguments.isEmpty ? nil : builder.arguments,
                environment: builder.environment.isEmpty ? nil : builder.environment,
                enabled: builder.enabled,
                url: (url?.isEmpty ?? true) ? nil : url
            )
        }
    }

    // MARK: - Claude .claude.json

    static func parseClaudeJSON(_ data: Data) throws -> [MCPServerConfig] {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw MCPError("Claude config не разобран как JSON: \(error.localizedDescription)")
        }
        guard let root = json as? [String: Any] else { return [] }
        var maps: [[String: Any]] = []
        if let servers = root["mcpServers"] as? [String: Any] {
            maps.append(servers)
        }
        if let projects = root["projects"] as? [String: Any] {
            for key in projects.keys.sorted() {
                if let project = projects[key] as? [String: Any],
                   let servers = project["mcpServers"] as? [String: Any] {
                    maps.append(servers)
                }
            }
        }
        var result: [MCPServerConfig] = []
        var usedIDs = Set<String>()
        for map in maps {
            for rawID in map.keys.sorted() {
                guard let entry = map[rawID] as? [String: Any] else { continue }
                let command = ((entry["command"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let url = ((entry["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !command.isEmpty || !url.isEmpty else { continue }
                let arguments = (entry["args"] as? [Any])?.compactMap { $0 as? String }
                var environment: [String: String] = [:]
                if let env = entry["env"] as? [String: Any] {
                    for (key, value) in env {
                        if let text = value as? String {
                            environment[key] = text
                        } else if let number = value as? NSNumber {
                            environment[key] = number.stringValue
                        }
                    }
                }
                var token: String?
                if let headers = entry["headers"] as? [String: Any] {
                    for (key, value) in headers where key.lowercased() == "authorization" {
                        if let text = value as? String {
                            let trimmed = text.replacingOccurrences(of: "Bearer ", with: "", options: [.caseInsensitive]).trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty { token = trimmed }
                        }
                    }
                }
                let baseID = sanitizeID(rawID)
                var id = baseID
                var suffix = 2
                while usedIDs.contains(id) {
                    id = "\(baseID)-\(suffix)"
                    suffix += 1
                }
                usedIDs.insert(id)
                result.append(MCPServerConfig(
                    id: id,
                    name: rawID,
                    command: command,
                    arguments: arguments?.isEmpty == false ? arguments : nil,
                    environment: environment.isEmpty ? nil : environment,
                    enabled: true,
                    url: url.isEmpty ? nil : url,
                    token: token
                ))
            }
        }
        return result
    }

    // MARK: - TOML helpers

    private static func unquoteBare(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") {
            return String(trimmed.dropFirst().dropLast())
        }
        if trimmed.count >= 2, trimmed.hasPrefix("'"), trimmed.hasSuffix("'") {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    private static func parseTOMLString(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("\"") {
            var escaped = false
            var index = text.index(after: text.startIndex)
            while index < text.endIndex {
                let ch = text[index]
                if ch == "\"" && !escaped {
                    let literal = String(text[...index])
                    if let decoded = try? JSONDecoder().decode(String.self, from: Data(literal.utf8)) {
                        return decoded
                    }
                    return String(text[text.index(after: text.startIndex)..<index])
                }
                if ch == "\\" && !escaped {
                    escaped = true
                } else {
                    escaped = false
                }
                index = text.index(after: index)
            }
            return nil
        }
        if text.hasPrefix("'") {
            let rest = text.dropFirst()
            if let close = rest.firstIndex(of: "'") {
                return String(rest[..<close])
            }
            return nil
        }
        if let hash = text.firstIndex(of: "#") {
            return String(text[..<hash]).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    private static func parseTOMLArray(_ raw: String) -> [String] {
        guard let open = raw.firstIndex(of: "["), let close = raw.lastIndex(of: "]"), open < close else { return [] }
        let inner = String(raw[raw.index(after: open)..<close])
        return splitTopLevel(inner, separator: ",").compactMap { parseTOMLString($0) }
    }

    private static func parseTOMLInlineTable(_ raw: String) -> [String: String] {
        guard let open = raw.firstIndex(of: "{"), let close = raw.lastIndex(of: "}"), open < close else { return [:] }
        let inner = String(raw[raw.index(after: open)..<close])
        var result: [String: String] = [:]
        for part in splitTopLevel(inner, separator: ",") {
            guard let eq = firstTopLevelIndex(of: "=", in: part) else { continue }
            let key = unquoteBare(String(part[..<eq]))
            let value = String(part[part.index(after: eq)...])
            if let parsed = parseTOMLString(value) {
                result[key] = parsed
            }
        }
        return result
    }

    private static func splitTopLevel(_ text: String, separator: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var depth = 0
        for ch in text {
            if let active = quote {
                current.append(ch)
                if escaped { escaped = false; continue }
                if ch == "\\" && active == "\"" { escaped = true; continue }
                if ch == active { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                current.append(ch)
                continue
            }
            if ch == "[" || ch == "{" {
                depth += 1
                current.append(ch)
                continue
            }
            if ch == "]" || ch == "}" {
                depth = max(0, depth - 1)
                current.append(ch)
                continue
            }
            if ch == separator && depth == 0 {
                result.append(current)
                current = ""
                continue
            }
            current.append(ch)
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.append(current)
        }
        return result
    }

    private static func firstTopLevelIndex(of target: Character, in text: String) -> String.Index? {
        var quote: Character?
        var escaped = false
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if let active = quote {
                if escaped { escaped = false } else if ch == "\\" && active == "\"" { escaped = true } else if ch == active { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == target {
                return index
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func bracketBalance(_ text: String) -> Int {
        balance(text, open: "[", close: "]")
    }

    private static func braceBalance(_ text: String) -> Int {
        balance(text, open: "{", close: "}")
    }

    private static func balance(_ text: String, open: Character, close: Character) -> Int {
        var depth = 0
        var quote: Character?
        var escaped = false
        for ch in text {
            if let active = quote {
                if escaped { escaped = false } else if ch == "\\" && active == "\"" { escaped = true } else if ch == active { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; continue }
            if ch == open { depth += 1 } else if ch == close { depth -= 1 }
        }
        return depth
    }

    private static func sanitizeID(_ raw: String) -> String {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out = ""
        var lastDash = false
        for scalar in lowered.unicodeScalars {
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._-").contains(scalar)
            if allowed {
                out.unicodeScalars.append(scalar)
                lastDash = false
            } else if !lastDash {
                out.append("-")
                lastDash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return trimmed.isEmpty ? "mcp" : trimmed
    }
}
