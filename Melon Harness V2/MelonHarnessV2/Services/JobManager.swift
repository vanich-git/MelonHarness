import Foundation
import Darwin

/// Read-only view of a background job for the top bar chips and the right
/// sidebar output tab.
struct JobSnapshot: Identifiable, Equatable, Sendable {
    let id: String
    let command: String
    let description: String?
    let cwd: String
    let startedAt: Date
    let finishedAt: Date?
    let isRunning: Bool
    let exitCode: Int32?
    let killReason: String?
    let output: String

    var title: String {
        let label = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty { return label }
        return Formatting.truncated(Formatting.cleanOneLine(command), limit: 48)
    }

    var stateTitle: String {
        if isRunning { return "выполняется" }
        if let exitCode { return exitCode == 0 ? "завершена" : "код \(exitCode)" }
        return "остановлена"
    }

    var isFailed: Bool {
        if isRunning { return false }
        if let exitCode { return exitCode != 0 }
        return killReason != nil
    }

    /// How long the job ran (or has been running so far).
    var duration: TimeInterval {
        max(0, (finishedAt ?? Date()).timeIntervalSince(startedAt))
    }
}

/// Background bash jobs started by the model-facing `bash` tool. State is
/// protected by a lock because pipe callbacks arrive off the main thread.
final class JobManager {
    static let shared = JobManager()

    /// Terminates all running background jobs immediately; called before the
    /// app exits so they do not outlive it as orphaned processes.
    func terminateAll() {
        lock.lock()
        let running = records.values.compactMap { $0.isRunning ? $0.process : nil }
        lock.unlock()
        for process in running where process.isRunning {
            ShellRunner.killTree(process)
        }
    }

    /// Called after any job state or output change (possibly off the main
    /// thread). AppModel forwards it to its published `jobsRevision` on main.
    var onChange: (() -> Void)?

    private final class Job {
        let id: String
        let command: String
        let description: String?
        let cwd: String
        let startedAt: Date
        var finishedAt: Date?
        var process: Process?
        var pipeOut: Pipe?
        var pipeErr: Pipe?
        var output = ""
        var isRunning = true
        var exitCode: Int32?
        var killReason: String?

        init(id: String, command: String, description: String?, cwd: String) {
            self.id = id
            self.command = command
            self.description = description
            self.cwd = cwd
            self.startedAt = Date()
        }
    }

    private let lock = NSLock()
    private var records: [String: Job] = [:]
    private var counter = 0
    private let maxOutput = 80_000

    deinit {
        lock.lock()
        let running = records.values.compactMap { $0.isRunning ? $0.process : nil }
        lock.unlock()
        for process in running where process.isRunning {
            ShellRunner.terminateTree(process)
        }
    }

