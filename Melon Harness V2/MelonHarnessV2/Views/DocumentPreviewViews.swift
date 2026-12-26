import SwiftUI
import AppKit
import Quartz

/// Right-sidebar viewer for documents and files opened from chat links,
/// `present` results and the artifacts list: images are shown as pictures,
/// markdown is rendered, text and code files get a read-only line-numbered
/// preview with the linked line highlighted, and everything else (PDF, docx,
/// xlsx, pptx…) is rendered by Quick Look.
struct DocumentPreviewGlassView: View {
    @EnvironmentObject private var model: AppModel
    let reference: String

    @State private var kind: PreviewKind = .loading

    private enum PreviewKind {
        case loading
        case text(String)
        case markdown(String)
        case image(NSImage)
        case quickLook
    }

    private var target: (url: URL, line: Int?)? {
        let split = AppModel.splitDocumentReference(reference)
        let path = split?.path ?? reference
        let line = split?.line
        guard let url = model.resolveDocumentURL(path) else { return nil }
        return (url, line)
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: "\(reference)|\(model.filesRevision)") { await load() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(Color.white.opacity(0.06))
                Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                Image(systemName: fileIcon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(GlassTheme.accent)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(target?.url.lastPathComponent ?? (reference as NSString).lastPathComponent)
                    .font(.glass(12.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                Text(subtitleText)
                    .font(.glassMono(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            if let line = target?.line {
                GlassBadge(text: "строка \(line)", color: GlassTheme.accent, mono: true)
            }
            GlassIconButton(icon: "pencil", size: 30, iconSize: 10.5, help: "Открыть в редакторе") {
                if let url = target?.url {
                    if !model.openInFilesEditor(path: url.path) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            GlassIconButton(icon: "folder", size: 30, iconSize: 10.5, help: "Показать в Finder") {
                if let url = target?.url {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            GlassIconButton(icon: "arrow.up.right.square", size: 30, iconSize: 10.5, help: "Открыть в приложении по умолчанию") {
                if let url = target?.url {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 9)
    }

    private var subtitleText: String {
        guard let url = target?.url else { return reference }
        if let project = model.activeProject {
            let root = project.url.standardizedFileURL.path
            let path = url.standardizedFileURL.path
            if path.hasPrefix(root + "/") {
                return String(path.dropFirst(root.count + 1))
            }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private var fileIcon: String {
        let ext = (target?.url.pathExtension ?? "").lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg", "icns":
            return "photo"
        case "md", "markdown": return "doc.richtext"
        case "pdf": return "doc.fill"
        case "docx", "doc", "rtf", "odt", "pages": return "doc.text.fill"
        case "xlsx", "xls", "csv", "numbers", "tsv": return "tablecells"
        case "pptx", "ppt", "key": return "rectangle.on.rectangle"
        case "swift": return "swift"
        case "json", "jsonl", "yaml", "yml", "toml", "plist", "xml": return "curlybraces"
        case "sh", "zsh", "bash", "py", "js", "ts", "tsx", "jsx", "html", "css", "go", "rs", "rb", "c", "h", "cpp", "java", "kt":
            return "chevron.left.forwardslash.chevron.right"
        case "zip", "gz", "tar", "tgz": return "archivebox"
        default: return "doc.text"
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let target {
            switch kind {
            case .loading:
                HStack(spacing: 8) {
                    PulsingDots(width: 28)
                    Text("Открываю…")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .text(let text):
                DocumentTextPreview(text: text, line: target.line)
            case .markdown(let text):
                ScrollView(.vertical, showsIndicators: true) {
                    GlassMarkdownView(
                        text: text,
                        parsedBlocks: model.markdownBlocks(text),
                        inlineMarkdown: { raw, size in model.markdownInline(raw, size: size) },
                        linkTarget: { model.documentLinkURL($0) },
                        openLink: { model.openDocumentLink($0) }
                    )
                    .padding(16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .image(let image):
                ScrollView([.vertical, .horizontal], showsIndicators: true) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .padding(14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .quickLook:
                QuickLookDocumentView(url: target.url)
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            missingState
        }
    }

    private var missingState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.questionmark")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(GlassTheme.tertiary)
            Text("Файл не найден")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text(reference)
                .font(.glassMono(10.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 250)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    // MARK: - Loading

    private func load() async {
        guard let target else {
            kind = .loading
            return
        }
        let url = target.url
        let ext = url.pathExtension.lowercased()
        // File reads and image decoding can take tens of milliseconds for
        // large files; keep them off the main thread so the window stays live.
        let loaded: PreviewKind = await Task.detached(priority: .utility) {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "icns"].contains(ext),
               size <= 40_000_000,
               let image = NSImage(contentsOf: url) {
                return .image(image)
            }
            if size <= 2_000_000,
               let data = try? Data(contentsOf: url),
               !data.prefix(8192).contains(0),
               let text = String(data: data, encoding: .utf8) {
                return ["md", "markdown"].contains(ext) ? .markdown(text) : .text(text)
            }
            return .quickLook
        }.value
        guard !Task.isCancelled else { return }
        kind = loaded
    }
}

// MARK: - Text preview

/// Read-only line-numbered preview for text and code files with the linked
/// line highlighted and scrolled into view.
private struct DocumentTextPreview: View {
    let text: String
    let line: Int?

    private static let lineLimit = 4_000

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let shown = lines.count <= Self.lineLimit ? lines : Array(lines.prefix(Self.lineLimit))
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, value in
                        let number = index + 1
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(number)")
                                .font(.glassMono(10.5))
                                .foregroundStyle(number == line ? GlassTheme.accent : GlassTheme.tertiary)
                                .frame(width: 42, alignment: .trailing)
                            Text(value.isEmpty ? " " : value)
                                .font(.glassMono(11.6))
                                .foregroundStyle(number == line ? GlassTheme.text : GlassTheme.text.opacity(0.92))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 1.2)
                        .padding(.horizontal, 8)
                        .background(number == line ? GlassTheme.accent.opacity(0.14) : Color.clear)
                        .id(number)
                    }
                    if lines.count > shown.count {
                        Text("… ещё \(lines.count - shown.count) строк")
                            .font(.glass(10.5))
                            .foregroundStyle(GlassTheme.tertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .task(id: line) {
                guard let line else { return }
                try? await Task.sleep(nanoseconds: 60_000_000)
                proxy.scrollTo(line, anchor: .center)
            }
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 19, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 19, style: .continuous).fill(GlassTheme.codeTint.opacity(0.56))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(GlassTheme.border.opacity(0.85), lineWidth: 0.5)
        )
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }
}

// MARK: - Quick Look preview

/// Quick Look preview for PDF, Office documents and other file types the app
/// does not render itself.
private struct QuickLookDocumentView: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        var preview: QLPreviewView?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        if let preview = QLPreviewView(frame: .zero, style: .normal) {
            preview.translatesAutoresizingMaskIntoConstraints = false
            preview.autostarts = true
            preview.appearance = NSAppearance(named: .darkAqua)
            preview.previewItem = url as NSURL
            container.addSubview(preview)
            NSLayoutConstraint.activate([
                preview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                preview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                preview.topAnchor.constraint(equalTo: container.topAnchor),
                preview.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
            context.coordinator.preview = preview
        }
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let preview = context.coordinator.preview else { return }
        if let current = preview.previewItem as? NSURL, current as URL == url { return }
        preview.previewItem = url as NSURL
        preview.refreshPreviewItem()
    }
}
