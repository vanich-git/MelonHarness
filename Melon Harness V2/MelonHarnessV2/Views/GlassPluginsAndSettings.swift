import SwiftUI
import AppKit

// MARK: - Plugin manager

struct PluginsGlassView: View {
    @EnvironmentObject private var model: AppModel

    private var enabledCount: Int {
        PluginID.allCases.filter { model.isPluginEnabled($0) }.count
    }

    @State private var skills: [SkillInfo] = []
    @State private var bundles: [InstalledBundle] = []
    @State private var gitBundleURL = ""

    private var bundlesPanel: some View {
        SettingsSection(title: "Бандлы MCP") {
            SettingsBadge(text: "\(bundles.count)", color: GlassTheme.secondary, mono: true)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text("Бандл — папка или архив с bundle.json и MCP-серверами. Можно установить локальную папку, ZIP, HTTPS-архив или Git-репозиторий (https://github.com/owner/repo.git или git+https://…).")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    GlassPillButton(title: "Папка или ZIP…", icon: "folder", kind: .plain, compact: true) {
                        installBundleFromFile()
                    }
                    GlassPillButton(title: "Обновить список", icon: "arrow.clockwise", kind: .plain, compact: true) {
                        reloadBundles()
                    }
                }
                HStack(spacing: 6) {
                    SettingsTextFieldBox(placeholder: "https://github.com/owner/repo.git", text: $gitBundleURL)
                    GlassPillButton(
                        title: "Из Git",
                        icon: "arrow.down",
                        kind: .plain,
                        compact: true,
                        isEnabled: !gitBundleURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        installBundleFromGit()
                    }
                }
                if bundles.isEmpty {
                    Text("Установленных бандлов пока нет")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.tertiary)
                } else {
                    ForEach(Array(bundles.enumerated()), id: \.element.id) { index, bundle in
                        if index > 0 { SettingsDivider() }
                        HStack(alignment: .top, spacing: 8) {
                            SettingsIconBadge(icon: "shippingbox", size: 26, iconSize: 9.5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(bundle.title) · v\(bundle.version)")
                                    .font(.glass(12, .semibold))
                                    .foregroundStyle(GlassTheme.text)
                                    .lineLimit(1)
                                Text("\(bundle.id) · MCP-серверов: \(bundle.serverCount)")
                                    .font(.glassMono(10))
                                    .foregroundStyle(GlassTheme.tertiary)
                                    .lineLimit(1)
                                if let error = bundle.error {
                                    Text(error)
                                        .font(.glass(10.5))
                                        .foregroundStyle(GlassTheme.red)
                                        .lineLimit(2)
                                } else if !bundle.description.isEmpty {
                                    Text(bundle.description)
                                        .font(.glass(11))
                                        .foregroundStyle(GlassTheme.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 4)
                            GlassPillButton(title: "Удалить", kind: .plain, compact: true) {
                                removeBundle(bundle)
                            }
                        }
                    }
                }
            }
        }
    }

    private func reloadBundles() {
        bundles = BundleService(directory: model.dataDirectory).installed()
    }

    private func installBundleFromFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.zip]
        panel.title = "Установить бандл MCP"
        panel.message = "Выберите папку с bundle.json или ZIP-архив бандла"
        panel.prompt = "Установить"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let directory = model.dataDirectory
        Task {
            let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                Result { try BundleService(directory: directory).install(source: url.path, url: nil, sha256: nil) }
            }.value
            switch result {
            case .success(let message):
                reloadBundles()
                model.showToast(Formatting.truncated(message, limit: 180), kind: .success)
            case .failure(let error):
                model.showToast(Formatting.errorText(error), kind: .error)
            }
        }
    }

    private func installBundleFromGit() {
        let raw = gitBundleURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let directory = model.dataDirectory
        Task {
            let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                Result { try BundleService(directory: directory).install(source: nil, url: raw, sha256: nil) }
            }.value
            switch result {
            case .success(let message):
                gitBundleURL = ""
                reloadBundles()
                model.showToast(Formatting.truncated(message, limit: 180), kind: .success)
            case .failure(let error):
                model.showToast(Formatting.errorText(error), kind: .error)
            }
        }
    }

    private func removeBundle(_ bundle: InstalledBundle) {
        do {
            let message = try BundleService(directory: model.dataDirectory).remove(id: bundle.id)
            reloadBundles()
            model.showToast(message, kind: .info)
        } catch {
            model.showToast(Formatting.errorText(error), kind: .error)
        }
    }

    private var skillsPanel: some View {
        SettingsSection(title: "Навыки") {
            GlassPillButton(title: "Установить навык…", icon: "square.and.arrow.down", kind: .plain, compact: true) {
                installSkill()
            }
        } content: {
            if skills.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Навыков пока нет")
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                    Text("Установите папку с SKILL.md или ZIP-архив.")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(skills.enumerated()), id: \.element.id) { index, skill in
                        if index > 0 {
                            SettingsDivider()
                        }
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(GlassTheme.secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(skill.name)
                                    .font(.glassMono(10.5, .medium))
                                    .foregroundStyle(GlassTheme.text)
                                if !skill.description.isEmpty {
                                    Text(skill.description)
                                        .font(.glass(11))
                                        .foregroundStyle(GlassTheme.secondary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 4)
                        }
                    }
                }
            }
        }
        .onAppear { reloadSkills() }
    }

    private func reloadSkills() {
        skills = SkillRegistry.scan(projectRoot: model.activeProject?.url)
    }

    private func installSkill() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.zip]
        panel.title = "Установить навык"
        panel.message = "Выберите папку с SKILL.md или ZIP-архив навыка"
        panel.prompt = "Установить"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                Result { try SkillRegistry.install(from: url) }
            }.value
            switch result {
            case .success(let name):
                reloadSkills()
                model.showToast("Навык «\(name)» установлен", kind: .success)
            case .failure(let error):
                model.showToast(Formatting.errorText(error), kind: .error)
            }
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsTabHeader(
                    icon: "puzzlepiece.extension.fill",
                    title: "Плагины",
                    subtitle: "Включено \(enabledCount) из \(PluginID.allCases.count)"
                )

                SettingsSection(title: "Возможности") {
                    VStack(spacing: 10) {
                        ForEach(Array(PluginID.allCases.enumerated()), id: \.element.id) { index, plugin in
                            if index > 0 {
                                SettingsDivider()
                            }
                            PluginGlassCard(plugin: plugin)
                        }
                    }
                }

                skillsPanel
                bundlesPanel
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .onAppear { reloadBundles() }
    }
}

