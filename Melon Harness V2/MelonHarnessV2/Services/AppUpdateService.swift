import Foundation
import AppKit
import CryptoKit

// MARK: - Manifest

/// Update description published in GitHub Releases. The app reads it from
/// `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json`,
/// downloads the DMG asset from the same GitHub release, checks `downloadSHA256`
/// and swaps its own bundle after quitting.
struct AppUpdateManifest: Codable, Equatable {
    var schema: Int = 1
    var version: String
    var notes: String = ""
    var publishedAt: String?
    var downloadURL: String
    var downloadSHA256: String
    var downloadSize: Int?
    var minSystemVersion: String?

    enum CodingKeys: String, CodingKey {
        case schema, version, notes, publishedAt, downloadURL, downloadSHA256, downloadSize, minSystemVersion
    }

    init(
        schema: Int = 1,
        version: String,
        notes: String = "",
        publishedAt: String? = nil,
        downloadURL: String,
        downloadSHA256: String,
        downloadSize: Int? = nil,
        minSystemVersion: String? = nil
    ) {
        self.schema = schema
        self.version = version
        self.notes = notes
        self.publishedAt = publishedAt
        self.downloadURL = downloadURL
        self.downloadSHA256 = downloadSHA256
        self.downloadSize = downloadSize
        self.minSystemVersion = minSystemVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 1
        version = try c.decode(String.self, forKey: .version)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        downloadURL = try c.decode(String.self, forKey: .downloadURL)
        downloadSHA256 = try c.decode(String.self, forKey: .downloadSHA256)
        downloadSize = try c.decodeIfPresent(Int.self, forKey: .downloadSize)
        minSystemVersion = try c.decodeIfPresent(String.self, forKey: .minSystemVersion)
    }
}

struct AppUpdateProgress: Equatable {
    var received: Int64
    var total: Int64
    var bytesPerSecond: Double

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(received) / Double(total)))
    }
}

enum AppUpdateError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - Version ordering

/// SemVer-style ordering with pre-release support (`2.1.0 > 2.1.0-rc.2`).
enum AppUpdateVersion {
    nonisolated static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text = String(text.dropFirst())
        }
        return text
    }

    nonisolated static func isValid(_ raw: String) -> Bool {
        let text = normalize(raw)
        guard !text.isEmpty else { return false }
        let withoutBuild = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? text
        let pieces = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = (pieces.first.map(String.init) ?? withoutBuild).split(separator: ".", omittingEmptySubsequences: false)
        guard !core.isEmpty, core.count <= 4 else { return false }
        guard core.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) && UInt64($0) != nil }) else { return false }
        if pieces.count > 1 {
            let pre = pieces[1]
            guard !pre.isEmpty else { return false }
            guard pre.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return false }
        }
        return true
    }

    nonisolated static func parts(_ raw: String) -> ([UInt64], [String]) {
        let text = normalize(raw)
        let withoutBuild = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? text
        let pieces = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = (pieces.first.map(String.init) ?? withoutBuild)
            .split(separator: ".")
            .map { UInt64($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        let pre = pieces.count > 1 && !pieces[1].isEmpty
            ? pieces[1].split(separator: ".").map(String.init)
            : []
        return (core, pre)
    }

    /// Splits pre-release identifiers into letter/number runs so both
    /// `0.3.0-rc5` and `0.3.0-rc.6` order numerically (`rc5 < rc6 < rc.10`).
    nonisolated static func prereleaseTokens(_ identifiers: [String]) -> [String] {
        var tokens: [String] = []
        for identifier in identifiers {
            var current = ""
            var currentIsDigit: Bool?
            for ch in identifier {
                let digit = ch.isNumber
                if currentIsDigit == nil {
                    currentIsDigit = digit
                    current.append(ch)
                } else if digit == currentIsDigit {
                    current.append(ch)
                } else {
                    if !current.isEmpty { tokens.append(current) }
                    current = String(ch)
                    currentIsDigit = digit
                }
            }
            if !current.isEmpty { tokens.append(current) }
        }
        return tokens
    }

    nonisolated static func comparePrerelease(_ left: [String], _ right: [String]) -> ComparisonResult {
        if left.isEmpty && right.isEmpty { return .orderedSame }
        if left.isEmpty { return .orderedDescending }
        if right.isEmpty { return .orderedAscending }
        let leftTokens = prereleaseTokens(left)
        let rightTokens = prereleaseTokens(right)
        for index in 0..<max(leftTokens.count, rightTokens.count) {
            guard index < leftTokens.count else { return .orderedAscending }
            guard index < rightTokens.count else { return .orderedDescending }
            let l = leftTokens[index]
            let r = rightTokens[index]
            let result: ComparisonResult
            switch (UInt64(l), UInt64(r)) {
            case let (ln?, rn?):
                result = ln == rn ? .orderedSame : (ln < rn ? .orderedAscending : .orderedDescending)
            case (.some, .none):
                result = .orderedAscending
            case (.none, .some):
                result = .orderedDescending
            case (.none, .none):
                result = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            }
            if result != .orderedSame { return result }
        }
        return .orderedSame
    }

    nonisolated static func compare(_ lhs: String, _ rhs: String) -> Int {
        let (leftCore, leftPre) = parts(lhs)
        let (rightCore, rightPre) = parts(rhs)
        for index in 0..<max(leftCore.count, rightCore.count) {
            let l = index < leftCore.count ? leftCore[index] : 0
            let r = index < rightCore.count ? rightCore[index] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        switch comparePrerelease(leftPre, rightPre) {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
        }
    }

    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) > 0
    }
}

