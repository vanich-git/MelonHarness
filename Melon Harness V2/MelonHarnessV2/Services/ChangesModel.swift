import Foundation

struct GitEntry: Identifiable, Hashable {
    let statusCode: String
    let path: String

    var id: String { statusCode + "|" + path }

    var badge: String {
        let code = statusCode.trimmingCharacters(in: .whitespaces)
        if statusCode == "??" { return "U" }
        if code.hasPrefix("A") { return "A" }
        if code.hasPrefix("D") { return "D" }
        if code.hasPrefix("R") { return "R" }
        if code.hasPrefix("C") { return "C" }
        if code.hasPrefix("M") { return "M" }
        if code.hasPrefix("T") { return "T" }
        if code.contains("U") { return "!" }
        return code.isEmpty ? "M" : String(code.prefix(1))
    }

    var isUntracked: Bool { statusCode == "??" }

    var displayPath: String {
        let parts = path.components(separatedBy: " -> ")
        return parts.last ?? path
    }
}

struct GitSnapshot {
    var isRepo: Bool = false
    var entries: [GitEntry] = []
    var diffText: String = ""
    var errorMessage: String?
    var truncated: Bool = false
}

extension GitService {
    static func snapshot(path: String) async -> GitSnapshot {
        let git = "/usr/bin/git"
        guard isRepository(path) else {
            return GitSnapshot(isRepo: false)
        }

        let statusResult = await ShellRunner.capture(
            executable: git,
            arguments: ["-C", path, "-c", "core.quotepath=false", "-c", "status.relativePaths=true", "status", "--porcelain=v1", "--untracked-files=all", "--", "."],
            cwd: path,
            timeout: 15
        )
        if !statusResult.launched {
            return GitSnapshot(isRepo: true, errorMessage: "Не удалось запустить git. Установлены ли Xcode Command Line Tools?")
        }
        if statusResult.exitCode != 0 {
            let message = statusResult.output.isEmpty ? "git status завершился с кодом \(statusResult.exitCode)." : Formatting.truncated(statusResult.output, limit: 400)
            return GitSnapshot(isRepo: true, errorMessage: message)
        }

        var entries: [GitEntry] = []
        var statusLines = statusResult.output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        // ShellRunner trims leading whitespace from the whole output. Porcelain v1
        // starts an unstaged change with a space (" M path", " D path"), so restore
        // the lost first-column space on the very first line before parsing.
        if var first = statusLines.first, first.count >= 3 {
            let chars = Array(first)
            let codeCharacters = Set(" MADRCUT?!")
            if chars[1] == " ", chars[2] != " ", chars[0] != "?", codeCharacters.contains(chars[0]) {
                first = " " + first
                statusLines[0] = first
            }
        }
        for line in statusLines {
            guard line.count >= 4 else { continue }
            let code = String(line.prefix(2))
            var filePath = String(line.dropFirst(3))
            if filePath.hasPrefix("\"") && filePath.hasSuffix("\"") && filePath.count >= 2 {
                filePath.removeFirst()
                filePath.removeLast()
                filePath = filePath.replacingOccurrences(of: "\\\"", with: "\"")
                filePath = filePath.replacingOccurrences(of: "\\\\", with: "\\")
            }
            entries.append(GitEntry(statusCode: code, path: filePath))
            if entries.count >= 500 { break }
        }
        entries.sort { $0.displayPath.localizedStandardCompare($1.displayPath) == .orderedAscending }

        let head = await ShellRunner.capture(
            executable: git,
            arguments: ["-C", path, "rev-parse", "--verify", "HEAD"],
            cwd: path,
            timeout: 10
        )
        let hasHead = head.exitCode == 0

        var diff = ""
        if hasHead {
            let result = await ShellRunner.capture(
                executable: git,
                arguments: ["-C", path, "diff", "HEAD", "--no-color", "--no-ext-diff", "--no-textconv", "--", "."],
                cwd: path,
                timeout: 25
            )
            if result.exitCode == 0 || !result.output.isEmpty {
                diff = result.output
            }
        } else {
            let unstaged = await ShellRunner.capture(
                executable: git,
                arguments: ["-C", path, "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--", "."],
                cwd: path,
                timeout: 25
            )
            let staged = await ShellRunner.capture(
                executable: git,
                arguments: ["-C", path, "diff", "--cached", "--no-color", "--no-ext-diff", "--no-textconv", "--", "."],
                cwd: path,
                timeout: 25
            )
            diff = [unstaged.output, staged.output].filter { !$0.isEmpty }.joined(separator: "\n")
        }

        // Untracked files are invisible in `git diff`; show their content as a synthetic patch.
        let root = URL(fileURLWithPath: path)
        var synthetic = ""
        var syntheticCount = 0
        for entry in entries where entry.isUntracked {
            guard !entry.path.contains(" -> "), syntheticCount < 60, synthetic.count + diff.count < 150_000 else { break }
            if let part = GitService.syntheticDiffForUntracked(root: root, relativePath: entry.path) {
                synthetic += (synthetic.isEmpty ? "" : "\n") + part
                syntheticCount += 1
            }
        }
        if !synthetic.isEmpty {
            diff = diff.isEmpty ? synthetic : diff + "\n" + synthetic
        }

        var truncated = false
        if diff.count > 160_000 {
            diff = String(diff.prefix(160_000)) + "\n… [diff сокращён до 160 000 символов]\n"
            truncated = true
        }

        return GitSnapshot(
            isRepo: true,
            entries: entries,
            diffText: diff,
            errorMessage: nil,
            truncated: truncated
        )
    }

    /// Initializes a git repository in the workspace for the changes panel.
    static func initialize(path: String) async -> Bool {
        let result = await ShellRunner.capture(
            executable: "/usr/bin/git",
            arguments: ["-C", path, "init", "-q"],
            cwd: path,
            timeout: 15
        )
        return result.exitCode == 0
    }
}

@MainActor
final class ChangesModel: ObservableObject {
    @Published var isRepo: Bool = false
    @Published var entries: [GitEntry] = []
    @Published var diffText: String = ""
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var lastUpdated: Date?
    @Published var truncated: Bool = false
    private var loadedPath: String?
    private var generation = 0

    func refresh(projectPath: String) async {
        generation += 1
        let token = generation
        loadedPath = projectPath
        isLoading = true
        errorMessage = nil
        let snapshot = await GitService.snapshot(path: projectPath)
        // Ignore stale results if the project changed or a newer refresh ran.
        guard loadedPath == projectPath, token == generation else { return }
        isRepo = snapshot.isRepo
        entries = snapshot.entries
        diffText = snapshot.diffText
        truncated = snapshot.truncated
        errorMessage = snapshot.errorMessage
        lastUpdated = Date()
        isLoading = false
    }

    func reset() {
        generation += 1
        isRepo = false
        entries = []
        diffText = ""
        errorMessage = nil
        truncated = false
        lastUpdated = nil
        loadedPath = nil
    }
}
