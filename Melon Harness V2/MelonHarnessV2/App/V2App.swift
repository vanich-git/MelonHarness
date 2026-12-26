import SwiftUI
import AppKit
import Darwin

@main
enum MelonHarnessV2Launcher {
    static func main() {
        if RunCodeWorker.isWorkerInvocation(CommandLine.arguments) {
            RunCodeWorker.run()
            exit(0)
        }
        let options = LaunchOptions.current
        if options.selfTest {
            // Headless mode: run the smoke test without NSApplication so it
            // works from a terminal that has no WindowServer connection.
            let model = AppModel()
            let semaphore = DispatchSemaphore(value: 0)
            var success = false
            Task { @MainActor in
                success = await model.runSelfTest(baseURL: options.selfTestBaseURL ?? "http://127.0.0.1:8765/v1")
                model.shutdownForTermination()
                semaphore.signal()
            }
            while semaphore.wait(timeout: .now() + 0.02) == .timedOut {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            exit(success ? 0 : 1)
        }
        MelonHarnessV2App.main()
    }
}

struct MelonHarnessV2App: App {
    @StateObject private var model = AppModel()

    init() {
        setvbuf(stdout, nil, _IONBF, 0)
        // One-time repair for windows saved taller than the physical screen
        // by an earlier layout pass (the sidebar list grew the content ideal
        // height). New launches start with the compact default frame.
        let defaults = UserDefaults.standard
        let migrationKey = "MelonHarnessV2.windowFrameReset.v3"
        if !defaults.bool(forKey: migrationKey) {
            defaults.removeObject(forKey: "NSWindow Frame MelonHarnessV2MainWindow")
            defaults.removeObject(forKey: "NSWindow Frame main")
            defaults.set(true, forKey: migrationKey)
        }
    }

    var body: some Scene {
        Window("Melon Harness", id: "main") {
            GlassRootView()
                .environmentObject(model)
                .environmentObject(model.streamingHub)
        }
        .defaultSize(width: 1220, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            HarnessV2Commands(model: model)
        }
    }
}

struct HarnessV2Commands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Новый чат") {
                model.newChat()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Открыть проект…") {
                model.openProjectPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Divider()

            Button("Проверить Melon API") {
                model.testConnectionFromMenu()
            }
        }

        CommandGroup(after: .appInfo) {
            Button("Проверить обновления…") {
                model.openSettings(tab: .general)
                Task { await model.appUpdates.check(manual: true) }
            }
            Divider()
        }

        CommandGroup(replacing: .appSettings) {
            Button("Настройки…") {
                model.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(replacing: .sidebar) {
            Button("Командная палитра…") {
                model.showCommandPalette = true
            }
            .keyboardShortcut("k", modifiers: .command)

            Divider()

            Button(model.historyVisible ? "Скрыть панель" : "Показать панель") {
                model.toggleHistory()
            }
            .keyboardShortcut("0", modifiers: .command)

            Button(model.rightBarVisible ? "Скрыть правую панель" : "Показать правую панель") {
                model.toggleRightBar()
            }
            .keyboardShortcut("0", modifiers: [.command, .option])

            Divider()

            Button("Чат") {
                model.openPane(.chat)
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("Файлы") {
                model.openPane(.workspace)
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(!model.isPluginEnabled(.workspace))

            Button("Браузер") {
                model.openPane(.browser)
            }
            .keyboardShortcut("3", modifiers: .command)
            .disabled(!model.isPluginEnabled(.browser))

            Button("Изменения") {
                model.openPane(.changes)
            }
            .keyboardShortcut("4", modifiers: .command)
            .disabled(!model.isPluginEnabled(.changes))

            Button("Терминал") {
                model.openPane(.terminal)
            }
            .keyboardShortcut("5", modifiers: .command)
            .disabled(!model.isPluginEnabled(.terminal))
        }

        CommandMenu("Чат") {
            Button("Отправить сообщение") {
                model.send()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.canSend)

            Button("Остановить агента") {
                model.stopAgent()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!model.isAgentRunning)

            Divider()

            Button(model.activeThread?.markedUnread == true ? "Отметить прочитанным" : "Отметить непрочитанным") {
                if let id = model.selectedThreadID { model.toggleThreadUnread(id) }
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
            .disabled(model.selectedThreadID == nil)

            Button(model.activeThread?.chatMode == true ? "Обычный режим агента" : "Режим чата") {
                model.toggleChatMode()
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(model.selectedThreadID == nil)

            Button("Боковой чат") {
                model.startSideConversation()
            }
            .disabled(model.selectedThreadID == nil)

            Divider()

            Button("Голосовой ввод") {
                model.toggleVoiceInput()
            }

            Button("Озвучить ответ") {
                model.speakLastAssistant()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button("Остановить озвучку") {
                model.stopSpeaking()
            }
            .disabled(!SpeechOutputService.shared.isSpeaking)

            Divider()

            Button("Очистить диалог") {
                model.clearActiveThread()
            }
            .disabled(model.activeThread?.hasMessages != true)

            Button("Архивировать чат") {
                if let id = model.selectedThreadID {
                    model.archiveThread(id, archived: true)
                }
            }
            .disabled(model.selectedThreadID == nil || model.activeThread?.archived == true)

            Button("Удалить чат") {
                model.requestDeleteThread(model.selectedThreadID)
            }
            .disabled(model.selectedThreadID == nil)

            Divider()

            Button("Экспортировать чат…") {
                model.exportThread(model.selectedThreadID)
            }
            .disabled(model.selectedThreadID == nil)

            Button("Импортировать чат…") {
                model.importThread()
            }

            Button("Импорт диалогов DeepSeek…") {
                model.importDeepSeekChatsFromPanel()
            }
        }

        CommandMenu("Melon API") {
            Button("Открыть настройки") {
                model.openIntegration()
            }

            Button("Проверить подключение") {
                model.testConnectionFromMenu()
            }

            Divider()

            Button("Экспорт диагностики…") {
                model.exportDiagnostics()
            }

            Button("Резервная копия настроек…") {
                model.exportBackupPanel()
            }

            Button("Восстановить из копии…") {
                model.restoreBackupPanel()
            }

            Divider()

            Button("Документация Melon API") {
                model.openExternal("https://melon.su/docs")
            }

            Button("Каталог моделей") {
                model.openExternal("https://melon.su/catalog")
            }

            Button("Личный кабинет") {
                model.openExternal("https://melon.su/dashboard")
            }

            Divider()

            Button("Выбрать модель…") {
                model.openModelPicker(setsDefault: true)
            }
        }
    }
}
