import Foundation
import AppKit

/// Rotating file log (5 MB × 3) under `~/Library/Logs/Melon Harness/`.
/// Diagnostic messages never include API keys or message contents.
final class LogService {
    static let shared = LogService()

    static let maxBytes = 5 * 1024 * 1024
    static let maxFiles = 3

    let directory: URL
    var logURL: URL { directory.appendingPathComponent("melon-harness.log") }

    private let lock = NSLock()
    private var installedHandlers = false

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Melon Harness", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    private func rotateIfNeeded() {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: logURL.path),
              let size = (attrs[.size] as? NSNumber)?.intValue,
              size >= Self.maxBytes else { return }
        for index in stride(from: Self.maxFiles, through: 1, by: -1) {
            let source = index == 1 ? logURL : URL(fileURLWithPath: logURL.path + ".\(index - 1)")
            let target = URL(fileURLWithPath: logURL.path + ".\(index)")
            guard fm.fileExists(atPath: source.path) else { continue }
            try? fm.removeItem(at: target)
            try? fm.moveItem(at: source, to: target)
        }
    }

    func log(_ level: String, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) [\(level.uppercased())] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        rotateIfNeeded()
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: logURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    func info(_ message: String) { log("info", message) }
    func warn(_ message: String) { log("warn", message) }
    func error(_ message: String) { log("error", message) }

    func tail(_ maxLines: Int = 15) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return "(журнал пуст)" }
        let lines = text.split(whereSeparator: \.isNewline)
        let slice = lines.suffix(max(1, maxLines))
        return slice.isEmpty ? "(журнал пуст)" : slice.joined(separator: "\n")
    }

    func installGlobalHandlers() {
        lock.lock()
        let already = installedHandlers
        installedHandlers = true
        lock.unlock()
        guard !already else { return }
        NSSetUncaughtExceptionHandler { exception in
            let reason = exception.reason ?? ""
            let stack = exception.callStackSymbols.prefix(12).joined(separator: "\n")
            LogService.shared.error("uncaughtException: \(exception.name.rawValue): \(reason)\n\(stack)")
        }
    }

    @MainActor
    func openLog() -> Bool {
        guard FileManager.default.fileExists(atPath: logURL.path) else { return false }
        NSWorkspace.shared.open(logURL)
        return true
    }
}
