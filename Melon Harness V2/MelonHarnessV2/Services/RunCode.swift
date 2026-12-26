import Foundation
import JavaScriptCore

/// Self-spawned JavaScriptCore worker for `run_code`. It has no file system or
/// network access: `callTool` is forwarded to the parent process over stdio,
/// and the parent can kill the whole worker when the timeout fires.
enum RunCodeWorker {
    static func isWorkerInvocation(_ args: [String]) -> Bool {
        args.contains("--jsc-worker")
    }

    static func run() {
        let stdout = FileHandle.standardOutput
        let stdin = FileHandle.standardInput
        var pending = Data()
        var logLines: [String] = []

        func writeLine(_ object: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
            var line = data
            line.append(0x0A)
            try? stdout.write(contentsOf: line)
        }

        func readLine() -> String? {
            while true {
                if let newline = pending.firstIndex(of: 0x0A) {
                    let lineData = pending.subdata(in: pending.startIndex..<newline)
                    pending.removeSubrange(pending.startIndex...newline)
                    return String(decoding: lineData, as: UTF8.self)
                }
                let chunk = stdin.availableData
                guard !chunk.isEmpty else { return nil }
                pending.append(chunk)
            }
        }

        guard let context = JSContext() else {
            writeLine(["done": ["logs": "", "result": "", "error": "не удалось создать JavaScriptCore-контекст"]])
            return
        }
        let logBlock: @convention(block) (String) -> Void = { message in
            if logLines.count < 500 {
                logLines.append(Formatting.truncated(message, limit: 4_000))
            }
        }
        let callBlock: @convention(block) (String, String) -> String = { name, arguments in
            writeLine(["call": ["name": name, "arguments": arguments]])
            while true {
                guard let line = readLine() else {
                    return "{\"content\":\"Родитель закрыл соединение.\",\"isError\":true}"
                }
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any],
                      let tool = object["tool"] as? [String: Any] else { continue }
                let result: [String: Any] = [
                    "content": tool["content"] as? String ?? "",
                    "isError": tool["isError"] as? Bool ?? false
                ]
                if let data = try? JSONSerialization.data(withJSONObject: result),
                   let text = String(data: data, encoding: .utf8) {
                    return text
                }
                return "{\"content\":\"\",\"isError\":true}"
            }
        }
        context.setObject(unsafeBitCast(logBlock, to: AnyObject.self), forKeyedSubscript: "melonLog" as NSString)
        context.setObject(unsafeBitCast(callBlock, to: AnyObject.self), forKeyedSubscript: "melonCallTool" as NSString)
        context.evaluateScript("""
        var console = {
            log: function() {
                var parts = [];
                for (var i = 0; i < arguments.length; i++) parts.push(String(arguments[i]));
                melonLog(parts.join(' '));
            }
        };
        console.info = console.log;
        console.warn = console.log;
        console.error = console.log;
        function callTool(name, args) {
            var json = typeof args === 'string' ? args : JSON.stringify(args || {});
            return JSON.parse(melonCallTool(String(name), json));
        }
        """)

        guard let first = readLine(),
              let request = try? JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: Any],
              let code = request["code"] as? String else {
            writeLine(["done": ["logs": logLines.joined(separator: "\n"), "result": "", "error": "worker не получил code"]])
            return
        }

        var value = context.evaluateScript(code)
        var failure: String?
        if let exception = context.exception {
            let firstMessage = exception.toString() ?? "неизвестная ошибка"
            var failureMessage = firstMessage
            context.exception = nil
            // Top-level `return` is a syntax error in a script; retry the code
            // as a function body so PTC snippets can return a value directly.
            if code.contains("return"), firstMessage.lowercased().contains("return") {
                value = context.evaluateScript("(function(){\n" + code + "\n})()")
                if let second = context.exception {
                    failureMessage = second.toString() ?? firstMessage
                } else {
                    failureMessage = ""
                }
            }
            if !failureMessage.isEmpty { failure = failureMessage }
        }

        var resultText = ""
        if let value, !value.isUndefined, !value.isNull {
            if value.isString {
                resultText = value.toString() ?? ""
            } else if let json = context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [value])?.toString(), json != "undefined" {
                resultText = json
            } else {
                resultText = value.toString() ?? ""
            }
        }
        writeLine(["done": [
            "logs": logLines.joined(separator: "\n"),
            "result": resultText,
            "error": failure ?? ""
        ]])
    }
}

