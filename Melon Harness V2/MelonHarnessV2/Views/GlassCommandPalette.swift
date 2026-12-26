import SwiftUI
import AppKit

/// Searchable palette of core app actions (⌘K). Keeps the most frequent
/// navigation and maintenance commands one keystroke away without adding
/// clutter to the toolbar.
struct GlassCommandPalette: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var selectedIndex = 0

    private struct PaletteCommand: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let run: (AppModel) -> Void
    }

    private let commands: [PaletteCommand] = [
        PaletteCommand(id: "new-chat", title: "Новый чат", subtitle: "Создать чат", icon: "plus") { $0.newChat() },
        PaletteCommand(id: "open-project", title: "Открыть проект…", subtitle: "Выбрать папку на Mac", icon: "folder") { $0.openProjectPanel() },
        PaletteCommand(id: "settings", title: "Настройки", subtitle: "Подключение, модель, плагины, MCP", icon: "gearshape") { $0.openSettings() },
        PaletteCommand(id: "model", title: "Выбрать модель", subtitle: "Melon API и провайдеры", icon: "sparkles") { $0.openModelPicker(setsDefault: false) },
        PaletteCommand(id: "compact", title: "Сжать контекст", subtitle: "Сводка старых ходов", icon: "arrow.down.right.and.arrow.up.left") { $0.compactActiveThread() },
        PaletteCommand(id: "continue", title: "Продолжить ответ", subtitle: "После обрыва связи или ошибки", icon: "play.fill") { $0.continueLastTurn() },
        PaletteCommand(id: "retry", title: "Повторить запрос", subtitle: "Отправить последний ход заново", icon: "arrow.clockwise") { $0.retryLastTurn() },
        PaletteCommand(id: "history", title: "Показать/скрыть историю", subtitle: "Боковая панель чатов", icon: "sidebar.left") { $0.toggleHistory() },
        PaletteCommand(id: "right-bar", title: "Показать/скрыть правую панель", subtitle: "Файлы, браузер, терминал", icon: "sidebar.right") { $0.toggleRightBar() },
        PaletteCommand(id: "files", title: "Панель «Файлы»", subtitle: "Правая панель", icon: "folder") { $0.openPane(.workspace) },
        PaletteCommand(id: "browser", title: "Панель «Браузер»", subtitle: "Правая панель", icon: "globe") { $0.openPane(.browser) },
        PaletteCommand(id: "changes", title: "Панель «Изменения»", subtitle: "git diff", icon: "plus.forwardslash.minus") { $0.openPane(.changes) },
        PaletteCommand(id: "terminal", title: "Панель «Терминал»", subtitle: "Терминал и Run", icon: "terminal") { $0.openPane(.terminal) },
        PaletteCommand(id: "diag", title: "Экспорт диагностики…", subtitle: "Без секретов", icon: "doc.text") { $0.exportDiagnostics() },
        PaletteCommand(id: "diag-copy", title: "Скопировать диагностику", subtitle: "В буфер обмена", icon: "doc.on.doc") { $0.copyDiagnosticsToPasteboard() },
        PaletteCommand(id: "open-log", title: "Открыть журнал", subtitle: "Ошибки и диагностика приложения", icon: "doc.text") { $0.openLogFile() },
        PaletteCommand(id: "hotkeys", title: "Горячие клавиши", subtitle: "Шпаргалка по сочетаниям", icon: "keyboard") { $0.openHotkeys() },
        PaletteCommand(id: "backup", title: "Резервная копия…", subtitle: "ZIP настроек (можно с паролем)", icon: "square.and.arrow.down") { $0.exportBackupPanel() },
        PaletteCommand(id: "restore", title: "Восстановить из копии…", subtitle: "Проверка архива", icon: "square.and.arrow.up") { $0.restoreBackupPanel() },
        PaletteCommand(id: "check-updates", title: "Проверить обновления", subtitle: "GitHub Releases", icon: "arrow.triangle.2.circlepath") { model in
            Task { await model.appUpdates.check(manual: true) }
        }
    ]

    private var filtered: [PaletteCommand] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return commands }
        return commands.filter { ($0.title + " " + $0.subtitle).lowercased().contains(needle) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GlassTheme.tertiary)
                TextField("Команда или действие…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.glass(14))
                    .foregroundStyle(GlassTheme.text)
                    .focused($searchFocused)
                    .onSubmit { runSelected() }
                    .accessibilityLabel("Поиск команды")
                Text("Esc")
                    .font(.glassMono(10, .medium))
                    .foregroundStyle(GlassTheme.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: 1))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Rectangle().fill(GlassTheme.hairline).frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 2) {
                    if filtered.isEmpty {
                        Text("Ничего не найдено")
                            .font(.glass(12))
                            .foregroundStyle(GlassTheme.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    } else {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, command in
                            Button {
                                run(command)
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.white.opacity(index == selectedIndex ? 0.10 : 0.04))
                                        Image(systemName: command.icon)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(GlassTheme.secondary)
                                    }
                                    .frame(width: 27, height: 27)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(command.title)
                                            .font(.glass(12.5, .semibold))
                                            .foregroundStyle(GlassTheme.text)
                                        Text(command.subtitle)
                                            .font(.glass(11))
                                            .foregroundStyle(GlassTheme.tertiary)
                                    }
                                    Spacer(minLength: 0)
                                    if index == selectedIndex {
                                        Image(systemName: "return")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(GlassTheme.tertiary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(index == selectedIndex ? Color.white.opacity(0.065) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { inside in if inside { selectedIndex = index } }
                            .accessibilityLabel("\(command.title). \(command.subtitle)")
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 330)

            Rectangle().fill(GlassTheme.hairline).frame(height: 0.5)
            HStack(spacing: 8) {
                Text("↑↓ выбрать · Enter выполнить · Esc закрыть")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 560)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(GlassTheme.background.opacity(0.84))
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(GlassTheme.hairlineStrong, lineWidth: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear {
            selectedIndex = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                searchFocused = true
            }
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onExitCommand { dismiss() }
        .onMoveCommand { direction in
            guard !filtered.isEmpty else { return }
            switch direction {
            case .up:
                selectedIndex = (selectedIndex - 1 + filtered.count) % filtered.count
            case .down:
                selectedIndex = (selectedIndex + 1) % filtered.count
            default:
                break
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: selectedIndex)
    }

    private func runSelected() {
        guard !filtered.isEmpty else { return }
        run(filtered[min(selectedIndex, filtered.count - 1)])
    }

    private func run(_ command: PaletteCommand) {
        dismiss()
        DispatchQueue.main.async {
            command.run(model)
        }
    }
}
