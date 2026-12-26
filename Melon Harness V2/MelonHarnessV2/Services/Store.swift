import Foundation
import AppKit

final class Store {
    let directory: URL
    let fileURL: URL

    private let queue = DispatchQueue(label: "su.melon.harness.store", qos: .utility)
    private let lock = NSLock()
    private var pending: PersistedData?
    private var isWriting = false
    private var lastEncoded: Data?
    private var terminationObserver: NSObjectProtocol?

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Melon Harness V2", isDirectory: true)
        self.directory = base
        self.fileURL = base.appendingPathComponent("harness.json")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flush()
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    private(set) var recoveryNotice: String?

    var backupFileURLs: [URL] {
        (1...3).map { directory.appendingPathComponent("harness.bak.\($0).json") }
    }

    func load() -> PersistedData {
        // Let any queued save finish first so load sees the latest state.
        queue.sync { self.lastEncoded = nil }
        recoveryNotice = nil
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let mainExists = fm.fileExists(atPath: fileURL.path)
        var corruptName: String?
        if mainExists {
            if let data = try? Data(contentsOf: fileURL),
               let decoded = try? decoder.decode(PersistedData.self, from: data) {
                return decoded
            }
            print("Melon Harness: не удалось прочитать хранилище, пробую резервные копии")
            let backupName = "harness.corrupt-\(Int(Date().timeIntervalSince1970)).json"
            let backup = directory.appendingPathComponent(backupName)
            do {
                try? fm.removeItem(at: backup)
                try fm.copyItem(at: fileURL, to: backup)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
                corruptName = backupName
            } catch {}
        }
        for backup in backupFileURLs {
            guard let data = try? Data(contentsOf: backup),
                  let decoded = try? decoder.decode(PersistedData.self, from: data) else { continue }
            recoveryNotice = "Файл настроек был повреждён. Восстановлена резервная копия \(backup.lastPathComponent)" +
                (corruptName.map { ", повреждённый файл сохранён как \($0)." } ?? ".")
            return decoded
        }
        if mainExists {
            recoveryNotice = "Файл настроек повреждён и не читается; резервных копий не найдено. " +
                (corruptName.map { "Повреждённый файл сохранён как \($0)." } ?? "Создано пустое состояние.")
        }
        return PersistedData()
    }

    /// Encodes and writes on a background queue; rapid saves coalesce to the
    /// newest snapshot, so the main thread never waits for the disk.
    func save(_ data: PersistedData) {
        lock.lock()
        pending = data
        let shouldStart = !isWriting
        if shouldStart { isWriting = true }
        lock.unlock()
        if shouldStart {
            queue.async { [weak self] in
                self?.drain()
            }
        }
    }

    /// Waits for queued saves (used on quit and in `load`).
    func flush() {
        queue.sync {}
    }

    private func drain() {
        while true {
            lock.lock()
            guard let data = pending else {
                isWriting = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()
            write(data)
        }
    }

    private func rotateBackups() {
        let fm = FileManager.default
        guard let current = try? Data(contentsOf: fileURL), current.count > 2 else { return }
        // A cheap sanity check instead of decoding the whole store on every
        // save: a valid harness.json is a JSON object starting with '{'.
        let trimmed = current.drop(while: { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
        guard trimmed.first == 0x7B else { return }
        let backups = backupFileURLs
        do {
            if fm.fileExists(atPath: backups[1].path) {
                try? fm.removeItem(at: backups[2])
                try fm.copyItem(at: backups[1], to: backups[2])
            }
            if fm.fileExists(atPath: backups[0].path) {
                try? fm.removeItem(at: backups[1])
                try fm.copyItem(at: backups[0], to: backups[1])
            }
            try? fm.removeItem(at: backups[0])
            try fm.copyItem(at: fileURL, to: backups[0])
            for backup in backups { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path) }
        } catch {}
    }

    private func write(_ data: PersistedData) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let encoded = try encoder.encode(data)
            // Skip redundant disk writes and backup rotation when nothing changed.
            if lastEncoded == encoded, FileManager.default.fileExists(atPath: fileURL.path) { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            rotateBackups()
            try encoded.write(to: fileURL, options: .atomic)
            lastEncoded = encoded
            // Contains the Melon API key: keep it private to the current user.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            print("Melon Harness: не удалось сохранить хранилище: \(error)")
        }
    }
}
