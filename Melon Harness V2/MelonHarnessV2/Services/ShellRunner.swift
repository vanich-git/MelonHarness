import Foundation
import Darwin

struct ShellResult {
    var output: String
    var exitCode: Int32
    var timedOut: Bool
    var durationMs: Int
    var launched: Bool = true
}

private final class TimeoutFlag {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Thread-safe holder for the timeout work item, so the termination handler
/// and the launch path never race on a captured local variable.
private final class TimeoutTimerBox {
    private let lock = NSLock()
    private var work: DispatchWorkItem?

    func set(_ item: DispatchWorkItem) {
        lock.lock()
        work = item
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        work?.cancel()
        work = nil
        lock.unlock()
    }
}

enum ShellRunner {
    static func shell(command: String, cwd: String, timeout: TimeInterval = 60) async -> ShellResult {
        await capture(
            executable: "/bin/zsh",
            arguments: ["-lc", command],
            cwd: cwd,
            timeout: timeout
        )
    }

    static func capture(
        executable: String,
        arguments: [String],
        cwd: String,
        timeout: TimeInterval,
        environment extra: [String: String] = [:]
    ) async -> ShellResult {
        let started = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        var env = ProcessInfo.processInfo.environment
        let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + path
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        for (key, value) in extra { env[key] = value }
        process.environment = env
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let outTask = Task.detached(priority: .utility) {
            ShellRunner.readCaptured(outPipe.fileHandleForReading)
        }
        let errTask = Task.detached(priority: .utility) {
            ShellRunner.readCaptured(errPipe.fileHandleForReading)
        }

        let timedOutFlag = TimeoutFlag()
        let timerBox = TimeoutTimerBox()
        var launchError: Error?

        let status: Int32 = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                process.terminationHandler = { finished in
                    timerBox.cancel()
                    continuation.resume(returning: finished.terminationStatus)
                }
                do {
                    try process.run()
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()
                    let work = DispatchWorkItem {
                        guard process.isRunning else { return }
                        timedOutFlag.set()
                        ShellRunner.terminateTree(process)
                    }
                    timerBox.set(work)
                    DispatchQueue.global().asyncAfter(deadline: .now() + max(0.2, timeout), execute: work)
                } catch {
                    launchError = error
                    timerBox.cancel()
                    process.terminationHandler = nil
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()
                    continuation.resume(returning: -1)
                }
            }
        } onCancel: {
            ShellRunner.terminateTree(process)
        }

        let outData = await outTask.value
        let errData = await errTask.value
        let raw = String(decoding: outData, as: UTF8.self) + String(decoding: errData, as: UTF8.self)
        let cleaned = cleanOutput(raw)
        let duration = Int(Date().timeIntervalSince(started) * 1000)

        if let launchError {
            return ShellResult(
                output: "Не удалось запустить процесс: \(launchError.localizedDescription)",
                exitCode: -1,
                timedOut: false,
                durationMs: duration,
                launched: false
            )
        }
        return ShellResult(
            output: cleaned,
            exitCode: status,
            timedOut: timedOutFlag.get(),
            durationMs: duration
        )
    }

    /// Drains a pipe completely while keeping only a bounded head and tail.
    /// A runaway command (`yes`, huge logs) can no longer exhaust memory.
    private static func readCaptured(_ handle: FileHandle, headLimit: Int = 1_000_000, tailLimit: Int = 1_000_000) -> Data {
        var head = Data()
        var tail = Data()
        var total = 0
        while true {
            let chunk: Data
            do {
                guard let part = try handle.read(upToCount: 65_536), !part.isEmpty else { break }
                chunk = part
            } catch {
                break
            }
            total += chunk.count
            var remaining = chunk
            if head.count < headLimit {
                let take = min(headLimit - head.count, remaining.count)
                head.append(remaining.prefix(take))
                remaining = remaining.dropFirst(take)
            }
            if !remaining.isEmpty {
                tail.append(remaining)
                if tail.count > tailLimit * 2 {
                    tail = Data(tail.suffix(tailLimit))
                }
            }
        }
        if tail.count > tailLimit {
            tail = Data(tail.suffix(tailLimit))
        }
        let omitted = max(0, total - head.count - tail.count)
        if omitted == 0 {
            var combined = head
            combined.append(tail)
            return combined
        }
        var combined = head
        combined.append(Data("\n… [вывод сокращён: пропущено \(omitted) байт] …\n".utf8))
        combined.append(tail)
        return combined
    }

    static func cleanOutput(_ text: String) -> String {
        var result = text
        // ANSI escape sequences.
        result = result.replacingOccurrences(
            of: "\\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: "\\u{001B}\\][^\\u{0007}]*(?:\\u{0007}|\\u{001B}\\\\)",
            with: "",
            options: .regularExpression
        )
        // Carriage returns used by progress bars: keep the last segment of each line.
        if result.contains("\r") {
            result = result.components(separatedBy: "\n").map { line -> String in
                guard line.contains("\r") else { return line }
                return line.components(separatedBy: "\r").last ?? line
            }.joined(separator: "\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func truncateOutput(_ text: String, limit: Int = 30_000) -> String {
        guard text.count > limit else { return text }
        let headCount = limit * 2 / 5
        let tailCount = limit - headCount - 80
        let head = String(text.prefix(headCount))
        let tail = String(text.suffix(max(0, tailCount)))
        return head + "\n\n… [вывод сокращён: показано \(headCount + tailCount) из \(text.count) символов] …\n\n" + tail
    }

    /// Returns child process IDs of `pid` (recursively), so a shell command's
    /// whole process tree can be stopped instead of only its zsh parent.
    static func descendantPIDs(of pid: Int32) -> [Int32] {
        var result: [Int32] = []
        var queue: [Int32] = [pid]
        var visited = Set<Int32>()
        while let current = queue.popLast() {
            guard !visited.contains(current) else { continue }
            visited.insert(current)
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            task.arguments = ["-P", "\(current)"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            do {
                try task.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let text = String(decoding: data, as: UTF8.self)
                for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == " " }) {
                    if let child = Int32(line), !visited.contains(child) {
                        result.append(child)
                        queue.append(child)
                    }
                }
            } catch {
                continue
            }
        }
        return result
    }

    /// Kills a process tree immediately (used right before the app exits).
    static func killTree(_ process: Process) {
        let children = descendantPIDs(of: process.processIdentifier)
        for child in children.reversed() where kill(child, 0) == 0 {
            kill(child, SIGKILL)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    static func terminateTree(_ process: Process, signal: Int32 = SIGTERM) {
        let children = descendantPIDs(of: process.processIdentifier)
        for child in children.reversed() {
            kill(child, signal)
        }
        if process.isRunning {
            if signal == SIGTERM {
                process.terminate()
            } else {
                kill(process.processIdentifier, signal)
            }
        }
        if signal == SIGTERM {
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                for child in children.reversed() where kill(child, 0) == 0 {
                    kill(child, SIGKILL)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
        }
    }

    static func shellQuote(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
