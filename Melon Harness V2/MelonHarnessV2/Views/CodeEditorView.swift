import SwiftUI
import AppKit

/// Syntax colors for common languages: comments, strings, numbers, keywords.
/// Good enough for reading code, not a full parser.
enum SyntaxHighlighter {
    static let commentColor = GlassTheme.syntaxComment
    static let stringColor = GlassTheme.syntaxString
    static let numberColor = GlassTheme.syntaxNumber
    static let keywordColor = GlassTheme.syntaxKeyword

    private static let regexLock = NSLock()
    private static var regexCache: [String: NSRegularExpression] = [:]

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        regexLock.lock()
        defer { regexLock.unlock() }
        if let cached = regexCache[pattern] { return cached }
        guard let compiled = try? NSRegularExpression(pattern: pattern) else { return nil }
        regexCache[pattern] = compiled
        return compiled
    }

    /// Files above this size are shown plain: running six regex passes over
    /// megabytes on every keystroke would make the editor lag.
    static let maxHighlightedCharacters = 400_000

    static func colorize(_ text: String, language: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12.2, weight: .regular)
        let base: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(GlassTheme.text)
        ]
        let result = NSMutableAttributedString(string: text, attributes: base)
        let full = NSRange(location: 0, length: (text as NSString).length)
        guard full.length <= maxHighlightedCharacters else { return result }
        let lang = language.lowercased()
        let keywords: [String]
        switch lang {
        case "swift":
            keywords = ["let", "var", "func", "struct", "enum", "class", "if", "else", "for", "while", "return", "guard", "import", "private", "public", "internal", "static", "final", "extension", "init", "self", "throw", "throws", "try", "await", "async", "case", "switch", "default", "nil", "true", "false"]
        case "py", "python":
            keywords = ["def", "class", "import", "from", "return", "if", "elif", "else", "for", "while", "try", "except", "finally", "with", "as", "lambda", "None", "True", "False", "pass", "raise", "yield", "async", "await"]
        case "js", "ts", "tsx", "jsx", "javascript", "typescript":
            keywords = ["function", "const", "let", "var", "return", "if", "else", "for", "while", "class", "import", "export", "from", "default", "new", "async", "await", "try", "catch", "finally", "throw", "typeof", "interface", "type", "extends", "implements", "null", "undefined", "true", "false"]
        default:
            keywords = ["if", "else", "for", "while", "return", "function", "class", "import", "true", "false", "null"]
        }
        func paint(_ pattern: String, _ color: Color) {
            guard let regex = SyntaxHighlighter.regex(pattern) else { return }
            for match in regex.matches(in: text, range: full) {
                result.addAttribute(.foregroundColor, value: NSColor(color), range: match.range)
            }
        }
        paint("//[^\\n]*", commentColor)
        if ["py", "python", "sh", "zsh", "bash", "yaml", "yml", "toml", "ruby", "rb"].contains(lang) {
            paint("#[^\\n]*", commentColor)
        }
        paint("\"([^\"\\\\]|\\\\.)*\"", stringColor)
        paint("'([^'\\\\]|\\\\.)*'", stringColor)
        paint("\\b[0-9]+(\\.[0-9]+)?\\b", numberColor)
        let escaped = keywords.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        paint("\\b(\(escaped))\\b", keywordColor)
        return result
    }

    static func language(for path: String) -> String {
        (path as NSString).pathExtension.lowercased()
    }
}

/// Native code editor: monospaced, undo, the system find bar (⌘F, replace
/// included) and live syntax colors.
struct CodeEditorView: NSViewRepresentable {
    @Binding var text: String
    let language: String

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditorView
        var isUpdating = false
        private var highlightWorkItem: DispatchWorkItem?

        init(_ parent: CodeEditorView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            scheduleHighlight(textView)
        }

        /// Full-document syntax colors are deferred until typing pauses, so a
        /// keystroke never waits for regex passes over the whole file.
        private func scheduleHighlight(_ textView: NSTextView) {
            highlightWorkItem?.cancel()
            let length = (textView.string as NSString).length
            // Past the highlighting budget the file stays plain; rebuilding
            // a multi-megabyte attributed string on every pause wastes CPU.
            guard length <= SyntaxHighlighter.maxHighlightedCharacters else { return }
            let delay: TimeInterval = length > 120_000 ? 0.40 : 0.22
            let item = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                self.highlight(textView)
            }
            highlightWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }

        func cancelScheduledHighlight() {
            highlightWorkItem?.cancel()
            highlightWorkItem = nil
        }

        func highlight(_ textView: NSTextView) {
            guard !isUpdating else { return }
            isUpdating = true
            if let storage = textView.textStorage {
                let selected = textView.selectedRange()
                storage.beginEditing()
                storage.setAttributedString(SyntaxHighlighter.colorize(textView.string, language: parent.language))
                storage.endEditing()
                let length = storage.length
                textView.setSelectedRange(NSRange(location: min(selected.location, length), length: selected.length))
            }
            isUpdating = false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        let font = NSFont.monospacedSystemFont(ofSize: 12.2, weight: .regular)
        textView.font = font
        textView.textColor = NSColor(GlassTheme.text)
        textView.insertionPointColor = NSColor(GlassTheme.accent)
        textView.isEditable = true
        textView.isSelectable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        textView.textStorage?.setAttributedString(SyntaxHighlighter.colorize(text, language: language))
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            context.coordinator.cancelScheduledHighlight()
            let selected = textView.selectedRange()
            textView.string = text
            textView.textStorage?.setAttributedString(SyntaxHighlighter.colorize(text, language: language))
            let length = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(selected.location, length), length: 0))
        }
    }
}
