import SwiftUI
import AppKit

private struct VisibleGlassFileRow: Identifiable {
    let node: FileNode
    let depth: Int
    var id: String { node.relativePath }
}

struct FilesGlassView: View {
    @EnvironmentObject private var model: AppModel

    @State private var rootNodes: [FileNode] = []
    @State private var childrenCache: [String: [FileNode]] = [:]
    @State private var expanded: Set<String> = []
    @State private var hoveredPath: String?
    @State private var lastLoadedProjectPath: String?

    @State private var selectedFile: String?
    @State private var fileText: String = ""
    @State private var originalText: String = ""
    @State private var fileError: String?
    @State private var isBinary: Bool = false
    @State private var loadedFileStamp: String?
    @State private var showDiscardAlert = false
    @State private var openTabs: [String] = []
    @State private var pendingTab: String?
    @State private var newName: String = ""
    @State private var createFileAlert = false
    @State private var createFolderAlert = false
    @State private var renameTarget: FileNode?
    @State private var renameName: String = ""
    @State private var deleteTarget: FileNode?

    private var isDirty: Bool {
        selectedFile != nil && !isBinary && fileError == nil && fileText != originalText
    }

    private var visibleRows: [VisibleGlassFileRow] {
        var result: [VisibleGlassFileRow] = []
        func append(_ nodes: [FileNode], depth: Int) {
            for node in nodes {
                result.append(VisibleGlassFileRow(node: node, depth: depth))
                if node.isDirectory && expanded.contains(node.relativePath) {
                    append(childrenCache[node.relativePath] ?? [], depth: depth + 1)
                }
            }
        }
        append(rootNodes, depth: 0)
        return result
    }

