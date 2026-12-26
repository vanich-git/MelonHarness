import Foundation
import Darwin
import AppKit
import CoreText

private final class SelfTestConcurrencyProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var peak = 0

    func enter() {
        lock.lock()
        active += 1
        peak = max(peak, active)
        lock.unlock()
    }

    func leave() {
        lock.lock()
        active -= 1
        lock.unlock()
    }

    var peakValue: Int {
        lock.lock()
        defer { lock.unlock() }
        return peak
    }
}

extension AppModel {
    /// Runs the Stagehand-style browser automation against a local HTML page
    /// in the real WKWebView. Launch with `--browser-self-test`.
    func runBrowserSelfTest() async {
        var failures: [String] = []

        func check(_ condition: Bool, _ message: String) {
            if condition {
                print("  ✓ \(message)")
            } else {
                failures.append(message)
                print("  ✗ \(message)")
            }
        }

        func reference(in snapshot: String, named name: String) -> String? {
            for line in snapshot.split(separator: "\n") {
                let text = String(line)
                guard text.hasPrefix("- "), text.contains("«\(name)»") else { continue }
                let rest = text.dropFirst(2)
                if let arrow = rest.range(of: " → ") {
                    return String(rest[..<arrow.lowerBound]).trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }

        print("Melon Harness BROWSER SELF-TEST")
        // Give the window and WebKit a moment to come up.
        try? await Task.sleep(nanoseconds: 400_000_000)
        browser.loadHTMLForAutomation(Self.browserSelfTestHTML)

        let loaded = await browser.runAutomationTool(name: "browser_wait", arguments: ["timeout_ms": 6000])
        check(!loaded.isError, "browser_wait дожидается загрузки страницы")

        let snapshot = await browser.runAutomationTool(name: "browser_snapshot", arguments: [:])
        check(!snapshot.isError && snapshot.content.contains("Привет, Melon"), "browser_snapshot читает текст страницы")
        check(snapshot.content.contains("«Нажать»") && snapshot.content.contains("«Имя»"), "browser_snapshot находит кнопку и поле ввода")

        let buttonRef = reference(in: snapshot.content, named: "Нажать")
        check(buttonRef != nil, "browser_snapshot присваивает кнопке ref")
        if let buttonRef {
            let click = await browser.runAutomationTool(name: "browser_click", arguments: ["ref": buttonRef])
            check(!click.isError, "browser_click нажимает кнопку по ref (\(buttonRef))")
        }
        let afterClick = await browser.runAutomationTool(name: "browser_snapshot", arguments: [:])
        check(afterClick.content.contains("Кнопка нажата"), "После клика текст страницы изменился")

        let typed = await browser.runAutomationTool(
            name: "browser_type",
            arguments: ["selector": "#query", "text": "melon", "submit": true]
        )
        check(!typed.isError, "browser_type вводит текст и отправляет форму")
        let waited = await browser.runAutomationTool(
            name: "browser_wait",
            arguments: ["target": "Форма: melon", "timeout_ms": 4000]
        )
        check(!waited.isError, "browser_wait дожидается текста после отправки формы")

        let pressed = await browser.runAutomationTool(name: "browser_press", arguments: ["key": "Tab"])
        check(!pressed.isError, "browser_press отправляет клавишу")

        let scrolled = await browser.runAutomationTool(name: "browser_scroll", arguments: ["direction": "bottom"])
        check(!scrolled.isError && scrolled.content.contains("Прокрутка выполнена"), "browser_scroll прокручивает страницу")
        let scrolledTop = await browser.runAutomationTool(name: "browser_scroll", arguments: ["direction": "top"])
        check(!scrolledTop.isError, "browser_scroll возвращает страницу наверх")

        let shot = await browser.runAutomationTool(name: "browser_screenshot", arguments: [:])
        check(!shot.isError && shot.content.contains("сохранён"), "browser_screenshot сохраняет PNG")
        if let marker = shot.content.range(of: "сохранён: "),
           let end = shot.content[marker.upperBound...].range(of: " · ") {
            let path = String(shot.content[marker.upperBound..<end.lowerBound])
            check(FileManager.default.fileExists(atPath: path), "PNG скриншота существует на диске (\(path))")
            try? FileManager.default.removeItem(atPath: path)
        }

        // browser_open on a local file, plus deep DOM inside a same-origin iframe.
        let openPage = FileManager.default.temporaryDirectory
            .appendingPathComponent("melon-browser-selftest-\(UUID().uuidString).html")
        let openHTML = """
        <!doctype html><html><head><meta charset="utf-8"><title>Открытие</title></head>
        <body><h1>BROWSER-OPEN-OK</h1><iframe style="width:320px;height:140px" srcdoc='<button id="ib" onclick="this.textContent=&apos;Iframe нажат&apos;">Кнопка в iframe</button>'></iframe></body></html>
        """
        try? openHTML.write(to: openPage, atomically: true, encoding: .utf8)
        let opened = await browser.runAutomationTool(name: "browser_open", arguments: ["url": openPage.absoluteString, "timeout_ms": 5000])
        check(!opened.isError, "browser_open открывает локальную страницу")
        try? await Task.sleep(nanoseconds: 500_000_000)
        let deepSnapshot = await browser.runAutomationTool(name: "browser_snapshot", arguments: [:])
        check(deepSnapshot.content.contains("BROWSER-OPEN-OK"), "browser_snapshot видит текст локальной страницы")
        check(deepSnapshot.content.contains("Кнопка в iframe"), "browser_snapshot видит кнопку в same-origin iframe")
        if let ref = reference(in: deepSnapshot.content, named: "Кнопка в iframe") {
            let clickedIframe = await browser.runAutomationTool(name: "browser_click", arguments: ["ref": ref])
            check(!clickedIframe.isError, "browser_click нажимает кнопку внутри iframe")
            let afterIframe = await browser.runAutomationTool(name: "browser_snapshot", arguments: [:])
            check(afterIframe.content.contains("Iframe нажат"), "Кнопка в iframe меняет текст после клика")
        } else {
            check(false, "browser_snapshot присваивает ref кнопке в iframe")
        }
        try? FileManager.default.removeItem(at: openPage)

        if let screenshotDir = browser.screenshotDirectory {
            check(screenshotDir.path.contains("melon-browser-selftest-store"), "Скриншоты пишутся в каталог store (уважают --store-dir)")
        } else {
            check(false, "У браузера задан каталог скриншотов")
        }

        print(failures.isEmpty ? "BROWSER SELF-TEST PASSED" : "BROWSER SELF-TEST FAILED: \(failures.count)")
        for failure in failures { print("  · \(failure)") }
        exit(failures.isEmpty ? 0 : 1)
    }

    static let browserSelfTestHTML = """
    <!doctype html>
    <html lang="ru">
    <head><meta charset="utf-8"><title>Проверка автоматизации</title></head>
    <body>
      <h1 id="title">Привет, Melon</h1>
      <input id="name" placeholder="Имя">
      <button id="greet" onclick="document.getElementById('title').textContent='Кнопка нажата'">Нажать</button>
      <form id="form" onsubmit="event.preventDefault(); document.getElementById('result').textContent='Форма: ' + document.getElementById('query').value">
        <input id="query" name="q" placeholder="Запрос">
        <button type="submit">Отправить</button>
      </form>
      <div id="result"></div>
      <div style="height: 2400px"></div>
      <p>Нижняя часть страницы</p>
    </body>
    </html>
    """

    /// End-to-end smoke test against a local mock Melon API.
    /// Run with:
    ///   MelonHarness --self-test --self-test-base-url http://127.0.0.1:8765/v1 \
    ///     --project-path /tmp/melon-selftest-project --store-dir /tmp/melon-selftest-store
    func runSelfTest(baseURL: String) async -> Bool {
        var failures: [String] = []
        var totalChecks = 0

        func check(_ condition: Bool, _ message: String) {
            totalChecks += 1
            if condition {
                print("  ✓ \(message)")
            } else {
                failures.append(message)
                print("  ✗ \(message)")
            }
        }

        func json(_ object: [String: Any]) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: object),
                  let text = String(data: data, encoding: .utf8) else { return "{}" }
            return text
        }

        func firstJobID(in text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: "job-[0-9]+") else { return nil }
            let ns = text as NSString
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return ns.substring(with: match.range)
        }

