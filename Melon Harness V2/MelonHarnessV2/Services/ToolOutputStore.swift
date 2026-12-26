import Foundation

/// Keeps chat state bounded: outputs above 48 KB are stored in full under
/// `media/tool-outputs/<call-id>.txt` and only a head/tail preview stays in
/// `harness.json`.
enum ToolOutputStore {
    static let maxStoredCharacters = 48_000
    private static let headCharacters = 32_000
    private static let tailCharacters = 15_000

    struct StoredOutput {
        let content: String
        let path: String?
    }

    static func store(output: String, callID: String, directory: URL) -> StoredOutput {
        guard output.count > maxStoredCharacters else {
            return StoredOutput(content: output, path: nil)
        }
        let safeID = callID.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" ? Character(scalar) : "_"
        }.reduce(into: "") { $0.append($1) }
        let id = safeID.isEmpty ? UUID().uuidString : String(safeID.prefix(80))
        let dir = directory.appendingPathComponent("media/tool-outputs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(id).txt")
        let head = String(output.prefix(headCharacters))
        let tail = String(output.suffix(tailCharacters))
        let preview = head
            + "\n… [вывод сокращён: показано \(headCharacters + tailCharacters) из \(output.count) символов] …\n"
            + tail
        do {
            try output.write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return StoredOutput(content: preview, path: url.path)
        } catch {
            return StoredOutput(content: String(output.prefix(maxStoredCharacters)) + "…", path: nil)
        }
    }
}
