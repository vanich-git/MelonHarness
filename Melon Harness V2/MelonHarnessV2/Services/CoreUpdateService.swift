import Foundation
import AppKit
import CryptoKit
import Darwin

/// Owns the installed core manifest and the optional self-update path.
///
/// The native app ships a bundled core manifest (`CoreManifest.bundled()`).
/// When a newer app version is installed, its bundled manifest is newer too and
/// is adopted at launch automatically. A remote `core.json` can either update
/// plugin metadata in place or point to a signed ZIP of a newer app bundle.
@MainActor
final class CoreUpdateService: ObservableObject {
    @Published private(set) var manifest: CoreManifest
    @Published private(set) var installedVersion: String
    @Published private(set) var updateURL: String
    @Published private(set) var available: CoreManifest?
    @Published private(set) var statusMessage: String = "Ядро готово"
    @Published private(set) var statusKind: ToastKind = .info
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var isDownloading: Bool = false
    @Published private(set) var lastCheck: Date?

    let bundled: CoreManifest
    let appVersion: String
    var logPath: String { logURL.path }

    private struct DiskState: Codable {
        var installed: CoreManifest?
        var updateURL: String?
        var lastCheck: Date?
    }

    private let directory: URL
    private let stateURL: URL
    private let logURL: URL

    init(directory: URL) {
        self.directory = directory
        self.stateURL = directory.appendingPathComponent("core-state.json")
        self.logURL = directory.appendingPathComponent("core-update.log")
        self.bundled = CoreManifest.bundled()
        self.appVersion = CoreManifest.appVersion

        var disk = DiskState()
        if let data = try? Data(contentsOf: stateURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            disk = (try? decoder.decode(DiskState.self, from: data)) ?? DiskState()
        }

        var installed = disk.installed ?? bundled
        if Self.compareVersions(bundled.version, installed.version) > 0 {
            installed = bundled
            statusMessage = "Ядро обновлено из приложения · \(bundled.version)"
            statusKind = .success
        } else {
            statusMessage = "Ядро \(installed.version)"
            statusKind = .info
        }

        let merged = CoreRegistry.merged(installed)
        self.manifest = merged
        self.installedVersion = merged.version
        self.updateURL = disk.updateURL ?? ""
        self.lastCheck = disk.lastCheck
        CoreRegistry.manifest = merged
        save()
    }

    // MARK: - URL and update check