// MARK: - Service

/// Self-update for Melon Harness through GitHub Releases.
///
/// The manifest is fetched from `releases/latest/download/latest-macos.json` on
/// github.com, the DMG and its redirects must stay on GitHub (or its release
/// CDN hosts), the archive is verified by SHA-256 and by
/// `codesign --verify --deep --strict`, and the bundle swap happens in a
/// detached script that rolls back if the new app does not start.
@MainActor
final class AppUpdateService: ObservableObject {
    nonisolated static let defaultManifestURL = URL(string: "https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json")!
    nonisolated static let allowedHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]
    nonisolated static let periodicCheckInterval: TimeInterval = 3600
    nonisolated static let automaticCheckThrottle: TimeInterval = 3600
    nonisolated static let lastCheckKey = "melonHarnessV2.appUpdate.lastCheck"
    nonisolated static let announcedVersionKey = "melonHarnessV2.appUpdate.announcedVersion"
    nonisolated static let maxManifestBytes = 1_000_000
    nonisolated static let maxImageBytes = 500_000_000

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate(String)
        case available(String, String) // version, notes
        case working(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var download: AppUpdateProgress?
    @Published private(set) var available: AppUpdateManifest?

    let manifestURL: URL
    let allowedHosts: Set<String>
    let allowHTTP: Bool
    let currentVersion: String

    /// Called after an automatic check finds a version that was not announced
    /// yet in this installation.
    var onAutomaticUpdate: ((String) -> Void)?
    /// Called right before the app exits for the bundle swap.
    var onBeforeExit: (() -> Void)?

    private let defaults: UserDefaults?
    private var busy = false
    private var lastProgressAt: Date?

    init(
        manifestURL: URL? = nil,
        allowedHosts: Set<String> = AppUpdateService.allowedHosts,
        allowHTTP: Bool = false,
        currentVersion: String? = nil,
        defaults: UserDefaults? = .standard
    ) {
        self.manifestURL = manifestURL ?? Self.defaultManifestURL
        self.allowedHosts = allowedHosts
        self.allowHTTP = allowHTTP
        self.currentVersion = currentVersion ?? Self.appVersion
        self.defaults = defaults
    }

    nonisolated static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
    }

    var isBusy: Bool {
        switch phase {
        case .checking, .working: return true
        default: return busy
        }
    }

    var hasAvailableUpdate: Bool {
        if case .available = phase { return true }
        return false
    }

    var availableVersion: String? {
        available.map { AppUpdateVersion.normalize($0.version) }
    }

    // MARK: - Pure helpers

    nonisolated static func isAllowed(_ url: URL, hosts: Set<String> = allowedHosts, allowHTTP: Bool = false) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || (allowHTTP && scheme == "http") else {
            return false
        }
        guard url.user == nil, url.password == nil, let rawHost = url.host, !rawHost.isEmpty else {
            return false
        }
        let host = rawHost.lowercased()
        return hosts.contains { allowed in
            let normalized = allowed.lowercased()
            return host == normalized || host.hasSuffix("." + normalized)
        }
    }

    nonisolated static func shouldCheckAutomatically(lastCheck: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastCheck) > automaticCheckThrottle
    }

    nonisolated static func validate(
        _ manifest: AppUpdateManifest,
        hosts: Set<String>,
        allowHTTP: Bool
    ) throws {
        guard manifest.schema == 1 else {
            throw AppUpdateError.message("Неизвестная схема обновления: \(manifest.schema).")
        }
        guard AppUpdateVersion.isValid(manifest.version) else {
            throw AppUpdateError.message("Некорректная версия обновления: \(manifest.version).")
        }
        if let minimum = manifest.minSystemVersion, !minimum.isEmpty, !AppUpdateVersion.isValid(minimum) {
            throw AppUpdateError.message("Некорректная минимальная версия macOS: \(minimum).")
        }
        guard manifest.notes.count <= 50_000 else {
            throw AppUpdateError.message("Описание обновления слишком длинное.")
        }
        let hash = manifest.downloadSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else {
            throw AppUpdateError.message("В манифесте нет корректного SHA-256 образа обновления.")
        }
        if let size = manifest.downloadSize, size <= 0 || size > maxImageBytes {
            throw AppUpdateError.message("Некорректный размер образа обновления.")
        }
        guard let url = URL(string: manifest.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              isAllowed(url, hosts: hosts, allowHTTP: allowHTTP),
              url.pathExtension.lowercased() == "dmg" else {
            throw AppUpdateError.message("Ссылка на обновление должна быть HTTPS-адресом .dmg в GitHub Releases.")
        }
    }

    nonisolated static func sha256Hex(of url: URL) throws -> String {
        var hasher = SHA256()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while autoreleasepool(invoking: { () -> Bool in
            let chunk = handle.readData(ofLength: 1 << 20)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func parseTeamIdentifier(from codesignOutput: String) -> String? {
        for line in codesignOutput.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("TeamIdentifier=") else { continue }
            let value = String(text.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
            return value.isEmpty || value == "not set" ? nil : value
        }
        return nil
    }

    /// Detached swap script. Paths arrive as arguments so spaces and quotes in
    /// `/Applications/Melon Harness.app` never break the shell program.
    nonisolated static let installerScript = #"""
    #!/bin/bash
    # Melon Harness self-update: replace the running bundle after it exits.
    set -uo pipefail
    umask 077
    LOG_DIR="$HOME/Library/Logs/MelonHarness"
    mkdir -p "$LOG_DIR"
    LOG="$LOG_DIR/update.log"
    : >> "$LOG"
    chmod 0600 "$LOG" 2>/dev/null || true
    exec >> "$LOG" 2>&1

    PID="$1"
    APP="$2"
    DMG="$3"
    VERSION="$4"
    WORK="$5"
    BUNDLE_ID="$6"
    MNT="$(mktemp -d /tmp/melon-harness-dmg.XXXXXX)"
    BACKUP="$APP.melon-old"

    cleanup_mount() {
      /usr/bin/hdiutil detach "$MNT" >/dev/null 2>&1 || true
      rm -rf "$MNT"
    }
    restore_backup() {
      rm -rf "$APP"
      if [ -d "$BACKUP" ]; then mv "$BACKUP" "$APP" && /usr/bin/open "$APP"; fi
      cleanup_mount
      rm -rf "$WORK"
      exit 1
    }

    echo "[update] ожидаю завершения приложения $PID ($(date -u +%FT%TZ))"
    for _ in $(seq 1 25); do
      kill -0 "$PID" 2>/dev/null || break
      sleep 1
    done
    if kill -0 "$PID" 2>/dev/null; then kill -TERM "$PID" 2>/dev/null; sleep 2; fi
    if kill -0 "$PID" 2>/dev/null; then kill -KILL "$PID" 2>/dev/null; sleep 1; fi
    if kill -0 "$PID" 2>/dev/null; then
      echo "[update] приложение не завершилось"
      cleanup_mount
      rm -rf "$WORK"
      exit 1
    fi

    /usr/bin/hdiutil attach -nobrowse -noverify -readonly -mountpoint "$MNT" "$DMG" || { cleanup_mount; rm -rf "$WORK"; exit 1; }
    SRC="$(/bin/ls -d "$MNT"/*.app 2>/dev/null | head -1)"
    if [ ! -d "$SRC" ]; then
      echo "[update] в образе нет .app"
      cleanup_mount
      rm -rf "$WORK"
      exit 1
    fi
    SRC_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SRC/Contents/Info.plist" 2>/dev/null || true)"
    SRC_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SRC/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$SRC_ID" != "$BUNDLE_ID" ] || [ "$SRC_VERSION" != "$VERSION" ]; then
      echo "[update] неожиданный бандл: $SRC_ID $SRC_VERSION"
      cleanup_mount
      rm -rf "$WORK"
      exit 1
    fi
    if ! /usr/bin/codesign --verify --deep --strict "$SRC"; then
      echo "[update] подпись образа не прошла проверку"
      cleanup_mount
      rm -rf "$WORK"
      exit 1
    fi

    rm -rf "$BACKUP"
    if ! mv "$APP" "$BACKUP"; then
      echo "[update] не удалось сохранить резервную копию $APP"
      cleanup_mount
      rm -rf "$WORK"
      exit 1
    fi
    if ! /usr/bin/ditto "$SRC" "$APP"; then
      echo "[update] ditto не сработал; возвращаю резервную копию"
      restore_backup
    fi
    /usr/bin/xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
    /usr/bin/find "$APP" -name '._*' -delete 2>/dev/null || true
    if ! /usr/bin/codesign --verify --deep --strict "$APP"; then
      echo "[update] подпись после установки не прошла; возвращаю резервную копию"
      restore_backup
    fi
    cleanup_mount
    /usr/bin/open "$APP"
    LAUNCHED=0
    for _ in $(seq 1 20); do
      if /usr/bin/pgrep -f "$APP/Contents/MacOS/Melon Harness" >/dev/null 2>&1; then
        LAUNCHED=1
        break
      fi
      sleep 1
    done
    if [ "$LAUNCHED" -ne 1 ]; then
      echo "[update] новое приложение не запустилось; возвращаю резервную копию"
      rm -rf "$APP.melon-failed"
      if ! mv "$APP" "$APP.melon-failed" 2>/dev/null; then rm -rf "$APP"; fi
      if mv "$BACKUP" "$APP"; then /usr/bin/open "$APP"; fi
      rm -rf "$APP.melon-failed" "$WORK"
      exit 1
    fi
    rm -rf "$BACKUP" "$WORK"
    echo "[update] установлено; запущено $APP"
    exit 0
    """#

    // MARK: - Checking

    @discardableResult
    func check(manual: Bool) async -> Bool {
        guard !busy else { return false }
        if !manual {
            if case .available = phase { return true }
            guard let defaults else { return false }
            let last = defaults.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
            guard Self.shouldCheckAutomatically(lastCheck: last, now: Date()) else { return false }
        }
        busy = true
        if manual { phase = .checking }
        defer { busy = false }

        do {
            guard Self.isAllowed(manifestURL, hosts: allowedHosts, allowHTTP: allowHTTP) else {
                throw AppUpdateError.message("Некорректный адрес манифеста обновлений.")
            }
            var request = URLRequest(url: manifestURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 20
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("MelonHarness/\(currentVersion) (macOS; +https://github.com/vanich-git/MelonHarness)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let finalURL = response.url, Self.isAllowed(finalURL, hosts: allowedHosts, allowHTTP: allowHTTP) else {
                throw AppUpdateError.message("Сервер обновлений ответил с недопустимого адреса.")
            }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw AppUpdateError.message("Сервер обновлений вернул HTTP \(status).")
            }
            guard data.count <= Self.maxManifestBytes else {
                throw AppUpdateError.message("Манифест обновлений больше 1 МБ.")
            }
            let manifest: AppUpdateManifest
            do {
                manifest = try JSONDecoder().decode(AppUpdateManifest.self, from: data)
            } catch {
                throw AppUpdateError.message("Сервер обновлений вернул некорректный latest-macos.json.")
            }
            try Self.validate(manifest, hosts: allowedHosts, allowHTTP: allowHTTP)
            defaults?.set(Date(), forKey: Self.lastCheckKey)

            if AppUpdateVersion.isNewer(manifest.version, than: currentVersion) {
                available = manifest
                let notes = manifest.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                phase = .available(AppUpdateVersion.normalize(manifest.version), notes.isEmpty ? "Без описания изменений." : notes)
                if !manual, let defaults, defaults.string(forKey: Self.announcedVersionKey) != manifest.version {
                    defaults.set(manifest.version, forKey: Self.announcedVersionKey)
                    onAutomaticUpdate?(AppUpdateVersion.normalize(manifest.version))
                }
            } else {
                available = nil
                phase = .upToDate(currentVersion)
            }
            return true
        } catch {
            if manual || available == nil {
                phase = .failed(Self.describe(error))
            }
            return false
        }
    }

    // MARK: - Installing

    func install() async {
        guard !busy, let manifest = available else { return }
        busy = true
        defer {
            busy = false
            download = nil
            lastProgressAt = nil
        }
        do {
            let appURL = Bundle.main.bundleURL
            let isInstalled = appURL.path.hasPrefix("/Applications/")
                || appURL.path.hasPrefix(NSHomeDirectory() + "/Applications/")
            guard isInstalled else {
                throw AppUpdateError.message("Обновление устанавливается только из папки «Программы».")
            }
            guard FileManager.default.isWritableFile(atPath: appURL.deletingLastPathComponent().path) else {
                throw AppUpdateError.message("Нет прав на замену приложения в \(appURL.deletingLastPathComponent().path).")
            }
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MelonHarnessUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            let dmgURL = workDir.appendingPathComponent("update.dmg")
            phase = .working("Скачиваю обновление…")
            do {
                try await downloadImage(manifest: manifest, to: dmgURL)
                phase = .working("Проверяю обновление…")
                try await verifyImage(dmgURL, manifest: manifest, workDir: workDir)
                phase = .working("Устанавливаю обновление…")
                try launchInstaller(manifest: manifest, dmgURL: dmgURL, workDir: workDir)
            } catch {
                try? FileManager.default.removeItem(at: workDir)
                throw error
            }
            phase = .working("Приложение закроется и перезапустится…")
            onBeforeExit?()
            AppLifecycle.terminateAndFlush()
            try? await Task.sleep(nanoseconds: 500_000_000)
            exit(0)
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    private func downloadImage(manifest: AppUpdateManifest, to destination: URL) async throws {
        guard let url = URL(string: manifest.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw AppUpdateError.message("Некорректная ссылка на обновление.")
        }
        let hosts = allowedHosts
        let insecure = allowHTTP
        let destinationURL = destination
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 600
            let download = UpdateFileDownload(
                destination: destinationURL,
                allowCheck: { Self.isAllowed($0, hosts: hosts, allowHTTP: insecure) },
                onProgress: { [weak self] received, total in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let now = Date()
                        if let last = self.lastProgressAt, now.timeIntervalSince(last) < 0.2, total <= 0 || received < total {
                            return
                        }
                        self.lastProgressAt = now
                        let bytesPerSecond = Double(max(0, received)) / max(0.001, now.timeIntervalSince(self.downloadStartedAt))
                        self.download = AppUpdateProgress(received: max(0, received), total: max(0, total), bytesPerSecond: bytesPerSecond)
                    }
                },
                onDone: { result in
                    continuation.resume(with: result)
                }
            )
            self.downloadStartedAt = Date()
            download.start(URLRequest(url: url), configuration: configuration)
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, size <= Int64(Self.maxImageBytes) else {
            throw AppUpdateError.message("Скачанный образ обновления пустой или слишком большой.")
        }
        if let expectedSize = manifest.downloadSize, Int64(expectedSize) != size {
            throw AppUpdateError.message("Размер образа не совпадает: ожидалось \(expectedSize) байт, получено \(size).")
        }
        let expectedHash = manifest.downloadSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let actualHash = try Self.sha256Hex(of: destination)
        guard actualHash == expectedHash else {
            throw AppUpdateError.message("SHA-256 образа обновления не совпадает. Обновление не установлено.")
        }
    }

    private var downloadStartedAt = Date()

    private func verifyImage(_ dmgURL: URL, manifest: AppUpdateManifest, workDir: URL) async throws {
        let mount = workDir.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let attach = await ShellRunner.capture(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-noverify", "-readonly", "-mountpoint", mount.path, dmgURL.path],
            cwd: workDir.path,
            timeout: 60
        )
        guard attach.exitCode == 0 else {
            throw AppUpdateError.message("Не удалось открыть образ обновления: \(Formatting.truncated(attach.output, limit: 300))")
        }
        do {
            let items = try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
            guard let newApp = items.first(where: { $0.pathExtension == "app" }) else {
                throw AppUpdateError.message("В образе обновления нет .app-бандла.")
            }
            let bundle = Bundle(url: newApp)
            guard bundle?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw AppUpdateError.message("В образе другое приложение: \(bundle?.bundleIdentifier ?? "неизвестно").")
            }
            let newVersion = (bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
            guard AppUpdateVersion.normalize(newVersion) == AppUpdateVersion.normalize(manifest.version) else {
                throw AppUpdateError.message("Версия в образе (\(newVersion)) не совпадает с манифестом (\(manifest.version)).")
            }
            guard AppUpdateVersion.isNewer(newVersion, than: currentVersion) else {
                throw AppUpdateError.message("В образе версия \(newVersion), установлена \(currentVersion).")
            }
            let verify = await ShellRunner.capture(
                executable: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", newApp.path],
                cwd: workDir.path,
                timeout: 60
            )
            guard verify.exitCode == 0 else {
                throw AppUpdateError.message("Подпись нового приложения не прошла проверку: \(Formatting.truncated(verify.output, limit: 300))")
            }
            let currentInfo = await Self.signingInfo(of: Bundle.main.bundleURL)
            if currentInfo.developerID {
                let newInfo = await Self.signingInfo(of: newApp)
                guard newInfo.developerID, let currentTeam = currentInfo.team, newInfo.team == currentTeam else {
                    throw AppUpdateError.message("Обновление подписано другой командой разработчиков.")
                }
            }
            await detach(mount: mount, cwd: workDir.path)
        } catch {
            await detach(mount: mount, cwd: workDir.path)
            throw error
        }
    }

    private func detach(mount: URL, cwd: String) async {
        _ = await ShellRunner.capture(
            executable: "/usr/bin/hdiutil",
            arguments: ["detach", mount.path],
            cwd: cwd,
            timeout: 30
        )
        try? FileManager.default.removeItem(at: mount)
    }

    struct SigningInfo {
        var team: String?
        var developerID: Bool
    }

    nonisolated static func signingInfo(of app: URL) async -> SigningInfo {
        let result = await ShellRunner.capture(
            executable: "/usr/bin/codesign",
            arguments: ["-dv", "--verbose=4", app.path],
            cwd: NSTemporaryDirectory(),
            timeout: 30
        )
        guard result.exitCode == 0 else { return SigningInfo(team: nil, developerID: false) }
        return SigningInfo(
            team: parseTeamIdentifier(from: result.output),
            developerID: result.output.contains("Authority=Developer ID Application")
        )
    }

    nonisolated static func teamIdentifier(of app: URL) async -> String? {
        await signingInfo(of: app).team
    }

    private func launchInstaller(manifest: AppUpdateManifest, dmgURL: URL, workDir: URL) throws {
        let scriptURL = workDir.appendingPathComponent("install-update.sh")
        try Self.installerScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundleURL.path,
            dmgURL.path,
            AppUpdateVersion.normalize(manifest.version),
            workDir.path,
            Bundle.main.bundleIdentifier ?? "su.melon.harness.v2",
        ]
        process.currentDirectoryURL = workDir
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription, !text.isEmpty {
            return text
        }
        return Formatting.errorText(error)
    }
}

/// Single-stream DMG download with progress and a final-host allowlist check.
private final class UpdateFileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let allowCheck: @Sendable (URL) -> Bool
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let onDone: @Sendable (Result<Void, Error>) -> Void

    private let lock = NSLock()
    private var session: URLSession?
    private var finished = false

    init(
        destination: URL,
        allowCheck: @escaping @Sendable (URL) -> Bool,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onDone: @escaping @Sendable (Result<Void, Error>) -> Void
    ) {
        self.destination = destination
        self.allowCheck = allowCheck
        self.onProgress = onProgress
        self.onDone = onDone
    }

    func start(_ request: URLRequest, configuration: URLSessionConfiguration) {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: request).resume()
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        session?.invalidateAndCancel()
        if case .failure = result {
            try? FileManager.default.removeItem(at: destination)
        }
        onDone(result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let http = downloadTask.response as? HTTPURLResponse else {
            finish(.failure(AppUpdateError.message("Сервер обновлений не вернул HTTP-ответ.")))
            return
        }
        guard http.statusCode == 200 else {
            finish(.failure(AppUpdateError.message("Сервер обновлений вернул HTTP \(http.statusCode).")))
            return
        }
        guard let finalURL = http.url ?? downloadTask.originalRequest?.url, allowCheck(finalURL) else {
            finish(.failure(AppUpdateError.message("Обновление загружено с недопустимого адреса.")))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }
}
