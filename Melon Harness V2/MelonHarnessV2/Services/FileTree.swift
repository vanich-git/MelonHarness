import Foundation

struct FileNode: Identifiable, Hashable {
    let relativePath: String
    let name: String
    let isDirectory: Bool
    var id: String { relativePath }
}

enum ProjectFiles {
    static let ignoredDirectories: Set<String> = [
        ".git", ".build", "node_modules", "DerivedData", ".next", ".venv", "venv",
        "dist", "build", "__pycache__", ".idea", ".swiftpm", ".turbo", "Pods"
    ]

    static let textExtensions: Set<String> = [
        "swift", "md", "txt", "json", "jsonl", "yml", "yaml", "toml", "xml", "html", "htm",
        "css", "scss", "sass", "less", "js", "jsx", "ts", "tsx", "mjs", "cjs", "py", "rb",
        "rs", "go", "c", "h", "cc", "cpp", "hpp", "m", "mm", "java", "kt", "kts", "sh",
        "zsh", "fish", "bash", "env", "gitignore", "plist", "strings", "xcconfig", "pbxproj",
        "svg", "graphql", "gql", "sql", "csv", "tsv", "lock", "properties", "gradle", "dockerfile"
    ]

    static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "icns", "ico", "pdf", "zip", "gz", "tgz",
        "bz2", "xz", "7z", "rar", "mp3", "mp4", "mov", "m4a", "wav", "aiff", "woff", "woff2",
        "ttf", "otf", "eot", "dmg", "app", "framework", "xcframework", "a", "dylib", "so",
        "o", "class", "jar", "wasm", "sqlite", "db", "realm", "car", "metallib", "nib", "storyboardc"
    ]

    static func children(root: URL, relative: String = "", limit: Int = 500) -> [FileNode] {
        let base: URL
        if relative.isEmpty {
            base = root
        } else {
            base = root.appendingPathComponent(relative, isDirectory: true)
        }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else { return [] }

        var nodes: [FileNode] = []
        let rootPath = root.standardizedFileURL.path
        for url in urls {
            let name = url.lastPathComponent
            if name == ".DS_Store" || name.hasPrefix("._") { continue }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true else { continue }
            let isDir = values.isDirectory == true
            if isDir && ignoredDirectories.contains(name) { continue }
            let full = url.standardizedFileURL.path
            let rel: String
            if full.hasPrefix(rootPath + "/") {
                rel = String(full.dropFirst(rootPath.count + 1))
            } else if full == rootPath {
                rel = ""
            } else {
                rel = relative.isEmpty ? name : relative + "/" + name
            }
            nodes.append(FileNode(relativePath: rel, name: name, isDirectory: isDir))
            if nodes.count >= limit { break }
        }
        nodes.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return nodes
    }

    static func isTextFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if binaryExtensions.contains(ext) { return false }
        if textExtensions.contains(ext) { return true }
        let name = url.lastPathComponent.lowercased()
        if name == "makefile" || name == "dockerfile" || name == "license" || name == "readme" { return true }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber, size.intValue <= 4_000_000 else { return false }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        return !data.contains(0)
    }

    static func topLevelSummary(root: URL, limit: Int = 60) -> String {
        let nodes = children(root: root, limit: limit)
        guard !nodes.isEmpty else { return "(папка пуста)" }
        return nodes.map { $0.isDirectory ? $0.name + "/" : $0.name }.joined(separator: "\n")
    }

    static func isIgnoredDirectoryName(_ name: String) -> Bool {
        ignoredDirectories.contains(name)
    }
}

enum GitService {
    static func isRepository(_ path: String) -> Bool {
        // Only the folder itself counts as a repository. Walking up to a parent
        // repo made the Changes panel show ~/Documents when it happened to be a
        // git repository and treated subfolders of a repo as separate projects.
        let url = URL(fileURLWithPath: path).standardizedFileURL
        return FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
    }

    static func diffStat(path: String) async -> (added: Int, removed: Int)? {
        guard isRepository(path) else { return nil }
        let git = "/usr/bin/git"
        let head = await ShellRunner.capture(executable: git, arguments: ["-C", path, "rev-parse", "--verify", "HEAD"], cwd: path, timeout: 10)
        var added = 0
        var removed = 0

        if head.exitCode == 0 {
            let result = await ShellRunner.capture(
                executable: git,
                arguments: ["-C", path, "diff", "HEAD", "--numstat", "--no-ext-diff", "--", "."],
                cwd: path,
                timeout: 15
            )
            for line in result.output.split(separator: "\n") {
                let parts = line.split(separator: "\t")
                if parts.count >= 2, let a = Int(parts[0]), let r = Int(parts[1]) {
                    added += a
                    removed += r
                }
            }
        } else {
            let staged = await ShellRunner.capture(
                executable: git,
                arguments: ["-C", path, "diff", "--cached", "--numstat", "--no-ext-diff", "--", "."],
                cwd: path,
                timeout: 15
            )
            for line in staged.output.split(separator: "\n") {
                let parts = line.split(separator: "\t")
                if parts.count >= 2, let a = Int(parts[0]), let r = Int(parts[1]) {
                    added += a
                    removed += r
                }
            }
        }

        // Untracked text files are additions too.
        let status = await ShellRunner.capture(
            executable: git,
            arguments: ["-C", path, "-c", "core.quotepath=false", "status", "--porcelain=v1", "--untracked-files=all"],
            cwd: path,
            timeout: 12
        )
        var counted = 0
        for line in status.output.split(separator: "\n") {
            guard line.hasPrefix("?? ") else { continue }
            let rel = String(line.dropFirst(3))
            let url = URL(fileURLWithPath: path).appendingPathComponent(rel)
            guard ProjectFiles.isTextFile(url),
                  let data = try? Data(contentsOf: url),
                  data.count <= 1_500_000,
                  let text = String(data: data, encoding: .utf8) else { continue }
            added += max(1, text.components(separatedBy: "\n").count)
            counted += 1
            if counted >= 80 { break }
        }
        return (added, removed)
    }

    static func syntheticDiffForUntracked(root: URL, relativePath: String) -> String? {
        let url = root.appendingPathComponent(relativePath)
        guard ProjectFiles.isTextFile(url),
              let data = try? Data(contentsOf: url),
              data.count <= 800_000,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\n")
        let shown = Array(lines.prefix(600))
        let body = shown.map { "+" + $0 }.joined(separator: "\n")
        var result = "diff --git a/\(relativePath) b/\(relativePath)\n"
        result += "new file\n--- /dev/null\n+++ b/\(relativePath)\n"
        result += "@@ -0,0 +1,\(shown.count) @@\n"
        result += body + "\n"
        if lines.count > shown.count {
            result += "… показаны первые \(shown.count) из \(lines.count) строк\n"
        }
        return result
    }
}