    @discardableResult
    func setUpdateURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  url.host != nil else {
                statusKind = .error
                statusMessage = "Некорректный URL манифеста обновлений."
                return false
            }
        }
        updateURL = trimmed
        save()
        statusKind = .info
        statusMessage = trimmed.isEmpty
            ? "URL очищен. Проверка использует встроенное ядро."
            : "URL манифеста сохранён."
        return true
    }

    /// Checks the configured URL, or the bundled manifest when no URL is set.
    /// Returns true when the check completed, even if no update is available.
    @discardableResult
    func checkForUpdates() async -> Bool {
        guard !isChecking, !isDownloading else { return false }
        isChecking = true
        statusKind = .info
        statusMessage = "Проверяю обновления ядра…"
        defer {
            isChecking = false
            lastCheck = Date()
            save()
        }

        let urlString = updateURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if urlString.isEmpty {
            if Self.compareVersions(bundled.version, installedVersion) > 0 {
                applyMetadata(bundled)
                statusKind = .success
                statusMessage = "Ядро обновлено из приложения · \(bundled.version)"
            } else {
                let same = Self.compareVersions(bundled.version, installedVersion) == 0
                statusKind = same ? .success : .info
                statusMessage = same
                    ? "Ядро актуально · \(installedVersion)"
                    : "Установлено ядро \(installedVersion); встроенное — \(bundled.version). Укажите URL для удалённых обновлений."
            }
            return true
        }

        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            statusKind = .error
            statusMessage = "Некорректный URL манифеста обновлений."
            return false
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MelonHarness/\(appVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MelonAPIError("Сервер не вернул HTTP-ответ.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw MelonAPIError("Манифест обновлений вернул HTTP \(http.statusCode).")
            }
            guard data.count <= 1_000_000 else {
                throw MelonAPIError("Манифест обновлений больше 1 МБ.")
            }
            let remote = try JSONDecoder().decode(CoreManifest.self, from: data)
            try Self.validate(remote)

            let comparison = Self.compareVersions(remote.version, installedVersion)
            if comparison > 0 {
                available = remote
                if let downloadURL = remote.downloadURL, !downloadURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    statusKind = .info
                    statusMessage = "Доступно обновление \(remote.version) · нажмите «Скачать и установить»."
                } else if let minimum = remote.minAppVersion,
                          Self.compareVersions(appVersion, minimum) < 0 {
                    statusKind = .info
                    statusMessage = "Доступно ядро \(remote.version), но нужно приложение \(minimum)+."
                } else {
                    statusKind = .info
                    statusMessage = "Доступно обновление ядра \(remote.version)."
                }
            } else {
                available = nil
                statusKind = .success
                statusMessage = "Обновлений нет · ядро \(installedVersion)."
            }
            return true
        } catch {
            statusKind = .error
            statusMessage = "Не удалось проверить обновления: \(Formatting.errorText(error))"
            return false
        }
    }

    // MARK: - Apply

    @discardableResult
    func applyAvailable() async -> Bool {
        guard let candidate = available else {
            statusKind = .info
            statusMessage = "Сначала проверьте обновления."
            return false
        }
        let download = candidate.downloadURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !download.isEmpty {
            return await downloadAndInstall(candidate)
        }
        if let minimum = candidate.minAppVersion,
           Self.compareVersions(appVersion, minimum) < 0 {
            statusKind = .error
            statusMessage = "Для ядра \(candidate.version) нужно приложение \(minimum)+. Укажите downloadURL в манифесте, чтобы обновить приложение."
            return false
        }
        applyMetadata(candidate)
        statusKind = .success
        statusMessage = "Ядро обновлено до \(candidate.version). Плагины и инструменты обновлены."
        return true
    }

    private func applyMetadata(_ incoming: CoreManifest) {
        let merged = CoreRegistry.merged(incoming)
        manifest = merged
        CoreRegistry.manifest = merged
        installedVersion = merged.version
        available = nil
        save()
    }

    // MARK: - App bundle update

    private func downloadAndInstall(_ candidate: CoreManifest) async -> Bool {
        guard !isDownloading else { return false }
        let download = candidate.downloadURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: download),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            statusKind = .error
            statusMessage = "Некорректный downloadURL в манифесте."
            return false
        }
        guard let expectedHash = candidate.downloadSHA256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              expectedHash.count == 64, expectedHash.allSatisfy({ $0.isHexDigit }) else {
            statusKind = .error
            statusMessage = "Для обновления приложения нужен SHA-256 архива в downloadSHA256."
            return false
        }
        if let minimum = candidate.minAppVersion,
           Self.compareVersions(appVersion, minimum) < 0 {
            statusKind = .error
            statusMessage = "Сначала нужно вручную обновить приложение до \(minimum)+ — текущий установщик \(appVersion)."
            return false
        }
        let destination = Bundle.main.bundlePath
        guard FileManager.default.isWritableFile(atPath: destination) else {
            statusKind = .error
            statusMessage = "Нет прав на замену \(destination). Переместите приложение в папку с правами записи."
            return false
        }

        isDownloading = true
        statusKind = .info
        statusMessage = "Скачиваю обновление \(candidate.version)…"
        defer { isDownloading = false }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 120
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("MelonHarness/\(appVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw MelonAPIError("Архив обновления вернул HTTP \(status).")
            }
            guard data.count <= 80_000_000 else {
                throw MelonAPIError("Архив обновления больше 80 МБ.")
            }
            if let size = candidate.downloadSize, data.count != size {
                throw MelonAPIError("Размер архива не совпадает: ожидалось \(size) байт, получено \(data.count).")
            }
            let actualHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard actualHash == expectedHash else {
                throw MelonAPIError("SHA-256 архива не совпадает. Обновление не установлено.")
            }

            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("MelonHarnessCoreUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            let archive = temp.appendingPathComponent("update.zip")
            try data.write(to: archive, options: .atomic)

            statusMessage = "Распаковываю обновление…"
            let unpack = temp.appendingPathComponent("unpacked", isDirectory: true)
            try FileManager.default.createDirectory(at: unpack, withIntermediateDirectories: true)
            let unzip = await ShellRunner.capture(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", archive.path, unpack.path],
                cwd: temp.path,
                timeout: 90
            )
            guard unzip.exitCode == 0 else {
                throw MelonAPIError("ditto не распаковал архив: \(Formatting.truncated(unzip.output, limit: 300))")
            }

            let items = try FileManager.default.contentsOfDirectory(at: unpack, includingPropertiesForKeys: nil)
            guard let newApp = items.first(where: { $0.pathExtension == "app" }) else {
                throw MelonAPIError("В архиве нет .app-бандла.")
            }
            let newBundle = Bundle(url: newApp)
            guard newBundle?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw MelonAPIError("В архиве другое приложение: \(newBundle?.bundleIdentifier ?? "неизвестно").")
            }
            let newVersion = (newBundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
            guard !newVersion.isEmpty else {
                throw MelonAPIError("В новом бандле нет версии.")
            }
            guard Self.compareVersions(newVersion, appVersion) > 0 else {
                throw MelonAPIError("В архиве версия \(newVersion), установлена \(appVersion). Нужна более новая версия.")
            }
            let verify = await ShellRunner.capture(
                executable: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", newApp.path],
                cwd: temp.path,
                timeout: 45
            )
            guard verify.exitCode == 0 else {
                throw MelonAPIError("Подпись нового приложения не прошла проверку: \(Formatting.truncated(verify.output, limit: 300))")
            }

            let script = temp.appendingPathComponent("install-update.sh")
            let scriptText = """
            #!/bin/zsh
            APP_PID="$1"
            NEW_APP="$2"
            DEST="$3"
            LOG="$4"
            BACKUP="$DEST.melon-old"
            {
              echo "[core-update] ожидаю завершения приложения $APP_PID"
              while kill -0 "$APP_PID" 2>/dev/null; do sleep 0.2; done
              sleep 0.3
              rm -rf "$BACKUP"
              if [ -d "$DEST" ]; then mv "$DEST" "$BACKUP" || { echo "[core-update] не удалось сохранить резервную копию $DEST"; exit 1; }; fi
              if ! /usr/bin/ditto "$NEW_APP" "$DEST"; then
                echo "[core-update] ditto не сработал; возвращаю резервную копию"
                rm -rf "$DEST"
                if [ -d "$BACKUP" ]; then mv "$BACKUP" "$DEST"; fi
                exit 1
              fi
              find "$DEST" -name '._*' -delete 2>/dev/null || true
              xattr -cr "$DEST" 2>/dev/null || true
              if ! /usr/bin/codesign --verify --deep --strict "$DEST"; then
                echo "[core-update] подпись после установки не прошла; возвращаю резервную копию"
                rm -rf "$DEST"
                if [ -d "$BACKUP" ]; then mv "$BACKUP" "$DEST"; fi
                exit 1
              fi
              rm -rf "$BACKUP"
              echo "[core-update] установлено; открываю $DEST"
              /usr/bin/open "$DEST"
            } >> "$LOG" 2>&1
            """
            try scriptText.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            if !FileManager.default.fileExists(atPath: logURL.path) {
                FileManager.default.createFile(atPath: logURL.path, contents: nil)
            }
            let writer = Process()
            writer.executableURL = URL(fileURLWithPath: "/bin/zsh")
            writer.arguments = [script.path, "\(getpid())", newApp.path, destination, logURL.path]
            writer.currentDirectoryURL = temp
            writer.standardInput = FileHandle.nullDevice
            writer.standardOutput = FileHandle.nullDevice
            writer.standardError = FileHandle.nullDevice
            try writer.run()

            statusKind = .success
            statusMessage = "Обновление \(newVersion) готово. Приложение закроется и перезапустится новым."
            print("Melon Harness: обновление \(newVersion) будет установлено в \(destination); лог: \(logURL.path)")
            // Stop running processes and flush pending saves before quitting.
            AppLifecycle.terminateAndFlush()
            try? await Task.sleep(nanoseconds: 650_000_000)
            exit(0)
        } catch {
            statusKind = .error
            statusMessage = "Не удалось установить обновление: \(Formatting.errorText(error))"
            return false
        }
    }

    // MARK: - Export and validation

    func exportedManifestData() throws -> Data {
        var sample = manifest
        sample.downloadURL = nil
        sample.downloadSHA256 = nil
        sample.downloadSize = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(sample)
    }

    private static func validate(_ manifest: CoreManifest) throws {
        guard manifest.schema == 1 else {
            throw MelonAPIError("Неизвестная схема ядра: \(manifest.schema). Поддерживается schema 1.")
        }
        guard validVersion(manifest.version) else {
            throw MelonAPIError("Некорректная версия ядра: \(manifest.version).")
        }
        if let minimum = manifest.minAppVersion, !validVersion(minimum) {
            throw MelonAPIError("Некорректная минимальная версия приложения: \(minimum).")
        }
        if let url = manifest.downloadURL, !url.isEmpty {
            guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                throw MelonAPIError("downloadURL должен быть http(s)-адресом.")
            }
            guard manifest.downloadSHA256?.count == 64 else {
                throw MelonAPIError("Для downloadURL нужен SHA-256 в downloadSHA256.")
            }
        }
        if let plugins = manifest.plugins {
            let known = Set(PluginID.allCases.map(\.rawValue))
            for plugin in plugins {
                guard !plugin.id.isEmpty, !plugin.title.isEmpty else {
                    throw MelonAPIError("В манифесте ядра есть плагин без id или названия.")
                }
                if !known.contains(plugin.id) {
                    // A newer core may describe plugins this app binary does not
                    // know yet. App bundle updates bring the code; metadata-only
                    // update ignores unknown ids in CoreRegistry.merged.
                    continue
                }
            }
        }
    }

    static func validVersion(_ raw: String) -> Bool {
        AppUpdateVersion.isValid(raw)
    }

    /// Semantic-version comparison (pre-release ranks below the final release).
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        AppUpdateVersion.compare(lhs, rhs)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let state = DiskState(installed: manifest, updateURL: updateURL, lastCheck: lastCheck)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: stateURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
        } catch {
            print("Melon Harness: не удалось сохранить core-state: \(error)")
        }
    }
}
