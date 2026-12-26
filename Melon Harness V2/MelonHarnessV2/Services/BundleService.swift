import Foundation
import CryptoKit

struct BundleError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Plugin bundle v1: a folder with `bundle.json` that ships one or more stdio
/// MCP servers. Installing a bundle makes its servers available to the MCP
/// tools; removing it takes them away. No code is executed at install time.
struct PluginBundle: Codable, Equatable, Identifiable {
    var schema: Int = 1
    var id: String
    var title: String
    var version: String
    var description: String = ""
    var mcpServers: [MCPServerConfig]?

    enum CodingKeys: String, CodingKey {
        case schema, id, title, version, description, mcpServers
    }

    init(id: String, title: String, version: String, description: String = "", mcpServers: [MCPServerConfig]? = nil, schema: Int = 1) {
        self.schema = schema
        self.id = id
        self.title = title
        self.version = version
        self.description = description
        self.mcpServers = mcpServers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 1
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        version = try c.decode(String.self, forKey: .version)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        mcpServers = try c.decodeIfPresent([MCPServerConfig].self, forKey: .mcpServers)
    }
}

struct MarketplaceEntry: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var version: String
    var description: String = ""
    var downloadURL: String?
    var sha256: String?

    enum CodingKeys: String, CodingKey {
        case id, title, version, description, downloadURL, sha256
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        version = try c.decode(String.self, forKey: .version)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        downloadURL = try c.decodeIfPresent(String.self, forKey: .downloadURL)
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
    }
}

private struct MarketplaceCatalog: Codable {
    var bundles: [MarketplaceEntry]?
}

struct InstalledBundle: Equatable {
    var id: String
    var title: String
    var version: String
    var description: String
    var serverCount: Int
    var path: String
    var error: String?
}

final class BundleService {
    let directory: URL
    var bundlesDirectory: URL { directory.appendingPathComponent("bundles", isDirectory: true) }

    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Reading

