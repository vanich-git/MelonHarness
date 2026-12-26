import SwiftUI
import AppKit

enum GlassMarkdownBlock {
    case paragraph(String)
    case heading(level: Int, text: String)
    case code(language: String, code: String)
    case bullets([String])
    case numbered([String])
    case quote(String)
    case divider
}

enum GlassMarkdownParser {
    static func parse(_ raw: String) -> [GlassMarkdownBlock] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n")
        var blocks: [GlassMarkdownBlock] = []
        var index = 0

        func isBlockStart(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { return true }
            if trimmed.hasPrefix("#") { return true }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" { return true }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") { return true }
            if trimmed.hasPrefix(">") { return true }
            if GlassMarkdownParser.numberedMarkerEnd(trimmed) != nil { return true }
            return false
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index += 1
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                blocks.append(.code(language: language.isEmpty ? "text" : language, code: codeLines.joined(separator: "\n")))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider)
                index += 1
                continue
            }

            if trimmed.hasPrefix("#") {
                var level = 0
                for character in trimmed {
                    if character == "#" { level += 1 } else { break }
                }
                if level >= 1 && level <= 6 {
                    let rest = trimmed.dropFirst(level)
                    if rest.first == " " || rest.isEmpty {
                        blocks.append(.heading(level: min(level, 4), text: rest.trimmingCharacters(in: .whitespaces)))
                        index += 1
                        continue
                    }
                }
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                var items: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard item.hasPrefix("- ") || item.hasPrefix("* ") || item.hasPrefix("• ") else { break }
                    items.append(String(item.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                if !items.isEmpty { blocks.append(.bullets(items)) }
                continue
            }

            if GlassMarkdownParser.numberedMarkerEnd(trimmed) != nil {
                var items: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let end = GlassMarkdownParser.numberedMarkerEnd(item) else { break }
                    items.append(String(item[end...]).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                if !items.isEmpty { blocks.append(.numbered(items)) }
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard item.hasPrefix(">") else { break }
                    var content = String(item.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            var paragraph: [String] = [line]
            index += 1
            while index < lines.count {
                let candidate = lines[index]
                let candidateTrimmed = candidate.trimmingCharacters(in: .whitespaces)
                if candidateTrimmed.isEmpty || isBlockStart(candidate) { break }
                paragraph.append(candidate)
                index += 1
            }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
        }
        return blocks
    }

    /// End of a leading "1. " / "2) " marker without compiling a regex per line.
    static func numberedMarkerEnd(_ line: String) -> String.Index? {
        var index = line.startIndex
        var digits = 0
        while index < line.endIndex, line[index].isNumber {
            digits += 1
            index = line.index(after: index)
        }
        guard digits > 0, index < line.endIndex, line[index] == "." || line[index] == ")" else { return nil }
        index = line.index(after: index)
        guard index < line.endIndex, line[index].isWhitespace else { return nil }
        while index < line.endIndex, line[index].isWhitespace {
            index = line.index(after: index)
        }
        return index
    }

    /// Inline markdown: code spans stay code chips, external links keep the
    /// accent underline, and references to existing files (markdown links and
    /// inline code like `path/to/file.swift:12`) become clickable blue «</>»
    /// document links that open the right-sidebar viewer, like DeepSeek Harness.
    static func inline(
        _ raw: String,
        size: CGFloat,
        fileLink: ((String) -> URL?)? = nil
    ) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var attributed = (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)

        struct RunInfo {
            var range: Range<AttributedString.Index>
            var text: String
            var isCode: Bool
            var link: URL?
        }
        var runs: [RunInfo] = []
        for run in attributed.runs {
            runs.append(RunInfo(
                range: run.range,
                text: String(attributed[run.range].characters),
                isCode: run.inlinePresentationIntent?.contains(.code) ?? false,
                link: run.link
            ))
        }

        var replacements: [(range: Range<AttributedString.Index>, text: String, url: URL)] = []
        var convertedLinks: [URL] = []
        if let fileLink {
            // Markdown links to files, including labels split across runs.
            var index = 0
            while index < runs.count {
                let run = runs[index]
                index += 1
                guard let link = run.link, !run.isCode, !convertedLinks.contains(link) else { continue }
                let start = run.range.lowerBound
                var end = run.range.upperBound
                var label = run.text
                while index < runs.count, runs[index].link == link, runs[index].range.lowerBound == end {
                    end = runs[index].range.upperBound
                    label += runs[index].text
                    index += 1
                }
                var target: String?
                if link.isFileURL {
                    target = link.path
                } else if link.scheme == nil || link.scheme == "file" {
                    target = link.relativeString.removingPercentEncoding ?? link.relativeString
                }
                guard let target, let url = fileLink(target) else { continue }
                replacements.append((start..<end, label, url))
                convertedLinks.append(link)
            }
            // Inline code that is a path of an existing file.
            for run in runs where run.isCode {
                let token = run.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let url = fileLink(token) else { continue }
                replacements.append((run.range, token, url))
            }
        }

        for run in runs {
            if run.isCode, !replacements.contains(where: { $0.range == run.range }) {
                attributed[run.range].font = .system(size: max(10.5, size - 1), design: .monospaced)
                attributed[run.range].foregroundColor = GlassTheme.accent
                attributed[run.range].backgroundColor = Color.white.opacity(0.08)
            } else if let link = run.link, !convertedLinks.contains(link) {
                attributed[run.range].foregroundColor = GlassTheme.accent
                attributed[run.range].underlineStyle = .single
            }
        }

        for replacement in replacements.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            attributed.replaceSubrange(
                replacement.range,
                with: fileLinkPiece(replacement.text, url: replacement.url, size: size)
            )
        }
        return attributed
    }

    /// Blue «</> label» piece for a document link.
    private static func fileLinkPiece(_ text: String, url: URL, size: CGFloat) -> AttributedString {
        var icon = AttributedString("</> ")
        icon.font = .system(size: max(9.5, size - 3), weight: .bold, design: .monospaced)
        icon.foregroundColor = GlassTheme.link
        icon.link = url
        var label = AttributedString(text)
        label.font = .system(size: size)
        label.foregroundColor = GlassTheme.link
        label.link = url
        var piece = icon
        piece.append(label)
        return piece
    }

    /// Returns the label and target when a whole markdown item is one link
    /// («[label](target)»), so document lists can be drawn as clickable rows.
    static func singleLink(_ raw: String) -> (label: String, target: String)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("["), text.hasSuffix(")") else { return nil }
        guard let close = text.range(of: "](") else { return nil }
        let midpoint = text.index(before: text.endIndex)
        let label = String(text[text.index(after: text.startIndex)..<close.lowerBound])
        let tail = String(text[close.upperBound..<midpoint])
        guard !label.isEmpty, !tail.isEmpty, !tail.contains(" "), !label.contains("](") else { return nil }
        return (label, tail)
    }
}