        func firstID(prefix: String, in text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: prefix + "-[a-z0-9]+") else { return nil }
            let ns = text as NSString
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return ns.substring(with: match.range)
        }

        print("Melon Harness SELF-TEST")
        config.baseURL = baseURL
        config.melonBaseURL = baseURL
        config.melonAPIKey = ""
        config.apiKey = "test-key"
        config.toolsEnabled = true
        connectionState = .checking

        let state = await refreshModels(silent: true)
        check(state.isConnected, "Подключение к /models и загрузка каталога")
        if case .connected(let count, _, let fallback) = state {
            check(!fallback && count == 2, "Каталог вернул 2 модели без fallback")
        }
        check(config.models.contains(where: { $0.id == "mock-tool-model" }), "Модель mock-tool-model в каталоге")
        check(config.models.contains(where: { $0.ownedBy == "mock-lab" }), "Провайдер owned_by сохранён")
        config.selectedModel = "mock-tool-model"
        save()

        guard let projectPath = LaunchOptions.current.projectPath,
              FileManager.default.fileExists(atPath: projectPath) else {
            check(false, "Папка проекта для self-test существует")
            print("SELF-TEST FAILED: \(failures.count)")
            return false
        }
        let projectURL = URL(fileURLWithPath: projectPath)
        let target = projectURL.appendingPathComponent("selftest-output.txt")
        try? FileManager.default.removeItem(at: target)

        addProject(at: projectURL, select: true)
        if let project = activeProject {
            newChat(in: project)
        }
        draft = "Создай файл, проверь его и исправь строку. Затем покажи результат."
        send()

        let deadline = Date().addingTimeInterval(35)
        while isAgentRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(!isAgentRunning, "Агент завершил цикл без зависания")

        guard let thread = activeThread else {
            check(false, "Чат создан")
            print("SELF-TEST FAILED: \(failures.count)")
            return false
        }
        let threadID = thread.id
        check(thread.title.contains("Создай файл"), "Заголовок чата сгенерирован из первого сообщения")

        let visible = thread.visibleMessages
        check(visible.first?.role == .user, "Сообщение пользователя сохранено")
        let assistants = visible.filter { $0.role == .assistant }
        let allCalls = assistants.flatMap { $0.toolCalls }
        check(allCalls.contains(where: { $0.name == "write" && !$0.isError }), "write выполнен через канонический инструмент")
        check(allCalls.contains(where: { $0.name == "edit" && !$0.isError }), "edit выполнен через канонический инструмент")
        let shellCalls = allCalls.filter { $0.name == "bash" }
        check(shellCalls.count == 2, "bash вызван дважды")
        check(shellCalls.contains(where: { ($0.result ?? "").contains("Привет от Melon Harness") }), "Первый bash прочитал созданный файл")
        check(shellCalls.contains(where: { ($0.result ?? "").contains("строка 2 — исправлено") }), "Второй bash увидел исправление")
        check(thread.messages.contains(where: { $0.role == .tool && $0.toolCallID != nil }), "Результаты инструментов добавлены в историю для API")
        check(assistants.last?.text.contains("SELF-TEST-MARKER") == true, "Финальный ответ получен и сохранён")
        check(assistants.last?.rounds?.count == 3, "Агент сохраняет три раунда отдельно")
        check(
            (assistants.last?.rounds ?? []).map(\.toolCallCount) == [2, 2, 0],
            "Раунды фиксируют число вызовов инструментов"
        )
        check(assistants.last?.rounds?.first?.text.contains("Сначала создам файл") == true, "Текст раунда сохраняется в своём раунде")
        let agentPresentation = assistants.last?.answerPresentation
        check(
            agentPresentation?.intermediate.count == 1
                && agentPresentation?.intermediate.first?.text.contains("Сначала создам файл") == true
                && agentPresentation?.final?.contains("SELF-TEST-MARKER") == true,
            "Промежуточный ответ раунда отделён от финального"
        )
        check(assistants.last?.isError == false, "В чате нет ошибки")
        check(thread.totalUsage?.total == 490, "Usage суммируется по трём раундам (490)")
        check(thread.totalUsage?.promptTokens == 400, "Prompt tokens суммируются (400)")
        check(thread.totalUsage?.completionTokens == 90, "Completion tokens суммируются (90)")

        let fileContent = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        check(fileContent == "Привет от Melon Harness\nстрока 2 — исправлено\n", "Файл на диске создан и исправлен инструментами")

        // Tool safety, canonical tools and legacy aliases, outside the agent loop.
        let executor = ToolExecutor(root: projectURL) { _ in }
        let escape = await executor.execute(name: "read_file", argumentsJSON: json(["path": "../outside.txt"]))
        check(escape.isError, "Легаси-алиас read_file не выпускает путь за пределы проекта")
        let readBack = await executor.execute(name: "read", argumentsJSON: json(["file_path": "selftest-output.txt"]))
        check(!readBack.isError && readBack.content.contains("исправлено"), "read читает созданный файл")
        let legacyRead = await executor.execute(name: "read_file", argumentsJSON: json(["path": "selftest-output.txt"]))
        check(!legacyRead.isError && legacyRead.content.contains("исправлено"), "Легаси-алиас read_file продолжает работать")
        let search = await executor.execute(name: "grep", argumentsJSON: json(["pattern": "исправлено", "include": "selftest-*.txt"]))
        check(!search.isError && search.content.contains("selftest-output.txt"), "grep находит строку в файле")
        let legacySearch = await executor.execute(name: "search_files", argumentsJSON: json(["pattern": "исправлено", "file_glob": "selftest-*.txt"]))
        check(!legacySearch.isError && legacySearch.content.contains("selftest-output.txt"), "Легаси-алиас search_files продолжает работать")
        let globResult = await executor.execute(name: "glob", argumentsJSON: json(["pattern": "**/*.txt"]))
        check(!globResult.isError && globResult.content.contains("selftest-output.txt"), "glob находит файл по маске **/*.txt")

        // write + apply_patch.
        let writeCheck = await executor.execute(name: "write", argumentsJSON: json(["file_path": "selftest-write.txt", "content": "written by write\n"]))
        check(!writeCheck.isError && ((try? String(contentsOf: projectURL.appendingPathComponent("selftest-write.txt"), encoding: .utf8)) == "written by write\n"), "write создаёт файл с каноническими аргументами")
        let nestedWrite = await executor.execute(name: "write", argumentsJSON: json(["file_path": "selftest-nested/deep/new.txt", "content": "nested\n"]))
        let nestedFile = projectURL.appendingPathComponent("selftest-nested/deep/new.txt")
        check(!nestedWrite.isError && nestedWrite.content.contains("selftest-nested/deep/new.txt") && ((try? String(contentsOf: nestedFile, encoding: .utf8)) == "nested\n"), "write создаёт файл во вложенной несуществующей папке")
        let existingWorkdir = projectURL.appendingPathComponent("selftest-workdir-ok", isDirectory: true)
        try? FileManager.default.createDirectory(at: existingWorkdir, withIntermediateDirectories: true)
        let wrongWorkdir = await executor.execute(name: "bash", argumentsJSON: json(["command": "pwd", "workdir": "missing-a/selftest-workdir-ok", "timeoutMs": 5000]))
        check(wrongWorkdir.isError && wrongWorkdir.content.contains("Рабочая папка не найдена"), "bash не подменяет отсутствующую вложенную папку workdir папкой с тем же именем в корне")
        let bigOutput = await ShellRunner.shell(
            command: "python3 -c \"print('y' * 2500000)\"",
            cwd: projectPath,
            timeout: 10
        )
        check(
            bigOutput.exitCode == 0 && bigOutput.output.count < 2_200_000 && bigOutput.output.contains("вывод сокращён"),
            "ShellRunner ограничивает память на гигантском выводе команды"
        )
        try? FileManager.default.removeItem(at: projectURL.appendingPathComponent("selftest-nested"))
        try? FileManager.default.removeItem(at: existingWorkdir)

        let patchAdd = """
        *** Begin Patch
        *** Add File: selftest-patch.txt
        +alpha
        +beta
        *** End Patch
        """
        let addResult = await executor.execute(name: "apply_patch", argumentsJSON: json(["input": patchAdd]))
        let addedText = (try? String(contentsOf: projectURL.appendingPathComponent("selftest-patch.txt"), encoding: .utf8)) ?? ""
        check(!addResult.isError && addedText == "alpha\nbeta\n", "apply_patch создаёт файл")

        let patchMove = """
        *** Begin Patch
        *** Update File: selftest-patch.txt
        *** Move to: selftest-patch-moved.txt
        @@
         alpha
        -beta
        +gamma
        *** End Patch
        """
        let moveResult = await executor.execute(name: "apply_patch", argumentsJSON: json(["input": patchMove]))
        let oldPatchExists = FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("selftest-patch.txt").path)
        let movedText = (try? String(contentsOf: projectURL.appendingPathComponent("selftest-patch-moved.txt"), encoding: .utf8)) ?? ""
        check(!moveResult.isError && !oldPatchExists && movedText == "alpha\ngamma\n", "apply_patch обновляет и переносит файл")

        let patchDelete = """
        *** Begin Patch
        *** Delete File: selftest-patch-moved.txt
        *** End Patch
        """
        let deleteResult = await executor.execute(name: "apply_patch", argumentsJSON: json(["input": patchDelete]))
        let deletedGone = !FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("selftest-patch-moved.txt").path)
        check(!deleteResult.isError && deletedGone, "apply_patch удаляет файл")

        // str_replace_editor.
        let editorCreate = await executor.execute(name: "str_replace_editor", argumentsJSON: json([
            "command": "create",
            "path": "selftest-editor.txt",
            "file_text": "one\ntwo\nthree\n"
        ]))
        check(!editorCreate.isError, "str_replace_editor создаёт файл")
        let editorView = await executor.execute(name: "str_replace_editor", argumentsJSON: json([
            "command": "view",
            "path": "selftest-editor.txt",
            "view_range": [2, 3]
        ]))
        check(!editorView.isError && editorView.content.contains("2 | two") && editorView.content.contains("3 | three"), "str_replace_editor показывает диапазон строк")
        let editorReplace = await executor.execute(name: "str_replace_editor", argumentsJSON: json([
            "command": "str_replace",
            "path": "selftest-editor.txt",
            "old_str": "two",
            "new_str": "TWO"
        ]))
        check(!editorReplace.isError, "str_replace_editor заменяет текст")
        let editorInsert = await executor.execute(name: "str_replace_editor", argumentsJSON: json([
            "command": "insert",
            "path": "selftest-editor.txt",
            "insert_line": 1,
            "new_str": "inserted"
        ]))
        let editorFinal = (try? String(contentsOf: projectURL.appendingPathComponent("selftest-editor.txt"), encoding: .utf8)) ?? ""
        check(!editorInsert.isError && editorFinal == "one\ninserted\nTWO\nthree\n", "str_replace_editor вставляет строку и сохраняет файл")

        // read_image.
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="
        if let png = Data(base64Encoded: pngBase64) {
            try? png.write(to: projectURL.appendingPathComponent("selftest-pixel.png"))
        }
        let imageResult = await executor.execute(name: "read_image", argumentsJSON: json(["file_path": "selftest-pixel.png"]))
        check(!imageResult.isError && imageResult.content.contains("1×1") && imageResult.content.contains("PNG"), "read_image читает PNG и возвращает размеры")

        // bash, workdir, background jobs.
        let echoResult = await executor.execute(name: "bash", argumentsJSON: json(["command": "echo melon-bash", "timeoutMs": 5000]))
        check(!echoResult.isError && echoResult.content.contains("melon-bash"), "bash выполняет команду в корне проекта")
        let subdir = projectURL.appendingPathComponent("selftest-subdir")
        try? FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
        let cwdResult = await executor.execute(name: "bash", argumentsJSON: json(["command": "pwd", "workdir": "selftest-subdir", "timeoutMs": 5000]))
        check(!cwdResult.isError && cwdResult.content.contains("selftest-subdir"), "bash учитывает workdir внутри проекта")

        let bgStart = await executor.execute(name: "bash", argumentsJSON: json([
            "command": "echo bg-done; sleep 0.1",
            "run_in_background": true,
            "description": "Self-test job"
        ]))
        check(!bgStart.isError && bgStart.content.contains("запущена в фоне"), "bash run_in_background создаёт фоновую задачу")
        if let jobID = firstJobID(in: bgStart.content) {
            let bgOutput = await executor.execute(name: "job_output", argumentsJSON: json(["job_id": jobID, "wait": true, "timeout_ms": 5000]))
            check(!bgOutput.isError && bgOutput.content.contains("bg-done") && bgOutput.content.contains("завершена"), "job_output дожидается вывода фоновой задачи")
            let listResult = await executor.execute(name: "job_list", argumentsJSON: "{}")
            check(!listResult.isError && listResult.content.contains(jobID), "job_list показывает фоновые задачи")
            let jobSnapshots = JobManager.shared.snapshots(outputLimit: 0)
            check(jobSnapshots.contains(where: { $0.id == jobID && !$0.isRunning }), "JobManager отдаёт снимки фоновых задач для верхней панели")
            openJobOutput(jobID)
            check(selectedRightTabKind == .job && selectedRightTab?.refID == jobID && rightBarVisible, "Фоновая задача открывается в правом сайдбаре")
            if let jobTab = rightTabs.first(where: { $0.kind == .job && $0.refID == jobID }) {
                closeRightTab(jobTab.id)
            }
        } else {
            check(false, "Фоновая задача возвращает job_id")
        }

        let killStart = await executor.execute(name: "bash", argumentsJSON: json([
            "command": "sleep 3",
            "run_in_background": true,
            "description": "Self-test kill"
        ]))
        if let killID = firstJobID(in: killStart.content) {
            let killResult = await executor.execute(name: "job_kill", argumentsJSON: json(["job_id": killID, "reason": "self-test"]))
            check(!killResult.isError && killResult.content.contains("Остановка"), "job_kill останавливает фоновую задачу")
            let killedOutput = await executor.execute(name: "job_output", argumentsJSON: json(["job_id": killID, "wait": true, "timeout_ms": 3000]))
            check(!killedOutput.content.contains("выполняется"), "Остановленная задача завершается")
        } else {
            check(false, "job_kill получил job_id")
        }

        let cleanupStart = await executor.execute(name: "bash", argumentsJSON: json([
            "command": "sleep 30",
            "run_in_background": true,
            "description": "Self-test cleanup"
        ]))
        if let cleanupID = firstJobID(in: cleanupStart.content) {
            JobManager.shared.terminateAll()
            let cleanupOutput = await executor.execute(name: "job_output", argumentsJSON: json(["job_id": cleanupID, "wait": true, "timeout_ms": 3000]))
            let cleanupSnapshots = JobManager.shared.snapshots(outputLimit: 0)
            check(
                !cleanupOutput.content.contains("выполняется")
                    && cleanupSnapshots.contains(where: { $0.id == cleanupID && !$0.isRunning }),
                "JobManager.terminateAll завершает фоновые задачи при выходе"
            )
        } else {
            check(false, "Фоновая задача для очистки получила job_id")
        }

        if let base = URL(string: baseURL)?.deletingLastPathComponent() {
            let healthURL = base.appendingPathComponent("health").absoluteString
            let fetched = await executor.execute(name: "web_fetch", argumentsJSON: json(["url": healthURL]))
            check(!fetched.isError && fetched.content.contains("healthy"), "web_fetch получает текстовый ответ")
            let legacyFetched = await executor.execute(name: "fetch_url", argumentsJSON: json(["url": healthURL]))
            check(!legacyFetched.isError && legacyFetched.content.contains("healthy"), "Легаси-алиас fetch_url продолжает работать")
        }

        let sampleHTML = """
        <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fmelon&amp;rut=abc">Example <b>Melon</b></a>
        <a class="result__snippet" href="/x">Fresh &amp; sweet melon page</a>
        """
        let parsedSearch = ToolExecutor.parseDuckDuckGoResults(html: sampleHTML, limit: 5)
        check(parsedSearch.count == 1, "web_search парсер находит результат")
        check(parsedSearch.first?.url == "https://example.com/melon", "web_search парсер декодирует ссылку DuckDuckGo")
        check(parsedSearch.first?.title == "Example Melon", "web_search парсер очищает заголовок")
        check(parsedSearch.first?.snippet == "Fresh & sweet melon page", "web_search парсер читает сниппет")
        check(ToolExecutor.duckDuckGoSearchURL(query: "melon api")?.absoluteString.contains("html.duckduckgo.com") == true, "web_search строит URL DuckDuckGo")
        let sampleLiteHTML = """
        <a rel="nofollow" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Flite&amp;rut=abc" class='result-link'>Lite <b>Melon</b></a>
        <td class='result-snippet'>Lite &amp; sweet snippet</td>
        """
        let liteSearch = ToolExecutor.parseDuckDuckGoLiteResults(html: sampleLiteHTML, limit: 5)
        check(liteSearch.count == 1 && liteSearch.first?.url == "https://example.com/lite" && liteSearch.first?.title == "Lite Melon" && liteSearch.first?.snippet == "Lite & sweet snippet", "web_search парсер Lite-выдачи DuckDuckGo")
        check(ToolExecutor.duckDuckGoLiteSearchURL(query: "melon api")?.absoluteString.contains("lite.duckduckgo.com") == true, "web_search строит URL DuckDuckGo Lite для фолбэка")

        // show_in_browser side effect.
        var openedURL: URL?
        let browserExecutor = ToolExecutor(root: projectURL) { url in
            openedURL = url
        }
        let shown = await browserExecutor.execute(name: "show_in_browser", argumentsJSON: json(["url": "https://melon.su/docs"]))
        check(!shown.isError && openedURL?.absoluteString == "https://melon.su/docs", "show_in_browser передаёт URL в панель браузера")

        // Browser automation (Stagehand) tool surface.
        check(HarnessTools.canonicalNames.contains("stagehand_observe") && HarnessTools.canonicalNames.contains("stagehand_screenshot"), "Канонические инструменты включают Stagehand-автоматизацию")
        let browserClick = await executor.execute(name: "browser_click", argumentsJSON: json(["ref": "e1"]))
        check(browserClick.isError && browserClick.content.contains("только внутри приложения"), "browser_click вне приложения возвращает понятную ошибку")
        let browserClickSummary = HarnessTools.describe(name: "browser_click", argumentsJSON: json(["ref": "e1"]))
        check(browserClickSummary.contains("Клик") && browserClickSummary.contains("e1"), "browser_click описывается в строке активности")
        check(BrowserModel.proxyConfigurations("host:1080").count == 1 && BrowserModel.proxyConfigurations("socks5://127.0.0.1:1080").count == 1 && BrowserModel.proxyConfigurations("http://127.0.0.1:8080").count == 1 && BrowserModel.proxyConfigurations("").isEmpty && BrowserModel.proxyConfigurations("host:notaport").isEmpty, "Прокси браузера разбирает host:port и socks5://host:port")

        // Skills: skills/ discovery, loading and path safety.
        let skillRoot = projectURL.appendingPathComponent("skills/selftest-skill")
        let skillFile = skillRoot.appendingPathComponent("SKILL.md")
        try? FileManager.default.createDirectory(at: skillRoot, withIntermediateDirectories: true)
        let skillText = """
        ---
        name: selftest-skill
        description: Демо-навык для self-test
        ---
        # Selftest Skill
        Use SELF-TEST-SKILL-BODY.
        \(String(repeating: "x", count: 40_000))
        SELF-TEST-SKILL-END
        """
        try? skillText.write(to: skillFile, atomically: true, encoding: .utf8)
        try? "SELF-TEST-SKILL-REFERENCE".write(to: skillRoot.appendingPathComponent("reference.md"), atomically: true, encoding: .utf8)
        let scannedSkills = SkillRegistry.scan(projectRoot: projectURL)
        let demoSkill = scannedSkills.first(where: { $0.name == "selftest-skill" })
        check(demoSkill?.description == "Демо-навык для self-test", "SkillRegistry сканирует skills/ и YAML frontmatter")
        let loadedSkill = await executor.execute(name: "skill", argumentsJSON: json(["name": "selftest-skill"]))
        check(!loadedSkill.isError && loadedSkill.content.contains("SELF-TEST-SKILL-BODY") && loadedSkill.content.contains("SELF-TEST-SKILL-END"), "skill загружает SKILL.md по имени целиком, а не только префикс метаданных")
        let loadedSkillFile = await executor.execute(name: "skill", argumentsJSON: json(["name": "selftest-skill", "file": "reference.md"]))
        check(!loadedSkillFile.isError && loadedSkillFile.content.contains("SELF-TEST-SKILL-REFERENCE"), "skill читает файл внутри папки навыка")
        let escapedSkill = await executor.execute(name: "skill", argumentsJSON: json(["name": "selftest-skill", "file": "../outside.txt"]))
        check(escapedSkill.isError, "skill не выпускает файл за пределы папки навыка")

        // Host tools: todo_write, present, plugin_manager, discovery.
        let todoResult = await handleHostTool(
            name: "todo_write",
            arguments: ["todos": [
                ["content": "Написать тест", "status": "completed"],
                ["content": "Проверить сборку", "status": "in_progress"],
                ["content": "Показать результат", "status": "pending"]
            ]],
            threadID: threadID
        )
        check(!todoResult.isError && activeThread?.todos?.count == 3, "todo_write сохраняет список задач в чат")
        check(activeThread?.todos?.first(where: { $0.status == .inProgress })?.content == "Проверить сборку", "todo_write сохраняет статусы задач")
        let clearTodos = await handleHostTool(name: "todo_write", arguments: ["todos": []], threadID: threadID)
        check(!clearTodos.isError && activeThread?.todos == nil, "todo_write с пустым списком очищает задачи")

        let presentFile = projectURL.appendingPathComponent("selftest-present.txt")
        try? "deliverable\n".write(to: presentFile, atomically: true, encoding: .utf8)
        let presentResult = await handleHostTool(
            name: "present",
            arguments: ["files": [["path": "selftest-present.txt", "description": "Демо-результат"]]],
            threadID: threadID
        )
        check(!presentResult.isError && activeThread?.presentedFiles == ["selftest-present.txt"], "present добавляет файл в результаты чата")
        let presentedURL = presentedFileURL("selftest-present.txt")
        check(presentedURL?.lastPathComponent == "selftest-present.txt", "present находит показанный файл в проекте")
        clearPresentedFiles()
        check(activeThread?.presentedFiles == nil, "presentedFiles очищаются")

        let pluginsResult = await handleHostTool(name: "plugin_manager", arguments: ["action": "list_plugins"], threadID: threadID)
        check(!pluginsResult.isError && pluginsResult.content.contains("workspace") && pluginsResult.content.contains("terminal"), "plugin_manager перечисляет плагины")
        let bundlesResult = await handleHostTool(name: "plugin_manager", arguments: ["action": "list_bundles"], threadID: threadID)
        check(!bundlesResult.isError && bundlesResult.content.contains("melon-core"), "plugin_manager показывает бандл ядра")
        let disableResult = await handleHostTool(name: "plugin_manager", arguments: ["action": "set_plugin", "target": "workspace", "enabled": false], threadID: threadID)
        check(!disableResult.isError && !isPluginEnabled(.workspace), "plugin_manager выключает плагин")
        _ = await handleHostTool(name: "plugin_manager", arguments: ["action": "set_plugin", "target": "workspace", "enabled": true], threadID: threadID)
        check(isPluginEnabled(.workspace), "plugin_manager включает плагин обратно")

        let subModels = await handleHostTool(name: "list_subagent_models", arguments: [:], threadID: threadID)
        check(!subModels.isError && subModels.content.contains("mock-tool-model"), "list_subagent_models показывает каталог моделей")
        let sessions = await handleHostTool(name: "list_session", arguments: [:], threadID: threadID)
        check(!sessions.isError && sessions.content.contains(threadID.uuidString), "list_session показывает локальный чат")
        let workspaces = await handleHostTool(name: "list_workspace", arguments: [:], threadID: threadID)
        check(!workspaces.isError && workspaces.content.contains(projectURL.lastPathComponent), "list_workspace показывает проект")
        let agents = await handleHostTool(name: "list_agents", arguments: [:], threadID: threadID)
        check(!agents.isError && agents.content.contains(threadID.uuidString), "list_agents показывает текущего агента")

        // Subagent runs: separate chat in the right sidebar and in list_agents.
        let fakeRun = SubagentRun(
            parentThreadID: threadID,
            name: "Тест-субагент",
            description: "Проверка субагента",
            prompt: "Ничего не делать",
            modelID: config.selectedModel,
            status: .completed,
            messages: [
                ChatMessage(role: .user, text: "Проверка субагента"),
                ChatMessage(role: .assistant, text: "Готово")
            ]
        )
        subagentRuns.append(fakeRun)
        check(subagents(for: threadID).contains(where: { $0.id == fakeRun.id }), "Субагент привязан к родительскому чату")
        openSubagentChat(fakeRun.id)
        check(selectedRightTabKind == .subagentChat && selectedRightTab?.refID == fakeRun.id.uuidString && rightBarVisible, "Чат субагента открывается в правом сайдбаре")
        let agentsWithSubagent = await handleHostTool(name: "list_agents", arguments: [:], threadID: threadID)
        check(agentsWithSubagent.content.contains("Тест-субагент") && agentsWithSubagent.content.contains("готово"), "list_agents показывает субагента и его статус")
        subagentRuns.removeAll { $0.id == fakeRun.id }
        if let subagentTab = rightTabs.first(where: { $0.kind == .subagentChat && $0.refID == fakeRun.id.uuidString }) {
            closeRightTab(subagentTab.id)
        }

        // Chat archive: list_session filter and archive/delete menu actions.
        let archiveTest = ChatThread(title: "Архивный тест", projectID: selectedProjectID)
        threads.insert(archiveTest, at: 0)
        archiveThread(archiveTest.id, archived: true)
        check(threads.first(where: { $0.id == archiveTest.id })?.archived == true, "archiveThread переносит чат в архив")
        check(!threadsForSelectedProject.contains(where: { $0.id == archiveTest.id }), "Архивный чат скрыт из активного списка")
        check(archivedThreadsForSelectedProject.contains(where: { $0.id == archiveTest.id }), "Архивный чат виден в архиве текущего проекта")
        let archivedList = await handleHostTool(name: "list_session", arguments: ["archived": true], threadID: threadID)
        check(!archivedList.isError && archivedList.content.contains(archiveTest.id.uuidString) && archivedList.content.contains("архив"), "list_session с archived: true показывает архивный чат")
        let activeList = await handleHostTool(name: "list_session", arguments: [:], threadID: threadID)
        check(!activeList.content.contains(archiveTest.id.uuidString) && activeList.content.contains(threadID.uuidString), "list_session по умолчанию скрывает архивные чаты")
        archiveThread(archiveTest.id, archived: false)
        check(threads.first(where: { $0.id == archiveTest.id })?.archived == false, "archiveThread возвращает чат из архива")
        deleteThread(archiveTest.id)
        check(!threads.contains(where: { $0.id == archiveTest.id }), "deleteThread удаляет чат")

        // «Повторить» after a failed/stopped run that already ran tools.
        var retryThread = ChatThread(title: "Проверка повтора", projectID: selectedProjectID)
        retryThread.messages = [
            ChatMessage(role: .user, text: "сделай"),
            ChatMessage(
                role: .assistant,
                text: "частично",
                toolCalls: [
                    ToolCallRecord(id: "call_a", name: "write", arguments: "{}", result: "Файл создан", isError: false)
                ],
                isError: true,
                errorNotice: "Ошибка API"
            ),
            ChatMessage(role: .tool, text: "Файл создан", toolCallID: "call_a", name: "write")
        ]
        threads.insert(retryThread, at: 0)
        selectThread(retryThread.id)
        let trimmedOK = trimFailedTail(threadID: retryThread.id)
        let remaining = threads.first(where: { $0.id == retryThread.id })?.messages ?? []
        check(trimmedOK && remaining.count == 1 && remaining.first?.role == .user, "Повтор после ошибки с инструментами оставляет ход пользователя")
        deleteThread(retryThread.id)

        // Interrupted run recovery: a run cut off by quitting/crashing gets an
        // explicit error card and «Повторить» instead of a silent stop.
        var interrupted = ChatThread(title: "Прерванный ход", projectID: selectedProjectID)
        interrupted.messages = [
            ChatMessage(role: .user, text: "сделай"),
            ChatMessage(
                role: .assistant,
                text: "Начинаю",
                toolCalls: [ToolCallRecord(id: "call_b", name: "glob", arguments: "{}", result: "нет файлов", isError: false)],
                finishedAt: Date()
            ),
            ChatMessage(role: .tool, text: "нет файлов", toolCallID: "call_b", name: "glob")
        ]
        let repairedInterrupted = AppModel.repairInterruptedRun(&interrupted)
        let repairedAssistant = interrupted.messages.first(where: { $0.role == .assistant })
        check(repairedInterrupted && repairedAssistant?.isError == true && repairedAssistant?.errorNotice == AppModel.interruptedRunNotice, "Прерванный при закрытии запрос получает ошибку «Запрос прерван»")
        threads.insert(interrupted, at: 0)
        let interruptedRetry = trimFailedTail(threadID: interrupted.id)
        let interruptedRemaining = threads.first(where: { $0.id == interrupted.id })?.messages ?? []
        threads.removeAll { $0.id == interrupted.id }
        check(interruptedRetry && interruptedRemaining.count == 1 && interruptedRemaining.first?.role == .user, "«Повторить» после прерванного запроса возвращает ход к сообщению пользователя")
        var completed = ChatThread(title: "Завершённый ход", projectID: nil)
        completed.messages = [
            ChatMessage(role: .user, text: "привет"),
            ChatMessage(role: .assistant, text: "готово", usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2), finishedAt: Date())
        ]
        check(!AppModel.repairInterruptedRun(&completed), "Завершённый ответ не помечается прерванным")
        var pendingTool = ChatThread(title: "Незавершённый инструмент", projectID: nil)
        pendingTool.messages = [
            ChatMessage(role: .user, text: "запиши"),
            ChatMessage(role: .assistant, text: "", toolCalls: [ToolCallRecord(id: "call_c", name: "write", arguments: "{}", result: nil)])
        ]
        _ = AppModel.repairInterruptedRun(&pendingTool)
        let pendingAssistant = pendingTool.messages.first(where: { $0.role == .assistant })
        check(pendingAssistant?.isError == true && pendingAssistant?.toolCalls.first?.result?.contains("не завершён") == true, "Незавершённый вызов инструмента помечается при восстановлении")
        var unanswered = ChatThread(title: "Без ответа", projectID: nil)
        unanswered.messages = [ChatMessage(role: .user, text: "успел отправить")]
        _ = AppModel.repairInterruptedRun(&unanswered)
        check(unanswered.messages.count == 2 && unanswered.messages.last?.role == .assistant && unanswered.messages.last?.isError == true, "Чат с неотвеченным сообщением получает карточку прерванного запроса")

        // IM bridge: template, reading, sending and marking read.
        let imFile = dataDirectory.appendingPathComponent("im.json")
        try? FileManager.default.removeItem(at: imFile)
        let imListed = await handleHostTool(name: "im_list", arguments: [:], threadID: threadID)
        check(!imListed.isError && imListed.content.contains("melon") && FileManager.default.fileExists(atPath: imFile.path), "im_list создаёт локальный IM-мост с чатом melon")
        let imReadResult = await handleHostTool(name: "im_read", arguments: ["chat_id": "melon"], threadID: threadID)
        check(!imReadResult.isError && imReadResult.content.contains("непрочитанных: 1") && imReadResult.content.contains("Melon:"), "im_read читает сообщения и непрочитанные")
        let imSendResult = await handleHostTool(name: "im_send", arguments: ["chat_id": "melon", "text": "Привет из self-test"], threadID: threadID)
        check(!imSendResult.isError && imSendResult.content.contains("отправлено"), "im_send добавляет исходящее сообщение")
        let imReadAfterSend = await handleHostTool(name: "im_read", arguments: ["chat_id": "melon"], threadID: threadID)
        check(imReadAfterSend.content.contains("Привет из self-test") && imReadAfterSend.content.contains("Melon Harness:"), "im_read видит отправленное сообщение")
        let imMarked = await handleHostTool(name: "im_mark_read", arguments: ["chat_id": "melon"], threadID: threadID)
        check(!imMarked.isError && imMarked.content.contains("прочитанным"), "im_mark_read отмечает чат прочитанным")
        let imReadAfterMark = await handleHostTool(name: "im_read", arguments: ["chat_id": "melon"], threadID: threadID)
        check(imReadAfterMark.content.contains("непрочитанных: 0"), "im_mark_read снимает непрочитанные")
        let imMissing = await handleHostTool(name: "im_read", arguments: ["chat_id": "nope"], threadID: threadID)
        check(imMissing.isError && imMissing.content.contains("не найден"), "im_read сообщает о неизвестном чате")
        let imCreated = await handleHostTool(name: "im_create", arguments: ["title": "Тест-IM"], threadID: threadID)
        check(!imCreated.isError && imCreated.content.contains("создан") && imCreated.content.contains("Тест-IM"), "im_create создаёт IM-чат в im.json")
        let imCreatedRead = await handleHostTool(name: "im_read", arguments: ["chat_id": "Тест-IM"], threadID: threadID)
        check(!imCreatedRead.isError && imCreatedRead.content.contains("Тест-IM") && imCreatedRead.content.contains("сообщений: 0"), "im_read находит созданный чат по названию")
        let imDeleted = await handleHostTool(name: "im_delete", arguments: ["chat_id": "Тест-IM"], threadID: threadID)
        check(!imDeleted.isError && imDeleted.content.contains("удалён"), "im_delete удаляет IM-чат")
        let imDeletedRead = await handleHostTool(name: "im_read", arguments: ["chat_id": "Тест-IM"], threadID: threadID)
        check(imDeletedRead.isError, "Удалённый IM-чат больше не читается")

        // MCP client: stdio JSON-RPC server described in mcp.json.
        let mcpFile = dataDirectory.appendingPathComponent("mcp.json")
        let mcpScript = dataDirectory.appendingPathComponent("mcp-selftest-server.py")
        try? FileManager.default.removeItem(at: mcpFile)
        let mcpScriptSource = #"""
