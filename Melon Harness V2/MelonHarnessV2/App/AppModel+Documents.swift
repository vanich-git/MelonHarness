import Foundation
import AppKit
import SwiftUI

// MARK: - Documents and file links

extension AppModel {
    /// Resolves a path from a chat link, a `present` result or a tool card to
    /// a real file: absolute and ~ paths as they are, relative paths against
    /// the active project, the default workspace and the app data folder.
    func resolveDocumentURL(_ rawPath: String) -> URL? {
        let fm = FileManager.default
        let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: expanded, isDirectory: &isDir), !isDir.boolValue else { return nil }
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        var roots: [URL] = []
        if let project = selectedProject { roots.append(project.url) }
        if let thread = activeThread { roots.append(workspace(for: thread).url) }
        roots.append(defaultWorkspaceURL)
        roots.append(dataDirectory)
        var seen = Set<String>()
        for root in roots {
            let standardized = root.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { continue }
            let candidate = standardized.appendingPathComponent(expanded).standardizedFileURL
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue {
                return candidate
            }
        }
        return nil
    }

    /// Splits «path:12» or «path#L12» into the path and the line number.
    static func splitDocumentReference(_ raw: String) -> (path: String, line: Int?)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("://") else { return nil }
        if let hash = text.range(of: "#L", options: .backwards) {
            let path = String(text[..<hash.lowerBound])
            let tail = String(text[hash.upperBound...])
            if !path.isEmpty, !tail.isEmpty, tail.allSatisfy(\.isNumber), let line = Int(tail) {
                return (path, line)
            }
        }
        if let colon = text.range(of: ":", options: .backwards) {
            let path = String(text[..<colon.lowerBound])
            let tail = String(text[colon.upperBound...])
            if !path.isEmpty, !tail.isEmpty, tail.allSatisfy(\.isNumber), let line = Int(tail) {
                return (path, line)
            }
        }
        return nil
    }

    /// Recognises a file reference in chat text: «path», «path:12» or
    /// «path#L12». Returns the absolute path and the line when the file exists.
    func documentLinkTarget(_ raw: String) -> (path: String, line: Int?)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 400, !text.contains("\n") else { return nil }
        if let reference = Self.splitDocumentReference(text),
           let url = resolveDocumentURL(reference.path) {
            return (url.path, reference.line)
        }
        if let url = resolveDocumentURL(text) {
            return (url.path, nil)
        }
        return nil
    }

    /// Link URL put on file references inside chat messages; clicking it
    /// opens the document in the right sidebar.
    func documentLinkURL(_ raw: String) -> URL? {
        guard let target = documentLinkTarget(raw) else { return nil }
        var components = URLComponents()
        components.scheme = "melonfile"
        components.host = "open"
        var items = [URLQueryItem(name: "path", value: target.path)]
        if let line = target.line { items.append(URLQueryItem(name: "line", value: String(line))) }
        components.queryItems = items
        return components.url
    }

    /// Opens a document or file in the right sidebar viewer. The path may be
    /// absolute, start with ~, be relative to the project, or be «path:12».
    @discardableResult
    func openDocument(_ rawPath: String, line: Int? = nil) -> Bool {
        let text = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var path = text
        var resolvedLine = line
        if let reference = Self.splitDocumentReference(text),
           resolveDocumentURL(reference.path) != nil {
            path = reference.path
            if resolvedLine == nil { resolvedLine = reference.line }
        }
        guard let url = resolveDocumentURL(path) else {
            showToast("Файл не найден: \(text)", kind: .error)
            return false
        }
        var reference = url.path
        if let resolvedLine { reference += "#L\(resolvedLine)" }
        presentRightTab(
            kind: .document,
            refID: reference,
            title: Formatting.truncated(url.lastPathComponent, limit: 28)
        )
        return true
    }

    /// Opens a file inside the right-panel «Файлы» editor when it belongs to
    /// the active workspace; returns false for files outside it.
    @discardableResult
    func openInFilesEditor(path rawPath: String) -> Bool {
        guard let url = resolveDocumentURL(rawPath) else { return false }
        let project = activeProject ?? defaultWorkspaceProject
        let root = project.url.standardizedFileURL.path
        let target = url.standardizedFileURL.path
        guard target.hasPrefix(root + "/") else { return false }
        openRightTab(.files)
        openFileInFilesPanel(String(target.dropFirst(root.count + 1)))
        return true
    }

    /// Handles clicks on links in chat messages: file links open the document
    /// viewer, everything else goes to the system browser.
    func openDocumentLink(_ url: URL) -> OpenURLAction.Result {
        if url.scheme == "melonfile" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let path = components?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            let line = components?.queryItems?.first(where: { $0.name == "line" })?.value.flatMap { Int($0) }
            _ = openDocument(path, line: line)
            return .handled
        }
        if url.isFileURL {
            _ = openDocument(url.path)
            return .handled
        }
        if url.scheme == nil {
            _ = openDocument(url.relativeString.removingPercentEncoding ?? url.relativeString)
            return .handled
        }
        openExternal(url.absoluteString)
        return .handled
    }
}