struct GlassMarkdownView: View {
    let text: String
    /// Quiet presentation for intermediate answers and expanded thought steps.
    var muted: Bool = false
    /// Parsed blocks cached in the model by the message text.
    var parsedBlocks: [GlassMarkdownBlock]? = nil
    /// Inline markdown builder (cached in the model) with document links.
    var inlineMarkdown: ((String, CGFloat) -> AttributedString)? = nil
    /// Resolves a path reference to a file URL (nil when the file is gone).
    var linkTarget: ((String) -> URL?)? = nil
    /// Handles clicks on links inside the message.
    var openLink: ((URL) -> OpenURLAction.Result)? = nil

    private func inline(_ raw: String, size: CGFloat) -> AttributedString {
        if let inlineMarkdown { return inlineMarkdown(raw, size) }
        return GlassMarkdownParser.inline(raw, size: size) { token in linkTarget?(token) }
    }

    /// A bullet that is one existing file link («[label](path)») becomes a
    /// clickable document row, like DeepSeek Harness.
    private func documentLink(for item: String) -> (label: String, url: URL)? {
        guard let link = GlassMarkdownParser.singleLink(item),
              let url = linkTarget?(link.target) else { return nil }
        return (link.label, url)
    }

    private var blocks: [GlassMarkdownBlock] {
        if let parsedBlocks { return parsedBlocks }
        return GlassMarkdownParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let value):
                    Text(inline(value, size: 13.5))
                        .font(.glass(13.5))
                        .foregroundStyle(muted ? GlassTheme.secondary : GlassTheme.text)
                        .lineSpacing(4.5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                case .heading(let level, let value):
                    let size: CGFloat = level == 1 ? 19 : (level == 2 ? 16.5 : (level == 3 ? 14.5 : 13.5))
                    Text(inline(value, size: size))
                        .font(.glass(size, .semibold))
                        .foregroundStyle(muted ? GlassTheme.secondary : GlassTheme.text)
                        .textSelection(.enabled)
                        .padding(.top, level <= 2 ? 4 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                case .code(let language, let code):
                    GlassCodeBlock(language: language, code: code)
                case .bullets(let items):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            if let link = documentLink(for: item) {
                                Button {
                                    _ = openLink?(link.url)
                                } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Circle()
                                            .fill(GlassTheme.secondary)
                                            .frame(width: 4, height: 4)
                                            .offset(y: -2)
                                        DocumentLinkLabel(label: link.label)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Открыть документ")
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle()
                                        .fill(GlassTheme.accent)
                                        .frame(width: 4, height: 4)
                                        .offset(y: -2)
                                    Text(inline(item, size: 13.5))
                                        .font(.glass(13.5))
                                        .foregroundStyle(muted ? GlassTheme.secondary : GlassTheme.text)
                                        .lineSpacing(3.5)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                case .numbered(let items):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(index + 1).")
                                    .font(.glassMono(12, .medium))
                                    .foregroundStyle(GlassTheme.accent)
                                    .frame(minWidth: 18, alignment: .trailing)
                                Text(inline(item, size: 13.5))
                                    .font(.glass(13.5))
                                    .foregroundStyle(muted ? GlassTheme.secondary : GlassTheme.text)
                                    .lineSpacing(3.5)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                case .quote(let value):
                    HStack(alignment: .top, spacing: 10) {
                        Capsule()
                            .fill(GlassTheme.accent.opacity(0.85))
                            .frame(width: 2.5)
                        Text(inline(value, size: 13))
                            .font(.glass(13))
                            .foregroundStyle(GlassTheme.secondary)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 1)
                case .divider:
                    Rectangle()
                        .fill(GlassTheme.border)
                        .frame(height: 1)
                        .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if let openLink { return openLink(url) }
            return .systemAction
        })
    }
}