    var body: some View {
        Group {
            if let project = model.activeProject {
                if let selectedFile {
                    editorView(project: project, relativePath: selectedFile)
                } else {
                    treeView(project: project)
                }
            } else {
                GlassHint(
                    icon: "folder",
                    title: "Нет рабочей папки",
                    message: "Выберите папку проекта — здесь появится дерево файлов, а агент сможет читать и править код.",
                    actionTitle: "Открыть проект…"
                ) {
                    model.openProjectPanel()
                }
            }
        }
        .task(id: model.filesTaskKey) {
            reloadRoot()
        }
        .onAppear { openRequestedFile() }
        .onChange(of: model.filesOpenTick) { _, _ in
            openRequestedFile()
        }
        .alert("Новый файл", isPresented: $createFileAlert) {
            TextField("Имя файла", text: $newName)
            Button("Создать") { createFile() }
            Button("Отмена", role: .cancel) { newName = "" }
        } message: {
            Text("Файл появится в корне рабочей папки.")
        }
        .alert("Новая папка", isPresented: $createFolderAlert) {
            TextField("Имя папки", text: $newName)
            Button("Создать") { createFolder() }
            Button("Отмена", role: .cancel) { newName = "" }
        } message: {
            Text("Папка появится в корне рабочей папки.")
        }
        .alert(
            "Несохранённые изменения",
            isPresented: Binding(
                get: { pendingTab != nil },
                set: { if !$0 { pendingTab = nil } }
            )
        ) {
            Button("Сохранить и открыть") {
                if let target = pendingTab, let project = model.activeProject, let current = selectedFile {
                    saveFile(project: project, relativePath: current)
                    if fileError == nil { openFile(target, project: project) }
                }
                pendingTab = nil
            }
            Button("Не сохранять", role: .destructive) {
                if let target = pendingTab, let project = model.activeProject {
                    openFile(target, project: project)
                }
                pendingTab = nil
            }
            Button("Отмена", role: .cancel) { pendingTab = nil }
        } message: {
            Text("Текущий файл изменён. Сохранить его перед переходом к другому файлу?")
        }
        .alert("Переименовать", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Новое имя", text: $renameName)
            Button("Сохранить") {
                if let target = renameTarget { rename(target) }
                renameTarget = nil
            }
            Button("Отмена", role: .cancel) { renameTarget = nil }
        } message: {
            Text("Файл или папка будут переименованы в этой же папке.")
        }
        .alert("Удалить?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("Удалить", role: .destructive) {
                if let target = deleteTarget { delete(target) }
                deleteTarget = nil
            }
            Button("Отмена", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("«\(deleteTarget?.name ?? "")» будет удалён с диска. Это действие нельзя отменить.")
        }
        .confirmationDialog(
            "Закрыть без сохранения?",
            isPresented: $showDiscardAlert,
            titleVisibility: .visible
        ) {
            Button("Закрыть без сохранения", role: .destructive) {
                closeEditor()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Изменения в \(selectedFile ?? "файле") не сохранены.")
        }
    }

    // MARK: - Tree

    private func treeView(project: Project) -> some View {
        VStack(spacing: 0) {
            headerBar(
                icon: "folder.fill",
                title: "Файлы",
                subtitle: "\(project.name) · \(rootNodes.count) в корне",
                trailing: {
                    AnyView(
                        HStack(spacing: 4) {
                            Menu {
                                Button {
                                    newName = ""
                                    createFileAlert = true
                                } label: {
                                    Label("Новый файл", systemImage: "doc.badge.plus")
                                }
                                Button {
                                    newName = ""
                                    createFolderAlert = true
                                } label: {
                                    Label("Новая папка", systemImage: "folder.badge.plus")
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(GlassTheme.text)
                                    .frame(width: 32, height: 32)
                                    .background {
                                        ZStack {
                                            Circle().fill(.ultraThinMaterial)
                                            Circle().fill(Color.white.opacity(0.05))
                                        }
                                    }
                                    .clipShape(Circle())
                                    .overlay(Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5))
                                    .contentShape(Circle())
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Создать файл или папку в корне рабочей папки")

                            GlassIconButton(icon: "arrow.clockwise", size: 32, iconSize: 11, help: "Обновить дерево файлов") {
                                model.filesRevision += 1
                            }
                        }
                    )
                }
            )

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if rootNodes.isEmpty {
                GlassHint(
                    icon: "folder",
                    title: "В рабочей папке пока нет файлов",
                    message: "Попросите агента создать первый файл — дерево обновится здесь само."
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleRows) { row in
                            fileRow(row, project: project)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    private func fileRow(_ row: VisibleGlassFileRow, project: Project) -> some View {
        let node = row.node
        let isExpanded = expanded.contains(node.relativePath)
        let hovered = hoveredPath == node.relativePath
        return HStack(spacing: 7) {
            Group {
                if node.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(GlassTheme.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                } else {
                    Color.clear
                }
            }
            .frame(width: 10, height: 12)

            Image(systemName: icon(for: node))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(node.isDirectory ? GlassTheme.accent : GlassTheme.secondary)
                .frame(width: 16, height: 16)

            Text(node.name)
                .font(.glass(12.5, node.isDirectory ? .medium : .regular))
                .foregroundStyle(GlassTheme.text)
                .lineLimit(1)

            Spacer(minLength: 4)

            if node.isDirectory && isExpanded {
                let count = childrenCache[node.relativePath]?.count ?? 0
                Text(count == 0 ? "пусто" : "\(count)")
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
            }
        }
        .padding(.leading, 8 + CGFloat(row.depth) * 16)
        .padding(.trailing, 9)
        .padding(.vertical, 7.5)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.clear)
                if hovered {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.065))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .glassHairline(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            color: hovered ? GlassTheme.hairlineStrong : GlassTheme.hairline
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { inside in
            if inside {
                hoveredPath = node.relativePath
            } else if hoveredPath == node.relativePath {
                hoveredPath = nil
            }
        }
        .onTapGesture {
            if node.isDirectory {
                toggleDirectory(node, project: project)
            } else {
                openFile(node.relativePath, project: project)
            }
        }
        .contextMenu {
            Button {
                renameName = node.name
                renameTarget = node
            } label: {
                Label("Переименовать…", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleteTarget = node
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        .help(node.isDirectory ? (isExpanded ? "Свернуть папку" : "Открыть папку") : "Открыть \(node.name)")
    }

    private func openRequestedFile() {
        guard let path = model.filesOpenPath, let project = model.activeProject else { return }
        model.filesOpenPath = nil
        let url = project.url.appendingPathComponent(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return }
        openFile(path, project: project)
    }

    private static func isValidEntryName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private func createFile() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        newName = ""
        guard !name.isEmpty else { return }
        guard Self.isValidEntryName(name) else {
            model.showToast("Имя не должно содержать «/» и быть «.» или «..»", kind: .error)
            return
        }
        let project = model.activeWorkspace
        let url = project.url.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            model.showToast("Уже существует: \(name)", kind: .error)
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url, options: .atomic)
            model.filesRevision += 1
            model.changesRevision += 1
            model.showToast("Файл создан: \(name)", kind: .success)
            reloadRoot()
            openFile(name, project: project)
        } catch {
            model.showToast("Не удалось создать файл: \(error.localizedDescription)", kind: .error)
        }
    }

    private func createFolder() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        newName = ""
        guard !name.isEmpty else { return }
        guard Self.isValidEntryName(name) else {
            model.showToast("Имя не должно содержать «/» и быть «.» или «..»", kind: .error)
            return
        }
        let project = model.activeWorkspace
        let url = project.url.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            model.showToast("Уже существует: \(name)", kind: .error)
            return
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            model.filesRevision += 1
            model.changesRevision += 1
            model.showToast("Папка создана: \(name)", kind: .success)
            reloadRoot()
        } catch {
            model.showToast("Не удалось создать папку: \(error.localizedDescription)", kind: .error)
        }
    }

    private func remappedPath(_ path: String, from old: String, to new: String) -> String {
        if path == old { return new }
        if path.hasPrefix(old + "/") { return new + String(path.dropFirst(old.count)) }
        return path
    }

    private func rename(_ node: FileNode) {
        let name = renameName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != node.name else { return }
        guard Self.isValidEntryName(name) else {
            model.showToast("Имя не должно содержать «/» и быть «.» или «..»", kind: .error)
            return
        }
        let project = model.activeWorkspace
        let oldPath = node.relativePath
        let source = project.url.appendingPathComponent(oldPath)
        let parent = (oldPath as NSString).deletingLastPathComponent
        let newPath = parent.isEmpty ? name : parent + "/" + name
        let destination = project.url.appendingPathComponent(newPath)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            model.showToast("Уже существует: \(name)", kind: .error)
            return
        }
        do {
            try FileManager.default.moveItem(at: source, to: destination)
            expanded = Set(expanded.map { remappedPath($0, from: oldPath, to: newPath) })
            var updatedCache: [String: [FileNode]] = [:]
            for (key, value) in childrenCache {
                updatedCache[remappedPath(key, from: oldPath, to: newPath)] = value
            }
            childrenCache = updatedCache
            var seenTabs = Set<String>()
            openTabs = openTabs
                .map { remappedPath($0, from: oldPath, to: newPath) }
                .filter { seenTabs.insert($0).inserted }
            if let selected = selectedFile, selected == oldPath || selected.hasPrefix(oldPath + "/") {
                let suffix = String(selected.dropFirst(oldPath.count))
                openFile(newPath + suffix, project: project)
            }
            model.filesRevision += 1
            model.changesRevision += 1
            model.showToast("Переименовано: \(name)", kind: .success)
            reloadRoot()
        } catch {
            model.showToast("Не удалось переименовать: \(error.localizedDescription)", kind: .error)
        }
    }

    private func delete(_ node: FileNode) {
        let project = model.activeWorkspace
        let url = project.url.appendingPathComponent(node.relativePath)
        do {
            try FileManager.default.removeItem(at: url)
            expanded.remove(node.relativePath)
            childrenCache.removeValue(forKey: node.relativePath)
            if let selected = selectedFile, selected == node.relativePath || selected.hasPrefix(node.relativePath + "/") {
                closeEditor()
            }
            model.filesRevision += 1
            model.changesRevision += 1
            model.showToast("Удалено: \(node.name)", kind: .success)
            reloadRoot()
        } catch {
            model.showToast("Не удалось удалить: \(error.localizedDescription)", kind: .error)
        }
    }

    private func icon(for node: FileNode) -> String {
        if node.isDirectory { return "folder.fill" }
        let ext = (node.name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return "swift"
        case "md", "txt", "rtf": return "doc.text"
        case "json", "jsonl", "yml", "yaml", "toml", "xml", "plist": return "curlybraces"
        case "js", "jsx", "ts", "tsx", "mjs", "cjs": return "curlybraces.square"
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "html", "htm": return "globe"
        case "css", "scss", "sass", "less": return "paintbrush"
        case "sh", "zsh", "bash", "fish": return "terminal"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "icns": return "photo"
        default: return "doc"
        }
    }

    private func toggleDirectory(_ node: FileNode, project: Project) {
        if expanded.contains(node.relativePath) {
            expanded.remove(node.relativePath)
        } else {
            if childrenCache[node.relativePath] == nil {
                childrenCache[node.relativePath] = ProjectFiles.children(root: project.url, relative: node.relativePath)
            }
            expanded.insert(node.relativePath)
        }
    }

    // MARK: - Editor

    private func editorView(project: Project, relativePath: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                GlassIconButton(icon: "chevron.left", size: 32, iconSize: 11, help: "Назад к файлам") {
                    requestCloseEditor()
                }

                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(Color.white.opacity(0.06))
                    Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                    Image(systemName: "doc.text")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(GlassTheme.accent)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text((relativePath as NSString).lastPathComponent)
                        .font(.glass(12.5, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text(relativePath)
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                if isDirty {
                    GlassBadge(text: "Изменён", color: GlassTheme.accent)
                }

                if fileError == nil && !isBinary {
                    GlassPillButton(
                        title: isDirty ? "Сохранить" : "Сохранено",
                        icon: isDirty ? "square.and.arrow.down" : "checkmark",
                        kind: isDirty ? .accent : .quiet,
                        compact: true,
                        isEnabled: isDirty
                    ) {
                        saveFile(project: project, relativePath: relativePath)
                    }
                    .help("Сохранить файл (⌘S)")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if openTabs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(openTabs, id: \.self) { path in
                            fileTabChip(path, project: project)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
            }

            if let fileError {
                GlassHint(
                    icon: "exclamationmark.triangle",
                    title: "Не удалось открыть файл",
                    message: fileError,
                    actionTitle: "К файлам"
                ) {
                    closeEditor()
                }
            } else if isBinary {
                binaryEditor(project: project, relativePath: relativePath)
            } else {
                CodeEditorView(text: $fileText, language: SyntaxHighlighter.language(for: relativePath))
                    .padding(10)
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
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
            }
        }
    }

    private func fileTabChip(_ path: String, project: Project) -> some View {
        let selected = selectedFile == path
        let name = (path as NSString).lastPathComponent
        return HStack(spacing: 4) {
            Button {
                guard path != selectedFile else { return }
                if isDirty {
                    pendingTab = path
                } else {
                    openFile(path, project: project)
                }
            } label: {
                Text(name)
                    .font(.glass(10.5, selected ? .semibold : .regular))
                    .foregroundStyle(selected ? GlassTheme.text : GlassTheme.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(path)
            Button {
                openTabs.removeAll { $0 == path }
                if selectedFile == path {
                    if let next = openTabs.last {
                        openFile(next, project: project)
                    } else {
                        closeEditor()
                    }
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Закрыть вкладку")
            .padding(.trailing, 3)
        }
        .background(Capsule().fill(selected ? GlassTheme.selectedRow : Color.white.opacity(0.03)))
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(
                selected ? GlassTheme.selectionEdge : GlassTheme.hairline,
                lineWidth: GlassTheme.hairlineWidth
            )
        )
    }

    private func binaryEditor(project: Project, relativePath: String) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(GlassTheme.accent.opacity(0.10))
                Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                Image(systemName: icon(for: FileNode(relativePath: relativePath, name: (relativePath as NSString).lastPathComponent, isDirectory: false)))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(GlassTheme.accent)
            }
            .frame(width: 54, height: 54)

            Text("Бинарный файл")
                .font(.glass(17, .semibold))
                .foregroundStyle(GlassTheme.text)

            Text("Редактор показывает UTF-8 файлы до 4 МБ. Этот файл можно открыть в приложении по умолчанию.")
                .font(.glass(12.5))
                .foregroundStyle(GlassTheme.secondary)
                .lineSpacing(2.5)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                GlassPillButton(title: "Открыть в приложении", icon: "arrow.up.right.square", kind: .accent, compact: true) {
                    NSWorkspace.shared.open(project.url.appendingPathComponent(relativePath))
                }
                GlassPillButton(title: "К файлам", icon: "chevron.left", kind: .glass, compact: true) {
                    closeEditor()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func headerBar<Trailing: View>(
        icon: String,
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(GlassTheme.accent.opacity(0.10))
                Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(GlassTheme.accent)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.glass(14, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Text(subtitle)
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            trailing()
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Data

    private func reloadRoot() {
        guard let project = model.activeProject else {
            rootNodes = []
            childrenCache = [:]
            expanded = []
            selectedFile = nil
            lastLoadedProjectPath = nil
            return
        }
        if lastLoadedProjectPath != project.path {
            lastLoadedProjectPath = project.path
            expanded = []
            childrenCache = [:]
            selectedFile = nil
            fileText = ""
            originalText = ""
            fileError = nil
            isBinary = false
            loadedFileStamp = nil
        }

        rootNodes = ProjectFiles.children(root: project.url)
        for relative in expanded {
            childrenCache[relative] = ProjectFiles.children(root: project.url, relative: relative)
        }

        guard let relative = selectedFile else { return }
        let url = project.url.appendingPathComponent(relative)
        guard FileManager.default.fileExists(atPath: url.path) else {
            closeEditor()
            return
        }
        if !isDirty && !isBinary && fileError == nil {
            let stamp = Self.fileStamp(url)
            if stamp == loadedFileStamp { return }
            if let data = try? Data(contentsOf: url),
               let text = String(data: data, encoding: .utf8) {
                fileText = text
                originalText = text
                loadedFileStamp = stamp
            }
        }
    }

    private static func fileStamp(_ url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
        let date = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)|\(date)"
    }

    private func openFile(_ relativePath: String, project: Project) {
        let url = project.url.appendingPathComponent(relativePath)
        if !openTabs.contains(relativePath) { openTabs.append(relativePath) }
        selectedFile = relativePath
        fileError = nil
        isBinary = false
        loadedFileStamp = nil
        fileText = ""
        originalText = ""
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard size <= 4_000_000 else {
                isBinary = true
                loadedFileStamp = Self.fileStamp(url)
                return
            }
            let data = try Data(contentsOf: url)
            loadedFileStamp = Self.fileStamp(url)
            if data.prefix(8192).contains(0) {
                isBinary = true
                return
            }
            guard let text = String(data: data, encoding: .utf8) else {
                isBinary = true
                return
            }
            fileText = text
            originalText = text
        } catch {
            fileError = error.localizedDescription
        }
    }

    private func saveFile(project: Project, relativePath: String) {
        let url = project.url.appendingPathComponent(relativePath)
        do {
            try Data(fileText.utf8).write(to: url, options: .atomic)
            originalText = fileText
            model.filesRevision += 1
            model.changesRevision += 1
            model.showToast("Сохранено: \(relativePath)", kind: .success)
        } catch {
            fileError = "Не удалось сохранить файл: \(error.localizedDescription)"
        }
    }

    private func requestCloseEditor() {
        if isDirty {
            showDiscardAlert = true
        } else {
            closeEditor()
        }
    }

    private func closeEditor() {
        selectedFile = nil
        fileText = ""
        originalText = ""
        fileError = nil
        isBinary = false
        loadedFileStamp = nil
    }
}