    func installed() -> [InstalledBundle] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: bundlesDirectory.path) else { return [] }
        var result: [InstalledBundle] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let folder = bundlesDirectory.appendingPathComponent(name, isDirectory: true)
            let manifest = folder.appendingPathComponent("bundle.json")
            do {
                let bundle = try Self.decodeBundle(at: manifest)
                result.append(InstalledBundle(
                    id: bundle.id,
                    title: bundle.title,
                    version: bundle.version,
                    description: bundle.description,
                    serverCount: (bundle.mcpServers ?? []).count,
                    path: folder.path,
                    error: nil
                ))
            } catch {
                result.append(InstalledBundle(
                    id: name, title: name, version: "?", description: "", serverCount: 0,
                    path: folder.path, error: Formatting.errorText(error)
                ))
            }
        }
        return result
    }

    /// MCP servers from installed bundles, namespaced as `<bundle>/<server>`.
    func bundleServers() -> [MCPServerConfig] {
        var servers: [MCPServerConfig] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: bundlesDirectory.path))?.sorted() ?? [] where !name.hasPrefix(".") {
            let folder = bundlesDirectory.appendingPathComponent(name, isDirectory: true)
            guard let bundle = try? Self.decodeBundle(at: folder.appendingPathComponent("bundle.json")) else { continue }
            for server in bundle.mcpServers ?? [] {
                var entry = server
                entry.id = bundle.id + "/" + server.id
                entry.name = bundle.title + " · " + server.displayName
                servers.append(entry)
            }
        }
        return servers
    }

    // MARK: - Install / remove

    func install(source rawPath: String?, url rawURL: String?, sha256 expected: String?, timeout: TimeInterval = 40) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: bundlesDirectory, withIntermediateDirectories: true)
        let workDir = fm.temporaryDirectory.appendingPathComponent("melon-bundle-" + UUID().uuidString.prefix(8), isDirectory: true)
        try? fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        var sourceFolder: URL
        if let rawURL, !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let urlString = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let cloneString = urlString.hasPrefix("git+") ? String(urlString.dropFirst(4)) : urlString
            guard let url = URL(string: cloneString), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                throw BundleError("Некорректный URL бандла: \(urlString)")
            }
            let pathParts = url.path.split(separator: "/").filter { !$0.isEmpty }
            let looksLikeGit = urlString.hasPrefix("git+")
                || cloneString.lowercased().hasSuffix(".git")
                || (url.host?.lowercased() == "github.com" && pathParts.count == 2 && !cloneString.lowercased().hasSuffix(".zip"))
            if looksLikeGit {
                sourceFolder = try Self.cloneGit(cloneString, into: workDir.appendingPathComponent("repo", isDirectory: true), timeout: timeout)
            } else {
                let downloaded = workDir.appendingPathComponent("download.zip")
                try Self.download(url, to: downloaded, timeout: timeout)
                if let expected, !expected.isEmpty {
                    let actual = try Self.sha256(of: downloaded)
                    guard actual.lowercased() == expected.lowercased() else {
                        throw BundleError("SHA-256 бандла не совпал: ожидался \(expected), получен \(actual).")
                    }
                }
                sourceFolder = try Self.extractZip(downloaded, into: workDir.appendingPathComponent("unpacked", isDirectory: true))
            }
        } else if let rawPath, !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let path = (rawPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                throw BundleError("Источник бандла не найден: \(path)")
            }
            if isDir.boolValue {
                sourceFolder = url
            } else if ["zip", "melonplugin"].contains(url.pathExtension.lowercased()) || url.pathExtension.lowercased() == "zip" {
                sourceFolder = try Self.extractZip(url, into: workDir.appendingPathComponent("unpacked", isDirectory: true))
            } else {
                throw BundleError("Ожидается папка бандла или .zip с bundle.json: \(url.lastPathComponent)")
            }
        } else {
            throw BundleError("Укажите source (папка или .zip) или url (https-архив) бандла.")
        }
        // The bundle may be at the root or inside a single top-level folder.
        var manifestFolder = sourceFolder
        if !fm.fileExists(atPath: manifestFolder.appendingPathComponent("bundle.json").path) {
            if let children = try? fm.contentsOfDirectory(at: sourceFolder, includingPropertiesForKeys: [.isDirectoryKey]),
               let onlyFolder = children.first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }),
               fm.fileExists(atPath: onlyFolder.appendingPathComponent("bundle.json").path) {
                manifestFolder = onlyFolder
            }
        }
        let bundle = try Self.decodeBundle(at: manifestFolder.appendingPathComponent("bundle.json"))
        let destination = bundlesDirectory.appendingPathComponent(bundle.id, isDirectory: true)
        let incoming = bundlesDirectory.appendingPathComponent(".incoming-" + bundle.id, isDirectory: true)
        try? fm.removeItem(at: incoming)
        do {
            try fm.copyItem(at: manifestFolder, to: incoming)
        } catch {
            throw BundleError("Не удалось скопировать бандл: \(error.localizedDescription)")
        }
        if fm.fileExists(atPath: destination.path) {
            try? fm.removeItem(at: destination)
        }
        do {
            try fm.moveItem(at: incoming, to: destination)
        } catch {
            throw BundleError("Не удалось установить бандл в \(destination.path): \(error.localizedDescription)")
        }
        let replaced = fm.fileExists(atPath: destination.path)
        return "Бандл \(bundle.id) «\(bundle.title)» версии \(bundle.version) установлен" + (replaced ? " · серверов: \((bundle.mcpServers ?? []).count) · путь: \(destination.path)" : ".")
    }

    func remove(id rawID: String) throws -> String {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw BundleError("Не указан id бандла. Список: plugin_manager list_bundles.") }
        if id.lowercased() == "melon-core" || id.lowercased() == "core" {
            throw BundleError("Бандл melon-core встроен в приложение и не удаляется; плагины можно отключать по одному через set_plugin.")
        }
        let root = bundlesDirectory.standardizedFileURL
        let folder = root.appendingPathComponent(id, isDirectory: true).standardizedFileURL
        guard folder.deletingLastPathComponent().path == root.path else {
            throw BundleError("Некорректный id бандла «\(rawID)»: путь должен оставаться внутри папки bundles.")
        }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            let available = installed().map(\.id).joined(separator: ", ")
            throw BundleError("Бандл «\(id)» не установлен." + (available.isEmpty ? "" : " Установленные: \(available)."))
        }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw BundleError("Не удалось удалить бандл «\(id)»: \(error.localizedDescription)")
        }
        return "Бандл \(id) удалён; его MCP-серверы больше не доступны."
    }

    func marketplace(urlString: String, timeout: TimeInterval = 20) throws -> String {
        let raw = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            throw BundleError("Укажите url каталога маркетплейса: plugin_manager action=list_marketplace url=https://…/marketplace.json")
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw BundleError("Некорректный URL каталога: \(raw)")
        }
        let data = try Self.fetch(url, timeout: timeout)
        let catalog: MarketplaceCatalog
        do {
            catalog = try JSONDecoder().decode(MarketplaceCatalog.self, from: data)
        } catch {
            throw BundleError("Каталог маркетплейса не разобран: \(error.localizedDescription)")
        }
        let entries = catalog.bundles ?? []
        guard !entries.isEmpty else { return "Каталог маркетплейса \(raw): записей нет." }
        var lines = ["Маркетплейс · \(raw) · записей: \(entries.count)"]
        for entry in entries {
            var line = "- \(entry.id) · «\(entry.title)» · v\(entry.version)"
            if !entry.description.isEmpty { line += " — " + Formatting.truncated(entry.description, limit: 140) }
            if let download = entry.downloadURL, !download.isEmpty { line += " · \(download)" }
            lines.append(line)
        }
        lines.append("Установка: plugin_manager action=install_bundle url=<downloadURL> [sha256=<hex>].")
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    static func decodeBundle(at url: URL) throws -> PluginBundle {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw BundleError("В бандле нет bundle.json (\(url.path)).")
        }
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw BundleError("Не удалось прочитать bundle.json: \(error.localizedDescription)")
        }
        let bundle: PluginBundle
        do { bundle = try JSONDecoder().decode(PluginBundle.self, from: data) } catch {
            throw BundleError("bundle.json повреждён: \(error.localizedDescription).")
        }
        guard bundle.id.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil else {
            throw BundleError("bundle.json: id должен быть из a-z, 0-9, точки, дефиса или подчёркивания (получено «\(bundle.id)»).")
        }
        guard bundle.id.lowercased() != "melon-core" else {
            throw BundleError("bundle.json: id «melon-core» зарезервирован за встроенным бандлом.")
        }
        guard !bundle.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BundleError("bundle.json: пустой title.")
        }
        guard !bundle.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BundleError("bundle.json: пустая version.")
        }
        let servers = bundle.mcpServers ?? []
        guard !servers.isEmpty else {
            throw BundleError("bundle.json: нужен хотя бы один mcpServers (stdio-сервер с id и command).")
        }
        var seen = Set<String>()
        for server in servers {
            guard !server.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BundleError("bundle.json: у MCP-сервера пустой id.")
            }
            let command = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = server.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !command.isEmpty || !url.isEmpty else {
                throw BundleError("bundle.json: у MCP-сервера «\(server.id)» пустая command (или укажите url для HTTP).")
            }
            if !url.isEmpty {
                guard let parsed = URL(string: url),
                      let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
                      parsed.host != nil else {
                    throw BundleError("bundle.json: у MCP-сервера «\(server.id)» некорректный url.")
                }
            }
            guard seen.insert(server.id).inserted else {
                throw BundleError("bundle.json: повторяется id MCP-сервера «\(server.id)».")
            }
        }
        return bundle
    }

    private static func download(_ url: URL, to destination: URL, timeout: TimeInterval) throws {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("MelonHarness/2.0 (macOS; +https://melon.su)", forHTTPHeaderField: "User-Agent")
        let semaphore = DispatchSemaphore(value: 0)
        var errorText: String?
        var finished = false
        let task = URLSession.shared.downloadTask(with: request) { temp, response, error in
            defer { semaphore.signal() }
            if let error { errorText = error.localizedDescription; return }
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                errorText = "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"; return
            }
            guard let temp else { errorText = "пустой ответ"; return }
            let size = (try? temp.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 80_000_000 else {
                errorText = "архив больше 80 МБ (\(Formatting.bytes(Int64(size))))"
                return
            }
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temp, to: destination)
                finished = true
            } catch { errorText = error.localizedDescription }
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw BundleError("Скачивание бандла превысило таймаут \(Int(timeout)) с.")
        }
        if let errorText { throw BundleError("Не удалось скачать бандл: \(errorText)") }
        if !finished { throw BundleError("Не удалось сохранить скачанный бандл.") }
    }

    private static func fetch(_ url: URL, timeout: TimeInterval) throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("MelonHarness/2.0 (macOS; +https://melon.su)", forHTTPHeaderField: "User-Agent")
        let semaphore = DispatchSemaphore(value: 0)
        var resultData: Data?
        var errorText: String?
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error { errorText = error.localizedDescription; return }
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                errorText = "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"; return
            }
            resultData = data
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw BundleError("Каталог маркетплейса не ответил за \(Int(timeout)) с.")
        }
        if let errorText { throw BundleError("Не удалось прочитать каталог маркетплейса: \(errorText)") }
        guard let resultData else { throw BundleError("Пустой ответ каталога маркетплейса.") }
        return resultData
    }

    private static func sha256(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func cloneGit(_ urlString: String, into folder: URL, timeout: TimeInterval) throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["clone", "--depth", "1", "--", urlString, folder.path]
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            throw BundleError("git не запустился: \(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(max(1, timeout))
        while process.isRunning && Date() < deadline {
            usleep(100_000)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            throw BundleError("git clone превысил таймаут \(Int(timeout)) с.")
        }
        guard process.terminationStatus == 0 else {
            let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile().prefix(800), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw BundleError("Не удалось склонировать Git-бандл" + (err.isEmpty ? " (код \(process.terminationStatus))." : ": \(err)"))
        }
        return folder
    }

    private static func extractZip(_ zip: URL, into folder: URL) throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        do { try process.run() } catch {
            throw BundleError("Не удалось распаковать архив: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile().prefix(600), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw BundleError("Архив бандла не распакован" + (err.isEmpty ? " (код \(process.terminationStatus))." : ": \(err)"))
        }
        return folder
    }
}