private final class RunCodeWorkerProcess {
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

    func start() throws {
        guard let executable = Bundle.main.executableURL ?? URL(string: "file://" + CommandLine.arguments[0]) else {
            throw ToolFailure("Не найден исполняемый файл приложения для run_code.")
        }
        process.executableURL = executable
        process.arguments = ["--jsc-worker"]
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
        do {
            try process.run()
        } catch {
            throw ToolFailure("Не удалось запустить worker run_code: \(error.localizedDescription)")
        }
    }

    func writeLine(_ object: [String: Any]) throws {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        var line = data
        line.append(0x0A)
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: line)
        } catch {
            throw ToolFailure("Worker run_code не принимает данные: \(error.localizedDescription)")
        }
    }

    func readLine(timeout: TimeInterval) throws -> [String: Any]? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            if let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                lock.unlock()
                let line = String(decoding: lineData, as: UTF8.self)
                if let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] {
                    return object
                }
                continue
            }
            let finished = eof
            let stderrText = String(decoding: stderrData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            lock.unlock()
            if finished {
                if stderrText.isEmpty { return nil }
                throw ToolFailure("Worker run_code завершился: \(Formatting.truncated(stderrText, limit: 600))")
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }
            _ = ready.wait(timeout: .now() + remaining)
        }
    }

    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        if !process.isRunning {
            process.waitUntilExit()
        }
    }
}

enum RunCodeRunner {
    static func run(code: String, executor: ToolExecutor, allowedNames: Set<String>?, timeoutMs: Int, maxCalls: Int = 25) async throws -> ToolResult {
        let worker = RunCodeWorkerProcess()
        try worker.start()
        defer { worker.close() }
        try worker.writeLine(["code": code])

        let deadline = Date().addingTimeInterval(TimeInterval(timeoutMs) / 1000)
        var calls = 0
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw ToolFailure("Таймаут run_code: \(timeoutMs) мс. Выполнение JavaScript остановлено.")
            }
            guard let message = try worker.readLine(timeout: remaining) else {
                throw ToolFailure("Таймаут run_code: \(timeoutMs) мс. Выполнение JavaScript остановлено.")
            }
            if let call = message["call"] as? [String: Any] {
                let name = (call["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let arguments = call["arguments"] as? String ?? "{}"
                calls += 1
                let result: ToolResult
                if name.isEmpty {
                    result = ToolResult(content: "Не указано имя инструмента.", isError: true, summary: "")
                } else if calls > maxCalls {
                    result = ToolResult(content: "Лимит вызовов инструментов из run_code: \(maxCalls).", isError: true, summary: "")
                } else if name == "run_code" {
                    result = ToolResult(content: "Вложенный run_code запрещён.", isError: true, summary: "")
                } else if let allowedNames, !allowedNames.contains(name) {
                    result = ToolResult(
                        content: "Инструмент «\(name)» недоступен: плагин выключен, нет рабочей папки или инструмент не заявлен в манифесте.",
                        isError: true,
                        summary: ""
                    )
                } else {
                    result = await executor.execute(name: name, argumentsJSON: arguments)
                }
                try worker.writeLine(["tool": ["content": result.content, "isError": result.isError]])
                continue
            }
            if let done = message["done"] as? [String: Any] {
                let error = done["error"] as? String ?? ""
                if !error.isEmpty {
                    throw ToolFailure("Ошибка JavaScript: \(Formatting.truncated(error, limit: 1500))")
                }
                var sections: [String] = []
                let logs = done["logs"] as? String ?? ""
                if !logs.isEmpty { sections.append("console.log:\n" + logs) }
                let resultText = done["result"] as? String ?? ""
                if !resultText.isEmpty { sections.append("Результат: " + Formatting.truncated(resultText, limit: 12_000)) }
                if sections.isEmpty { sections.append("Код выполнен без вывода.") }
                return ToolResult(content: Formatting.truncated(sections.joined(separator: "\n\n"), limit: 28_000), isError: false, summary: "")
            }
        }
    }
}