private struct PluginGlassCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    let plugin: PluginID

    private var enabled: Bool { model.isPluginEnabled(plugin) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SettingsIconBadge(icon: plugin.icon, size: 30, iconSize: 10.5)
                .opacity(enabled ? 1 : 0.6)

            VStack(alignment: .leading, spacing: 2) {
                Text(plugin.title)
                    .font(.glass(12.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                Text(plugin.settingsSummary)
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if plugin.isRequired {
                SettingsBadge(text: "Базовый", color: GlassTheme.secondary, icon: "lock.fill")
            } else {
                GlassToggle(
                    isOn: Binding(
                        get: { model.isPluginEnabled(plugin) },
                        set: { model.setPluginEnabled(plugin, enabled: $0) }
                    )
                )
                .help(enabled ? "Выключить плагин «\(plugin.title)»" : "Включить плагин «\(plugin.title)»")
            }
        }
        .opacity(enabled ? 1 : 0.72)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: enabled)
    }
}

/// Short, plain-language summary shown in Settings instead of the long
/// technical caption from the core manifest.
private extension PluginID {
    var settingsSummary: String {
        switch self {
        case .workspace: return "Файлы проекта: просмотр, поиск, правка и документы"
        case .terminal: return "Команды, фоновые задачи, сборка и тесты"
        case .web: return "Поиск в интернете и чтение страниц"
        case .browser: return "Встроенный браузер и автоматизация страниц"
        case .changes: return "Правки, diff и изолированные ветки git"
        case .melonAPI: return "Модели, стриминг и вызов инструментов"
        case .todo: return "Список задач и расписание запусков"
        case .interaction: return "Вопросы пользователю по ходу задачи"
        case .skills: return "Навыки проекта и загрузка инструкций"
        case .subagents: return "Делегирование задач субагентам и общая доска"
        case .deliverables: return "Показ файлов-результатов пользователю"
        case .pluginManager: return "Управление плагинами и бандлами"
        case .im: return "Локальные IM-чаты и сообщения"
        case .mcp: return "MCP-серверы и их инструменты"
        case .ptc: return "Запуск кода с доступом к инструментам"
        case .lsp: return "Подсказки и навигация по коду"
        case .computerUse: return "Управление окнами, скриншоты и ввод на рабочем столе"
        }
    }
}