    func start(command: String, cwd: URL, description: String? = nil) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Ошибка: пустая команда." }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd.path, isDirectory: &isDir), isDir.boolValue else {
            return "Ошибка: рабочая папка не найдена: \(cwd.path)"
        }

        lock.lock()
        counter += 1
        let id = "job-\(counter)"
        let cleanDescription = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let job = Job(
            id: id,
            command: trimmed,
            description: cleanDescription?.isEmpty == true ? nil : cleanDescription,
            cwd: cwd.path
        )
        records[id] = job
        lock.unlock()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", trimmed]
        process.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + currentPath
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let append: (Data) -> Void = { [weak self] data in
            guard let self, !data.isEmpty else { return }
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            self.appendOutput(text, to: job)
            self.notifyChange()
        }
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                append(data)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                append(data)
            }
        }
        process.terminationHandler = { [weak self] finished in
            guard let self else { return }
            self.lock.lock()
            job.isRunning = false
            job.exitCode = finished.terminationStatus
            job.finishedAt = Date()
            self.lock.unlock()
            self.notifyChange()
        }

        lock.lock()
        job.process = process
        job.pipeOut = outPipe
        job.pipeErr = errPipe
        lock.unlock()

        do {
            try process.run()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
        } catch {
            lock.lock()
            job.isRunning = false
            job.exitCode = -1
            job.finishedAt = Date()
            job.output += "\nНе удалось запустить: \(error.localizedDescription)\n"
            lock.unlock()
            notifyChange()
            return "Ошибка запуска \(id): \(error.localizedDescription)"
        }
        notifyChange()

        let label = description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let suffix = label.isEmpty ? "" : " · \(label)"
        return "\(id) запущена в фоне\(suffix). Собери вывод через job_output(job_id: \"\(id)\", wait: true)."
    }

    private func notifyChange() {
        let handler = onChange
        handler?()
    }

    /// Removes finished jobs from the list; running jobs stay.
    func clearFinished() {
        lock.lock()
        records = records.filter { $0.value.isRunning }
        lock.unlock()
        notifyChange()
    }

    func snapshots(outputLimit: Int = 0) -> [JobSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        let items = records.values.sorted { $0.startedAt < $1.startedAt }
        return items.map { snapshot(of: $0, outputLimit: outputLimit) }
    }

    func snapshot(jobID: String, outputLimit: Int = 12_000) -> JobSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let job = records[jobID] else { return nil }
        return snapshot(of: job, outputLimit: outputLimit)
    }

    private func snapshot(of job: Job, outputLimit: Int) -> JobSnapshot {
        var output = ""
        if outputLimit > 0, !job.output.isEmpty {
            if job.output.count > outputLimit {
                output = "… [начало вывода скрыто]\n" + String(job.output.suffix(outputLimit))
            } else {
                output = job.output
            }
        }
        return JobSnapshot(
            id: job.id,
            command: job.command,
            description: job.description,
            cwd: job.cwd,
            startedAt: job.startedAt,
            finishedAt: job.finishedAt,
            isRunning: job.isRunning,
            exitCode: job.exitCode,
            killReason: job.killReason,
            output: output
        )
    }

    private func appendOutput(_ raw: String, to job: Job) {
        let text = raw.replacingOccurrences(
            of: "\\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        guard !text.isEmpty else { return }
        lock.lock()
        job.output += text
        if job.output.count > maxOutput {
            job.output = "… [начало вывода скрыто]\n" + String(job.output.suffix(maxOutput))
        }
        lock.unlock()
    }

    func list() -> String {
        lock.lock()
        let items = records.values.sorted { $0.startedAt < $1.startedAt }
        let snapshot = items.map { job -> String in
            let state: String
            if job.isRunning {
                state = "выполняется"
            } else if let code = job.exitCode {
                state = code == 0 ? "завершена" : "завершена, код \(code)"
            } else {
                state = "остановлена"
            }
            return "\(job.id) · \(state) · \(Formatting.truncated(Formatting.cleanOneLine(job.command), limit: 120))"
        }
        lock.unlock()
        return snapshot.isEmpty ? "Фоновых задач нет." : snapshot.joined(separator: "\n")
    }

    private func drainOutput(_ job: Job) -> (running: Bool, code: Int32?, output: String, reason: String?) {
        lock.lock()
        defer { lock.unlock() }
        let running = job.isRunning
        let code = job.exitCode
        let output = job.output
        job.output = ""
        let reason = job.killReason
        return (running, code, output, reason)
    }

    func output(jobID: String, wait: Bool, timeoutMs: Int) async -> String {
        guard let job = find(jobID) else {
            return "Ошибка: задача \(jobID) не найдена."
        }
        let deadline = Date().addingTimeInterval(TimeInterval(max(100, timeoutMs)) / 1000)
        if wait {
            while Date() < deadline, isRunning(job) {
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        let snapshot = drainOutput(job)
        let running = snapshot.running
        let code = snapshot.code
        let output = snapshot.output
        let reason = snapshot.reason

        let state: String
        if running {
            state = wait ? "выполняется (ожидание истекло)" : "выполняется"
        } else if let code {
            state = code == 0 ? "завершена" : "завершена, код \(code)"
        } else {
            state = "остановлена"
        }
        var result = "Задача \(jobID) · \(state)"
        if let reason, !reason.isEmpty { result += " · причина: \(reason)" }
        result += "\n" + output.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    func kill(jobID: String, reason: String? = nil) -> String {
        guard let job = find(jobID) else {
            return "Ошибка: задача \(jobID) не найдена."
        }
        lock.lock()
        let process = job.process
        let running = job.isRunning
        let cleanReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if running {
            job.killReason = cleanReason.isEmpty ? nil : cleanReason
        }
        lock.unlock()
        guard running, let process else {
            return "Задача \(jobID) уже завершена."
        }
        ShellRunner.terminateTree(process)
        notifyChange()
        return "Остановка \(jobID) запрошена." + (cleanReason.isEmpty ? "" : " Причина: \(cleanReason)")
    }

    private func find(_ id: String) -> Job? {
        lock.lock()
        defer { lock.unlock() }
        return records[id]
    }

    private func isRunning(_ job: Job) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return job.isRunning
    }
}