import json, sys
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)
    method = message.get("method")
    req_id = message.get("id")
    if req_id is None:
        continue
    params = message.get("params") or {}
    if method == "initialize":
        result = {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}, "resources": {}, "prompts": {}}, "serverInfo": {"name": "selftest-mcp", "version": "1.0.0"}}
    elif method == "tools/list":
        result = {"tools": [
            {"name": "echo", "description": "Echo text", "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}}},
            {"name": "add", "description": "Add numbers", "inputSchema": {"type": "object", "properties": {"a": {"type": "number"}, "b": {"type": "number"}}}},
            {"name": "fail", "description": "Fail", "inputSchema": {"type": "object", "properties": {}}}
        ]}
    elif method == "tools/call":
        name = params.get("name")
        arguments = params.get("arguments") or {}
        if name == "echo":
            result = {"content": [{"type": "text", "text": "echo: " + str(arguments.get("text", ""))}], "isError": False}
        elif name == "add":
            total = float(arguments.get("a", 0)) + float(arguments.get("b", 0))
            result = {"content": [{"type": "text", "text": "sum: " + str(int(total))}], "isError": False}
        elif name == "fail":
            result = {"content": [{"type": "text", "text": "mock failure"}], "isError": True}
        else:
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": req_id, "error": {"code": -32602, "message": "unknown tool"}}) + "\n")
            sys.stdout.flush()
            continue
    elif method == "prompts/list":
        result = {"prompts": [{"name": "mock-prompt", "description": "Mock prompt", "arguments": [{"name": "topic", "required": False}]}]}
    elif method == "resources/list":
        result = {"resources": [{"uri": "mock://hello", "name": "Hello", "mimeType": "text/plain"}]}
    elif method == "resources/read":
        result = {"contents": [{"uri": params.get("uri"), "mimeType": "text/plain", "text": "hello from selftest MCP"}]}
    else:
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": req_id, "error": {"code": -32601, "message": "method not found"}}) + "\n")
        sys.stdout.flush()
        continue
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": req_id, "result": result}) + "\n")
    sys.stdout.flush()
"""#
        try? mcpScriptSource.write(to: mcpScript, atomically: true, encoding: .utf8)
        let mcpConfig = json(["servers": [["id": "mock", "name": "Mock MCP", "command": "python3", "args": [mcpScript.path]]]])
        try? mcpConfig.write(to: mcpFile, atomically: true, encoding: .utf8)
        let mcpListResult = await handleHostTool(name: "mcp_list", arguments: [:], threadID: threadID)
        check(!mcpListResult.isError && mcpListResult.content.contains("mock") && mcpListResult.content.contains("echo") && mcpListResult.content.contains("add"), "mcp_list показывает сервер и его инструменты")
        check(!mcpListResult.isError && mcpListResult.content.contains("mock-prompt"), "mcp_list показывает промпты stdio-сервера")
        let mcpEcho = await handleHostTool(name: "mcp_call", arguments: ["server": "mock", "tool": "echo", "arguments": ["text": "привет"]], threadID: threadID)
        check(!mcpEcho.isError && mcpEcho.content.contains("echo: привет"), "mcp_call вызывает инструмент MCP-сервера")
        let mcpAdd = await handleHostTool(name: "mcp_call", arguments: ["server": "mock", "tool": "add", "arguments": ["a": 2, "b": 3]], threadID: threadID)
        check(!mcpAdd.isError && mcpAdd.content.contains("sum: 5"), "mcp_call передаёт аргументы и получает результат")
        let mcpFail = await handleHostTool(name: "mcp_call", arguments: ["server": "mock", "tool": "fail"], threadID: threadID)
        check(mcpFail.isError && mcpFail.content.contains("mock failure"), "mcp_call возвращает isError инструмента MCP")
        let mcpMissing = await handleHostTool(name: "mcp_call", arguments: ["server": "nope", "tool": "echo"], threadID: threadID)
        check(mcpMissing.isError && mcpMissing.content.contains("не найден"), "mcp_call сообщает о неизвестном сервере")
        let mcpResourcesResult = await handleHostTool(name: "mcp_resources", arguments: ["server": "mock"], threadID: threadID)
        check(!mcpResourcesResult.isError && mcpResourcesResult.content.contains("mock://hello"), "mcp_resources показывает ресурсы сервера")
        let mcpReadResult = await handleHostTool(name: "mcp_read_resource", arguments: ["server": "mock", "uri": "mock://hello"], threadID: threadID)
        check(!mcpReadResult.isError && mcpReadResult.content.contains("hello from selftest MCP"), "mcp_read_resource читает ресурс MCP-сервера")

        // MCP stdio reconnect: a server that crashes on the first tools/call is
        // restarted and the call is retried once.
        let flakyState = dataDirectory.appendingPathComponent("mcp-flaky-state.txt")
        let flakyScript = dataDirectory.appendingPathComponent("mcp-flaky-server.py")
        try? FileManager.default.removeItem(at: flakyState)
        let flakyScriptSource = #"""
import json, os, sys
state = sys.argv[1]
first = not os.path.exists(state)
with open(state, "w") as f:
    f.write("started\n")
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)
    method = message.get("method")
    req_id = message.get("id")
    if req_id is None:
        continue
    if method == "initialize":
        result = {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "flaky-mcp", "version": "1.0.0"}}
    elif method == "tools/list":
        result = {"tools": [{"name": "echo", "description": "Echo", "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}}}]}
    elif method == "tools/call":
        if first:
            sys.exit(1)
        result = {"content": [{"type": "text", "text": "restarted: ok"}], "isError": False}
    else:
        result = {}
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": req_id, "result": result}) + "\n")
    sys.stdout.flush()
"""#
        try? flakyScriptSource.write(to: flakyScript, atomically: true, encoding: .utf8)
        let flakyConfig = json(["servers": [["id": "flaky", "command": "python3", "args": [flakyScript.path, flakyState.path]]]])
        try? flakyConfig.write(to: mcpFile, atomically: true, encoding: .utf8)
        let flakyCall = await handleHostTool(name: "mcp_call", arguments: ["server": "flaky", "tool": "echo", "arguments": ["text": "ok"]], threadID: threadID)
        check(!flakyCall.isError && flakyCall.content.contains("restarted: ok"), "MCP stdio: упавший сервер перезапускается и повторяет вызов")

        // PTC run_code: JavaScriptCore with callTool bridge.
        let ptcMath = await executor.execute(name: "run_code", argumentsJSON: json(["code": "1 + 2"]))
        check(!ptcMath.isError && ptcMath.content.contains("Результат: 3"), "run_code выполняет JavaScript и возвращает результат")
        let ptcLog = await executor.execute(name: "run_code", argumentsJSON: json(["code": "console.log('привет', 42);"]))
        check(!ptcLog.isError && ptcLog.content.contains("console.log:") && ptcLog.content.contains("привет 42"), "run_code собирает console.log")
        let ptcReturn = await executor.execute(name: "run_code", argumentsJSON: json(["code": "return 5 * 5;"]))
        check(!ptcReturn.isError && ptcReturn.content.contains("Результат: 25"), "run_code поддерживает top-level return")
        let ptcCode = "const w = callTool('write', {file_path: 'selftest-ptc.txt', content: 'PTC-строка\\n'}); if (w.isError) throw new Error(w.content); const r = callTool('read', {file_path: 'selftest-ptc.txt'}); console.log(r.content.trim()); 'готово';"
        let ptcCall = await executor.execute(name: "run_code", argumentsJSON: json(["code": ptcCode]))
        check(!ptcCall.isError && ptcCall.content.contains("PTC-строка") && ptcCall.content.contains("Результат: готово"), "run_code вызывает инструменты через callTool")
        let ptcErr = await executor.execute(name: "run_code", argumentsJSON: json(["code": "const r = callTool('read', {file_path: 'nope-нет.txt'}); r.isError;"]))
        check(!ptcErr.isError && ptcErr.content.contains("Результат: true"), "run_code возвращает isError инструмента")
        let ptcFilteredExecutor = ToolExecutor(root: projectURL, openBrowser: { _ in }, allowedNames: ["read"])
        let ptcFiltered = await ptcFilteredExecutor.execute(name: "run_code", argumentsJSON: json(["code": "const r = callTool('write', {file_path: 'selftest-ptc-filtered.txt', content: 'x'}); r.isError;"]))
        check(!ptcFiltered.isError && ptcFiltered.content.contains("Результат: true"), "run_code уважает фильтр доступных инструментов")
        let ptcReadOnlyExecutor = ToolExecutor(root: projectURL, accessMode: .readOnly, openBrowser: { _ in })
        let ptcReadOnly = await ptcReadOnlyExecutor.execute(name: "run_code", argumentsJSON: json(["code": "const r = callTool('write', {file_path: 'selftest-ptc-ro.txt', content: 'x'}); r.isError;"]))
        check(!ptcReadOnly.isError && ptcReadOnly.content.contains("Результат: true"), "run_code уважает режим «Только чтение»")
        let ptcNested = await executor.execute(name: "run_code", argumentsJSON: json(["code": "const r = callTool('run_code', {code: '1'}); r.content;"]))
        check(!ptcNested.isError && ptcNested.content.contains("Вложенный run_code"), "run_code запрещает вложенный вызов")
        let ptcThrow = await executor.execute(name: "run_code", argumentsJSON: json(["code": "throw new Error('бум');"]))
        check(ptcThrow.isError && ptcThrow.content.contains("бум"), "run_code сообщает об ошибке JavaScript")

        // pwsh: a stub in PATH proves the success branch; without pwsh the error is clear.
        let pwshStubDir = projectURL.appendingPathComponent("selftest-bin", isDirectory: true)
        try? FileManager.default.removeItem(at: pwshStubDir)
        try? FileManager.default.createDirectory(at: pwshStubDir, withIntermediateDirectories: true)
        let pwshStub = pwshStubDir.appendingPathComponent("pwsh")
        try? "#!/bin/zsh\nfor last; do :; done\neval \"$last\"\n".write(to: pwshStub, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pwshStub.path)
        let savedPath = getenv("PATH").map { String(cString: $0) } ?? ""
        setenv("PATH", pwshStubDir.path + ":" + savedPath, 1)
        let pwshStubResult = await executor.execute(name: "pwsh", argumentsJSON: json(["command": "echo melon-pwsh"]))
        check(!pwshStubResult.isError && pwshStubResult.content.contains("melon-pwsh"), "pwsh выполняет команду PowerShell")
        setenv("PATH", savedPath, 1)
        try? FileManager.default.removeItem(at: pwshStub)
        let systemPwsh = (savedPath.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]).contains {
            FileManager.default.isExecutableFile(atPath: $0 + "/pwsh")
        }
        let pwshMissingResult = await executor.execute(name: "pwsh", argumentsJSON: json(["command": "echo melon-pwsh"]))
        if systemPwsh {
            check(!pwshMissingResult.isError && pwshMissingResult.content.contains("melon-pwsh"), "pwsh установлен в системе и выполняет команду")
        } else {
            check(pwshMissingResult.isError && pwshMissingResult.content.contains("pwsh не установлен"), "pwsh сообщает, что PowerShell не установлен")
        }

        // Shared team tasks board.
        let teamFile = dataDirectory.appendingPathComponent("team_tasks.json")
        try? FileManager.default.removeItem(at: teamFile)
        let teamA = await handleHostTool(name: "team_tasks", arguments: ["action": "create", "title": "Проверить сборку", "description": "Прогнать build и self-test", "owner": "agent-a"], threadID: threadID)
        check(!teamA.isError && teamA.content.contains("Создана задача"), "team_tasks создаёт общую задачу")
        let teamB = await handleHostTool(name: "team_tasks", arguments: ["action": "create", "title": "Вторая задача"], threadID: threadID)
        check(!teamB.isError, "team_tasks создаёт вторую задачу")
        let teamID = firstID(prefix: "task", in: teamA.content) ?? ""
        let teamList = await handleHostTool(name: "team_tasks", arguments: ["action": "list"], threadID: threadID)
        check(!teamList.isError && teamList.content.contains("Проверить сборку") && teamList.content.contains("Вторая задача"), "team_tasks показывает общие задачи")
        let teamClaim = await handleHostTool(name: "team_tasks", arguments: ["action": "claim", "id": teamID, "owner": "agent-b"], threadID: threadID)
        check(!teamClaim.isError && teamClaim.content.contains("agent-b") && teamClaim.content.contains("in_progress"), "team_tasks claim назначает исполнителя")
        let teamDone = await handleHostTool(name: "team_tasks", arguments: ["action": "update", "id": teamID, "status": "completed"], threadID: threadID)
        check(!teamDone.isError && teamDone.content.contains("completed"), "team_tasks update меняет статус")
        let teamFiltered = await handleHostTool(name: "team_tasks", arguments: ["action": "list", "status": "completed"], threadID: threadID)
        check(teamFiltered.content.contains("Проверить сборку") && !teamFiltered.content.contains("Вторая задача"), "team_tasks фильтрует по статусу")
        let teamBadStatus = await handleHostTool(name: "team_tasks", arguments: ["action": "create", "title": "Плохой статус", "status": "wrong"], threadID: threadID)
        check(teamBadStatus.isError && teamBadStatus.content.contains("Неизвестный статус"), "team_tasks проверяет статус")
        let teamMissing = await handleHostTool(name: "team_tasks", arguments: ["action": "update", "id": "task-nope", "status": "pending"], threadID: threadID)
        check(teamMissing.isError && teamMissing.content.contains("не найдена"), "team_tasks сообщает о неизвестной задаче")
        let teamReloaded = (try? TeamTaskService(directory: dataDirectory).all()) ?? []
        let teamReloadedA = teamReloaded.first(where: { $0.id == teamID })
        let teamPerms = ((try? FileManager.default.attributesOfItem(atPath: teamFile.path))?[.posixPermissions] as? NSNumber)?.intValue
        check(teamReloaded.count == 2 && teamReloadedA?.status == "completed" && teamReloadedA?.owner == "agent-b" && teamPerms == 0o600, "team_tasks сохраняет доску в team_tasks.json с правами 600")

        // Interval schedules.
        let scheduleFile = dataDirectory.appendingPathComponent("schedules.json")
        try? FileManager.default.removeItem(at: scheduleFile)
        let scheduleCreated = await handleHostTool(name: "schedule_create", arguments: ["title": "Утренняя сводка", "prompt": "Собери отчёт", "every_minutes": 15], threadID: threadID)
        check(!scheduleCreated.isError && scheduleCreated.content.contains("Расписание создано") && scheduleCreated.content.contains("каждые 15 мин"), "schedule_create создаёт расписание")
        let scheduleID = firstID(prefix: "sched", in: scheduleCreated.content) ?? ""
        let scheduleService = ScheduleService(directory: dataDirectory)
        let storedSchedule = ((try? scheduleService.all()) ?? []).first(where: { $0.id == scheduleID })
        let scheduleProjectName = projects.first(where: { $0.id == thread.projectID })?.name ?? ""
        let scheduleListed = await handleHostTool(name: "schedule_list", arguments: [:], threadID: threadID)
        check(!scheduleListed.isError && scheduleListed.content.contains("Утренняя сводка") && scheduleListed.content.contains("проект «\(scheduleProjectName)»"), "schedule_list показывает расписание в проекте чата")
        check(storedSchedule?.projectID == thread.projectID, "schedule_create без project_id привязывает расписание к проекту текущего чата")
        let scheduleDefault = await handleHostTool(name: "schedule_create", arguments: ["title": "В рабочей области", "prompt": "Собери отчёт в рабочей области", "every_minutes": 60, "project_id": "default"], threadID: threadID)
        let defaultScheduleID = firstID(prefix: "sched", in: scheduleDefault.content) ?? ""
        let storedDefaultSchedule = ((try? scheduleService.all()) ?? []).first(where: { $0.id == defaultScheduleID })
        check(!scheduleDefault.isError && scheduleDefault.content.contains("рабочая область по умолчанию") && storedDefaultSchedule?.projectID == nil, "schedule_create принимает project_id: default и привязывает расписание к рабочей области")
        if !defaultScheduleID.isEmpty {
            _ = await handleHostTool(name: "schedule_delete", arguments: ["id": defaultScheduleID], threadID: threadID)
        }
        if let storedSchedule {
            check(storedSchedule.everyMinutes == 15 && abs(storedSchedule.nextRunAt.timeIntervalSince(storedSchedule.createdAt) - 900) < 2, "Расписание считает следующее срабатывание через интервал")
            let dueLater = (try? scheduleService.due(now: storedSchedule.nextRunAt.addingTimeInterval(1))) ?? []
            let dueNow = (try? scheduleService.due(now: storedSchedule.createdAt)) ?? []
            check(dueLater.count == 1 && dueNow.isEmpty, "Расписание определяет просроченный запуск")
            if let marked = try? scheduleService.markRun(id: storedSchedule.id, at: storedSchedule.nextRunAt.addingTimeInterval(1)) {
                let last = marked.lastRunAt
                check(last != nil && abs(marked.nextRunAt.timeIntervalSince(last ?? Date()) - 900) < 2, "Отметка запуска сдвигает следующее срабатывание")
            } else {
                check(false, "Отметка запуска сдвигает следующее срабатывание")
            }
        } else {
            check(false, "Расписание сохранено в schedules.json")
        }
        let scheduleBad = await handleHostTool(name: "schedule_create", arguments: ["title": "Плохое", "prompt": "x", "every_minutes": 0], threadID: threadID)
        check(scheduleBad.isError && scheduleBad.content.contains("every_minutes"), "schedule_create проверяет интервал")
        let scheduleDeleted = await handleHostTool(name: "schedule_delete", arguments: ["id": scheduleID], threadID: threadID)
        check(!scheduleDeleted.isError && scheduleDeleted.content.contains("удалено"), "schedule_delete удаляет расписание")
        let scheduleMissing = await handleHostTool(name: "schedule_delete", arguments: ["id": "sched-nope"], threadID: threadID)
        check(scheduleMissing.isError && scheduleMissing.content.contains("не найдено"), "schedule_delete сообщает о неизвестном расписании")

        // Office documents: fixtures packed with the system zip.
        func makeOfficeZip(folder: String, entries: [String: String], zipName: String, binaryEntries: [String: Data] = [:]) -> Bool {
            let base = projectURL.appendingPathComponent(folder)
            try? FileManager.default.removeItem(at: base)
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            for (name, text) in entries {
                let url = base.appendingPathComponent(name)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
            for (name, data) in binaryEntries {
                let url = base.appendingPathComponent(name)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            let zipURL = projectURL.appendingPathComponent(zipName)
            try? FileManager.default.removeItem(at: zipURL)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.arguments = ["-q", "-r", zipURL.path, "."]
            process.currentDirectoryURL = base
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }
        let docxBuilt = makeOfficeZip(folder: "selftest-office-docx", entries: [
            "word/document.xml": "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Привет из Word</w:t></w:r></w:p><w:p><w:r><w:t>Вторая строка &amp; амперсанд</w:t></w:r></w:p></w:body></w:document>"
        ], zipName: "selftest-doc.docx")
        let xlsxBuilt = makeOfficeZip(folder: "selftest-office-xlsx", entries: [
            "xl/sharedStrings.xml": "<sst><si><t>Название</t></si><si><t>Яблоко</t></si></sst>",
            "xl/workbook.xml": "<workbook><sheets><sheet name=\"Данные\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>",
            "xl/worksheets/sheet1.xml": "<worksheet><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"s\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>42</v></c><c r=\"B2\" t=\"inlineStr\"><is><t>inline-текст</t></is></c></row></sheetData></worksheet>"
        ], zipName: "selftest-sheet.xlsx")
        let pptxBuilt = makeOfficeZip(folder: "selftest-office-pptx", entries: [
            "ppt/slides/slide1.xml": "<p:sld><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Слайд привет</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>",
            "ppt/slides/slide2.xml": "<p:sld><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Второй слайд</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"
        ], zipName: "selftest-slides.pptx")
        check(docxBuilt && xlsxBuilt && pptxBuilt, "Офисные фикстуры собраны через zip")
        if docxBuilt {
            let docResult = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-doc.docx"]))
            check(!docResult.isError && docResult.content.contains("Привет из Word") && docResult.content.contains("Вторая строка & амперсанд"), "office_read читает .docx")
        }
        if xlsxBuilt {
            let sheetResult = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-sheet.xlsx"]))
            check(!sheetResult.isError && sheetResult.content.contains("Лист «Данные»") && sheetResult.content.contains("Название | Яблоко") && sheetResult.content.contains("42 | inline-текст"), "office_read читает .xlsx")
        }
        if pptxBuilt {
            let slidesResult = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-slides.pptx"]))
            check(!slidesResult.isError && slidesResult.content.contains("Слайд 1:") && slidesResult.content.contains("Слайд привет") && slidesResult.content.contains("Второй слайд"), "office_read читает .pptx")
        }
        let txtWrite = await executor.execute(name: "write", argumentsJSON: json(["file_path": "selftest-plain.txt", "content": "plain\n"]))
        let officeUnsupported = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-plain.txt"]))
        check(!txtWrite.isError && officeUnsupported.isError && officeUnsupported.content.contains("поддерживаются только .docx"), "office_read отклоняет неподдерживаемый формат")

        // run_code hard timeout: infinite JavaScript is stopped by killing the worker.
        let ptcDeadlineResult = await executor.execute(name: "run_code", argumentsJSON: json(["code": "while (true) {}", "timeout_ms": 300]))
        check(ptcDeadlineResult.isError && ptcDeadlineResult.content.contains("Таймаут run_code"), "run_code останавливает бесконечный JavaScript по таймауту")

        // LSP: mock stdio server with Content-Length framing.
        let lspFile = dataDirectory.appendingPathComponent("lsp.json")
        let lspScript = dataDirectory.appendingPathComponent("lsp-selftest-server.py")
        try? FileManager.default.removeItem(at: lspFile)
        let lspScriptSource = #"""
import sys, json
inp = sys.stdin.buffer
out = sys.stdout.buffer
def read_message():
    headers = {}
    while True:
        line = inp.readline()
        if not line:
            return None
        line = line.decode("utf-8", "replace").strip()
        if line == "":
            break
        if ":" in line:
            k, v = line.split(":", 1)
            headers[k.strip().lower()] = v.strip()
    length = int(headers.get("content-length", "0") or "0")
    if length <= 0:
        return None
    data = inp.read(length)
    try:
        return json.loads(data.decode("utf-8"))
    except Exception:
        return None
def send(obj):
    data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    out.write(("Content-Length: %d\r\n\r\n" % len(data)).encode("ascii"))
    out.write(data)
    out.flush()
while True:
    msg = read_message()
    if msg is None:
        break
    method = msg.get("method")
    req_id = msg.get("id")
    params = msg.get("params") or {}
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": req_id, "result": {"capabilities": {"hoverProvider": True, "textDocumentSync": 1}}})
    elif method == "textDocument/didOpen":
        uri = ((params.get("textDocument") or {}).get("uri") or "")
        send({"jsonrpc": "2.0", "method": "textDocument/publishDiagnostics", "params": {"uri": uri, "diagnostics": [{"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 5}}, "severity": 2, "source": "mock-lsp", "message": "mock warning"}]}})
    elif method == "textDocument/hover":
        line = ((params.get("position") or {}).get("line") or 0)
        send({"jsonrpc": "2.0", "id": req_id, "result": {"contents": {"kind": "markdown", "value": "**mock hover** line " + str(line)}}})
    elif method == "textDocument/definition":
        uri = ((params.get("textDocument") or {}).get("uri") or "")
        send({"jsonrpc": "2.0", "id": req_id, "result": [{"uri": uri, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 3}}}]})
    elif method == "textDocument/documentSymbol":
        symbol_range = {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 10}}
        send({"jsonrpc": "2.0", "id": req_id, "result": [{"name": "mockSymbol", "kind": 12, "range": symbol_range, "selectionRange": symbol_range}]})
    elif method == "textDocument/completion":
        send({"jsonrpc": "2.0", "id": req_id, "result": {"isIncomplete": False, "items": [{"label": "mockCompletion", "kind": 3, "detail": "mock detail"}]}})
    elif method == "shutdown":
        send({"jsonrpc": "2.0", "id": req_id, "result": None})
    elif method == "exit":
        break
"""#
        try? lspScriptSource.write(to: lspScript, atomically: true, encoding: .utf8)
        let lspConfig = json(["servers": [["id": "mock", "extensions": ["txt"], "command": "python3", "args": [lspScript.path]]]])
        try? lspConfig.write(to: lspFile, atomically: true, encoding: .utf8)
        let lspExecutor = ToolExecutor(root: projectURL, openBrowser: { _ in }, dataDirectory: dataDirectory)
        let lspDiag = await lspExecutor.execute(name: "lsp_diagnostics", argumentsJSON: json(["file_path": "selftest-output.txt"]))
        check(!lspDiag.isError && lspDiag.content.contains("mock warning") && lspDiag.content.contains("warning 1:1") && lspDiag.content.contains("mock-lsp"), "lsp_diagnostics получает диагностику от LSP-сервера")
        let lspHoverResult = await lspExecutor.execute(name: "lsp_hover", argumentsJSON: json(["file_path": "selftest-output.txt", "line": 1, "character": 3]))
        check(!lspHoverResult.isError && lspHoverResult.content.contains("mock hover"), "lsp_hover получает подсказку от LSP-сервера")
        let lspDefinition = await lspExecutor.execute(name: "lsp_definition", argumentsJSON: json(["file_path": "selftest-output.txt", "line": 1, "character": 1]))
        check(!lspDefinition.isError && lspDefinition.content.contains("selftest-output.txt:1:1"), "lsp_definition находит определение через LSP-сервер")
        let lspSymbolsResult = await lspExecutor.execute(name: "lsp_symbols", argumentsJSON: json(["file_path": "selftest-output.txt"]))
        check(!lspSymbolsResult.isError && lspSymbolsResult.content.contains("mockSymbol"), "lsp_symbols получает символы от LSP-сервера")
        let lspCompletionResult = await lspExecutor.execute(name: "lsp_completion", argumentsJSON: json(["file_path": "selftest-output.txt", "line": 1, "character": 1]))
        check(!lspCompletionResult.isError && lspCompletionResult.content.contains("mockCompletion"), "lsp_completion получает автодополнение от LSP-сервера")
        let lspUnknownFile = projectURL.appendingPathComponent("selftest-unknown.xyz")
        try? "data\n".write(to: lspUnknownFile, atomically: true, encoding: .utf8)
        let lspMissingServer = await lspExecutor.execute(name: "lsp_diagnostics", argumentsJSON: json(["file_path": "selftest-unknown.xyz"]))
        check(lspMissingServer.isError && lspMissingServer.content.contains("не настроен"), "lsp_diagnostics объясняет отсутствие сервера для расширения")

        // MCP HTTP/SSE and OAuth against the mock server.
        let mockBase = (URL(string: baseURL)?.deletingLastPathComponent().absoluteString ?? "http://127.0.0.1:8765/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let httpServers: [[String: Any]] = [
            ["id": "mock", "name": "Mock MCP", "command": "python3", "args": [mcpScript.path]],
            ["id": "http-oauth", "url": mockBase + "/mcp", "oauth": ["token_url": mockBase + "/oauth/token", "client_id": "cid", "client_secret": "csecret", "scope": "mcp"]],
            ["id": "http-sse", "url": mockBase + "/mcp-sse", "token": "test-key"],
            ["id": "http-bad", "url": mockBase + "/mcp", "token": "wrong-token"]
        ]
        try? json(["servers": httpServers]).write(to: mcpFile, atomically: true, encoding: .utf8)
        let httpList = await handleHostTool(name: "mcp_list", arguments: ["server": "http-oauth"], threadID: threadID)
        check(!httpList.isError && httpList.content.contains("HTTP") && httpList.content.contains("echo"), "MCP HTTP: mcp_list получает инструменты через OAuth-токен")
        check(!httpList.isError && httpList.content.contains("http-prompt"), "MCP HTTP: mcp_list показывает промпты сервера")
        let httpCall = await handleHostTool(name: "mcp_call", arguments: ["server": "http-oauth", "tool": "echo", "arguments": ["text": "привет"]], threadID: threadID)
        check(!httpCall.isError && httpCall.content.contains("http-echo: привет"), "MCP HTTP: mcp_call вызывает инструмент по JSON-ответу")
        let httpRes = await handleHostTool(name: "mcp_read_resource", arguments: ["server": "http-oauth", "uri": "http://mock/resource"], threadID: threadID)
        check(!httpRes.isError && httpRes.content.contains("http resource text"), "MCP HTTP: mcp_read_resource читает ресурс")
        let sseCall = await handleHostTool(name: "mcp_call", arguments: ["server": "http-sse", "tool": "echo", "arguments": ["text": "раз"]], threadID: threadID)
        check(!sseCall.isError && sseCall.content.contains("sse-echo: раз"), "MCP HTTP: SSE-ответ разбирается (mcp_call)")
        let badCall = await handleHostTool(name: "mcp_call", arguments: ["server": "http-bad", "tool": "echo", "arguments": ["text": "x"]], threadID: threadID)
        check(badCall.isError && badCall.content.contains("401"), "MCP HTTP: неверный токен даёт понятную ошибку 401")

        // Bundles: local install → MCP works → remove; marketplace catalog and remote zip install.
        let bundleSrc = dataDirectory.appendingPathComponent("bundle-src", isDirectory: true)
        try? FileManager.default.removeItem(at: bundleSrc)
        try? FileManager.default.createDirectory(at: bundleSrc, withIntermediateDirectories: true)
        let bundleServer: [String: Any] = ["id": "mock", "command": "python3", "args": [mcpScript.path]]
        let bundleManifest = json([
            "schema": 1, "id": "selftest-bundle", "title": "Selftest bundle", "version": "1.0.0",
            "description": "Локальный бандл self-test", "mcpServers": [bundleServer]
        ])
        try? bundleManifest.write(to: bundleSrc.appendingPathComponent("bundle.json"), atomically: true, encoding: .utf8)
        let bundleInstalled = await handleHostTool(name: "plugin_manager", arguments: ["action": "install_bundle", "source": bundleSrc.path], threadID: threadID)
        check(!bundleInstalled.isError && bundleInstalled.content.contains("установлен"), "plugin_manager install_bundle устанавливает локальный бандл")
        let bundlesList = await handleHostTool(name: "plugin_manager", arguments: ["action": "list_bundles"], threadID: threadID)
        check(!bundlesList.isError && bundlesList.content.contains("selftest-bundle") && bundlesList.content.contains("melon-core"), "plugin_manager list_bundles показывает установленный бандл")
        let bundleServerList = await handleHostTool(name: "mcp_list", arguments: ["server": "selftest-bundle/mock"], threadID: threadID)
        check(!bundleServerList.isError && bundleServerList.content.contains("echo"), "Бандл добавляет свой MCP-сервер в mcp_list")
        let bundleCall = await handleHostTool(name: "mcp_call", arguments: ["server": "selftest-bundle/mock", "tool": "echo", "arguments": ["text": "из бандла"]], threadID: threadID)
        check(!bundleCall.isError && bundleCall.content.contains("echo: из бандла"), "mcp_call работает через MCP-сервер бандла")
        let bundleRemoved = await handleHostTool(name: "plugin_manager", arguments: ["action": "remove_bundle", "target": "selftest-bundle"], threadID: threadID)
        check(!bundleRemoved.isError && bundleRemoved.content.contains("удалён"), "plugin_manager remove_bundle удаляет бандл")
        let bundleGone = await handleHostTool(name: "mcp_call", arguments: ["server": "selftest-bundle/mock", "tool": "echo", "arguments": ["text": "x"]], threadID: threadID)
        check(bundleGone.isError && bundleGone.content.contains("не найден"), "После удаления бандла его MCP-сервер недоступен")
        let marketplace = await handleHostTool(name: "plugin_manager", arguments: ["action": "list_marketplace", "url": mockBase + "/marketplace.json"], threadID: threadID)
        check(!marketplace.isError && marketplace.content.contains("demo-bundle") && marketplace.content.contains("Demo bundle"), "plugin_manager list_marketplace читает каталог маркетплейса")
        let remoteInstall = await handleHostTool(name: "plugin_manager", arguments: ["action": "install_bundle", "url": mockBase + "/bundles/demo.zip"], threadID: threadID)
        check(!remoteInstall.isError && remoteInstall.content.contains("demo-bundle"), "plugin_manager install_bundle ставит бандл по URL из маркетплейса")
        let remoteCall = await handleHostTool(name: "mcp_call", arguments: ["server": "demo-bundle/demo", "tool": "demo_echo", "arguments": ["text": "из маркетплейса"]], threadID: threadID)
        check(!remoteCall.isError && remoteCall.content.contains("demo: из маркетплейса"), "MCP-сервер удалённо установленного бандла отвечает")
        _ = await handleHostTool(name: "plugin_manager", arguments: ["action": "remove_bundle", "target": "demo-bundle"], threadID: threadID)
        try? FileManager.default.removeItem(at: bundleSrc)

        let httpBundleSrc = dataDirectory.appendingPathComponent("bundle-http-src", isDirectory: true)
        try? FileManager.default.removeItem(at: httpBundleSrc)
        try? FileManager.default.createDirectory(at: httpBundleSrc, withIntermediateDirectories: true)
        let httpBundleManifest = json([
            "schema": 1, "id": "selftest-http-bundle", "title": "HTTP Bundle", "version": "1.0.0",
            "mcpServers": [["id": "web", "url": "http://127.0.0.1:8765/mcp"]]
        ])
        try? httpBundleManifest.write(to: httpBundleSrc.appendingPathComponent("bundle.json"), atomically: true, encoding: .utf8)
        let httpBundleInstalled = await handleHostTool(name: "plugin_manager", arguments: ["action": "install_bundle", "source": httpBundleSrc.path], threadID: threadID)
        check(!httpBundleInstalled.isError && httpBundleInstalled.content.contains("selftest-http-bundle"), "Бандл с HTTP MCP-сервером без command устанавливается")
        if !httpBundleInstalled.isError {
            _ = await handleHostTool(name: "plugin_manager", arguments: ["action": "remove_bundle", "target": "selftest-http-bundle"], threadID: threadID)
        }
        try? FileManager.default.removeItem(at: httpBundleSrc)

        let outsideBundle = dataDirectory.appendingPathComponent("outside-bundle-delete-target", isDirectory: true)
        try? FileManager.default.createDirectory(at: outsideBundle, withIntermediateDirectories: true)
        let traversalRemove = await handleHostTool(name: "plugin_manager", arguments: ["action": "remove_bundle", "target": "../outside-bundle-delete-target"], threadID: threadID)
        check(
            traversalRemove.isError && FileManager.default.fileExists(atPath: outsideBundle.path),
            "remove_bundle не удаляет папки вне bundles по ../"
        )
        try? FileManager.default.removeItem(at: outsideBundle)

        // Worktrees and workspace dependencies on a temporary git repository.
        let wtRepo = projectURL.appendingPathComponent("selftest-wt-repo", isDirectory: true)
        try? FileManager.default.removeItem(at: wtRepo)
        try? FileManager.default.createDirectory(at: wtRepo, withIntermediateDirectories: true)
        _ = WorktreeService.git(["init", "-q"], in: wtRepo)
        _ = WorktreeService.git(["config", "user.email", "selftest@example.com"], in: wtRepo)
        _ = WorktreeService.git(["config", "user.name", "Selftest"], in: wtRepo)
        try? "base\n".write(to: wtRepo.appendingPathComponent("base.txt"), atomically: true, encoding: .utf8)
        _ = WorktreeService.git(["add", "base.txt"], in: wtRepo)
        _ = WorktreeService.git(["commit", "-qm", "init"], in: wtRepo)
        let wtProject = Project(name: "Selftest WT", path: wtRepo.path)
        projects.append(wtProject)
        let savedWorktreeSelection = selectedProjectID
        selectedProjectID = wtProject.id
        let wsChat = ChatThread(title: "Worktree в рабочей области", projectID: nil)
        threads.insert(wsChat, at: 0)
        let wsWorktrees = await handleHostTool(name: "worktree_list", arguments: [:], threadID: wsChat.id)
        check(wsWorktrees.isError && wsWorktrees.content.contains("не git-репозиторий") && !wsWorktrees.content.contains("Не выбран проект"), "worktree_list в чате рабочей области берёт его папку, а не выбранный проект")
        let defaultWorktrees = await handleHostTool(name: "worktree_list", arguments: ["project_id": "default"], threadID: threadID)
        check(defaultWorktrees.isError && defaultWorktrees.content.contains("не git-репозиторий"), "project_id: default указывает на рабочую область")
        let wsDeps = await handleHostTool(name: "workspace_dependencies", arguments: [:], threadID: wsChat.id)
        check(!wsDeps.isError && wsDeps.content.contains("Зависимости рабочей области") && wsDeps.content.contains("нет"), "workspace_dependencies в рабочей области отвечает без ошибки «Не выбран проект»")
        let projectChat = ChatThread(title: "Worktree в проекте", projectID: wtProject.id)
        threads.insert(projectChat, at: 0)
        let projectWorktrees = await handleHostTool(name: "worktree_list", arguments: [:], threadID: projectChat.id)
        check(!projectWorktrees.isError && projectWorktrees.content.contains("selftest-wt-repo"), "worktree_list без project_id работает в рабочей области вызывающего чата")
        selectedProjectID = savedWorktreeSelection
        deleteThread(wsChat.id)
        deleteThread(projectChat.id)
        let wtListEmpty = await handleHostTool(name: "worktree_list", arguments: ["project_id": wtProject.id.uuidString], threadID: threadID)
        check(!wtListEmpty.isError && wtListEmpty.content.contains("selftest-wt-repo"), "worktree_list показывает основной worktree")
        let wtCreated = await handleHostTool(name: "worktree_create", arguments: ["name": "demo", "project_id": wtProject.id.uuidString], threadID: threadID)
        check(!wtCreated.isError && wtCreated.content.contains("Worktree «demo» создан"), "worktree_create создаёт git worktree")
        let wtPath = dataDirectory.appendingPathComponent("worktrees").appendingPathComponent(wtProject.id.uuidString).appendingPathComponent("demo")
        check(FileManager.default.fileExists(atPath: wtPath.appendingPathComponent("base.txt").path), "Worktree содержит файлы ветки")
        let wtList = await handleHostTool(name: "worktree_list", arguments: ["project_id": wtProject.id.uuidString], threadID: threadID)
        check(wtList.content.contains(wtPath.path) && wtList.content.contains("melon/demo"), "worktree_list видит созданный worktree и ветку")
        let wtRemoved = await handleHostTool(name: "worktree_remove", arguments: ["name": "demo", "project_id": wtProject.id.uuidString], threadID: threadID)
        check(!wtRemoved.isError && wtRemoved.content.contains("удалён") && !FileManager.default.fileExists(atPath: wtPath.path), "worktree_remove удаляет worktree")
        let wtMissing = await handleHostTool(name: "worktree_remove", arguments: ["name": "nope", "project_id": wtProject.id.uuidString], threadID: threadID)
        check(wtMissing.isError && wtMissing.content.contains("не найден"), "worktree_remove сообщает об отсутствующем worktree")
        let depDir = projectURL.appendingPathComponent("selftest-dep-folder", isDirectory: true)
        try? FileManager.default.createDirectory(at: depDir, withIntermediateDirectories: true)
        let depAdded = await handleHostTool(name: "workspace_dependencies", arguments: ["project_id": wtProject.id.uuidString, "add": depDir.path], threadID: threadID)
        check(!depAdded.isError && depAdded.content.contains(depDir.path), "workspace_dependencies добавляет папку проекта")
        let depListed = await handleHostTool(name: "workspace_dependencies", arguments: ["project_id": wtProject.id.uuidString], threadID: threadID)
        check(depListed.content.contains("selftest-dep-folder"), "workspace_dependencies показывает зависимости")
        let depPrompt = systemPrompt(project: projects.first(where: { $0.id == wtProject.id }) ?? wtProject, thread: thread)
        check(depPrompt.contains("Зависимости рабочей области") && depPrompt.contains(depDir.path), "Системный промпт перечисляет зависимости рабочей области")
        let depRemoved = await handleHostTool(name: "workspace_dependencies", arguments: ["project_id": wtProject.id.uuidString, "remove": depDir.path], threadID: threadID)
        check(!depRemoved.isError && depRemoved.content.contains("нет"), "workspace_dependencies удаляет зависимость")
        projects.removeAll { $0.id == wtProject.id }
        try? FileManager.default.removeItem(at: wtRepo)
        try? FileManager.default.removeItem(at: depDir)

        // Parallel subagents.
        let parallelTasks: [[String: Any]] = [
            ["description": "Параллельная A", "prompt": "PARALLEL-A-SELFTEST ответь маркером"],
            ["description": "Параллельная B", "prompt": "PARALLEL-B-SELFTEST ответь маркером"]
        ]
        let parallelResult = await handleHostTool(name: "subagent", arguments: ["tasks": parallelTasks], threadID: threadID)
        check(!parallelResult.isError && parallelResult.content.contains("PARALLEL-A-MARKER") && parallelResult.content.contains("PARALLEL-B-MARKER"), "subagent параллельно запускает задачи и возвращает оба итога")
        check(subagentRuns.contains(where: { $0.description == "Параллельная A" && $0.status == .completed }) && subagentRuns.contains(where: { $0.description == "Параллельная B" && $0.status == .completed }), "Параллельные субагенты завершены в своих чатах")
        subagentRuns.removeAll { $0.description == "Параллельная A" || $0.description == "Параллельная B" }

        // Cordis-style runtime inspection.
        let inspect = await handleHostTool(name: "plugin_manager", arguments: ["action": "inspect"], threadID: threadID)
        check(!inspect.isError && inspect.content.contains("Инспекция рантайма") && inspect.content.contains("MCP-серверы") && inspect.content.contains("API-ключ: задан"), "plugin_manager inspect показывает сводку рантайма")
        check(!inspect.content.contains(config.apiKey), "inspect не раскрывает API-ключ")

        // Telegram transport: sync incoming and send outgoing through the mock.
        let transportFile = dataDirectory.appendingPathComponent("im_transport.json")
        try? FileManager.default.removeItem(at: transportFile)
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("im_transport_state.json"))
        let transportConfig = json(["type": "telegram", "token": "TEST", "api_base": mockBase + "/telegram"])
        try? transportConfig.write(to: transportFile, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: transportFile.path)
        let imSyncFirst = await handleHostTool(name: "im_sync", arguments: [:], threadID: threadID)
        check(!imSyncFirst.isError && imSyncFirst.content.contains("новых сообщений 1"), "im_sync забирает входящее сообщение Telegram в im.json")
        let tgRead = await handleHostTool(name: "im_read", arguments: ["chat_id": "telegram-555"], threadID: threadID)
        check(!tgRead.isError && tgRead.content.contains("Привет из Telegram") && tgRead.content.contains("tester"), "im_read видит сообщение из Telegram")
        let imSyncSecond = await handleHostTool(name: "im_sync", arguments: [:], threadID: threadID)
        check(!imSyncSecond.isError && imSyncSecond.content.contains("новых сообщений 0"), "im_sync не дублирует уже полученные сообщения")
        let tgSend = await handleHostTool(name: "im_send", arguments: ["chat_id": "telegram-555", "text": "Ответ в Telegram"], threadID: threadID)
        check(!tgSend.isError && tgSend.content.contains("отправлено в Telegram"), "im_send отправляет сообщение в Telegram-чат")

        // Office PDF and OCR images (including an image embedded in .docx).
        let pdfURL = projectURL.appendingPathComponent("selftest-pdf.pdf")
        var pdfBox = CGRect(x: 0, y: 0, width: 380, height: 140)
        var pdfBuilt = false
        if let pdfContext = CGContext(pdfURL as CFURL, mediaBox: &pdfBox, nil) {
            pdfContext.beginPDFPage(nil)
            let pdfLine = CTLineCreateWithAttributedString(NSAttributedString(string: "Hello PDF Melon", attributes: [.font: NSFont.systemFont(ofSize: 22)]))
            pdfContext.textPosition = CGPoint(x: 24, y: 60)
            CTLineDraw(pdfLine, pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
            pdfBuilt = true
        }
        check(pdfBuilt, "PDF-фикстура создана")
        if pdfBuilt {
            let pdfResult = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-pdf.pdf"]))
            check(!pdfResult.isError && pdfResult.content.contains("Hello PDF Melon"), "office_read читает текст PDF")
        }
        let ocrSize = NSSize(width: 560, height: 200)
        let ocrImage = NSImage(size: ocrSize)
        ocrImage.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: ocrSize).fill()
        ("MELON OCR" as NSString).draw(at: NSPoint(x: 24, y: 52), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 80), .foregroundColor: NSColor.black])
        ocrImage.unlockFocus()
        var ocrPNG: Data?
        if let tiff = ocrImage.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) {
            ocrPNG = bitmap.representation(using: .png, properties: [:])
        }
        if let ocrPNG { try? ocrPNG.write(to: projectURL.appendingPathComponent("selftest-ocr.png")) }
        check(ocrPNG != nil, "OCR-фикстура создана")
        if ocrPNG != nil {
            let ocrResult = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-ocr.png"]))
            check(!ocrResult.isError && ocrResult.content.uppercased().contains("MELON"), "office_read распознаёт текст на изображении (OCR)")
        }
        if let ocrPNG {
            let docxMediaBuilt = makeOfficeZip(
                folder: "selftest-office-docx-media",
                entries: ["word/document.xml": "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Документ с картинкой</w:t></w:r></w:p></w:body></w:document>"],
                zipName: "selftest-doc-media.docx",
                binaryEntries: ["word/media/image1.png": ocrPNG]
            )
            if docxMediaBuilt {
                let mediaResult = await executor.execute(name: "office_read", argumentsJSON: json(["file_path": "selftest-doc-media.docx"]))
                check(!mediaResult.isError && mediaResult.content.contains("word/media/image1.png (OCR)") && mediaResult.content.uppercased().contains("MELON"), "office_read распознаёт изображение внутри .docx (OCR)")
            } else {
                check(false, "Фикстура .docx с картинкой создана")
            }
        }

        // Composer attachments and prompt inlining.
        let attachmentURL = projectURL.appendingPathComponent("selftest-attachment.txt")
        try? "вложение-текст-для-промпта\n".write(to: attachmentURL, atomically: true, encoding: .utf8)
        addComposerAttachments(paths: [attachmentURL.path])
        check(composerAttachments.count == 1 && composerAttachments.first?.kind == "text", "Вложение композера добавляется и определяется как текст")
        var attachmentThread = ChatThread(title: "Вложение", projectID: selectedProjectID)
        attachmentThread.messages = [ChatMessage(role: .user, text: "Посмотри вложение", attachments: composerAttachments)]
        let attachmentMessages = apiMessages(for: attachmentThread)
        let attachmentUser = attachmentMessages.first(where: { $0["role"] as? String == "user" })?["content"] as? String ?? ""
        check(attachmentUser.contains("вложение-текст-для-промпта") && attachmentUser.contains("selftest-attachment.txt"), "apiMessages встраивает текст вложения в сообщение")
        removeComposerAttachment(composerAttachments.first?.id ?? UUID())
        check(composerAttachments.isEmpty, "Вложение композера удаляется")
        addComposerAttachments(paths: [attachmentURL.path])
        clearComposerAttachments()
        check(composerAttachments.isEmpty, "clearComposerAttachments очищает вложения")

        // Clipboard images: raw PNG data and copied image files attach to the composer.
        clearComposerAttachments()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("su.melon.selftest.pasteboard"))
        pasteboard.clearContents()
        let pixelPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=")
        if let pixelPNG {
            pasteboard.setData(pixelPNG, forType: .png)
            let pasted = pasteComposerAttachments(from: pasteboard)
            let clip = composerAttachments.last
            check(
                pasted && composerAttachments.count == 1 && clip?.kind == "image",
                "PNG из буфера обмена вставляется в композер картинкой"
            )
            check(
                clip.map { FileManager.default.fileExists(atPath: $0.path) } == true,
                "Картинка из буфера сохраняется файлом"
            )
            check(
                clip?.name.hasPrefix("clipboard-") == true && clip?.name.hasSuffix(".png") == true,
                "У вставленной картинки есть имя файла"
            )
            if let clip { try? FileManager.default.removeItem(atPath: clip.path) }
            clearComposerAttachments()
        } else {
            check(false, "PNG-фикстура для буфера собрана")
        }
        let copiedImage = projectURL.appendingPathComponent("selftest-pixel.png")
        if let pixelPNG { try? pixelPNG.write(to: copiedImage) }
        pasteboard.clearContents()
        pasteboard.writeObjects([copiedImage as NSURL])
        let pastedFile = pasteComposerAttachments(from: pasteboard)
        check(
            pastedFile && composerAttachments.count == 1
                && composerAttachments.first?.kind == "image"
                && composerAttachments.first?.path == copiedImage.path,
            "Файл-картинка из буфера (Finder) вставляется в композер"
        )
        clearComposerAttachments()
        pasteboard.clearContents()
        pasteboard.setString("просто текст", forType: .string)
        check(!pasteComposerAttachments(from: pasteboard), "Текстовый буфер не превращается во вложение")
        pasteboard.clearContents()

        // Notifications, localization and PTY.
        check(config.notificationsEnabled, "Уведомления включены по умолчанию")
        let notifyThread = ChatThread(title: "Готовый чат", projectID: nil)
        check(NotificationService.finishBody(thread: notifyThread).contains("Готово: Готовый чат"), "Текст уведомления о завершении")
        check(NotificationService.errorBody(thread: notifyThread).contains("Ошибка: Готовый чат"), "Текст уведомления об ошибке")
        config.notificationsEnabled = false
        save()
        notifyAgentFinished(threadID: threadID)
        config.notificationsEnabled = true
        save()
        check(config.notificationsEnabled, "Переключатель уведомлений сохраняется")
        check(L10n.t("Чат", language: .en) == "Chat" && L10n.t("Чат", language: .ru) == "Чат", "L10n переводит строки каркаса")
        let enStringsPath = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en")
        check(enStringsPath != nil, "en.lproj/Localizable.strings включён в бандл")
        config.language = .en
        save()
        check(config.language == .en, "Язык сохраняется в конфигурации")
        config.language = .ru
        L10n.language = .ru
        save()
        pty.start(in: projectURL)
        check(pty.isRunning, "Живой терминал запускается в PTY")
        let ptyDeadline = Date().addingTimeInterval(6)
        while !pty.output.contains("%") && Date() < ptyDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        pty.send("echo PTY-ECHO-$((40+2))")
        let ptyEchoDeadline = Date().addingTimeInterval(6)
        while !pty.output.contains("PTY-ECHO-42") && Date() < ptyEchoDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        let ptyEcho = pty.output.contains("PTY-ECHO-42")
        pty.stop()
        check(ptyEcho, "Живой терминал выполняет команду (PTY)")
        check(!pty.isRunning, "Живой терминал останавливается")

        let questionTask = Task { @MainActor in
            await self.handleHostTool(
                name: "ask_user_question",
                arguments: ["questions": [[
                    "id": "q_demo",
                    "header": "Тест",
                    "question": "Выбрать вариант?",
                    "options": [["label": "Да"], ["label": "Нет"]],
                    "multi_select": false
                ]]],
                threadID: threadID
            )
        }
        var waitSteps = 0
        while pendingQuestion == nil && waitSteps < 100 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            waitSteps += 1
        }
        check(pendingQuestion?.items.first?.question == "Выбрать вариант?", "ask_user_question показывает вопрос над композером")
        answerQuestions(["q_demo": "Да"])
        let askResult = await questionTask.value
        check(!askResult.isError && askResult.content.contains("Да"), "ask_user_question возвращает ответ пользователя")
        check(pendingQuestion == nil, "ask_user_question закрывает карточку после ответа")

        // Core manifest, schema registry and update helpers.
        check(CoreManifest.bundled().version == "2.1.0", "Встроенное ядро имеет версию 2.1.0")
        let missingInCore = HarnessTools.canonicalNames.filter { !CoreRegistry.isToolListed($0) }
        check(missingInCore.isEmpty, "Манифест ядра перечисляет все \(HarnessTools.canonicalNames.count) канонических инструментов" + (missingInCore.isEmpty ? "" : ": нет " + missingInCore.joined(separator: ", ")))
        let schemaNames = HarnessTools.schemas.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(Set(schemaNames) == Set(HarnessTools.canonicalNames), "Схемы function calling совпадают с каноническими инструментами")
        let unmappedTools = HarnessTools.canonicalNames.filter { HarnessTools.plugin(for: $0) == nil }
        check(unmappedTools.isEmpty, "У каждого канонического инструмента есть плагин" + (unmappedTools.isEmpty ? "" : ": нет " + unmappedTools.joined(separator: ", ")))
        check(CoreUpdateService.compareVersions("2.1.0", "2.0.9") == 1, "Сравнение версий ядра: 2.1.0 новее 2.0.9")
        check(CoreUpdateService.compareVersions("2.0", "2.0.0") == 0, "Сравнение версий ядра: 2.0 равно 2.0.0")
        check(CoreUpdateService.validVersion("0.3.0-rc5") && !CoreUpdateService.validVersion("2.x"), "Версия ядра принимает pre-release 0.3.0-rc5 и отклоняет 2.x")
        check(!CoreUpdateService.validVersion("2.x"), "Некорректная версия ядра отклоняется")
        let mergedCore = CoreRegistry.merged(CoreManifest(
            version: "2.2.0",
            notes: "Тестовое ядро",
            plugins: [CorePluginDefinition(
                id: "workspace",
                title: "Файлы+",
                icon: "folder.fill",
                caption: "Обновлённая подпись",
                tools: ["glob", "grep"],
                required: false
            )]
        ))
        check(mergedCore.version == "2.2.0", "Манифест ядра обновляет версию")
        check(mergedCore.plugins?.first(where: { $0.id == "workspace" })?.title == "Файлы+", "Манифест ядра обновляет название плагина")
        check(mergedCore.plugins?.first(where: { $0.id == "workspace" })?.caption == "Обновлённая подпись", "Манифест ядра обновляет подпись плагина")
        check(mergedCore.plugins?.count == PluginID.allCases.count, "Объединённый манифест сохраняет все плагины")

        if let base = URL(string: baseURL)?.deletingLastPathComponent() {
            let coreURL = base.appendingPathComponent("core.json").absoluteString
            _ = coreUpdates.setUpdateURL(coreURL)
            let checked = await coreUpdates.checkForUpdates()
            check(checked && coreUpdates.available?.version == "2.2.0", "CoreUpdateService находит core.json с версией 2.2.0")
            let applied = await coreUpdates.applyAvailable()
            check(applied && coreUpdates.installedVersion == "2.2.0", "CoreUpdateService применяет метаданные ядра")
            check(CoreRegistry.plugin("workspace")?.title == "Файлы (ядро 2.2)", "Обновление ядра меняет название плагина в реестре")
            check(CoreRegistry.plugin("workspace")?.caption == "Обновлённая подпись из mock core.json", "Обновление ядра меняет подпись плагина в реестре")
            let refreshedSchemas = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
            check(refreshedSchemas.contains("read") && refreshedSchemas.contains("bash"), "Function calling остаётся полным после обновления метаданных")
        }

        // App updates through GitHub Releases.
        check(AppUpdateVersion.isNewer("2.1.1", than: "2.1.0"), "Версия обновления 2.1.1 новее 2.1.0")
        check(!AppUpdateVersion.isNewer("2.1.0", than: "2.1.0"), "Одинаковые версии обновления не новее")
        check(AppUpdateVersion.isNewer("2.1.0", than: "2.1.0-rc.1"), "Финальная версия новее своего pre-release")
        check(!AppUpdateVersion.isNewer("2.1.0-rc.2", than: "2.1.0-rc.10"), "Номера pre-release сравниваются численно")
        check(AppUpdateVersion.isNewer("0.3.0-rc6", than: "0.3.0-rc5"), "Версия 0.3.0-rc6 новее 0.3.0-rc5")
        check(AppUpdateVersion.isNewer("0.3.0-rc.6", than: "0.3.0-rc5"), "Формат rc.6 новее rc5")
        check(AppUpdateVersion.isNewer("0.3.0", than: "0.3.0-rc5"), "Финальная 0.3.0 новее 0.3.0-rc5")
        check(!AppUpdateVersion.isNewer("0.3.0-rc5", than: "0.3.0-rc.5"), "Запись rc5 и rc.5 считается одной версией")
        check(AppUpdateService.defaultManifestURL.absoluteString == "https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json", "Адрес обновления указывает на GitHub Releases")
        check(AppUpdateService.isAllowed(URL(string: "https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json")!), "Адрес манифеста в GitHub Releases разрешён")
        check(AppUpdateService.isAllowed(URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/1/MelonHarness.dmg")!), "CDN GitHub Releases разрешён для загрузки обновления")
        check(AppUpdateService.isAllowed(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/1/MelonHarness.dmg")!), "objects.githubusercontent.com разрешён для загрузки обновления")
        check(!AppUpdateService.isAllowed(URL(string: "http://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json")!), "HTTP-адрес обновления отклоняется")
        check(!AppUpdateService.isAllowed(URL(string: "https://github.com.evil.example/latest-macos.json")!), "Похожий чужой домен отклоняется")
        check(!AppUpdateService.isAllowed(URL(string: "https://melon.su/apps/melon-harness/latest.json")!), "Старый домен melon.su больше не разрешён для обновлений")
        let goodManifest = AppUpdateManifest(
            version: "2.1.1",
            notes: "Test",
            downloadURL: "https://github.com/vanich-git/MelonHarness/releases/download/v2.1.1/MelonHarness-2.1.1.dmg",
            downloadSHA256: String(repeating: "a", count: 64),
            downloadSize: 1024
        )
        var goodManifestOK = true
        do { try AppUpdateService.validate(goodManifest, hosts: AppUpdateService.allowedHosts, allowHTTP: false) } catch { goodManifestOK = false }
        check(goodManifestOK, "Корректный манифест обновления проходит проверку")
        var badHostRejected = false
        do {
            var bad = goodManifest
            bad.downloadURL = "https://evil.example/MelonHarness-2.1.1.dmg"
            try AppUpdateService.validate(bad, hosts: AppUpdateService.allowedHosts, allowHTTP: false)
        } catch {
            badHostRejected = true
        }
        check(badHostRejected, "Манифест с чужим доменом загрузки отклоняется")
        var badHashRejected = false
        do {
            var bad = goodManifest
            bad.downloadSHA256 = "xyz"
            try AppUpdateService.validate(bad, hosts: AppUpdateService.allowedHosts, allowHTTP: false)
        } catch {
            badHashRejected = true
        }
        check(badHashRejected, "Манифест без корректного SHA-256 отклоняется")
        check(AppUpdateService.parseTeamIdentifier(from: "Identifier=su.melon.harness.v2\nTeamIdentifier=5M567653AF\n") == "5M567653AF", "TeamIdentifier читается из codesign")
        check(AppUpdateService.parseTeamIdentifier(from: "TeamIdentifier=not set\n") == nil, "Ad-hoc подпись без TeamIdentifier обрабатывается")
        let updateScriptOK = AppUpdateService.installerScript.contains("APP.melon-old")
            && AppUpdateService.installerScript.contains("codesign --verify --deep --strict")
            && AppUpdateService.installerScript.contains("restore_backup")
            && AppUpdateService.installerScript.contains("LAUNCHED=0")
        check(updateScriptOK, "Скрипт обновления содержит резервную копию, проверку подписи и откат")
        let updateScriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("melon-update-script-\(UUID().uuidString).sh")
        do {
            try AppUpdateService.installerScript.write(to: updateScriptURL, atomically: true, encoding: .utf8)
            let syntax = await ShellRunner.capture(executable: "/bin/bash", arguments: ["-n", updateScriptURL.path], cwd: NSTemporaryDirectory(), timeout: 10)
            check(syntax.exitCode == 0, "Скрипт установки обновления синтаксически корректен")
        } catch {
            check(false, "Скрипт установки обновления записывается на диск")
        }
        try? FileManager.default.removeItem(at: updateScriptURL)
        if let parsedBase = URL(string: baseURL), let host = parsedBase.host {
            let port = parsedBase.port ?? 80
            let manifestURL = URL(string: "http://\(host):\(port)/apps/melon-harness/latest-macos.json")!
            let updater = AppUpdateService(
                manifestURL: manifestURL,
                allowedHosts: [host],
                allowHTTP: true,
                currentVersion: "2.0.0",
                defaults: nil
            )
            let updateChecked = await updater.check(manual: true)
            check(updateChecked && updater.available?.version == "9.9.9", "AppUpdateService читает latest-macos.json из GitHub Releases (mock)")
            check(updater.phase == .available("9.9.9", "Mock app update"), "AppUpdateService показывает доступное обновление 9.9.9")
            check(updater.hasAvailableUpdate && updater.availableVersion == "9.9.9", "Кнопка обновления доступна при новой версии")
            let currentUpdater = AppUpdateService(
                manifestURL: manifestURL,
                allowedHosts: [host],
                allowHTTP: true,
                currentVersion: "9.9.9",
                defaults: nil
            )
            _ = await currentUpdater.check(manual: true)
            check(currentUpdater.phase == .upToDate("9.9.9") && !currentUpdater.hasAvailableUpdate, "Без обновления янтарная кнопка скрыта")
        }

        check(HarnessCompatibility.missingCanonicalTools.isEmpty, "Матрица совместимости покрывает все канонические инструменты")
        check(HarnessCompatibility.groups.contains(where: { $0.status == .full && !$0.tools.isEmpty }), "В матрице есть полностью готовые группы")
        check(HarnessCompatibility.groups.contains(where: { $0.id == "missing" && $0.status == .missing }), "Матрица честно отмечает неперенесённые возможности")
        check(HarnessCompatibility.groups.contains(where: { $0.id == "browser" && $0.status == .full }), "Матрица отмечает браузерную автоматизацию готовой")
        check(HarnessCompatibility.groups.contains(where: { $0.id == "im" && $0.status == .full }), "Матрица отмечает IM-чаты готовыми")

        // DeepSeek Harness 0.3.0-rc5 parity: catalog tools, document/MCP/IM
        // extensions, read state, chat mode, side chats, DeepSeek import,
        // speech helpers, Computer Use and PTY input helpers.
        check(HarnessTools.canonicalNames.count == 88, "Канонический контур содержит 88 инструментов DeepSeek Harness 0.3.0-rc5")
        let parityRequiredTools: Set<String> = [
            "cua_run_code", "subagent_fork", "document_convert", "terminal_open",
            "workflow", "team_task_get", "exit_plan_mode", "schedule_edit", "load_workspace_dependencies"
        ]
        check(parityRequiredTools.isSubset(of: Set(HarnessTools.canonicalNames)), "В контуре есть CUA, document_*, terminal_*, workflow и team_task_*")
        let legacyAliasesOK = HarnessTools.legacyNames.count == 37
            && ["write_file", "read_file", "run_command", "browser_open"].allSatisfy { HarnessTools.legacyNames.contains($0) }
            && HarnessTools.legacyNames.allSatisfy { HarnessTools.plugin(for: $0) != nil }
        check(legacyAliasesOK, "Legacy-алиасы сохранены и привязаны к плагинам")
        check(DSHToolSchemas.schemas.count == 56 && DSHExtraSchemas.schemas.count == 2, "Схемы DSH (56) и динамические CUA/subagent_fork (2) на месте")

        let parityDocURL = projectURL.appendingPathComponent("selftest-parity-doc.txt")
        try? "Privet Melon\nDokument dlya konvertacii\n".write(to: parityDocURL, atomically: true, encoding: .utf8)
        let docMdResult = await executor.execute(name: "document_convert", argumentsJSON: json(["input": "selftest-parity-doc.txt", "format": "md"]))
        check(!docMdResult.isError && docMdResult.content.contains("Документ преобразован в md"), "document_convert переводит текст в md")
        let docPdfResult = await executor.execute(name: "document_convert", argumentsJSON: json(["input": "selftest-parity-doc.txt", "format": "pdf"]))
        check(!docPdfResult.isError && docPdfResult.content.contains("преобразован в") && docPdfResult.content.contains(".pdf"), "document_convert создаёт PDF из текста")
        let docBadFormat = await executor.execute(name: "document_recalculate", argumentsJSON: json(["input": "selftest-parity-doc.txt", "format": "docx"]))
        check(docBadFormat.isError && docBadFormat.content.contains("Поддерживаются форматы xlsx и ods"), "document_recalculate проверяет формат")
        try? FileManager.default.removeItem(at: parityDocURL)

        let templateItems: [[String: Any]] = [[
            "uriTemplate": "file:///{path}",
            "name": "Файлы",
            "description": "Шаблон"
        ]]
        let templatesResult = MCPFormat.resourceTemplates(templateItems, serverID: "srv")
        check(templatesResult.content.contains("шаблонов ресурсов: 1") && templatesResult.content.contains("file:///{path}") && templatesResult.content.contains("Файлы"), "MCPFormat показывает шаблоны ресурсов")
        let emptyTemplates = MCPFormat.resourceTemplates([], serverID: "srv")
        check(emptyTemplates.content.contains("шаблонов ресурсов нет"), "MCPFormat сообщает об отсутствии шаблонов ресурсов")

        let codexSample = """
        [mcp_servers.fs]
        command = "npx"
        args = ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/work"]
        env = { "TOKEN" = "abc", "MODE" = "ro" }

        [mcp_servers.fs.env]
        EXTRA = "yes"

        [mcp_servers.remote]
        url = "https://example.com/mcp"
        """
        let codexParsed = MCPConfigImport.parseCodexTOML(codexSample)
        let codexOK = codexParsed.count == 2
            && codexParsed.first?.id == "fs"
            && codexParsed.first?.command == "npx"
            && codexParsed.first?.arguments?.contains("/tmp/work") == true
            && codexParsed.first?.environment?["TOKEN"] == "abc"
            && codexParsed.first?.environment?["EXTRA"] == "yes"
            && codexParsed.last?.url == "https://example.com/mcp"
        check(codexOK, "MCPConfigImport разбирает Codex config.toml (stdio, HTTP, env)")

        let claudeSample = """
        {"mcpServers":{"fs":{"command":"npx","args":["-y","server"],"env":{"A":"1"}},"remote":{"url":"https://example.com/mcp","headers":{"Authorization":"Bearer tok"}}},"projects":{"/work":{"mcpServers":{"project-mcp":{"command":"node","args":["srv.js"]}}}}}
        """
        let claudeParsed = try? MCPConfigImport.parseClaudeJSON(Data(claudeSample.utf8))
        let claudeOK = claudeParsed?.count == 3
            && claudeParsed?.contains(where: { $0.id == "remote" && $0.token == "tok" }) == true
            && claudeParsed?.contains(where: { $0.id == "project-mcp" && $0.command == "node" }) == true
        check(claudeOK, "MCPConfigImport разбирает Claude config (mcpServers и projects)")

        let parityTemp = FileManager.default.temporaryDirectory.appendingPathComponent("melon-parity-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: parityTemp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parityTemp) }

        let parityIM = IMService(directory: parityTemp.appendingPathComponent("im", isDirectory: true))
        _ = try? parityIM.list()
        let imHistoryOK = (try? parityIM.history(chatID: "melon", before: nil, after: nil))?.contains("история:") == true
        check(imHistoryOK, "IM history возвращает историю чата")
        let imMessageOK = (try? parityIM.readMessage(chatID: "melon", message: "welcome"))?.contains("Локальный IM-мост") == true
        check(imMessageOK, "IM readMessage читает сообщение по id")
        let imMembersOK = (try? parityIM.members(chatID: "melon", query: nil))?.contains("Участники") == true
        check(imMembersOK, "IM members перечисляет участников")
        let imReplyResult = try? parityIM.reply(chatID: "melon", message: "welcome", text: "Ответ из selftest")
        check(imReplyResult?.contains("реплай на #1") == true, "IM reply отвечает на сообщение")
        let parityAttachment = parityTemp.appendingPathComponent("attach.txt")
        try? "Вложение parity\n".write(to: parityAttachment, atomically: true, encoding: .utf8)
        let imSendFileResult = try? parityIM.sendFile(chatID: "melon", filePath: parityAttachment.path, quote: "цитата")
        check(imSendFileResult?.contains("опубликован") == true && imSendFileResult?.contains("медиа #") == true, "IM sendFile публикует файл")
        let parityWorkspace = parityTemp.appendingPathComponent("workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: parityWorkspace, withIntermediateDirectories: true)
        let imMediaResult = try? parityIM.readMedia(chatID: "melon", mediaID: "3.1", workspaceRoot: parityWorkspace, save: true)
        let savedMedia = parityWorkspace.appendingPathComponent("im-attachments/attach.txt")
        let mediaSavedOK = imMediaResult?.contains("Файл медиа #3.1") == true
            && FileManager.default.fileExists(atPath: savedMedia.path)
            && (try? String(contentsOf: savedMedia, encoding: .utf8))?.contains("Вложение parity") == true
        check(mediaSavedOK, "IM readMedia сохраняет вложение в рабочую папку")

        let parityTasks = TeamTaskService(directory: parityTemp.appendingPathComponent("team", isDirectory: true))
        var parityTaskOK = false
        if let created = try? parityTasks.create(title: "Parity задача", detail: "проверка", owner: "agent", status: "pending"),
           let createdTask = try? parityTasks.all().first,
           let fetched = try? parityTasks.get(id: createdTask.id),
           let deleted = try? parityTasks.delete(id: createdTask.id),
           (try? parityTasks.all().isEmpty) == true {
            parityTaskOK = created.contains("Создана задача") && fetched.title == "Parity задача" && deleted.contains("удалена")
        }
        check(parityTaskOK, "TeamTaskService поддерживает get и delete")

        let paritySchedules = ScheduleService(directory: parityTemp.appendingPathComponent("sched", isDirectory: true))
        var parityScheduleOK = false
        if let created = try? paritySchedules.create(title: "Parity расписание", prompt: "ping", everyMinutes: 5, projectID: nil),
           let viewed = try? paritySchedules.view(id: created.id),
           let updated = try? paritySchedules.update(id: created.id, title: "Parity обновлено", prompt: nil, everyMinutes: 15, enabled: false, projectID: nil) {
            parityScheduleOK = viewed.title == "Parity расписание" && updated.title == "Parity обновлено" && updated.everyMinutes == 15 && updated.enabled == false
        }
        check(parityScheduleOK, "ScheduleService поддерживает view и update")

        let parityReadThread = ChatThread(title: "Parity непрочитанный", projectID: selectedProjectID)
        threads.insert(parityReadThread, at: 0)
        markThreadUnread(parityReadThread.id)
        let markedThread = threads.first(where: { $0.id == parityReadThread.id })
        check(markedThread?.markedUnread == true && (markedThread?.unreadCount ?? 0) >= 1, "Чат можно отметить непрочитанным")
        toggleThreadUnread(parityReadThread.id)
        let clearedThread = threads.first(where: { $0.id == parityReadThread.id })
        check(clearedThread?.markedUnread == nil && (clearedThread?.unreadCount ?? 0) == 0, "Повторное переключение снимает непрочитанное")
        threads.removeAll { $0.id == parityReadThread.id }

        let parityToolsEnabled = config.toolsEnabled
        config.toolsEnabled = true
        var parityChatModeThread = ChatThread(title: "Parity режим чата", projectID: selectedProjectID)
        parityChatModeThread.chatMode = true
        threads.insert(parityChatModeThread, at: 0)
        let parityChatSchemas = toolSchemas(hasProject: true, thread: parityChatModeThread)
        let parityChatPrompt = systemPrompt(project: workspace(for: parityChatModeThread), thread: parityChatModeThread)
        check(parityChatSchemas.isEmpty && parityChatPrompt.contains("Режим чата: инструменты отключены"), "Режим чата отключает инструменты в схемах и промпте")
        toggleChatMode(threadID: parityChatModeThread.id)
        check(threads.first(where: { $0.id == parityChatModeThread.id })?.chatMode != true, "toggleChatMode переключает режим чата")
        threads.removeAll { $0.id == parityChatModeThread.id }
        config.toolsEnabled = parityToolsEnabled

        let parityRightVisible = rightBarVisible
        let parityThreadsBeforeSide = threads.count
        startSideConversation()
        let createdSide = threads.first
        let sideTab = rightTabs.first(where: { $0.kind == .sideChat && $0.refID == createdSide?.id.uuidString })
        check(threads.count == parityThreadsBeforeSide + 1 && createdSide?.sideParentID == activeThread?.id && sideTab != nil, "Боковой чат создаётся в ветке с вкладкой sideChat")
        if let createdSide {
            if let sideTab { closeRightTab(sideTab.id) }
            threads.removeAll { $0.id == createdSide.id }
        }
        rightBarVisible = parityRightVisible
        selectedRightTabID = rightTabs.last?.id

        let deepSeekSample = """
        [{"title":"Импорт DeepSeek","messages":[{"role":"user","content":"Привет"},{"role":"assistant","content":"Здравствуйте"}]}]
        """
        let deepSeekParsed = try? AppModel.parseDeepSeekExport(Data(deepSeekSample.utf8), projectID: nil)
        check(deepSeekParsed?.count == 1 && deepSeekParsed?.first?.messages.count == 2 && deepSeekParsed?.first?.messages.first?.role == .user && deepSeekParsed?.first?.messages.last?.text == "Здравствуйте", "Импорт DeepSeek разбирает conversations JSON")
        let mappingSample = """
        {"title":"Ветка","mapping":{"a":{"message":{"id":"a","author":{"role":"user"},"content":{"parts":[{"text":"Вопрос"}]},"create_time":1}},"b":{"message":{"id":"b","author":{"role":"assistant"},"content":{"parts":[{"text":"Ответ"}]},"create_time":2}}}}
        """
        let mappingParsed = try? AppModel.parseDeepSeekExport(Data(mappingSample.utf8), projectID: nil)
        check(mappingParsed?.count == 1 && mappingParsed?.first?.messages.map(\.text) == ["Вопрос", "Ответ"], "Импорт DeepSeek понимает mapping-формат")

        let speechPlain = SpeechOutputService.plainText("# Заголовок\n**Жирный** `код` _курсив_")
        check(!speechPlain.contains("#") && !speechPlain.contains("*") && !speechPlain.contains("`") && speechPlain.contains("Заголовок") && speechPlain.contains("Жирный"), "Озвучка очищает markdown-разметку")

        let cuaCodeResult = ComputerUseService.shared.runCode("console.log('cua-ok'); 6 * 7", workspaceRoot: nil)
        check(cuaCodeResult.contains("cua-ok") && cuaCodeResult.contains("Результат: 42"), "Computer Use cua_run_code выполняет JavaScript и console.log")
        let cuaPermissionsResult = ComputerUseService.shared.runCode("cua.permissions()", workspaceRoot: nil)
        check(cuaPermissionsResult.contains("Результат:") && cuaPermissionsResult.contains("accessibility="), "Computer Use сообщает статус разрешений Accessibility/Screen Recording")

        let savedAutoResume = autoResumeEnabled
        autoResumeEnabled = !savedAutoResume
        let autoResumeToggled = autoResumeEnabled == !savedAutoResume
        autoResumeEnabled = savedAutoResume
        check(autoResumeToggled, "Настройка автопродолжения сессий сохраняется")

        let rawSession = pty.newSession(in: projectURL)
        let rawPromptDeadline = Date().addingTimeInterval(6)
        while !rawSession.output.contains("%") && Date() < rawPromptDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        rawSession.sendRaw("echo RAWPTY-\(30+7)\n")
        let rawEchoDeadline = Date().addingTimeInterval(6)
        while !rawSession.output.contains("RAWPTY-37") && Date() < rawEchoDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        let rawOK = rawSession.output.contains("RAWPTY-37")
        rawSession.sendSignal("SIGINT")
        pty.closeSession(rawSession.id)
        check(rawOK && pty.session(rawSession.id) == nil, "PTY sendRaw и sendSignal работают с живой сессией")

        // Browser input normalization.
        check(BrowserModel.normalize("localhost:3000")?.absoluteString == "http://localhost:3000", "Браузер открывает localhost по http")
        check(BrowserModel.normalize("example.com")?.absoluteString == "https://example.com", "Браузер открывает домены по https")
        check(BrowserModel.normalize("как собрать проект")?.absoluteString.hasPrefix("https://www.google.com/search?q=") == true, "Браузер превращает запрос в поиск")

        // Git snapshot and diff pane.
        let git = "/usr/bin/git"
        _ = await ShellRunner.capture(executable: git, arguments: ["-C", projectPath, "init", "-q"], cwd: projectPath, timeout: 10)
        _ = await ShellRunner.capture(executable: git, arguments: ["-C", projectPath, "config", "user.email", "selftest@melon.local"], cwd: projectPath, timeout: 10)
        _ = await ShellRunner.capture(executable: git, arguments: ["-C", projectPath, "config", "user.name", "Melon Self Test"], cwd: projectPath, timeout: 10)
        let gitFile = projectURL.appendingPathComponent("git-check.txt")
        try? "one\n".write(to: gitFile, atomically: true, encoding: .utf8)
        _ = await ShellRunner.capture(executable: git, arguments: ["-C", projectPath, "add", "git-check.txt"], cwd: projectPath, timeout: 10)
        let commit = await ShellRunner.capture(
            executable: git,
            arguments: ["-C", projectPath, "-c", "commit.gpgsign=false", "commit", "-qm", "initial"],
            cwd: projectPath,
            timeout: 10
        )
        check(commit.exitCode == 0, "git init/commit в тестовом проекте")
        try? "one\ntwo\n".write(to: gitFile, atomically: true, encoding: .utf8)
        let snapshot = await GitService.snapshot(path: projectPath)
        check(snapshot.isRepo, "GitService определяет репозиторий")
        let nestedPlain = projectURL.appendingPathComponent("selftest-not-a-repo", isDirectory: true)
        try? FileManager.default.createDirectory(at: nestedPlain, withIntermediateDirectories: true)
        check(GitService.isRepository(projectPath) && !GitService.isRepository(nestedPlain.path), "GitService считает репозиторием только папку с собственным .git")
        try? FileManager.default.removeItem(at: nestedPlain)
        check(snapshot.entries.contains(where: { $0.displayPath.hasSuffix("git-check.txt") }), "git status видит изменённый файл")
        check(snapshot.diffText.contains("+two"), "git diff содержит добавленную строку")
        let stat = await GitService.diffStat(path: projectPath)
        check((stat?.added ?? 0) >= 1 && (stat?.removed ?? -1) == 0, "git diff stat считает добавленные строки")
        try? FileManager.default.removeItem(at: gitFile)

        // Run button: long-running process, URL detection and stop.
        let runner = RunSession()
        let port = 18991
        let runProject = Project(name: "Selftest Run", path: projectPath)
        runner.start(command: "printf 'Serving HTTP on 127.0.0.1 port \(port) (http://localhost:\(port)/) ...\\n'; sleep 30", project: runProject) { _ in }
        let runDeadline = Date().addingTimeInterval(6)
        while runner.detectedURL == nil && runner.isRunning && Date() < runDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(runner.detectedURL?.contains("localhost:\(port)") == true, "RunSession находит локальный URL сервера")
        check(runner.output.contains("Serving HTTP"), "RunSession показывает вывод процесса")
        runner.stop()
        let stopDeadline = Date().addingTimeInterval(4)
        while runner.isRunning && Date() < stopDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(!runner.isRunning, "RunSession останавливает процесс")

        let exitRunner = RunSession()
        exitRunner.start(command: "sleep 30", project: runProject) { _ in }
        exitRunner.terminateForExit()
        check(!exitRunner.isRunning, "RunSession.terminateForExit останавливает процесс при выходе")

        // Quick restart: the old process termination must not finish the new run.
        let raceRunner = RunSession()
        raceRunner.start(command: "sleep 5", project: runProject) { _ in }
        raceRunner.start(command: "sleep 2; echo RESTART-OK", project: runProject) { _ in }
        try? await Task.sleep(nanoseconds: 900_000_000)
        check(raceRunner.isRunning && !raceRunner.output.contains("[процесс завершён"), "RunSession: завершение старого процесса не закрывает новый запуск")
        let raceDeadline = Date().addingTimeInterval(6)
        while raceRunner.isRunning && Date() < raceDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(!raceRunner.isRunning && raceRunner.output.contains("RESTART-OK") && raceRunner.exitCode == 0, "RunSession: новый запуск завершается штатно после быстрого перезапуска")

        // V2 plugins: panels and tools follow their switches.
        check(enabledPlugins().count == PluginID.allCases.count, "По умолчанию включены все \(PluginID.allCases.count) плагинов")
        openPane(.browser)
        check(activePane == .browser, "Плагин «Браузер» открывает свою панель")
        openPane(.chat)

        setPluginEnabled(.workspace, enabled: false)
        let withoutWorkspace = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(!isPluginEnabled(.workspace) && !withoutWorkspace.contains("read") && !withoutWorkspace.contains("write") && !withoutWorkspace.contains("glob"), "Выключение «Файлов» убирает файловые инструменты из function calling")
        check(withoutWorkspace.contains("bash") && withoutWorkspace.contains("web_fetch") && withoutWorkspace.contains("todo_write"), "Остальные плагины продолжают давать свои инструменты")
        setPluginEnabled(.workspace, enabled: true)

        let withoutProject = toolSchemas(hasProject: false).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(!withoutProject.contains("read") && !withoutProject.contains("bash") && withoutProject.contains("present"), "Без проекта файловые и терминальные инструменты скрыты, present остаётся доступным в рабочей области")
        check(withoutProject.contains("web_fetch") && withoutProject.contains("todo_write") && withoutProject.contains("ask_user_question") && withoutProject.contains("list_session"), "Без рабочей папки остаются веб, задачи, вопросы и обзор сессий")
        check(withoutProject.contains("stagehand_observe") && withoutProject.contains("stagehand_act") && withoutProject.contains("stagehand_screenshot"), "Без рабочей папки доступна браузерная автоматизация Stagehand")
        check(withoutProject.contains("im_history") && withoutProject.contains("im_read") && withoutProject.contains("im_send") && withoutProject.contains("im_members"), "Без рабочей папки доступны IM-инструменты")

        setPluginEnabled(.browser, enabled: false)
        openPane(.browser)
        let withoutBrowser = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(activePane == .chat && !withoutBrowser.contains("show_in_browser"), "Выключенный «Браузер» не открывается и не даёт show_in_browser")
        setPluginEnabled(.browser, enabled: true)

        let previousAccess = config.accessMode
        let previousPlanMode = config.planMode
        let previousSelectedThreadForAccess = selectedThreadID
        let accessPromptThread = threads.first(where: { $0.id == threadID })
            ?? ChatThread(title: "Проверка доступа", projectID: selectedProjectID)
        let accessPromptWorkspace = workspace(for: accessPromptThread)
        config.accessMode = .readOnly
        let readOnlyTools = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(readOnlyTools.contains("read") && readOnlyTools.contains("web_fetch") && !readOnlyTools.contains("write") && !readOnlyTools.contains("edit") && !readOnlyTools.contains("bash"), "Режим «Только чтение» скрывает write/edit/bash, оставляя чтение и веб")
        check(!readOnlyTools.contains("im_send") && !readOnlyTools.contains("im_reply") && !readOnlyTools.contains("im_send_file") && !readOnlyTools.contains("stagehand_act") && !readOnlyTools.contains("stagehand_navigate") && readOnlyTools.contains("stagehand_observe") && readOnlyTools.contains("im_read"), "Режим «Только чтение» скрывает IM-отправку и браузерные действия, оставляя чтение и снимки")
        let canonicalMutating = HarnessTools.mutatingTools.filter { HarnessTools.canonicalNames.contains($0) }
        let leakedMutatingSchemas = canonicalMutating.filter { readOnlyTools.contains($0) }.sorted()
        check(leakedMutatingSchemas.isEmpty, "Режим «Только чтение» скрывает все мутирующие инструменты из схем (\(leakedMutatingSchemas.joined(separator: ", ")))")
        let readOnlySideEffectTools = ["stagehand_screenshot", "list_mcp_resources", "lsp", "subagent", "skill", "team_task_list", "plugin_manager"]
        check(readOnlySideEffectTools.allSatisfy { readOnlyTools.contains($0) }, "В «Только чтение» остаются снимки браузера, MCP/LSP, субагент, навыки и списки плагинов/задач")
        check(AccessMode.readOnly.detail.contains("MCP") && AccessMode.readOnly.detail.contains("LSP") && AccessMode.readOnly.detail.contains("снимки") && AccessMode.readOnly.detail.contains("рабочей папке"), "Описание «Только чтение» честно говорит про MCP/LSP, снимки и рабочую папку")
        check(AccessMode.scopeNote.contains("всех чатов") && AccessMode.scopeNote.contains("субагент"), "Подпись режима говорит, что он действует для всех чатов и субагентов")
        let readOnlyPrompt = systemPrompt(project: accessPromptWorkspace, thread: accessPromptThread)
        check(readOnlyPrompt.contains("Режим доступа: «Только чтение»") && !readOnlyPrompt.contains("write(file_path") && !readOnlyPrompt.contains("edit(file_path") && !readOnlyPrompt.contains("bash(command"), "Системный промпт в «Только чтение» не перечисляет скрытые инструменты")
        check(readOnlyPrompt.contains("read(file_path") && readOnlyPrompt.contains("glob(pattern"), "Системный промпт в «Только чтение» перечисляет доступные инструменты чтения")
        let readOnlyExecutor = ToolExecutor(root: projectURL, accessMode: .readOnly) { _ in }
        let deniedWrite = await readOnlyExecutor.execute(name: "write", argumentsJSON: json(["file_path": "ro.txt", "content": "x"]))
        check(deniedWrite.isError, "ToolExecutor в режиме «Только чтение» блокирует write")
        let allowedRead = await readOnlyExecutor.execute(name: "read", argumentsJSON: json(["file_path": "selftest-output.txt"]))
        check(!allowedRead.isError, "ToolExecutor в режиме «Только чтение» разрешает read")
        let deniedIMSend = await readOnlyExecutor.execute(name: "im_send", argumentsJSON: json(["chat_id": "melon", "text": "x"]))
        check(deniedIMSend.isError && deniedIMSend.content.contains("Только чтение"), "ToolExecutor в режиме «Только чтение» блокирует im_send")
        let deniedClick = await readOnlyExecutor.execute(name: "browser_click", argumentsJSON: json(["ref": "e1"]))
        check(deniedClick.isError && deniedClick.content.contains("Только чтение"), "ToolExecutor в режиме «Только чтение» блокирует browser_click")
        var readOnlyLeaks: [String] = []
        for name in HarnessTools.mutatingTools.sorted() {
            let result = await readOnlyExecutor.execute(name: name, argumentsJSON: "{}")
            if !result.isError || !result.content.contains("не разрешает инструмент") {
                readOnlyLeaks.append(name)
            }
        }
        check(readOnlyLeaks.isEmpty, "ToolExecutor в «Только чтение» блокирует все мутирующие инструменты и алиасы (\(readOnlyLeaks.joined(separator: ", ")))")
        let readOnlyTeam = await handleHostTool(name: "team_tasks", arguments: ["action": "create", "title": "Только чтение"], threadID: threadID)
        check(readOnlyTeam.isError && readOnlyTeam.content.contains("Только чтение"), "Режим «Только чтение» блокирует изменение общих задач")
        let readOnlyPlugin = await handleHostTool(name: "plugin_manager", arguments: ["action": "set_plugin", "target": "browser", "enabled": false], threadID: threadID)
        check(readOnlyPlugin.isError && readOnlyPlugin.content.contains("Только чтение") && isPluginEnabled(.browser), "Режим «Только чтение» блокирует переключение плагинов")
        let subagentReadOnlyPrompt = subagentSystemPrompt(project: accessPromptWorkspace, thread: accessPromptThread, accessMode: .readOnly)
        check(subagentReadOnlyPrompt.contains("Только чтение") && subagentReadOnlyPrompt.contains(accessPromptWorkspace.path), "Промпт субагента сообщает режим доступа и рабочую папку")
        let subagentReadOnlySchemas = subagentToolSchemas(hasProject: true, thread: accessPromptThread, accessMode: .readOnly)
            .compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(!subagentReadOnlySchemas.contains("write") && !subagentReadOnlySchemas.contains("bash") && !subagentReadOnlySchemas.contains("present") && subagentReadOnlySchemas.contains("read"), "Схемы субагента наследуют «Только чтение» и не содержат хостовых инструментов")
        config.accessMode = .workspaceWrite
        check(toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }.contains("write"), "Режим «Запись в рабочей области» возвращает write")
        let snapshotPrompt = systemPrompt(project: accessPromptWorkspace, thread: accessPromptThread, accessMode: .readOnly)
        check(snapshotPrompt.contains("Режим доступа: «Только чтение»") && !snapshotPrompt.contains("write(file_path"), "Системный промпт берёт режим из снимка раунда, а не из живого config")
        let explicitReadOnlyTeam = await handleHostTool(name: "team_tasks", arguments: ["action": "create", "title": "Явный readOnly"], threadID: threadID, accessMode: .readOnly)
        check(explicitReadOnlyTeam.isError && explicitReadOnlyTeam.content.contains("Только чтение"), "team_tasks соблюдает режим исполнителя, а не живой config")
        let explicitReadOnlyPlugin = await handleHostTool(name: "plugin_manager", arguments: ["action": "set_plugin", "target": "browser", "enabled": false], threadID: threadID, accessMode: .readOnly)
        check(explicitReadOnlyPlugin.isError && explicitReadOnlyPlugin.content.contains("Только чтение") && isPluginEnabled(.browser), "plugin_manager соблюдает режим исполнителя, а не живой config")

        // Plan Mode: schemas, prompt and executor follow the thread of the round.
        var planThreadA = ChatThread(title: "План без утверждения", projectID: selectedProjectID)
        planThreadA.planApproved = false
        var planThreadB = ChatThread(title: "План утверждён", projectID: selectedProjectID)
        planThreadB.planApproved = true
        threads.insert(planThreadA, at: 0)
        threads.insert(planThreadB, at: 0)
        selectThread(planThreadB.id)
        config.planMode = true
        let planBNames = toolSchemas(hasProject: true, thread: planThreadB).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        let planANames = toolSchemas(hasProject: true, thread: planThreadA).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(planBNames.contains("write") && planBNames.contains("bash") && !planANames.contains("write") && !planANames.contains("bash"), "Plan Mode смотрит на план переданного потока, а не на activeThread")
        let subagentPlanNamesA = subagentToolSchemas(hasProject: true, thread: planThreadA, accessMode: .workspaceWrite)
            .compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        let subagentPlanNamesB = subagentToolSchemas(hasProject: true, thread: planThreadB, accessMode: .workspaceWrite)
            .compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(!subagentPlanNamesA.contains("write") && subagentPlanNamesB.contains("write") && subagentPlanNamesB.contains("bash"), "Схемы субагента наследуют состояние Plan Mode своего потока")
        selectThread(planThreadA.id)
        let planBNamesBackground = toolSchemas(hasProject: true, thread: planThreadB).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(planBNamesBackground.contains("write") && planBNamesBackground.contains("bash"), "Plan Mode: утверждённый фоновый чат сохраняет инструменты записи при активном неутверждённом")
        let planPromptA = systemPrompt(project: workspace(for: planThreadA), thread: planThreadA)
        let planPromptB = systemPrompt(project: workspace(for: planThreadB), thread: planThreadB)
        check(planPromptA.contains("Plan Mode включён") && !planPromptA.contains("write(file_path") && !planPromptA.contains("bash(command"), "Plan Mode: до утверждения промпт не перечисляет инструменты записи")
        check(planPromptB.contains("write(file_path") && planPromptB.contains("bash(command"), "Plan Mode: утверждённый план возвращает инструменты записи в промпт")
        let planExecutor = ToolExecutor(root: projectURL, accessMode: .workspaceWrite, planModePending: true, openBrowser: { _ in })
        let planDenied = await planExecutor.execute(name: "write", argumentsJSON: json(["file_path": "plan-denied.txt", "content": "x"]))
        check(planDenied.isError && planDenied.content.contains("Plan Mode"), "ToolExecutor в Plan Mode блокирует мутирующий вызов до утверждения")
        let planRead = await planExecutor.execute(name: "read", argumentsJSON: json(["file_path": "selftest-output.txt"]))
        check(!planRead.isError, "ToolExecutor в Plan Mode разрешает чтение")
        let planCode = await planExecutor.execute(name: "run_code", argumentsJSON: json(["code": "const r = callTool('write', {file_path: 'plan-ptc.txt', content: 'x'}); r.isError;"]))
        check(!planCode.isError && planCode.content.contains("Результат: true"), "run_code в Plan Mode не может писать до утверждения")
        let planTeam = await handleHostTool(name: "team_tasks", arguments: ["action": "create", "title": "Plan Mode"], threadID: threadID, accessMode: .workspaceWrite, planModePending: true)
        check(planTeam.isError && planTeam.content.contains("Plan Mode"), "Plan Mode блокирует изменение общих задач до утверждения плана")
        let planPlugin = await handleHostTool(name: "plugin_manager", arguments: ["action": "set_plugin", "target": "browser", "enabled": false], threadID: threadID, accessMode: .workspaceWrite, planModePending: true)
        check(planPlugin.isError && planPlugin.content.contains("Plan Mode") && isPluginEnabled(.browser), "Plan Mode блокирует переключение плагинов до утверждения плана")
        let subagentPlanPrompt = subagentSystemPrompt(project: workspace(for: planThreadA), thread: planThreadA, accessMode: .workspaceWrite)
        check(subagentPlanPrompt.contains("Plan Mode") && subagentPlanPrompt.contains("не утверждён"), "Промпт субагента сообщает, что план ещё не утверждён")
        threads.removeAll { $0.id == planThreadA.id || $0.id == planThreadB.id }
        config.planMode = previousPlanMode
        if let previousThread = previousSelectedThreadForAccess, threads.contains(where: { $0.id == previousThread }) {
            selectThread(previousThread)
        }

        config.accessMode = .fullAccess
        let outsideURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("melon-v2-selftest-outside-\(UUID().uuidString).txt")
        try? "outside\n".write(to: outsideURL, atomically: true, encoding: .utf8)
        if FileManager.default.fileExists(atPath: outsideURL.path) {
            let fullExecutor = ToolExecutor(root: projectURL, accessMode: .fullAccess) { _ in }
            let fullRead = await fullExecutor.execute(name: "read", argumentsJSON: json(["file_path": outsideURL.path]))
            check(!fullRead.isError && fullRead.content.contains("outside"), "Режим «Полный доступ» читает файлы вне рабочей папки")
            let outsideDir = outsideURL.deletingLastPathComponent().path
            let fullBash = await fullExecutor.execute(name: "bash", argumentsJSON: json(["command": "pwd", "workdir": outsideDir, "timeoutMs": 5000]))
            check(!fullBash.isError, "Режим «Полный доступ» разрешает bash workdir вне рабочей папки")
            let confinedExecutor = ToolExecutor(root: projectURL, accessMode: .workspaceWrite) { _ in }
            let confinedRead = await confinedExecutor.execute(name: "read", argumentsJSON: json(["file_path": outsideURL.path]))
            check(confinedRead.isError, "Режим «Запись в рабочей области» не выпускает read за пределы рабочей папки")
            let confinedBash = await confinedExecutor.execute(name: "bash", argumentsJSON: json(["command": "pwd", "workdir": outsideDir, "timeoutMs": 5000]))
            check(confinedBash.isError, "Режим «Запись в рабочей области» не выпускает bash workdir за пределы рабочей папки")
            config.accessMode = .workspaceWrite
            let explicitFullPresent = await handleHostTool(name: "present", arguments: ["files": [["path": outsideURL.path, "description": "Вне папки"]]], threadID: threadID, accessMode: .fullAccess)
            check(!explicitFullPresent.isError && (threads.first(where: { $0.id == threadID })?.presentedFiles ?? []).contains(outsideURL.path), "present соблюдает режим исполнителя: fullAccess показывает файл вне папки даже при config workspaceWrite")
            config.accessMode = .fullAccess
            let fallbackPresent = await handleHostTool(name: "present", arguments: ["files": [["path": outsideURL.path]]], threadID: threadID)
            check(!fallbackPresent.isError && (threads.first(where: { $0.id == threadID })?.presentedFiles ?? []).contains(outsideURL.path), "Без явного режима present берёт config.accessMode (fullAccess)")
            let explicitConfinedPresent = await handleHostTool(name: "present", arguments: ["files": [["path": outsideURL.path]]], threadID: threadID, accessMode: .workspaceWrite)
            check(explicitConfinedPresent.isError && explicitConfinedPresent.content.contains("выходит за пределы"), "present соблюдает режим исполнителя: workspaceWrite отклоняет файл вне папки даже при config fullAccess")
            config.accessMode = .workspaceWrite
            let confinedPresent = await handleHostTool(name: "present", arguments: ["files": [["path": outsideURL.path]]], threadID: threadID)
            check(confinedPresent.isError && confinedPresent.content.contains("выходит за пределы"), "В «Записи в рабочей области» present не показывает файл вне папки")
            config.accessMode = .fullAccess
            if let presentedIndex = threads.firstIndex(where: { $0.id == threadID }) { threads[presentedIndex].presentedFiles = nil }
        } else {
            check(false, "Удалось создать файл вне рабочей папки для проверки fullAccess")
        }
        try? FileManager.default.removeItem(at: outsideURL)
        config.accessMode = previousAccess

        openChanges()
        check(activePane == .changes, "Плагин «Изменения» открывает git diff")
        setPluginEnabled(.changes, enabled: false)
        check(activePane == .chat && !isPluginEnabled(.changes), "Выключение активного плагина возвращает в чат")
        setPluginEnabled(.changes, enabled: true)

        openIntegration()
        check(showSettings == true && settingsTab == .general, "Настройки открываются на вкладке «Общие»")
        closeSettings()
        check(showSettings == false, "Окно настроек закрывается")
        openSettings(tab: .plugins)
        check(showSettings && settingsTab == .plugins && SettingsTab.allCases.map(\.title) == ["Аккаунт", "Общие", "Провайдеры", "Плагины", "MCP"], "Вкладка «Плагины» и меню настроек")
        openSettings()
        check(settingsTab == .account, "Настройки по умолчанию открывают «Аккаунт»")
        closeSettings()

        // Editing the Melon API Base URL in General must update the chat
        // gateway, the account backend and the remembered key together.
        let savedConfigForBaseURL = config
        let savedConnectionForBaseURL = connectionState
        config.melonBaseURL = "https://stale.example/v1"
        let baseURLState = await saveIntegration(apiKey: "test-key", baseURL: baseURL)
        check(
            config.melonBaseURL == AppModel.normalizedBaseURL(baseURL)
                && config.baseURL == AppModel.normalizedBaseURL(baseURL)
                && config.melonAPIKey == "test-key"
                && isMelonProviderActive
                && baseURLState.isConnected,
            "Base URL Melon API сохраняется в melonBaseURL, baseURL и melonAPIKey"
        )
        config = savedConfigForBaseURL
        connectionState = savedConnectionForBaseURL
        save()

        // Providers: independent OpenAI-compatible gateways alongside Melon API.
        let providerSavedBase = config.baseURL
        let providerSavedKey = config.apiKey
        let providerSavedDefaultModel = config.selectedModel
        let providerSavedDefaultProvider = config.selectedProviderID
        check(saveProviderProfile(id: nil, name: "Bad", baseURL: "not a url", apiKey: "k") == nil, "Провайдер с некорректным Base URL отклоняется")
        check(saveProviderProfile(id: nil, name: "No key", baseURL: baseURL, apiKey: "   ") == nil, "Провайдер без API-ключа отклоняется")
        let customProvider = saveProviderProfile(id: nil, name: "Custom mock", baseURL: baseURL, apiKey: "test-key")
        check(customProvider != nil && config.providers.contains(where: { $0.id == customProvider?.id }), "Пользовательский провайдер сохраняется")
        check(
            config.baseURL == providerSavedBase && config.apiKey == providerSavedKey
                && config.selectedProviderID == providerSavedDefaultProvider,
            "Добавление провайдера не подменяет и не отключает Melon API"
        )
        let editedProvider = saveProviderProfile(id: customProvider?.id, name: "Custom mock 2", baseURL: baseURL, apiKey: "test-key")
        let editedCopies = config.providers.filter { $0.id == customProvider?.id }
        check(
            editedProvider?.id == customProvider?.id && editedCopies.count == 1 && editedCopies.first?.name == "Custom mock 2",
            "Пользовательский провайдер редактируется без дублей"
        )
        if let providerID = editedProvider?.id {
            let loadResult = await refreshProviderModels(providerID)
            var loadedCount = 0
            if case .success(let count) = loadResult { loadedCount = count }
            let storedProfile = config.providers.first(where: { $0.id == providerID })
            check(loadedCount == 2 && storedProfile?.models.count == 2, "Провайдер загружает модели из /models")
            check(storedProfile?.models.allSatisfy(\.enabled) == true, "Загруженные модели провайдера включены по умолчанию")
            check(config.baseURL == providerSavedBase && config.apiKey == providerSavedKey, "Загрузка моделей провайдера не меняет Melon API")
            saveProviderProfile(id: providerID, name: "Custom mock renamed", baseURL: baseURL, apiKey: "test-key")
            check(config.providers.first(where: { $0.id == providerID })?.models.count == 2, "Переименование провайдера сохраняет загруженные модели")
            setProviderModelReasoningEffort(providerID: providerID, modelID: "mock-plain-model", effort: .high)
            check(
                config.providers.first(where: { $0.id == providerID })?.models.first(where: { $0.id == "mock-plain-model" })?.reasoningEffort == .high,
                "Переключение уровня рассуждений модели провайдера сохраняется"
            )

            let available = availableModels()
            check(
                available.contains(where: { $0.id == "mock-tool-model" && $0.providerID == nil })
                    && available.contains(where: { $0.id == "mock-tool-model" && $0.providerID == providerID }),
                "Модели Melon API и провайдера с одинаковым ID сосуществуют в списке выбора"
            )
            check(
                config.models.contains(where: { $0.id == "mock-tool-model" })
                    && available.contains(where: { $0.id == "mock-plain-model" && $0.providerID == providerID }),
                "Каталог Melon API остаётся на месте после загрузки моделей провайдера"
            )

            var providerModels = config.providers.first(where: { $0.id == providerID })?.models ?? []
            if let modelIndex = providerModels.firstIndex(where: { $0.id == "mock-tool-model" }) {
                providerModels[modelIndex].contextWindow = 64_000
                providerModels[modelIndex].maxOutputTokens = 4_096
                providerModels[modelIndex].reasoningEffort = .low
            }
            saveProviderModels(id: providerID, models: providerModels)
            let configuredSelection = ModelSelection(providerID: providerID, modelID: "mock-tool-model")
            check(effectiveContextWindow(for: configuredSelection) == 64_000, "Лимит входных токенов модели провайдера применяется")
            check(effectiveMaxOutputTokens(for: configuredSelection) == 4_096, "Лимит выходных токенов модели провайдера применяется")
            check(effectiveReasoningEffort(for: configuredSelection) == .low, "Уровень рассуждений модели провайдера применяется")

            modelPickerSetsDefault = true
            chooseModel("mock-tool-model", providerID: providerID)
            modelPickerSetsDefault = false
            check(
                config.selectedProviderID == providerID && config.selectedModel == "mock-tool-model",
                "Модель провайдера выбирается отдельно от одинаковой модели Melon API"
            )
            check(currentModel.providerID == providerID && currentModel.maxOutputTokens == 4_096, "Текущая модель разрешается из провайдера по providerID")
            let routedClient = try? makeClient(for: defaultModelSelection)
            check(
                routedClient?.apiKey == "test-key"
                    && AppModel.normalizedBaseURL(routedClient?.baseURL.absoluteString ?? "") == AppModel.normalizedBaseURL(baseURL),
                "Запрос к модели провайдера идёт через его Base URL и ключ"
            )
            check(config.baseURL == providerSavedBase && config.apiKey == providerSavedKey, "Выбор модели провайдера не отключает Melon API")

            let subSelection = setSubagentModel("mock-plain-model", providerID: providerID)
            check(
                config.subagentProviderID == providerID && config.subagentModel == "mock-plain-model"
                    && subSelection.providerID == providerID,
                "Модель субагентов выбирается из провайдера"
            )
            check(
                subagentModelID() == "mock-plain-model" && subagentSelection().providerID == providerID,
                "Субагент маршрутизируется в выбранного провайдера"
            )

            let secondProvider = saveProviderProfile(id: nil, name: "Second mock", baseURL: baseURL, apiKey: "test-key")
            if let secondID = secondProvider?.id {
                let secondResult = await refreshProviderModels(secondID)
                var secondCount = 0
                if case .success(let count) = secondResult { secondCount = count }
                check(
                    secondCount == 2 && config.providers.contains(where: { $0.id == providerID })
                        && config.providers.contains(where: { $0.id == secondID }),
                    "Несколько пользовательских провайдеров работают одновременно"
                )
                check(
                    availableModels().filter { $0.providerID == secondID }.count == 2
                        && config.selectedProviderID == providerID && config.baseURL == providerSavedBase,
                    "Второй провайдер не отключает первый и Melon API"
                )
                deleteProviderProfile(secondID)
            }

            var disabledModels = config.providers.first(where: { $0.id == providerID })?.models ?? []
            if let modelIndex = disabledModels.firstIndex(where: { $0.id == "mock-tool-model" }) {
                disabledModels[modelIndex].enabled = false
            }
            saveProviderModels(id: providerID, models: disabledModels)
            check(
                config.selectedProviderID == providerID && config.selectedModel == "mock-plain-model",
                "Выключение выбранной модели переключает на доступную модель провайдера"
            )

            deleteProviderProfile(providerID)
            check(
                config.providers.contains(where: { $0.id == providerID }) == false
                    && config.selectedProviderID == nil && config.subagentProviderID == nil
                    && (config.subagentModel.isEmpty || config.models.contains(where: { $0.id == config.subagentModel }))
                    && config.models.contains(where: { $0.id == config.selectedModel }),
                "Удаление провайдера возвращает выбор на Melon API и не трогает другие провайдеры"
            )
        }

        let emptyProvider = saveProviderProfile(id: nil, name: "Empty mock", baseURL: baseURL, apiKey: "test-key")
        if let emptyID = emptyProvider?.id {
            config.selectedProviderID = emptyID
            config.selectedModel = "mock-tool-model"
            check(
                resolvedProviderID(emptyID, modelID: "mock-tool-model") == nil && defaultModelSelection.providerID == nil,
                "Провайдер без загруженных моделей не перехватывает модель Melon API"
            )
            saveProviderModels(id: emptyID, models: [ProviderModelConfig(id: "provider-only-model", enabled: true)])
            check(
                config.selectedProviderID == nil && config.selectedModel == "mock-tool-model",
                "Загрузка моделей провайдера не переключает выбранную модель Melon API"
            )
            deleteProviderProfile(emptyID)
        }

        let badKeyProvider = saveProviderProfile(id: nil, name: "Bad key", baseURL: baseURL, apiKey: "wrong-key")
        if let badID = badKeyProvider?.id {
            saveProviderModels(id: badID, models: [ProviderModelConfig(id: "kept-model", enabled: true)])
            let badResult = await refreshProviderModels(badID)
            var badMessage = ""
            if case .failure(let error) = badResult { badMessage = Formatting.errorText(error) }
            check(
                badMessage.contains("401")
                    && config.providers.first(where: { $0.id == badID })?.models.contains(where: { $0.id == "kept-model" }) == true,
                "Ошибка загрузки моделей провайдера не стирает уже добавленные модели"
            )
            deleteProviderProfile(badID)
        }

        let legacyProfileData = Data("{\"id\":\"\(UUID().uuidString)\",\"name\":\"Old\",\"baseURL\":\"https://old.example/v1\",\"apiKey\":\"k\"}".utf8)
        let legacyProfile = try? JSONDecoder().decode(ProviderProfile.self, from: legacyProfileData)
        check(
            legacyProfile?.models.isEmpty == true && legacyProfile?.name == "Old",
            "Старый профиль провайдера декодируется с пустым списком моделей"
        )
        var legacyConfig = AppConfig()
        legacyConfig.melonBaseURL = "https://api.melon.su/v1"
        legacyConfig.melonAPIKey = "melon-key"
        legacyConfig.baseURL = "https://legacy.example/v1"
        legacyConfig.apiKey = "legacy-key"
        let migrated = AppModel.migrateProviderConfiguration(&legacyConfig)
        check(
            migrated && legacyConfig.baseURL == "https://api.melon.su/v1"
                && legacyConfig.apiKey == "melon-key"
                && legacyConfig.providers.count == 1
                && legacyConfig.providers.first?.baseURL == "https://legacy.example/v1"
                && legacyConfig.selectedProviderID == legacyConfig.providers.first?.id,
            "Старый конфиг с пользовательским шлюзом мигрирует: Melon API восстановлен, провайдер сохранён"
        )

        config.selectedProviderID = providerSavedDefaultProvider
        config.selectedModel = providerSavedDefaultModel
        config.subagentModel = ""
        config.subagentProviderID = nil
        config.baseURL = providerSavedBase
        config.apiKey = providerSavedKey
        save()

        // MCP settings: create, toggle, edit, validate and delete mcp.json servers.
        let mcpSettingsFile = dataDirectory.appendingPathComponent("mcp.json")
        let mcpSettingsServer = MCPServerConfig(
            id: "settings-selftest",
            name: "Settings Test",
            command: "python3",
            arguments: ["-u", "server.py"],
            environment: ["TOKEN": "abc"],
            cwd: "/tmp",
            enabled: true
        )
        do {
            try saveMCPServer(mcpSettingsServer)
            let stored = try mcpFileServers()
            let saved = stored.first(where: { $0.id == "settings-selftest" })
            check(
                saved?.name == "Settings Test" && saved?.arguments == ["-u", "server.py"]
                    && saved?.environment?["TOKEN"] == "abc" && saved?.cwd == "/tmp",
                "MCP-настройки сохраняют сервер в mcp.json"
            )
            let mcpPerms = ((try? FileManager.default.attributesOfItem(atPath: mcpSettingsFile.path))?[.posixPermissions] as? NSNumber)?.intValue
            check(mcpPerms == 0o600, "mcp.json хранится с правами 600")
            try setMCPServerEnabled(id: "settings-selftest", enabled: false)
            let toggled = try mcpFileServers().first(where: { $0.id == "settings-selftest" })
            check(toggled?.isEnabled == false, "MCP-сервер выключается из настроек")
            var editedMCP = saved ?? mcpSettingsServer
            editedMCP.name = "Settings Test 2"
            editedMCP.url = baseURL + "/mcp"
            editedMCP.token = "token-1"
            editedMCP.enabled = true
            try saveMCPServer(editedMCP)
            let reloaded = try mcpFileServers().first(where: { $0.id == "settings-selftest" })
            check(
                reloaded?.name == "Settings Test 2" && reloaded?.isHTTP == true
                    && reloaded?.token == "token-1" && reloaded?.enabled == true,
                "MCP-сервер редактируется из настроек"
            )
            let countBeforeUpsert = try mcpFileServers().count
            try saveMCPServer(editedMCP)
            let countAfterUpsert = try mcpFileServers().count
            check(countAfterUpsert == countBeforeUpsert, "Повторное сохранение MCP-сервера обновляет запись")
            check((try? saveMCPServer(MCPServerConfig(id: "bad-mcp", command: ""))) == nil, "MCP-сервер без команды и URL отклоняется")
            check((try? saveMCPServer(MCPServerConfig(id: "bad-url", command: "python3", url: "ftp://bad"))) == nil, "MCP-сервер с некорректным URL отклоняется")
            try deleteMCPServer(id: "settings-selftest")
            let afterDelete = try mcpFileServers()
            check(afterDelete.contains(where: { $0.id == "settings-selftest" }) == false, "MCP-сервер удаляется из mcp.json")
        } catch {
            check(false, "MCP-настройки: \(Formatting.errorText(error))")
        }
        try? FileManager.default.removeItem(at: mcpSettingsFile)

        // Default workspace: chats without a project have their own working folder.
        let previousSelectionThread = selectedThreadID
        let previousSelectionProject = selectedProjectID
        let defaultWorkspace = defaultWorkspaceProject
        check(defaultWorkspace.id == AppModel.defaultWorkspaceID && defaultWorkspace.name == "Рабочая область", "Рабочая область по умолчанию доступна без проекта")
        check(FileManager.default.fileExists(atPath: defaultWorkspace.path) && defaultWorkspace.path == ensureDefaultWorkspace().path, "Рабочая область по умолчанию создаёт папку")
        check(defaultWorkspace.path.hasSuffix("/Melon Harness") && defaultWorkspace.path == AppModel.defaultWorkspaceDirectory.path && !defaultWorkspace.path.contains("/Documents/"), "Рабочая область хранится в ~/Melon Harness вне ~/Documents")
        check(defaultWorkspaceError == nil, "Рабочая область по умолчанию создаётся без ошибки")

        let defaultThread = ChatThread(title: "Проверка рабочей области", projectID: nil)
        let resolvedWorkspace = workspace(for: defaultThread)
        check(resolvedWorkspace.id == AppModel.defaultWorkspaceID, "Чат без проекта получает рабочую область по умолчанию")
        let defaultPrompt = systemPrompt(project: resolvedWorkspace, thread: defaultThread)
        check(defaultPrompt.contains("Рабочая область по умолчанию") && defaultPrompt.contains(resolvedWorkspace.path), "Системный промпт описывает рабочую папку по умолчанию и её путь")
        check(!defaultPrompt.contains("Проект не выбран"), "Системный промпт не пишет «Проект не выбран» для чата в рабочей области")

        let defaultTools = toolSchemas(hasProject: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(defaultTools.contains("read") && defaultTools.contains("write") && defaultTools.contains("bash") && defaultTools.contains("present"), "В рабочей области агенту доступны файлы, терминал и present")

        let defaultExecutor = ToolExecutor(root: resolvedWorkspace.url) { _ in }
        let defaultWrite = await defaultExecutor.execute(
            name: "write",
            argumentsJSON: json(["file_path": "melonselftest-default.txt", "content": "default workspace\n"])
        )
        let defaultFile = resolvedWorkspace.url.appendingPathComponent("melonselftest-default.txt")
        check(!defaultWrite.isError && ((try? String(contentsOf: defaultFile, encoding: .utf8)) == "default workspace\n"), "write работает в рабочей области по умолчанию")
        let defaultBash = await defaultExecutor.execute(name: "bash", argumentsJSON: json(["command": "pwd", "timeoutMs": 5000]))
        check(!defaultBash.isError && defaultBash.content.contains(resolvedWorkspace.path), "bash работает в рабочей области по умолчанию")

        // present works for a default-workspace chat too.
        let defaultChat = ChatThread(title: "Проверка present", projectID: nil)
        threads.insert(defaultChat, at: 0)
        selectedThreadID = defaultChat.id
        selectedProjectID = nil
        let defaultPresent = await handleHostTool(
            name: "present",
            arguments: ["files": [["path": "melonselftest-default.txt", "description": "Файл рабочей области"]]],
            threadID: defaultChat.id
        )
        check(!defaultPresent.isError && activeThread?.presentedFiles == ["melonselftest-default.txt"], "present работает в рабочей области по умолчанию")
        check(presentedFileURL("melonselftest-default.txt")?.path == defaultFile.path, "presentedFileURL находит файл в рабочей области по умолчанию")

        // Run command for the default workspace is persisted in config.
        let previousDefaultRun = config.defaultRunCommand
        setRunCommand("python3 -m http.server 8080", for: AppModel.defaultWorkspaceID)
        check(config.defaultRunCommand == "python3 -m http.server 8080" && defaultWorkspaceProject.runCommand == "python3 -m http.server 8080", "Команда запуска рабочей области сохраняется")
        setRunCommand(previousDefaultRun, for: AppModel.defaultWorkspaceID)

        // Agent discovery names the default workspace instead of saying there is no project.
        let defaultAgents = await handleHostTool(name: "list_agents", arguments: [:], threadID: defaultChat.id)
        check(!defaultAgents.isError && defaultAgents.content.contains("Рабочая область") && defaultAgents.content.contains(resolvedWorkspace.path), "list_agents показывает рабочую папку по умолчанию")
        let defaultWorkspaces = await handleHostTool(name: "list_workspace", arguments: [:], threadID: defaultChat.id)
        check(!defaultWorkspaces.isError && defaultWorkspaces.content.contains("default") && defaultWorkspaces.content.contains(resolvedWorkspace.path), "list_workspace показывает рабочую область по умолчанию")
        let defaultSessions = await handleHostTool(name: "list_session", arguments: ["workspace_id": "default"], threadID: defaultChat.id)
        check(!defaultSessions.isError && defaultSessions.content.contains(defaultChat.id.uuidString), "list_session фильтрует чаты рабочей области по workspace_id: default")

        // Idle todos: in-progress tasks return to pending when the agent is not running.
        let todoThread = ChatThread(
            title: "Проверка задач",
            projectID: nil,
            todos: [
                TodoItem(content: "Готово", status: .completed),
                TodoItem(content: "В работе", status: .inProgress),
                TodoItem(content: "Ожидает", status: .pending)
            ]
        )
        threads.insert(todoThread, at: 0)
        settleInProgressTodos(threadID: todoThread.id)
        let settled = threads.first(where: { $0.id == todoThread.id })?.todos ?? []
        check(settled.count == 3 && settled[0].status == .completed && settled[1].status == .pending && settled[2].status == .pending, "Незавершённые задачи возвращаются в pending после окончания хода")
        let launchTodos = AppModel.settleIdleTodos([
            TodoItem(content: "Готово", status: .completed),
            TodoItem(content: "В работе", status: .inProgress),
            TodoItem(content: "Ожидает", status: .pending)
        ]) ?? []
        check(launchTodos.count == 3 && launchTodos[0].status == .completed && launchTodos[1].status == .pending && launchTodos[2].status == .pending, "При запуске приложения задачи «в работе» становятся pending")

        // End-to-end: the agent itself creates a file in the default workspace.
        newChat()
        draft = "DEFAULT-WORKSPACE-SELFTEST создай файл в рабочей области"
        send()
        let defaultRunDeadline = Date().addingTimeInterval(35)
        while isAgentRunning && Date() < defaultRunDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(!isAgentRunning, "Агент в рабочей области завершил цикл")
        let agentThread = activeThread
        check(agentThread?.projectID == nil, "Чат агента остался в рабочей области без проекта")
        let agentFile = resolvedWorkspace.url.appendingPathComponent("selftest-default-agent.txt")
        let agentFileText = (try? String(contentsOf: agentFile, encoding: .utf8)) ?? ""
        check(agentFileText == "Создано агентом в рабочей области по умолчанию\n", "Агент записал файл в рабочей области по умолчанию без проекта")
        let agentCalls = agentThread?.messages.filter { $0.role == .assistant }.flatMap(\.toolCalls) ?? []
        let finalAgentMessage = agentThread?.messages.last(where: { $0.role == .assistant })
        check(
            finalAgentMessage?.rounds?.count == 2
                && finalAgentMessage?.answerPresentation.final?.contains("DEFAULT-WORKSPACE-MARKER") == true,
            "Агент в рабочей области сохраняет раунды и финальный ответ"
        )
        check(agentCalls.contains(where: { $0.name == "write" && !$0.isError }), "В рабочей области агенту выданы файловые инструменты (write)")
        check(agentThread?.messages.last(where: { $0.role == .assistant })?.text.contains("DEFAULT-WORKSPACE-MARKER") == true, "Агент в рабочей области получил финальный ответ")
        try? FileManager.default.removeItem(at: agentFile)
        if let agentThreadID = agentThread?.id { deleteThread(agentThreadID) }

        deleteThread(defaultChat.id)
        deleteThread(todoThread.id)
        try? FileManager.default.removeItem(at: defaultFile)

        // Clearing a chat also clears its todos, presented files and draft.
        var clearTarget = ChatThread(title: "Очистка", projectID: nil)
        clearTarget.messages = [ChatMessage(role: .user, text: "привет")]
        clearTarget.todos = [TodoItem(content: "Задача", status: .inProgress)]
        clearTarget.presentedFiles = ["a.txt"]
        clearTarget.draft = "черновик"
        clearTarget.summary = "старая сводка"
        clearTarget.compactedCount = 4
        clearTarget.goal = "старая цель"
        clearTarget.goalDone = true
        clearTarget.planApproved = true
        threads.insert(clearTarget, at: 0)
        selectThread(clearTarget.id)
        draft = "черновик"
        clearActiveThread()
        let cleared = threads.first(where: { $0.id == clearTarget.id })
        check(cleared?.messages.isEmpty == true && cleared?.todos == nil && cleared?.presentedFiles == nil && cleared?.draft == nil && draft.isEmpty, "clearActiveThread очищает сообщения, задачи, результаты и черновик")
        check(cleared?.summary == nil && cleared?.compactedCount == nil && cleared?.goal == nil && cleared?.goalDone == nil && cleared?.planApproved == nil, "clearActiveThread сбрасывает сводку, сжатие, цель и утверждение плана")
        deleteThread(clearTarget.id)

        // Queue: several prompts are appended (not replaced), and stopping the
        // running chat keeps prompts queued for another chat.
        let queueA = ChatThread(title: "Очередь A", projectID: nil)
        let queueB = ChatThread(title: "Очередь B", projectID: nil)
        threads.insert(queueA, at: 0)
        threads.insert(queueB, at: 0)
        queuedPrompts = []
        let savedQueueSelection = selectedThreadID
        isAgentRunning = true
        runningThreadID = queueA.id
        selectedThreadID = queueA.id
        draft = "первое в очереди"
        send()
        draft = "второе в очереди"
        send()
        let queuedForA = queuedPrompts.filter { $0.threadID == queueA.id }
        check(queuedForA.count == 2 && queuedForA.map(\.text) == ["первое в очереди", "второе в очереди"], "Несколько сообщений встают в очередь, не заменяя друг друга")
        queuedPrompts.append(QueuedPrompt(threadID: queueB.id, text: "в очереди", attachments: nil))
        stopAgent()
        check(runningThreadID == nil && queuedPrompts.count == 1 && queuedPrompts.first?.text == "в очереди" && queuedPrompts.first?.threadID == queueB.id, "stopAgent сохраняет очередь другого чата")
        isAgentRunning = false
        agentStatusText = ""
        queuedPrompts = []
        selectedThreadID = savedQueueSelection
        deleteThread(queueA.id)
        deleteThread(queueB.id)

        // Drafts are kept per chat and do not leak into another chat.
        let draftA = ChatThread(title: "Черновик A", projectID: nil)
        var draftB = ChatThread(title: "Черновик B", projectID: nil)
        draftB.draft = "черновик B"
        threads.insert(draftA, at: 0)
        threads.insert(draftB, at: 0)
        selectThread(draftA.id)
        draft = "черновик A"
        selectThread(draftB.id)
        check(draft == "черновик B", "Черновик B восстанавливается при переключении")
        selectThread(draftA.id)
        check(draft == "черновик A", "Черновик A восстанавливается при переключении")
        draft = ""
        deleteThread(draftA.id)
        deleteThread(draftB.id)

        // Context window trimming keeps the system prompt and the last turn.
        var bigHistory = ChatThread(title: "Большая история", projectID: nil)
        var bigMessages: [ChatMessage] = []
        for turn in 0..<12 {
            bigMessages.append(ChatMessage(role: .user, text: "Ход \(turn): " + String(repeating: "а", count: 20_000)))
            bigMessages.append(ChatMessage(role: .assistant, text: "Ответ \(turn): " + String(repeating: "б", count: 20_000)))
        }
        bigHistory.messages = bigMessages
        let fitted = apiMessages(for: bigHistory)
        let firstUser = fitted.first(where: { $0["role"] as? String == "user" })?["content"] as? String ?? ""
        let lastUser = fitted.last(where: { $0["role"] as? String == "user" })?["content"] as? String ?? ""
        check(fitted.first?["role"] as? String == "system", "Обрезка контекста сохраняет системный промпт")
        check(!firstUser.hasPrefix("Ход 0:") && lastUser.hasPrefix("Ход 11:"), "Обрезка контекста удаляет старые ходы и оставляет последний")
        let fittedChars = fitted.reduce(0) { $0 + (($1["content"] as? String)?.count ?? 0) }
        check(fittedChars <= 320_000, "Обрезка контекста укладывает историю в бюджет окна")

        // Context estimate and manual Compact: the request keeps the system
        // prompt and the last turn, the chat keeps its visible history.
        var compactThread = ChatThread(title: "Сжатие контекста", projectID: nil)
        var compactMessages: [ChatMessage] = []
        for turn in 0..<6 {
            compactMessages.append(ChatMessage(role: .user, text: "Вопрос \(turn): " + String(repeating: "а", count: 4_000)))
            compactMessages.append(ChatMessage(role: .assistant, text: "Ответ \(turn): " + String(repeating: "б", count: 4_000)))
        }
        compactThread.messages = compactMessages
        threads.insert(compactThread, at: 0)
        selectThread(compactThread.id)
        let beforeCompact = estimatedContextTokens
        compactActiveThread()
        let compactedThread = threads.first(where: { $0.id == compactThread.id })
        let afterCompact = estimatedContextTokens
        check(compactedThread?.compactedCount == 10, "Компакт сжимает контекст до последнего хода")
        check(compactedThread?.messages.count == 12, "Компакт сохраняет видимую историю чата")
        check(afterCompact < beforeCompact && afterCompact > 0, "Оценка контекста падает после сжатия")
        let compactedRequest = apiMessages(for: compactedThread ?? compactThread)
        let compactedUsers = compactedRequest.filter { $0["role"] as? String == "user" }
        check(compactedUsers.count == 1, "В запрос после сжатия идёт только последний ход")
        if let compactedThread { deleteThread(compactedThread.id) }

        // Retries after 429: the first request fails, the retry succeeds.
        newChat()
        draft = "RETRY-429-SELFTEST повтори запрос"
        send()
        let retryDeadline = Date().addingTimeInterval(30)
        while isAgentRunning && Date() < retryDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let retryMessage = activeThread?.messages.last(where: { $0.role == .assistant })
        check(!isAgentRunning, "Агент завершил повтор после 429")
        check(retryMessage?.text.contains("RETRY-OK-MARKER") == true && retryMessage?.isError == false, "MelonClient повторяет запрос после 429 и получает ответ")
        check((retryMessage?.toolCalls.isEmpty ?? false), "Ответ после 429 без инструментов")
        if let retryThreadID = activeThread?.id { deleteThread(retryThreadID) }

        // S-08: a dropped stream keeps the partial answer and «Продолжить» resumes it.
        newChat()
        draft = "CONTINUE-SELFTEST начни ответ"
        send()
        let continueErrorDeadline = Date().addingTimeInterval(30)
        while isAgentRunning && Date() < continueErrorDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let partialMessage = activeThread?.messages.last(where: { $0.role == .assistant })
        let partialMessageID = partialMessage?.id
        check(
            !isAgentRunning && partialMessage?.isError == true && partialMessage?.text.contains("Начало ответа") == true,
            "S-08: обрыв потока сохраняет частичный ответ"
        )
        check(
            partialMessage?.errorNotice?.contains("Частичный ответ сохранён") == true,
            "S-08: ошибка предлагает «Продолжить» или «Повторить»"
        )
        continueLastTurn()
        let continueDeadline = Date().addingTimeInterval(30)
        while isAgentRunning && Date() < continueDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let continuedThread = activeThread
        let continuedPartial = continuedThread?.messages.first(where: { $0.id == partialMessageID })
        let continuedFinal = continuedThread?.messages.last(where: { $0.role == .assistant })
        check(
            !isAgentRunning && continuedFinal?.text.contains("CONTINUE-OK-MARKER") == true && continuedFinal?.isError == false,
            "S-08: «Продолжить» дописывает ответ после обрыва"
        )
        check(
            continuedPartial?.isError == false && continuedPartial?.text.contains("Начало ответа") == true,
            "S-08: частичный ответ остаётся в истории без ошибки"
        )
        if let continueThreadID = activeThread?.id { deleteThread(continueThreadID) }

        // Schedule timer: a due schedule starts a chat through runDueSchedules().
        let scheduleTimerFile = dataDirectory.appendingPathComponent("schedules.json")
        try? FileManager.default.removeItem(at: scheduleTimerFile)
        let timerSchedules = ScheduleService(directory: dataDirectory)
        if let dueSchedule = try? timerSchedules.create(title: "Таймер расписания", prompt: "SCHEDULE-SELFTEST запусти расписание", everyMinutes: 1, projectID: nil, now: Date().addingTimeInterval(-120)) {
            let beforeRun = Date()
            runDueSchedules()
            let timerDeadline = Date().addingTimeInterval(30)
            while isAgentRunning && Date() < timerDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
            let scheduledThread = activeThread
            let scheduledUser = scheduledThread?.messages.first(where: { $0.role == .user })?.text ?? ""
            let scheduledReply = scheduledThread?.messages.last(where: { $0.role == .assistant })?.text ?? ""
            check(!isAgentRunning && scheduledUser.contains("SCHEDULE-SELFTEST"), "Расписание по таймеру создаёт чат с промптом")
            check(scheduledReply.contains("SCHEDULE-OK-MARKER"), "Расписание по таймеру получает ответ агента")
            let updatedSchedule = (try? timerSchedules.all())?.first(where: { $0.id == dueSchedule.id })
            check(updatedSchedule?.lastRunAt != nil && (updatedSchedule?.nextRunAt ?? Date.distantPast) > beforeRun, "Расписание сдвигает следующее срабатывание после запуска")
            if let scheduledThread { deleteThread(scheduledThread.id) }
        } else {
            check(false, "Расписание для проверки таймера создано")
        }
        try? FileManager.default.removeItem(at: scheduleTimerFile)

        // Document viewer and clickable file lists in chat.
        let documentURL = defaultWorkspaceURL.appendingPathComponent("selftest-document.txt")
        let documentPath = documentURL.standardizedFileURL.path
        try? "первая строка\nвторая строка\nтретья строка\n".write(to: documentURL, atomically: true, encoding: .utf8)
        check(
            resolveDocumentURL("selftest-document.txt")?.path == documentPath,
            "resolveDocumentURL находит файл рабочей области по относительному пути"
        )
        let lineTarget = documentLinkTarget("selftest-document.txt:2")
        check(
            lineTarget?.line == 2 && lineTarget?.path == documentPath,
            "documentLinkTarget распознаёт путь со строкой"
        )
        check(documentLinkURL("selftest-document.txt")?.scheme == "melonfile", "documentLinkURL строит ссылку melonfile")
        check(openDocument("selftest-document.txt", line: 2), "openDocument открывает документ в правом сайдбаре")
        check(
            selectedRightTabKind == .document && selectedRightTab?.refID == documentPath + "#L2",
            "Документ открывается вкладкой «Документ» с номером строки"
        )
        let documentTabs = rightTabs.filter { $0.kind == .document }.count
        check(
            openDocument("selftest-document.txt", line: 2)
                && rightTabs.filter { $0.kind == .document }.count == documentTabs,
            "Повторное открытие того же документа не плодит вкладки"
        )
        let linkedMarkdown = GlassMarkdownParser.inline(
            "Смотри [отчёт](selftest-document.txt) и `selftest-document.txt:3`, а `let x = 1` — код.",
            size: 13.5
        ) { token in
            self.documentLinkURL(token)
        }
        let fileLinkRuns = linkedMarkdown.runs.filter { $0.link?.scheme == "melonfile" }
        check(fileLinkRuns.count >= 2, "Ссылки на существующие файлы становятся кликабельными")
        check(
            String(linkedMarkdown.characters).contains("</> отчёт")
                && String(linkedMarkdown.characters).contains("</> selftest-document.txt:3"),
            "Файловые ссылки получают значок </>"
        )
        check(String(linkedMarkdown.characters).contains("let x = 1"), "Обычный код остаётся кодом")
        let plainMarkdown = GlassMarkdownParser.inline("`let x = 1`", size: 13.5) { _ in nil }
        check(plainMarkdown.runs.allSatisfy { $0.link == nil }, "Без файлового резолвера ссылки не появляются")
        check(
            GlassMarkdownParser.singleLink("[Схема](docs/arch.md)")?.target == "docs/arch.md",
            "singleLink разбирает пункт-ссылку списка"
        )
        if let documentTab = rightTabs.first(where: { $0.kind == .document }) {
            closeRightTab(documentTab.id)
        }
        try? FileManager.default.removeItem(at: documentURL)

        // Audit fixes: summary compaction, images, goals, plan mode, search,
        // subagents, skills, profiles, diagnostics, backups and notifications.
        await runAuditFixChecks(check: check)

        // Account: email OTP sign-in with Melon Shield, bonus profile and API key.
        let accountDir = dataDirectory.appendingPathComponent("account-selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: accountDir)
        account.clearStored()
        let accountService = MelonAccountService(directory: accountDir)
        do {
            let challenge = try await accountService.startEmailOTP(email: "tester@melon.su", baseURL: baseURL)
            check(
                !challenge.challengeID.isEmpty && challenge.resendAfter == 30,
                "Melon Shield и email-otp/start выдают challenge"
            )
            let rejected = try? await accountService.verifyEmailOTP(
                challengeID: challenge.challengeID,
                code: "000000",
                baseURL: baseURL
            )
            check(rejected == nil, "Неверный код из письма отклонён")
            let outcome = try await accountService.verifyEmailOTP(
                challengeID: challenge.challengeID,
                code: "123456",
                baseURL: baseURL
            )
            if case .signedIn(let session) = outcome {
                check(
                    session.accessToken == "dash-access-token" && session.user.email == "tester@melon.su",
                    "email-otp/verify возвращает сессию и профиль"
                )
                check(session.refreshToken == "refresh-1", "Refresh-cookie сессии сохранён")
                let restored = MelonAccountService(directory: accountDir).restore()
                check(
                    restored?.accessToken == "dash-access-token" && restored?.user.username == "mail_tester",
                    "Сессия аккаунта восстанавливается из account.json"
                )
                let refreshed = try await accountService.refreshAccessToken(baseURL: baseURL)
                check(
                    refreshed.accessToken == "dash-access-token-2" && refreshed.refreshToken == "refresh-2",
                    "auth/refresh ротирует access-токен и refresh-cookie"
                )
                let account = try await accountService.fetchAccount(baseURL: baseURL)
                check(account.user.email == "tester@melon.su", "user/self возвращает профиль аккаунта")
                check(
                    account.bonus?.limit == 30_000_000 && account.bonus?.rankNumber == 1,
                    "token/bonus отдаёт дневной лимит токенов ранга"
                )
                check(
                    account.bonus?.models.contains("bonus-model-a") == true
                        && account.bonus?.rankName == "Melon Sprout",
                    "token/bonus отдаёт бонусные модели и ранг"
                )
                let apiKey = try await accountService.ensureAPIKey(baseURL: baseURL)
                check(apiKey == "sk-bonus-123", "Бонусный ключ создаётся и раскрывается из аккаунта")
                let bonus = try await accountService.fetchBonus(baseURL: baseURL)
                check(
                    bonus.key?.id == 42 && bonus.key?.isEnabled == true,
                    "Профиль бонуса содержит созданный ключ"
                )
                let checked = try await accountService.checkInBonus(baseURL: baseURL)
                check(
                    checked.checkedIn && checked.remaining == 29_000_000 && checked.used == 1_000_000,
                    "bonus/check-in подтверждает день и открывает лимит токенов"
                )
                check(checked.limit == 30_000_000, "Чек Ин сохраняет дневной лимит ранга")
            } else {
                check(false, "email-otp/verify возвращает сессию")
            }
        } catch {
            check(false, "Вход по почте через Melon Shield: \(Formatting.errorText(error))")
        }
        try? FileManager.default.removeItem(at: accountDir)

        // Model-level sign-in gate: the app asks for the email code and signs in.
        account.clearStored()
        resetLogin()
        check(authPhase == .signedOut && loginRequired, "Без сессии показывается экран входа")
        await requestEmailCode(email: "tester@melon.su")
        check(
            authPhase == .otpSent && otpChallenge != nil,
            "Запрос кода переводит экран входа к вводу кода"
        )
        await verifyEmailCode("000000")
        check(
            authPhase == .otpSent && authError != nil,
            "Неверный код показывает ошибку и оставляет на шаге кода"
        )
        authError = nil
        await verifyEmailCode("123456")
        check(authPhase == .signedIn && !loginRequired, "Код из письма открывает приложение")
        check(accountSession?.user.email == "tester@melon.su", "Профиль аккаунта загружен после входа")
        check(config.apiKey == "sk-bonus-123", "API-ключ аккаунта подставлен в настройки")
        check(config.melonAPIKey == "sk-bonus-123", "Ключ Melon API запоминается отдельно от активного шлюза")
        check(bonusStatus?.limit == 30_000_000, "Лимит токенов ранга загружен")
        await checkInAccount()
        check(
            !checkInBusy && bonusError == nil && bonusStatus?.checkedIn == true,
            "Чек Ин подтверждает день в приложении"
        )
        check(bonusStatus?.remaining == 29_000_000, "Чек Ин открывает лимит бонусных моделей")
        check(bonusStatus?.models.contains("bonus-model-a") == true, "Бонусные модели загружены после входа")
        check(
            bonusStatus?.referralURL == "https://melon.su/sign-up?aff=AFFTEST"
                && bonusStatus?.telegramReferralURL == "https://t.me/melonapi_bot?start=AFFTEST",
            "Реферальные ссылки аккаунта загружены"
        )
        check(
            connectionState.isConnected && config.models.contains(where: { $0.id == "mock-tool-model" }),
            "Каталог моделей обновлён с ключом аккаунта"
        )
        check(
            config.models.contains(where: { $0.id == "bonus-model-a" }),
            "Бонусные модели добавлены в каталог выбора"
        )
        let persistedSession = MelonAccountService(directory: dataDirectory).restore()
        check(
            persistedSession?.apiKey == "sk-bonus-123"
                && persistedSession?.user.email == "tester@melon.su",
            "Сессия и ключ сохраняются в account.json"
        )
        let accountFile = dataDirectory.appendingPathComponent("account.json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: accountFile.path),
           let perms = attrs[.posixPermissions] as? NSNumber {
            check(perms.intValue == 0o600, "account.json хранится с правами 600")
        } else {
            check(false, "account.json существует на диске")
        }
        await refreshAccountBonus()
        check(
            bonusError == nil && bonusStatus?.remaining == 29_000_000,
            "Обновление бонуса перечитывает лимит"
        )
        accountSession?.bonus?.remaining = 0
        await refreshFreeQuota()
        check(bonusStatus?.remaining == 29_000_000, "Долька: фоновое обновление получает остаток Free с сервера")
        let decoupleBase = config.baseURL
        let decoupleKey = config.apiKey
        config.baseURL = "https://custom.example/v1"
        config.apiKey = "custom-key"
        config.models.removeAll { $0.ownedBy == "bonus" && $0.isFallback }
        await refreshAccountBonus()
        check(
            config.apiKey == "custom-key" && config.baseURL == "https://custom.example/v1",
            "Синхронизация аккаунта не перезаписывает ключ пользовательского провайдера"
        )
        check(
            !config.models.contains(where: { $0.ownedBy == "bonus" && $0.isFallback }),
            "Бонусные модели не подмешиваются при активном пользовательском провайдере"
        )
        config.baseURL = decoupleBase
        config.apiKey = decoupleKey
        save()
        await signOutAccount()
        check(
            authPhase == .signedOut && loginRequired && accountSession == nil,
            "Выход из аккаунта возвращает экран входа"
        )
        check(config.apiKey.isEmpty, "Выход очищает ключ аккаунта")
        check(
            !config.models.contains(where: { $0.id == "bonus-model-a" }),
            "Выход убирает бонусные модели из каталога"
        )
        check(
            !FileManager.default.fileExists(atPath: accountFile.path),
            "Выход удаляет account.json"
        )
        config.apiKey = "test-key"
        config.baseURL = baseURL
        save()

        // Composer states: empty input, attachments-only send, pause toggle and
        // queued messages while another run is active.
        let composerSavedThread = selectedThreadID
        let composerSavedProject = selectedProjectID
        let composerSavedDraft = draft
        let composerSavedAttachments = composerAttachments
        let composerSavedRunning = isAgentRunning
        let composerSavedRunningThread = runningThreadID
        let composerSavedPaused = isAgentPaused
        let composerSavedPausedAt = agentPausedAt
        let composerSavedStatus = agentStatusText
        let composerThread = ChatThread(title: "Новый чат", projectID: selectedProjectID)
        threads.insert(composerThread, at: 0)
        selectedThreadID = composerThread.id
        draft = ""
        composerAttachments = []
        check(!canSend, "Композер: пустой ввод не отправляется")
        let composerAttachmentSingle = projectURL.appendingPathComponent("selftest-attachment.txt")
        addComposerAttachments(paths: [composerAttachmentSingle.path])
        check(canSend, "Композер: вложение без текста можно отправить")
        send()
        let composerDeadline = Date().addingTimeInterval(25)
        while isAgentRunning && Date() < composerDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let composerSentThread = threads.first(where: { $0.id == composerThread.id })
        let composerSentUser = composerSentThread?.messages.first(where: { $0.role == .user })
        check(composerSentThread?.title == "selftest-attachment.txt", "Композер: чат без текста называется по вложению")
        check(
            composerSentUser?.attachments?.count == 1 && composerSentUser?.text == "",
            "Композер: сообщение с одним вложением отправляется"
        )
        check(
            composerAttachments.isEmpty && draft.isEmpty,
            "Композер: после отправки поле и вложения очищены"
        )
        check(!isAgentRunning, "Композер: ответ на вложение завершает цикл")
        isAgentRunning = true
        runningThreadID = composerThread.id
        draft = "сообщение в очередь"
        check(canSend, "Композер: сообщение можно поставить в очередь во время работы агента")
        toggleAgentPause()
        check(isAgentPaused && agentStatusText == "Пауза", "Композер: пауза показывает статус «Пауза»")
        toggleAgentPause()
        check(!isAgentPaused && agentPausedAt == nil, "Композер: продолжение снимает паузу")
        isAgentRunning = composerSavedRunning
        runningThreadID = composerSavedRunningThread
        isAgentPaused = composerSavedPaused
        agentPausedAt = composerSavedPausedAt
        agentStatusText = composerSavedStatus
        deleteThread(composerThread.id)
        selectedThreadID = composerSavedThread
        selectedProjectID = composerSavedProject
        draft = composerSavedDraft
        composerAttachments = composerSavedAttachments

        selectedThreadID = previousSelectionThread
        selectedProjectID = previousSelectionProject

        // Optimization checks: logs, secrets, encrypted backups, batch helper,
        // streaming hub, tool output store, compact store JSON and diagnostics.
        let logMarker = "selftest-log-marker-\(UUID().uuidString)"
        LogService.shared.info(logMarker)
        let logTail = LogService.shared.tail(400)
        check(logTail.contains(logMarker), "LogService пишет и читает хвост журнала")
        check(
            LogService.shared.logURL.path.contains("Library/Logs/Melon Harness")
                && LogService.maxBytes == 5 * 1024 * 1024 && LogService.maxFiles == 3,
            "Журнал хранится в ~/Library/Logs/Melon Harness с ротацией 5 МБ × 3"
        )

        let secretDir = dataDirectory.appendingPathComponent("selftest-secrets-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: secretDir, withIntermediateDirectories: true)
        let secretStore = SecretStore(directory: secretDir)
        var secretConfig = AppConfig()
        let providerID = UUID()
        secretConfig.apiKey = "sk-selftest-secret"
        secretConfig.providers = [ProviderProfile(id: providerID, name: "P", baseURL: "https://example.com/v1", apiKey: "sk-selftest-provider")]
        secretStore.redact(config: &secretConfig)
        check(
            secretConfig.apiKey.isEmpty && secretConfig.providers.first?.apiKey.isEmpty == true,
            "SecretStore: ключи убираются из сохраняемого harness.json"
        )
        var hydratedConfig = secretConfig
        secretStore.hydrate(config: &hydratedConfig)
        check(
            hydratedConfig.apiKey == "sk-selftest-secret"
                && hydratedConfig.providers.first?.apiKey == "sk-selftest-provider",
            "SecretStore: ключи возвращаются из защищённого хранилища (Keychain/0600)"
        )
        secretStore.remove("config.apiKey")
        secretStore.remove("provider.\(providerID.uuidString).apiKey")
        try? FileManager.default.removeItem(at: secretDir)

        let sampleBackup = Data("selftest-backup-payload".utf8)
        let encryptedSample = try? BackupCrypto.encrypt(zip: sampleBackup, password: "selftest-pw")
        check(encryptedSample != nil && BackupCrypto.isEncrypted(encryptedSample!), "BackupCrypto: архив шифруется AES-256-GCM и получает сигнатуру")
        check((try? BackupCrypto.decrypt(encryptedSample!, password: "selftest-pw")) == sampleBackup, "BackupCrypto: верный пароль расшифровывает архив")
        check((try? BackupCrypto.decrypt(encryptedSample!, password: "wrong")) == nil, "BackupCrypto: неверный пароль отклоняется")

        let encryptedBackupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("melon-selftest-encrypted-\(UUID().uuidString).zip")
        let secretsMirror = dataDirectory.appendingPathComponent("secrets.json")
        let mirrorPermissions = (try? FileManager.default.attributesOfItem(atPath: secretsMirror.path)[.posixPermissions] as? NSNumber)?.intValue
        check(
            FileManager.default.fileExists(atPath: secretsMirror.path) && mirrorPermissions == 0o600,
            "Резервный secrets.json создаётся с правами 0600"
        )
        let backupSaved = backupSettings(to: encryptedBackupURL, password: "selftest-pw")
        let encryptedData = try? Data(contentsOf: encryptedBackupURL)
        check(backupSaved && encryptedData != nil && BackupCrypto.isEncrypted(encryptedData!), "Зашифрованная резервная копия создаётся")
        if backupSaved {
            check(!restoreBackup(from: encryptedBackupURL, password: "wrong"), "Восстановление с неверным паролем отклоняется")
        }
        try? FileManager.default.removeItem(at: encryptedBackupURL)

        let probe = SelfTestConcurrencyProbe()
        let batchResults = await ToolBatchRunner.run(items: [1, 2, 3, 4, 5], limit: 3) { value in
            probe.enter()
            try? await Task.sleep(nanoseconds: 25_000_000)
            probe.leave()
            return ToolResult(content: "r\(value)", isError: false, summary: "")
        }
        check(
            batchResults.map(\.content) == ["r1", "r2", "r3", "r4", "r5"],
            "ToolBatchRunner сохраняет порядок результатов параллельных вызовов"
        )
        check(probe.peakValue <= 3 && probe.peakValue >= 2, "ToolBatchRunner ограничивает параллелизм тремя вызовами")
        let readBatch = ToolBatchRunner.batches([1, 2, 3], name: { _ in "read" })
        let mixedBatch = ToolBatchRunner.batches([1, 2, 3], name: { $0 == 2 ? "write" : "read" })
        check(readBatch.count == 1 && readBatch[0].count == 3, "ToolBatchRunner группирует последовательные read-only вызовы")
        check(mixedBatch.count == 3, "ToolBatchRunner оставляет изменяющие вызовы последовательными")

        let hub = StreamingHub()
        let liveMessageID = UUID()
        let liveRoundID = UUID()
        hub.begin(messageID: liveMessageID, roundID: liveRoundID, baseText: "A", baseReasoning: "R")
        hub.append(text: "B", reasoning: "S")
        let liveSnapshot = hub.snapshot(for: liveMessageID)
        check(
            liveSnapshot?.text == "AB" && liveSnapshot?.reasoning == "RS",
            "StreamingHub накапливает живой текст и размышления"
        )
        let liveApplied = ChatMessage(id: liveMessageID, role: .assistant).applyingLiveStream(liveSnapshot!)
        check(liveApplied.text == "AB", "StreamingHub применяется к копии сообщения без записи в threads")
        hub.finish(messageID: liveMessageID)
        check(hub.snapshot(for: liveMessageID) == nil, "StreamingHub очищается после завершения раунда")

        let outputDir = dataDirectory.appendingPathComponent("selftest-tool-outputs-\(UUID().uuidString)", isDirectory: true)
        let optBigOutput = String(repeating: "x", count: 60_000)
        let optStored = ToolOutputStore.store(output: optBigOutput, callID: "selftest-call", directory: outputDir)
        check(
            optStored.content.count <= ToolOutputStore.maxStoredCharacters && optStored.path != nil,
            "ToolOutputStore сокращает вывод > 48 КБ и сохраняет полный файл"
        )
        if let storedPath = optStored.path {
            let fullSize = (try? Data(contentsOf: URL(fileURLWithPath: storedPath)).count) ?? 0
            check(fullSize == 60_000, "Полный вывод инструмента сохранён на диск")
        }
        try? FileManager.default.removeItem(at: outputDir)

        let compactStoreDir = dataDirectory.appendingPathComponent("selftest-store-\(UUID().uuidString)", isDirectory: true)
        let compactStore = Store(directory: compactStoreDir)
        let compactPayload = PersistedData()
        compactStore.save(compactPayload)
        compactStore.flush()
        let compactRaw = (try? String(contentsOf: compactStore.fileURL, encoding: .utf8)) ?? ""
        compactStore.save(compactPayload)
        compactStore.flush()
        check(
            !compactRaw.contains("\n  \"") && !FileManager.default.fileExists(atPath: compactStore.backupFileURLs[0].path),
            "Store пишет компактный JSON и пропускает неизменную запись"
        )
        try? FileManager.default.removeItem(at: compactStoreDir)

        check(
            AppModel.streamFlushIntervalNanoseconds <= 200_000_000,
            "Сброс потока токенов в threads ограничен 200 мс (живой текст идёт через StreamingHub)"
        )

        let poolMCPConfig = json(["servers": [["id": "pool-mock", "name": "Pool Mock", "command": "python3", "args": [mcpScript.path]]]])
        try? poolMCPConfig.write(to: mcpFile, atomically: true, encoding: .utf8)
        mcp.closeAll()
        if let mockServer = try? mcp.server(matching: "pool-mock") {
            let firstPoolRun = try? mcp.perform(server: mockServer, operation: .tools, timeoutMs: 8000, defaultCWD: projectURL)
            let firstIdentity = mcp.pooledSessionIdentity(serverID: "pool-mock")
            let secondPoolRun = try? mcp.perform(server: mockServer, operation: .call(tool: "echo", argumentsJSON: "{\"text\":\"pool\"}"), timeoutMs: 8000, defaultCWD: projectURL)
            let secondIdentity = mcp.pooledSessionIdentity(serverID: "pool-mock")
            check(
                firstPoolRun?.isError == false && secondPoolRun?.isError == false
                    && secondPoolRun?.content.contains("echo: pool") == true,
                "MCP stdio-запросы работают через пул сессий"
            )
            check(
                mcp.pooledSessionCount() == 1 && firstIdentity != nil && firstIdentity == secondIdentity,
                "MCP stdio-сессия переиспользуется без повторного запуска сервера"
            )
            mcp.closeAll()
            check(mcp.pooledSessionCount() == 0, "MCP closeAll очищает пул и завершает сессии")
        } else {
            check(false, "MCP mock-сервер доступен для проверки пула")
        }

        let poolLSPConfig = json(["servers": [["id": "pool-lsp", "extensions": ["txt"], "command": "python3", "args": [lspScript.path]]]])
        try? poolLSPConfig.write(to: lspFile, atomically: true, encoding: .utf8)
        LSPService.closeAll()
        if let lspServer = try? LSPService.server(for: "txt", id: "pool-lsp", directory: dataDirectory) {
            let lspURL = projectURL.appendingPathComponent("selftest-output.txt")
            let lspText = (try? String(contentsOf: lspURL, encoding: .utf8)) ?? "test\n"
            let firstHover = try? LSPService.hover(
                fileURL: lspURL, relative: "selftest-output.txt", text: lspText,
                line: 1, character: 1, server: lspServer, root: projectURL, timeoutMs: 8000
            )
            let firstLspIdentity = LSPService.pooledSessionIdentity(serverID: "pool-lsp")
            let secondHover = try? LSPService.hover(
                fileURL: lspURL, relative: "selftest-output.txt", text: lspText,
                line: 1, character: 1, server: lspServer, root: projectURL, timeoutMs: 8000
            )
            let secondLspIdentity = LSPService.pooledSessionIdentity(serverID: "pool-lsp")
            check(
                firstHover?.contains("mock hover") == true && secondHover?.contains("mock hover") == true,
                "LSP-запросы работают через пул сессий"
            )
            check(
                LSPService.pooledSessionCount() == 1 && firstLspIdentity != nil && firstLspIdentity == secondLspIdentity,
                "LSP stdio-сессия переиспользуется без повторного запуска сервера"
            )
            LSPService.closeAll()
            check(LSPService.pooledSessionCount() == 0, "LSP closeAll очищает пул и завершает сессии")
        } else {
            LSPService.closeAll()
            check(false, "LSP mock-сервер доступен для проверки пула")
        }

        let savedOnboarded = config.onboarded
        config.onboarded = false
        check(shouldShowOnboarding, "Онбординг показывается при config.onboarded == false")
        showOnboarding = true
        completeOnboarding()
        check(config.onboarded && !showOnboarding, "Завершение онбординга сохраняет флаг onboarded")
        config.onboarded = savedOnboarded
        save()

        save()
        store.flush()
        let persistedRaw = (try? String(contentsOf: store.fileURL, encoding: .utf8)) ?? ""
        let keyValue = config.apiKey
        check(
            keyValue.isEmpty || !persistedRaw.contains(keyValue),
            "harness.json не дублирует API-ключ (он хранится в Keychain)"
        )

        let optDiagnostics = diagnosticsText()
        check(
            optDiagnostics.contains("Секреты:") && optDiagnostics.contains("Журнал:")
                && optDiagnostics.contains("Размер harness.json:")
                && optDiagnostics.contains("Запросов к модели:")
                && optDiagnostics.contains("Последние шаги агента:"),
            "Диагностика содержит журнал, секреты, размер хранилища и метрики агента"
        )
        check(modelRequestCount > 0, "Счётчик запросов к модели увеличивается")
        check(!AppConfig().llmCompact, "LLM-сжатие контекста выключено по умолчанию")
        let compactDocMessage = ChatMessage(role: .user, text: "Запрос для сжатия")
        check(
            AppModel.compactionHistory(messages: [compactDocMessage], range: 0..<1).contains("Запрос для сжатия"),
            "История для LLM-сжатия включает текст запроса"
        )

        // Clean up generated files so repeated runs start from the same state.
        let generated = [
            "selftest-output.txt", "selftest-write.txt", "selftest-patch.txt",
            "selftest-patch-moved.txt", "selftest-editor.txt", "selftest-pixel.png",
            "selftest-present.txt"
        ]
        for name in generated {
            try? FileManager.default.removeItem(at: projectURL.appendingPathComponent(name))
        }
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("im.json"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("account.json"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("team_tasks.json"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("schedules.json"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("mcp.json"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("composer"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("mcp-selftest-server.py"))
        for name in [
            "selftest-doc.docx", "selftest-sheet.xlsx", "selftest-slides.pptx", "selftest-plain.txt",
            "selftest-ptc.txt", "selftest-pdf.pdf", "selftest-ocr.png", "selftest-doc-media.docx",
            "selftest-attachment.txt", "selftest-unknown.xyz"
        ] {
            try? FileManager.default.removeItem(at: projectURL.appendingPathComponent(name))
        }
        for folder in [
            "selftest-office-docx", "selftest-office-xlsx", "selftest-office-pptx",
            "selftest-office-docx-media", "selftest-bin", "selftest-wt-repo", "selftest-dep-folder",
            "selftest-nested", "selftest-workdir-ok", "selftest-not-a-repo"
        ] {
            try? FileManager.default.removeItem(at: projectURL.appendingPathComponent(folder))
        }
        for name in ["lsp.json", "lsp-selftest-server.py", "im_transport.json", "im_transport_state.json", "bundle-src", "bundle-http-src", "outside-bundle-delete-target", "bundles", "worktrees"] {
            try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent(name))
        }
        try? FileManager.default.removeItem(at: defaultWorkspaceURL.appendingPathComponent("selftest-default-agent.txt"))
        try? FileManager.default.removeItem(at: defaultWorkspaceURL.appendingPathComponent("melonselftest-default.txt"))
        try? FileManager.default.removeItem(at: subdir)
        try? FileManager.default.removeItem(at: skillRoot)
        let skillsDir = projectURL.appendingPathComponent("skills")
        if let remaining = try? FileManager.default.contentsOfDirectory(atPath: skillsDir.path), remaining.isEmpty {
            try? FileManager.default.removeItem(at: skillsDir)
        }

        print("Проверок: \(totalChecks) · провалов: \(failures.count)")
        print(failures.isEmpty ? "SELF-TEST PASSED" : "SELF-TEST FAILED: \(failures.count)")
        if !failures.isEmpty {
            for failure in failures { print("  · \(failure)") }
        }
        return failures.isEmpty
    }
}
