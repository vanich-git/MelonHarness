import SwiftUI
import AppKit

/// First-run welcome sheet: connection, model, project and the main hotkeys.
/// Shown only when `config.onboarded == false` and hidden in self-test/demo runs.
struct OnboardingGlassView: View {
    @EnvironmentObject private var model: AppModel
    @State private var apiKey = ""
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GlassTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Добро пожаловать в Melon Harness")
                        .font(.glass(17, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text("Четыре шага до первого чата — всё можно изменить позже в настройках.")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                }
            }

            onboardingCard(icon: "key.fill", title: "1 · Подключение") {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Вставьте API-ключ Melon API или используйте вход по почте в «Настройках → Общие».")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        SecureField("sk-…", text: $apiKey)
                            .textFieldStyle(.plain)
                            .font(.glassMono(11.5))
                            .foregroundStyle(GlassTheme.text)
                            .tint(GlassTheme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .settingsField(cornerRadius: 10)
                            .accessibilityLabel("API-ключ Melon API")
                        GlassPillButton(
                            title: saving ? "Проверяю…" : "Сохранить",
                            icon: "checkmark",
                            kind: .accent,
                            compact: true,
                            isEnabled: !saving && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            saving = true
                            Task {
                                _ = await model.saveIntegration(apiKey: apiKey, baseURL: model.config.baseURL)
                                saving = false
                            }
                        }
                    }
                    if model.connectionState.isConnected {
                        Text("Подключение работает · моделей: \(model.config.models.count)")
                            .font(.glass(10.5))
                            .foregroundStyle(GlassTheme.green)
                    }
                }
            }

            onboardingCard(icon: "sparkles", title: "2 · Модель") {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.currentModel.title)
                            .font(.glass(12.5, .medium))
                            .foregroundStyle(GlassTheme.text)
                        Text("Текущая модель чата. Сменить можно в правом верхнем углу или в «Настройках → Общие».")
                            .font(.glass(11))
                            .foregroundStyle(GlassTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    GlassPillButton(title: "Выбрать", icon: "slider.horizontal.3", kind: .glass, compact: true) {
                        model.completeOnboarding()
                        model.openModelPicker(setsDefault: false)
                    }
                }
            }

            onboardingCard(icon: "folder.fill", title: "3 · Проект") {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.activeWorkspace.name)
                            .font(.glass(12.5, .medium))
                            .foregroundStyle(GlassTheme.text)
                        Text(model.activeWorkspace.path)
                            .font(.glassMono(10))
                            .foregroundStyle(GlassTheme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    GlassPillButton(title: "Открыть проект…", icon: "folder.badge.plus", kind: .glass, compact: true) {
                        model.openProjectPanel()
                    }
                }
            }

            onboardingCard(icon: "keyboard", title: "4 · Горячие клавиши") {
                VStack(alignment: .leading, spacing: 4) {
                    shortcutRow("⌘K", "Командная палитра")
                    shortcutRow("⌘N", "Новый чат")
                    shortcutRow("⌘,", "Настройки")
                    shortcutRow("⌘⇧O", "Открыть проект")
                    shortcutRow("⌘↩", "Отправить сообщение")
                }
                Text("Полный список — «Горячие клавиши» в командной палитре.")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .padding(.top, 2)
            }

            HStack {
                Spacer()
                GlassPillButton(title: "Начать работу", icon: "arrow.right", kind: .accent) {
                    model.completeOnboarding()
                }
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 560)
        .background {
            ZStack {
                GlassPanelBackground(cornerRadius: 22, baseColor: GlassTheme.background)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(GlassTheme.hairlineStrong, lineWidth: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear {
            if apiKey.isEmpty { apiKey = model.config.apiKey }
        }
        .task {
            if apiKey.isEmpty { apiKey = model.config.apiKey }
        }
    }

    private func onboardingCard<Content: View>(icon: String, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(GlassTheme.accent)
                Text(title)
                    .font(.glass(12.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(GlassTheme.surface.opacity(0.6))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(GlassTheme.hairline, lineWidth: 0.5)
        )
    }

    private func shortcutRow(_ keys: String, _ title: String) -> some View {
        HStack(spacing: 8) {
            Text(keys)
                .font(.glassMono(10.5, .semibold))
                .foregroundStyle(GlassTheme.text)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: 0.5))
            Text(title)
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
        }
    }
}

/// Compact cheat sheet opened from the command palette.
struct HotkeyCheatSheetView: View {
    @EnvironmentObject private var model: AppModel

    private let rows: [(String, String)] = [
        ("⌘K", "Командная палитра"),
        ("⌘N", "Новый чат"),
        ("⌘,", "Настройки"),
        ("⌘⇧O", "Открыть проект…"),
        ("⌘0", "Показать или скрыть историю"),
        ("⌥⌘0", "Показать или скрыть правую панель"),
        ("⌘1…5", "Панели: чат, файлы, браузер, изменения, терминал"),
        ("⌘↩", "Отправить сообщение"),
        ("⌘.", "Остановить агента"),
        ("Esc", "Закрыть окно, палитру или поиск")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GlassTheme.accent)
                Text("Горячие клавиши")
                    .font(.glass(16, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.0) { row in
                    HStack(spacing: 10) {
                        Text(row.0)
                            .font(.glassMono(11, .semibold))
                            .foregroundStyle(GlassTheme.text)
                            .frame(width: 74, alignment: .leading)
                            .padding(.vertical, 3)
                            .padding(.horizontal, 7)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.06)))
                        Text(row.1)
                            .font(.glass(12))
                            .foregroundStyle(GlassTheme.secondary)
                        Spacer(minLength: 0)
                    }
                }
            }
            HStack {
                Spacer()
                GlassPillButton(title: "Закрыть", kind: .accent, compact: true) {
                    model.showHotkeys = false
                }
            }
        }
        .padding(20)
        .frame(width: 430)
        .background {
            ZStack {
                GlassPanelBackground(cornerRadius: 20, baseColor: GlassTheme.background)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(GlassTheme.hairlineStrong, lineWidth: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