/// Blue «</> label» row for a document link in a list.
private struct DocumentLinkLabel: View {
    let label: String
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(GlassTheme.link)
            Text(label)
                .font(.glass(13.5, .medium))
                .foregroundStyle(hovering ? GlassTheme.link.opacity(0.82) : GlassTheme.link)
                .lineSpacing(3.5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onHover { hovering = $0 }
    }
}

struct GlassCodeBlock: View {
    let language: String
    let code: String

    private var displayCode: String {
        let lines = code.components(separatedBy: "\n")
        if lines.count <= 500 { return code }
        return lines.prefix(500).joined(separator: "\n") + "\n… ещё \(lines.count - 500) строк"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.uppercased())
                    .font(.glassMono(10, .semibold))
                    .tracking(1.0)
                    .foregroundStyle(GlassTheme.tertiary)
                Spacer(minLength: 8)
                CopyPill(value: code)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(displayCode.isEmpty ? " " : displayCode)
                    .font(.glassMono(11.8))
                    .foregroundStyle(GlassTheme.text)
                    .lineSpacing(3.2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(12)
            }
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(GlassTheme.codeTint.opacity(0.62))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(GlassTheme.border, lineWidth: 0.5)
        )
    }
}

struct CopyPill: View {
    let value: String
    var help: String = "Копировать"
    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11, weight: hovering ? .semibold : .medium))
                .foregroundStyle(copied ? GlassTheme.green : (hovering ? GlassTheme.text : GlassTheme.secondary))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(copied ? "Скопировано" : help)
        .accessibilityLabel(copied ? "Скопировано" : help)
    }
}
