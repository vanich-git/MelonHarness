import SwiftUI

struct SettingsMCPTab: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel

    @State private var servers: [MCPServerConfig] = []
    @State private var bundled: [MCPServerConfig] = []
    @State private var loadError: String?

    @State private var showEditor = false
    @State private var showAdvanced = false
    @State private var editingOriginalID: String?
    @State private var serverID = ""
    @State private var serverName = ""
    @State private var serverURL = ""
    @State private var serverCommand = ""
    @State private var serverArguments = ""
    @State private var serverEnvironment = ""
    @State private var serverCwd = ""
    @State private var serverToken = ""
    @State private var serverEnabled = true
    @State private var preservedOAuth: MCPOAuthConfig?

    private var enabledCount: Int {
        servers.filter(\.isEnabled).count
    }

    private var headerSubtitle: String {
        servers.isEmpty ? "stdio и HTTP" : "Включено \(enabledCount) из \(servers.count)"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsTabHeader(
                    icon: "network",
                    title: "MCP-серверы",
                    subtitle: headerSubtitle
                ) {
                    GlassPillButton(title: "Добавить сервер", icon: "plus", kind: .accent, compact: true) {
                        openNewEditor()
                    }
                }
                if let loadError {
                    errorPanel(loadError)
                }
                if showEditor {
                    editorPanel
                }
                connectorsPanel
                importPanel
                serversPanel
                if !bundled.isEmpty {
                    bundledPanel
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .onAppear { reload() }
    }

    private var connectorsPanel: some View {
        SettingsSection(title: "Коннекторы") {
            SettingsBadge(text: "\(MCPConfigImport.presets.count) готовых", color: GlassTheme.secondary)
        } content: {
            VStack(spacing: 10) {
                ForEach(Array(MCPConfigImport.presets.enumerated()), id: \.element.id) { index, preset in
                    if index > 0 {
                        SettingsDivider()
                    }
                    HStack(spacing: 10) {
                        SettingsIconBadge(icon: preset.url == nil ? "terminal.fill" : "globe", size: 28, iconSize: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title)
                                .font(.glass(12.5, .semibold))
                                .foregroundStyle(GlassTheme.text)
                                .lineLimit(1)
                            Text(preset.subtitle)
                                .font(.glass(11))
                                .foregroundStyle(GlassTheme.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(preset.url ?? ([preset.command] + preset.arguments).joined(separator: " "))
                                .font(.glassMono(10))
                                .foregroundStyle(GlassTheme.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 6)
                        if servers.contains(where: { $0.id == preset.id }) {
                            SettingsBadge(text: "Добавлен", color: GlassTheme.green, icon: "checkmark")
                        } else {
                            GlassPillButton(title: "Добавить", icon: "plus", kind: .plain, compact: true) {
                                addConnector(preset)
                            }
                        }
                    }
                }
            }
        }
    }

    private var importPanel: some View {
        SettingsSection(title: "Импорт конфигураций") {
            SettingsBadge(text: "Codex · Claude", color: GlassTheme.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text("Перенесите MCP-серверы из уже настроенных Codex (~/.codex/config.toml) или Claude (~/.claude.json). Существующие серверы с теми же ID пропускаются.")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    GlassPillButton(title: "Импортировать из Codex", icon: "square.and.arrow.down", kind: .plain, compact: true) {
                        importCodex()
                    }
                    GlassPillButton(title: "Импортировать из Claude", icon: "square.and.arrow.down", kind: .plain, compact: true) {
                        importClaude()
                    }
                }
            }
        }
    }

    private func addConnector(_ preset: MCPConnectorPreset) {
        do {
            let server = try model.addMCPConnector(preset)
            reload()
            model.showToast("Коннектор «\(server.displayName)» добавлен", kind: .success)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private func importCodex() {
        do {
            let summary = try model.importMCPFromCodex()
            reload()
            model.showToast("Codex: \(summary.message)", kind: summary.errors.isEmpty ? .success : .info)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private func importClaude() {
        do {
            let summary = try model.importMCPFromClaude()
            reload()
            model.showToast("Claude: \(summary.message)", kind: summary.errors.isEmpty ? .success : .info)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private func errorPanel(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTheme.red)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Не удалось прочитать mcp.json")
                    .font(.glass(12, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Text(message)
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .settingsPanel(cornerRadius: 16)
    }

    private var serversPanel: some View {
        SettingsSection(title: "Серверы") {
            if !servers.isEmpty {
                SettingsBadge(text: "\(servers.count)", color: GlassTheme.secondary, mono: true)
            }
        } content: {
            if servers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Серверов пока нет")
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                    Text("Добавьте stdio-команду или HTTP-адрес — сервер появится у агента.")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
                        if index > 0 {
                            SettingsDivider()
                        }
                        serverRow(server)
                    }
                }
            }
        }
    }

    private func serverRow(_ server: MCPServerConfig) -> some View {
        HStack(spacing: 10) {
            SettingsIconBadge(icon: server.isHTTP ? "globe" : "terminal.fill", size: 30, iconSize: 10.5)
                .opacity(server.isEnabled ? 1 : 0.55)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(server.displayName)
                        .font(.glass(12.5, .semibold))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    if server.oauth != nil {
                        SettingsBadge(text: "OAuth", color: GlassTheme.secondary, mono: true)
                    }
                }
                Text(transportSummary(server))
                    .font(.glassMono(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            GlassToggle(isOn: Binding(
                get: { server.isEnabled },
                set: { setEnabled(server, $0) }
            ))
            .help(server.isEnabled ? "Выключить MCP-сервер" : "Включить MCP-сервер")

            GlassIconButton(icon: "pencil", navigation: .plain, size: 26, iconSize: 10, help: "Изменить MCP-сервер") {
                openEditor(server)
            }
            GlassIconButton(icon: "trash", navigation: .plain, size: 26, iconSize: 9.5, help: "Удалить MCP-сервер") {
                delete(server)
            }
        }
        .opacity(server.isEnabled ? 1 : 0.72)
    }

    private var bundledPanel: some View {
        SettingsSection(title: "Из бандлов") {
            SettingsBadge(text: "только чтение", color: GlassTheme.secondary)
        } content: {
            VStack(spacing: 10) {
                ForEach(Array(bundled.enumerated()), id: \.element.id) { index, server in
                    if index > 0 {
                        SettingsDivider()
                    }
                    HStack(spacing: 10) {
                        SettingsIconBadge(icon: server.isHTTP ? "globe" : "terminal.fill", size: 26, iconSize: 9.5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.displayName)
                                .font(.glass(12, .medium))
                                .foregroundStyle(GlassTheme.text)
                                .lineLimit(1)
                            Text(transportSummary(server))
                                .font(.glassMono(10))
                                .foregroundStyle(GlassTheme.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 4)
                    }
                }
            }
        }
    }

    private var editorPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(editingOriginalID == nil ? "Новый MCP-сервер" : "Изменить MCP-сервер")
                    .font(.glass(13.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Spacer()
                GlassIconButton(icon: "xmark", navigation: .plain, size: 24, iconSize: 9, help: "Закрыть форму") {
                    closeEditor()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "ID сервера")
                SettingsTextFieldBox(placeholder: "filesystem", text: $serverID)
                    .disabled(editingOriginalID != nil)
                    .opacity(editingOriginalID == nil ? 1 : 0.65)
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "Название (необязательно)")
                SettingsTextFieldBox(placeholder: "Filesystem MCP", text: $serverName)
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "URL (HTTP)")
                SettingsTextFieldBox(placeholder: "https://example.com/mcp", text: $serverURL)
            }

            VStack(alignment: .leading, spacing: 6) {
                SettingsFieldLabel(title: "Команда (stdio)")
                SettingsTextFieldBox(placeholder: "npx", text: $serverCommand)
            }

            SettingsDisclosure(
                title: "Дополнительно",
                subtitle: "Аргументы, окружение, токен и папка",
                framed: false,
                isExpanded: $showAdvanced
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsFieldLabel(title: "Аргументы", hint: "По одному аргументу в строке")
                    SettingsTextEditorBox(text: $serverArguments, height: 54)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SettingsFieldLabel(title: "Переменные окружения", hint: "KEY=VALUE, по одной в строке")
                    SettingsTextEditorBox(text: $serverEnvironment, height: 54)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SettingsFieldLabel(title: "Токен Bearer (необязательно)")
                    SettingsTextFieldBox(placeholder: "токен для HTTP-сервера", text: $serverToken)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SettingsFieldLabel(title: "Рабочая папка (необязательно)")
                    SettingsTextFieldBox(placeholder: "~/projects/server", text: $serverCwd)
                }
            }

            HStack(spacing: 10) {
                Text("Включён")
                    .font(.glass(12.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                Spacer(minLength: 8)
                GlassToggle(isOn: $serverEnabled)
            }

            HStack(spacing: 8) {
                GlassPillButton(title: "Сохранить", icon: "checkmark", kind: .accent, compact: true) {
                    saveEditor()
                }
                GlassPillButton(title: "Отмена", kind: .plain, compact: true) {
                    closeEditor()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .settingsPanel(cornerRadius: 16)
    }

    private func transportSummary(_ server: MCPServerConfig) -> String {
        if server.isHTTP {
            return server.url ?? ""
        }
        let args = (server.arguments ?? []).joined(separator: " ")
        return args.isEmpty ? server.command : server.command + " " + args
    }

    private func reload() {
        do {
            servers = try model.mcpFileServers()
            loadError = nil
        } catch {
            servers = []
            loadError = Formatting.errorText(error)
        }
        let fileIDs = Set(servers.map(\.id))
        bundled = model.mcpBundledServers().filter { !fileIDs.contains($0.id) }
    }

    private func setEnabled(_ server: MCPServerConfig, _ enabled: Bool) {
        do {
            try model.setMCPServerEnabled(id: server.id, enabled: enabled)
            reload()
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private func delete(_ server: MCPServerConfig) {
        if editingOriginalID == server.id {
            closeEditor()
        }
        do {
            try model.deleteMCPServer(id: server.id)
            reload()
            model.showToast("MCP-сервер «\(server.displayName)» удалён", kind: .info)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private func openNewEditor() {
        editingOriginalID = nil
        showAdvanced = false
        serverID = ""
        serverName = ""
        serverURL = ""
        serverCommand = ""
        serverArguments = ""
        serverEnvironment = ""
        serverCwd = ""
        serverToken = ""
        serverEnabled = true
        preservedOAuth = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            showEditor = true
        }
    }

    private func openEditor(_ server: MCPServerConfig) {
        editingOriginalID = server.id
        showAdvanced = false
        serverID = server.id
        serverName = server.name ?? ""
        serverURL = server.url ?? ""
        serverCommand = server.command
        serverArguments = (server.arguments ?? []).joined(separator: "\n")
        serverEnvironment = (server.environment ?? [:])
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "\n")
        serverCwd = server.cwd ?? ""
        serverToken = server.token ?? ""
        serverEnabled = server.isEnabled
        preservedOAuth = server.oauth
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            showEditor = true
        }
    }

    private func closeEditor() {
        editingOriginalID = nil
        showAdvanced = false
        serverID = ""
        serverName = ""
        serverURL = ""
        serverCommand = ""
        serverArguments = ""
        serverEnvironment = ""
        serverCwd = ""
        serverToken = ""
        serverEnabled = true
        preservedOAuth = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            showEditor = false
        }
    }

    private func saveEditor() {
        let id = serverID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            model.showToast("Укажите ID MCP-сервера", kind: .error)
            return
        }
        let environment: [String: String]?
        do {
            environment = try parseEnvironment(serverEnvironment)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
            return
        }
        let name = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = serverCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let cwd = serverCwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = serverToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = parseArguments(serverArguments)
        let server = MCPServerConfig(
            id: id,
            name: name.isEmpty ? nil : name,
            command: command,
            arguments: arguments.isEmpty ? nil : arguments,
            environment: environment,
            cwd: cwd.isEmpty ? nil : cwd,
            enabled: serverEnabled,
            url: url.isEmpty ? nil : url,
            token: token.isEmpty ? nil : token,
            oauth: preservedOAuth
        )
        do {
            try model.saveMCPServer(server)
            closeEditor()
            reload()
            model.showToast("MCP-сервер «\(server.displayName)» сохранён", kind: .success)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private func parseArguments(_ raw: String) -> [String] {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func parseEnvironment(_ raw: String) throws -> [String: String]? {
        var environment: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let separator = trimmed.firstIndex(of: "=") else {
                throw MCPError("Переменная окружения должна быть в формате KEY=VALUE: «\(trimmed)»")
            }
            let key = String(trimmed[..<separator]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                throw MCPError("Пустое имя переменной окружения: «\(trimmed)»")
            }
            environment[key] = value
        }
        return environment.isEmpty ? nil : environment
    }
}