import Foundation
import Darwin

struct WorktreeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Git worktrees for isolated tasks: created outside the repository under
/// `dataDirectory/worktrees/<project-id>/<name>`, so the main working tree
/// stays clean. Workspace dependencies are stored on `Project.dependencies`.
enum WorktreeService {
    struct GitResult {
        var status: Int32
        var output: String
    }

    static func git(_ arguments: [String], in directory: URL, timeout: TimeInterval = 20) -> GitResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do { try process.run() } catch {
            return GitResult(status: -1, output: error.localizedDescription)
        }
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        var text = String(decoding: outData, as: UTF8.self)
        let err = String(decoding: errData, as: UTF8.self)
        if !err.isEmpty { text += (text.isEmpty ? "" : "\n") + err }
        return GitResult(status: process.terminationStatus, output: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func isRepo(_ directory: URL) -> Bool {
        // Same rule as the Changes panel: a repository must have its own .git,
        // not be an arbitrary subfolder of a parent repository (e.g. ~).
        GitService.isRepository(directory.path)
    }

    static func validate(name raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,40}$", options: .regularExpression) != nil else {
            throw WorktreeError("Некорректное имя worktree «\(raw)»: буквы, цифры, точка, дефис или подчёркивание, до 41 символа.")
        }
        return name
    }

    static func root(dataDirectory: URL, project: Project) -> URL {
        dataDirectory
            .appendingPathComponent("worktrees", isDirectory: true)
            .appendingPathComponent(project.id.uuidString, isDirectory: true)
    }

    static func create(project: Project, dataDirectory: URL, name rawName: String, branch rawBranch: String?, base rawBase: String?) throws -> String {
        let name = try validate(name: rawName)
        guard isRepo(project.url) else {
            throw WorktreeError("Проект «\(project.name)» — не git-репозиторий. Worktree создаётся только в git-проекте.")
        }
        let root = root(dataDirectory: dataDirectory, project: project)
        let target = root.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            throw WorktreeError("Worktree «\(name)» уже существует: \(target.path). Удалите его через worktree_remove или выберите другое имя.")
        }
        let branch = (rawBranch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let branchName = branch.isEmpty ? "melon/" + name : branch
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var arguments = ["worktree", "add", "-b", branchName, target.path]
        let base = (rawBase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty { arguments.append(base) }
        let result = git(arguments, in: project.url)
        guard result.status == 0 else {
            throw WorktreeError("git worktree add не удался: " + Formatting.truncated(result.output, limit: 700))
        }
        return "Worktree «\(name)» создан · ветка \(branchName) · путь: \(target.path)"
    }

    static func list(project: Project) throws -> String {
        guard isRepo(project.url) else {
            throw WorktreeError("Проект «\(project.name)» — не git-репозиторий.")
        }
        let result = git(["worktree", "list", "--porcelain"], in: project.url)
        guard result.status == 0 else {
            throw WorktreeError("git worktree list не удался: " + Formatting.truncated(result.output, limit: 600))
        }
        var lines: [String] = []
        var path = ""
        var branch = ""
        var detached = false
        func flush() {
            guard !path.isEmpty else { return }
            let branchPart = detached ? "detached" : (branch.isEmpty ? "—" : branch.replacingOccurrences(of: "refs/heads/", with: ""))
            lines.append("- \(path) · ветка \(branchPart)")
            path = ""
            branch = ""
            detached = false
        }
        for line in result.output.split(whereSeparator: \.isNewline) {
            let text = String(line)
            if text.hasPrefix("worktree ") {
                flush()
                path = String(text.dropFirst("worktree ".count))
            } else if text.hasPrefix("branch ") {
                branch = String(text.dropFirst("branch ".count))
            } else if text == "detached" {
                detached = true
            }
        }
        flush()
        if lines.isEmpty { return "Worktrees проекта «\(project.name)»: нет данных." }
        return "Worktrees проекта «\(project.name)» (\(project.path)):\n" + lines.joined(separator: "\n")
    }

    static func remove(project: Project, dataDirectory: URL, name rawName: String) throws -> String {
        let name = try validate(name: rawName)
        guard isRepo(project.url) else {
            throw WorktreeError("Проект «\(project.name)» — не git-репозиторий.")
        }
        let target = root(dataDirectory: dataDirectory, project: project).appendingPathComponent(name, isDirectory: true)
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw WorktreeError("Worktree «\(name)» не найден: \(target.path). Список: worktree_list.")
        }
        let result = git(["worktree", "remove", target.path], in: project.url)
        guard result.status == 0 else {
            throw WorktreeError("git worktree remove не удался (возможно, есть незакоммиченные изменения): " + Formatting.truncated(result.output, limit: 700))
        }
        _ = git(["worktree", "prune"], in: project.url)
        return "Worktree «\(name)» удалён: \(target.path)"
    }
}
