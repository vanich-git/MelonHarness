import Foundation

/// A skill discovered in one of the DeepSeek Harness skill folders
/// (`.agents/skills`, `.claude/skills`, `.codex/skills` or a visible
/// `skills/` folder in the project, plus the hidden folders in the user's
/// home folder).
struct SkillInfo: Identifiable, Hashable {
    let name: String
    let description: String
    let directory: URL
    let fileURL: URL
    let content: String
    var id: String { name }
}

enum SkillRegistry {
    static let folderNames = [".agents", ".claude", ".codex"]
    static let maxSkills = 200
    static let maxSkillBytes = 512_000
    /// `systemPrompt` only needs name and description, so discovery reads the
    /// frontmatter prefix; the full body is loaded only when the skill is used.
    static let metaReadBytes = 32_768

    static func roots(projectRoot: URL?) -> [URL] {
        var result: [URL] = []
        if let projectRoot {
            let root = projectRoot.standardizedFileURL.resolvingSymlinksInPath()
            for name in folderNames {
                result.append(root.appendingPathComponent("\(name)/skills", isDirectory: true))
            }
            // Visible project folder as a convenient fallback for repositories
            // that keep skills next to their sources.
            result.append(root.appendingPathComponent("skills", isDirectory: true))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for name in folderNames {
            result.append(home.appendingPathComponent("\(name)/skills", isDirectory: true))
        }
        return result
    }

    struct SkillInstallError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// Installs a skill from a folder or a ZIP archive (with SKILL.md inside)
    /// into the user's skills folder (or a custom root for tests). An
    /// existing skill with the same name is replaced.
    @discardableResult
    static func install(from source: URL, into destinationRoot: URL? = nil) throws -> String {
        let fm = FileManager.default
        let root = destinationRoot ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills", isDirectory: true)
        let staging = fm.temporaryDirectory.appendingPathComponent("melon-skill-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var candidate = source
        if source.pathExtension.lowercased() == "zip" {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", source.path, staging.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw SkillInstallError("Не удалось распаковать архив навыка.")
            }
            if fm.fileExists(atPath: staging.appendingPathComponent("SKILL.md").path) {
                candidate = staging
            } else if let entries = try? fm.contentsOfDirectory(
                at: staging,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ), let folder = entries.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path) }) {
                candidate = folder
            } else {
                throw SkillInstallError("В архиве нет SKILL.md.")
            }
        } else {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else {
                throw SkillInstallError("Выберите папку навыка с SKILL.md или ZIP-архив.")
            }
            guard fm.fileExists(atPath: source.appendingPathComponent("SKILL.md").path) else {
                throw SkillInstallError("В папке нет SKILL.md.")
            }
        }
        let text = (try? String(contentsOf: candidate.appendingPathComponent("SKILL.md"), encoding: .utf8)) ?? ""
        let meta = parseFrontmatter(text)
        let baseName = meta.name.isEmpty ? candidate.lastPathComponent : meta.name
        let safe = safeFolderName(baseName)
        guard !safe.isEmpty else { throw SkillInstallError("Не удалось определить имя навыка.") }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = root.appendingPathComponent(safe, isDirectory: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: candidate, to: destination)
        return safe
    }

    static func safeFolderName(_ raw: String) -> String {
        let mapped = raw.lowercased().map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." { return ch }
            return "-"
        }
        return String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
    }

    static func scan(projectRoot: URL?) -> [SkillInfo] {
        let fm = FileManager.default
        var seen = Set<String>()
        var skills: [SkillInfo] = []
        for root in roots(projectRoot: projectRoot) {
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            let sorted = entries.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            for entry in sorted {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let skillFile = entry.appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skillFile.path) else { continue }
                guard let attrs = try? fm.attributesOfItem(atPath: skillFile.path),
                      let size = attrs[.size] as? NSNumber, size.intValue <= maxSkillBytes,
                      let handle = try? FileHandle(forReadingFrom: skillFile) else { continue }
                defer { try? handle.close() }
                let data = (try? handle.read(upToCount: metaReadBytes)) ?? Data()
                guard !data.isEmpty else { continue }
                let text = String(decoding: data, as: UTF8.self)
                let meta = parseFrontmatter(text)
                let name = meta.name.isEmpty ? entry.lastPathComponent : meta.name
                guard !seen.contains(name) else { continue }
                if skills.count >= maxSkills { break }
                seen.insert(name)
                skills.append(
                    SkillInfo(
                        name: name,
                        description: meta.description,
                        directory: entry,
                        fileURL: skillFile,
                        content: text
                    )
                )
            }
        }
        return skills
    }

    /// Full SKILL.md body for the `skill` tool, read on demand (the scan only
    /// keeps a frontmatter prefix for the system prompt listing).
    static func fullContent(of skill: SkillInfo) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: skill.fileURL.path),
              let size = attrs[.size] as? NSNumber, size.intValue <= maxSkillBytes,
              let data = try? Data(contentsOf: skill.fileURL),
              let text = String(data: data, encoding: .utf8) else {
            return skill.content
        }
        return text
    }

    static func loadResource(_ skill: SkillInfo, file: String) throws -> ToolResult {
        let trimmed = file.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolFailure("Пустой file.") }
        guard !trimmed.hasPrefix("/") else {
            throw ToolFailure("file должен быть путём внутри папки навыка «\(skill.name)».")
        }
        let candidate = skill.directory.appendingPathComponent(trimmed).standardizedFileURL
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir) else {
            throw ToolFailure("Файл «\(trimmed)» не найден в навыке «\(skill.name)».")
        }
        guard !isDir.boolValue else { throw ToolFailure("«\(trimmed)» — папка, а не файл.") }
        let resolved = candidate.resolvingSymlinksInPath()
        let directory = skill.directory.standardizedFileURL.resolvingSymlinksInPath()
        let directoryPath = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        guard resolved.path.hasPrefix(directoryPath) else {
            throw ToolFailure("Файл «\(trimmed)» выходит за пределы папки навыка «\(skill.name)».")
        }
        let attrs = try fm.attributesOfItem(atPath: resolved.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxSkillBytes else {
            throw ToolFailure("Файл навыка слишком большой (\(Formatting.bytes(Int64(size)))).")
        }
        let data = try Data(contentsOf: resolved)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ToolFailure("Файл навыка не является UTF-8.")
        }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ToolResult(
            content: "Навык «\(skill.name)» · файл \(trimmed)\n\n" + (body.isEmpty ? "(пусто)" : body),
            isError: false,
            summary: ""
        )
    }

    /// Parses YAML frontmatter keys `name` and `description` with a small
    /// tolerant parser (handles quotes and `>` / `|` block scalars).
    static func parseFrontmatter(_ text: String) -> (name: String, description: String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return ("", "") }
        var name = ""
        var description = ""
        var index = 1
        while index < lines.count {
            let raw = lines[index]
            if raw.trimmingCharacters(in: .whitespaces) == "---" { break }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("name:") {
                var value = String(trimmed.dropFirst("name:".count)).trimmingCharacters(in: .whitespaces)
                if value == ">" || value == "|" || value == ">-" || value == "|-" {
                    value = collectBlock(lines: lines, from: &index, folded: !value.hasPrefix("|"))
                }
                name = unquote(value)
            } else if trimmed.hasPrefix("description:") {
                var value = String(trimmed.dropFirst("description:".count)).trimmingCharacters(in: .whitespaces)
                if value == ">" || value == "|" || value == ">-" || value == "|-" {
                    value = collectBlock(lines: lines, from: &index, folded: !value.hasPrefix("|"))
                }
                description = unquote(value)
            }
            index += 1
        }
        return (name, description)
    }

    private static func collectBlock(lines: [String], from index: inout Int, folded: Bool) -> String {
        var collected: [String] = []
        var cursor = index + 1
        while cursor < lines.count {
            let line = lines[cursor]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                collected.append("")
                cursor += 1
                continue
            }
            guard line.hasPrefix(" ") || line.hasPrefix("\t") else { break }
            collected.append(line.trimmingCharacters(in: .whitespaces))
            cursor += 1
        }
        index = cursor - 1
        while collected.last?.isEmpty == true { collected.removeLast() }
        return folded ? collected.joined(separator: " ") : collected.joined(separator: "\n")
    }

    private static func unquote(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.count >= 2,
           (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }
}
