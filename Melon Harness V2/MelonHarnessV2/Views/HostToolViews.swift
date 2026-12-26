import SwiftUI
import AppKit

// MARK: - Chat todo bar

struct TodoGlassBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let todos: [TodoItem]
    /// True only while the agent of this chat is actually running.
    var isActive: Bool = false
    var isPaused: Bool = false
    @State private var expanded = false

    private var done: Int { todos.filter { $0.status == .completed }.count }
    private var active: Int { todos.filter { $0.status == .inProgress }.count }
    private var progress: Double { todos.isEmpty ? 0 : Double(done) / Double(todos.count) }
    private var progressWidth: CGFloat {
        progress <= 0 ? 0 : max(4, 72 * CGFloat(progress))
    }

    /// Never claims work is in progress while the agent is idle: leftover
    /// in-progress tasks are shown as remaining until the next run starts.
    private var subtitle: String {
        let remaining = max(0, todos.count - done)
        if isActive {
            if isPaused { return "Выполнено \(done) из \(todos.count) · пауза" }
            if active > 0 { return "Выполнено \(done) из \(todos.count) · в работе \(active)" }
        }
        if remaining > 0 {
            return "Выполнено \(done) из \(todos.count) · осталось \(remaining)"
        }
        return "Выполнено \(done) из \(todos.count)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(GlassTheme.accent.opacity(0.12))
                        Circle().strokeBorder(GlassTheme.accent.opacity(0.24), lineWidth: 0.5)
                        Image(systemName: "checklist")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.accent)
                    }
                    .frame(width: 29, height: 29)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Задачи")
                            .font(.glass(12, .medium))
                            .foregroundStyle(GlassTheme.text)
                        Text(subtitle)
                            .font(.glass(10))
                            .foregroundStyle(GlassTheme.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.09)).frame(width: 72, height: 5)
                        if progress > 0 {
                            Capsule().fill(GlassTheme.accent).frame(width: progressWidth, height: 5)
                        }
                    }
                    .frame(width: 72, height: 5)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Rectangle()
                    .fill(GlassTheme.border.opacity(0.8))
                    .frame(height: 1)
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(todos) { item in todoRow(item) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 148)
            }
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(GlassTheme.glassTint.opacity(0.32))
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.025))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(GlassTheme.border, lineWidth: 0.5)
        )
        .help("Список задач агента (todo_write)")
    }

    private func todoRow(_ item: TodoItem) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: todoIcon(item.status))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(todoColor(item.status))
                .padding(.top, 0.5)
            Text(item.content)
                .font(.glass(11.5))
                .foregroundStyle(item.status == .completed ? GlassTheme.tertiary : GlassTheme.secondary)
                .strikethrough(item.status == .completed, color: GlassTheme.tertiary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(item.status == .inProgress ? GlassTheme.accent.opacity(0.06) : Color.white.opacity(0.025))
        }
    }

    private func todoIcon(_ status: TodoStatus) -> String {
        switch status {
        case .pending: return "circle"
        case .inProgress: return "circle.lefthalf.filled"
        case .completed: return "checkmark.circle.fill"
        }
    }

    private func todoColor(_ status: TodoStatus) -> Color {
        switch status {
        case .pending: return GlassTheme.tertiary
        case .inProgress: return GlassTheme.accent
        case .completed: return GlassTheme.green
        }
    }
}

// MARK: - Presented files bar

struct PresentedFilesGlassBar: View {
    @EnvironmentObject private var model: AppModel
    let files: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(GlassTheme.green.opacity(0.11))
                    Circle().strokeBorder(GlassTheme.green.opacity(0.22), lineWidth: 0.5)
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(GlassTheme.green)
                }
                .frame(width: 29, height: 29)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Результаты")
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                    Text(files.count == 1 ? "1 файл · откроется в просмотрщике" : "\(files.count) файла · откроются в просмотрщике")
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.tertiary)
                }

                Spacer(minLength: 6)

                GlassIconButton(icon: "xmark", size: 25, iconSize: 8.5, help: "Скрыть результаты") {
                    model.clearPresentedFiles()
                }
            }

            PillFlowLayout(spacing: 6) {
                ForEach(files, id: \.self) { path in
                    filePill(path)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(GlassTheme.glassTint.opacity(0.32))
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(GlassTheme.green.opacity(0.035))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(GlassTheme.border, lineWidth: 0.5)
        )
        .help("Файлы-результаты, показанные агентом (present)")
    }

    private func filePill(_ path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        return Button {
            _ = model.openDocument(path)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: fileIcon(name))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(GlassTheme.green)
                Text(Formatting.truncated(name, limit: 28))
                    .font(.glassMono(10))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color.white.opacity(0.05))
                }
            }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(GlassTheme.border, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                if let url = model.presentedFileURL(path) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } label: {
                Label("Показать в Finder", systemImage: "folder")
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            } label: {
                Label("Копировать путь", systemImage: "doc.on.doc")
            }
        }
        .help("\(path) · нажмите, чтобы открыть")
    }

    private func fileIcon(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "icns": return "photo"
        case "swift": return "swift"
        case "md", "txt", "rtf": return "doc.text"
        case "json", "jsonl", "yml", "yaml", "toml", "plist": return "curlybraces"
        case "sh", "zsh", "bash": return "terminal"
        case "html", "htm": return "globe"
        case "pdf": return "doc.richtext"
        case "zip", "gz", "tar", "tgz": return "archivebox"
        default: return "doc"
        }
    }
}
