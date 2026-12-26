import Foundation
import AppKit

@MainActor
extension AppModel {
    // MARK: MCP server settings

    func mcpFileServers() throws -> [MCPServerConfig] {
        try mcp.fileServers()
    }

    func mcpBundledServers() -> [MCPServerConfig] {
        mcp.bundledServers()
    }

    /// Adds or replaces one server in `mcp.json`.
    func saveMCPServer(_ server: MCPServerConfig) throws {
        try MCPService.validate(server)
        var servers = try mcp.fileServers()
        if let index = servers.firstIndex(where: { $0.id == server.id }) {
            servers[index] = server
        } else {
            servers.append(server)
        }
        try mcp.saveServers(servers)
    }

    func deleteMCPServer(id: String) throws {
        var servers = try mcp.fileServers()
        servers.removeAll { $0.id == id }
        try mcp.saveServers(servers)
        mcp.forgetSecrets(serverID: id)
    }

    func setMCPServerEnabled(id: String, enabled: Bool) throws {
        var servers = try mcp.fileServers()
        guard let index = servers.firstIndex(where: { $0.id == id }) else {
            throw MCPError("MCP-сервер «\(id)» не найден.")
        }
        servers[index].enabled = enabled
        try mcp.saveServers(servers)
    }

    func openMCPConfigurationFile() {
        if !FileManager.default.fileExists(atPath: mcp.fileURL.path) {
            try? mcp.saveServers([])
        }
        if FileManager.default.fileExists(atPath: mcp.fileURL.path) {
            NSWorkspace.shared.open(mcp.fileURL)
        } else {
            showToast("Не удалось создать \(mcp.fileURL.path)", kind: .error)
        }
    }

    // MARK: - Connectors and import

    @discardableResult
    func importMCPServers(_ candidates: [MCPServerConfig]) throws -> MCPImportSummary {
        var existingIDs = Set(try mcp.fileServers().map(\.id))
        var summary = MCPImportSummary()
        for candidate in candidates {
            if existingIDs.contains(candidate.id) {
                summary.skipped += 1
                continue
            }
            do {
                try saveMCPServer(candidate)
                existingIDs.insert(candidate.id)
                summary.added += 1
            } catch {
                summary.errors.append("\(candidate.id): \(Formatting.errorText(error))")
            }
        }
        return summary
    }

    func importMCPFromCodex(path rawPath: String? = nil) throws -> MCPImportSummary {
        let path = rawPath ?? MCPConfigImport.codexConfigPath()
        let expanded = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded) else {
            throw MCPError("Файл конфигурации Codex не найден: \(expanded)")
        }
        let text = try String(contentsOfFile: expanded, encoding: .utf8)
        return try importMCPServers(MCPConfigImport.parseCodexTOML(text))
    }

    func importMCPFromClaude(path rawPath: String? = nil) throws -> MCPImportSummary {
        let path = rawPath ?? MCPConfigImport.claudeConfigPath()
        let expanded = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded) else {
            throw MCPError("Файл конфигурации Claude не найден: \(expanded)")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: expanded))
        return try importMCPServers(try MCPConfigImport.parseClaudeJSON(data))
    }

    func addMCPConnector(_ preset: MCPConnectorPreset) throws -> MCPServerConfig {
        let workspace = activeProject?.path ?? AppModel.defaultWorkspaceDirectory.path
        let server = preset.server(workspacePath: workspace)
        try saveMCPServer(server)
        return server
    }
}
