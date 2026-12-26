import Foundation
import AppKit
import Darwin

@MainActor
final class RunSession: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var command: String = ""
    @Published var output: String = ""
    @Published var exitCode: Int32?
    @Published var startedAt: Date?
    @Published var projectName: String = ""
    @Published var detectedURL: String?

    private var process: Process?
    private var outPipe: Pipe?
    private var errPipe: Pipe?
    private var onURL: ((String) -> Void)?
    private var pendingOutput = ""
    private var outputFlushTask: Task<Void, Never>?
    private var runGeneration = 0
    private let maxOutput = 220_000
    private let urlRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "https?://(?:localhost|127\\.0\\.0\\.1|0\\.0\\.0\\.0|\\[::1?\\])(?::\\d+)?(?:/[^\\s\"'<>]*)?",
        options: [.caseInsensitive]
    )

    func start(command rawCommand: String, project: Project, onURL: @escaping (String) -> Void) {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if isRunning { stop() }

        let path = project.url.standardizedFileURL.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            command = trimmed
            output = "Папка проекта не найдена: \(path)"
            exitCode = -1
            isRunning = false
            return
        }

        command = trimmed
        projectName = project.name
        outputFlushTask?.cancel()
        outputFlushTask = nil
        pendingOutput = ""
        runGeneration &+= 1
        let runToken = runGeneration
        output = ""
        exitCode = nil
        detectedURL = nil
        startedAt = Date()
        isRunning = true
        self.onURL = onURL

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", trimmed]
        process.currentDirectoryURL = project.url
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + existingPath
        env["TERM"] = "xterm-256color"
        env["FORCE_COLOR"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let appendData: (Data) -> Void = { [weak self] data in
            guard !data.isEmpty else { return }
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            guard !text.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.enqueue(text, token: runToken)
            }
        }
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                appendData(data)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                appendData(data)
            }
        }
        process.terminationHandler = { [weak self] finished in
            let code = finished.terminationStatus
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                Task { @MainActor [weak self] in
                    // A quick restart replaces `process` before the old
                    // termination fires; only finish the run that owns it.
                    guard let self, self.process === finished else { return }
                    self.finish(code: code)
                }
            }
        }

        do {
            try process.run()
            self.process = process
            self.outPipe = outPipe
            self.errPipe = errPipe
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
        } catch {
            self.process = nil
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            isRunning = false
            exitCode = -1
            output = "Не удалось запустить команду: \(error.localizedDescription)\n"
            startedAt = nil
        }
    }

    func stop() {
        guard isRunning, let process else { return }
        flushPendingOutput()
        append("\n… остановка процесса…\n")
        ShellRunner.terminateTree(process)
    }

    /// Kills the process tree immediately and clears its handlers; used
    /// before the app exits so the server or command does not outlive it.
    func terminateForExit() {
        runGeneration &+= 1
        outputFlushTask?.cancel()
        outputFlushTask = nil
        pendingOutput = ""
        guard let process else { return }
        ShellRunner.killTree(process)
        outPipe?.fileHandleForReading.readabilityHandler = nil
        errPipe?.fileHandleForReading.readabilityHandler = nil
        outPipe = nil
        errPipe = nil
        self.process = nil
        isRunning = false
    }

    func clear() {
        if isRunning { return }
        output = ""
        exitCode = nil
        startedAt = nil
        detectedURL = nil
    }

    private func finish(code: Int32) {
        guard isRunning else { return }
        flushPendingOutput()
        runGeneration &+= 1
        outputFlushTask?.cancel()
        outputFlushTask = nil
        isRunning = false
        exitCode = code
        outPipe?.fileHandleForReading.readabilityHandler = nil
        errPipe?.fileHandleForReading.readabilityHandler = nil
        outPipe = nil
        errPipe = nil
        process = nil
        append("\n[процесс завершён · код \(code)]\n")
    }

    private func enqueue(_ text: String, token: Int) {
        guard token == runGeneration else { return }
        pendingOutput += text
        guard outputFlushTask == nil else { return }
        outputFlushTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard let self, !Task.isCancelled else { return }
                guard self.runGeneration == token else { return }
                self.flushPendingOutput()
                if self.pendingOutput.isEmpty {
                    if self.runGeneration == token { self.outputFlushTask = nil }
                    return
                }
            }
            if let self, self.runGeneration == token { self.outputFlushTask = nil }
        }
    }

    private func flushPendingOutput() {
        guard !pendingOutput.isEmpty else { return }
        let chunk = pendingOutput
        pendingOutput = ""
        consume(chunk)
    }

    private func consume(_ rawChunk: String) {
        let chunk = Self.sanitize(rawChunk)
        guard !chunk.isEmpty else { return }
        output += chunk
        if output.count > maxOutput {
            let cut = output.count - maxOutput + 40_000
            output.removeFirst(min(cut, output.count))
            output = "… [начало вывода скрыто]\n" + output
        }
        detectURLIfNeeded()
    }

    private func append(_ text: String) {
        output += text
    }

    private func detectURLIfNeeded() {
        guard detectedURL == nil, let urlRegex else { return }
        // A local URL is detected when it arrives; scanning only the tail keeps
        // verbose servers from running the regex over 200 KB on every batch.
        let window = String(output.suffix(32_000))
        let ns = window as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = urlRegex.firstMatch(in: window, options: [], range: range) else { return }
        var url = ns.substring(with: match.range)
        while let last = url.last, ".,;:)]}\"'".contains(last) {
            url.removeLast()
        }
        url = url.replacingOccurrences(of: "0.0.0.0", with: "localhost")
        url = url.replacingOccurrences(of: "[::]", with: "localhost")
        url = url.replacingOccurrences(of: "[::1]", with: "localhost")
        guard !url.isEmpty else { return }
        detectedURL = url
        onURL?(url)
    }

    private static func sanitize(_ text: String) -> String {
        var result = text.replacingOccurrences(
            of: "\\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        if result.contains("\r") {
            result = result.components(separatedBy: "\n").map { line -> String in
                guard line.contains("\r") else { return line }
                return line.components(separatedBy: "\r").last ?? line
            }.joined(separator: "\n")
        }
        return result
    }
}
