import SwiftUI
import AppKit

// MARK: - Right inspector bar

struct RightBarGlassView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            tabBar

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            Group {
                if let tab = model.selectedRightTab {
                    switch tab.kind {
                    case .browser:
                        BrowserGlassView(browser: model.browser)
                    case .terminal:
                        TerminalGlassView()
                    case .files:
                        FilesGlassView()
                    case .artifacts:
                        ArtifactsGlassView()
                    case .document:
                        DocumentPreviewGlassView(reference: tab.refID ?? "")
                            .id(tab.id)
                    case .changes:
                        ChangesGlassView()
                    case .project:
                        ProjectDetailsGlassView()
                    case .thoughtProcess:
                        ThoughtProcessGlassView(messageID: UUID(uuidString: tab.refID ?? ""))
                            .id(tab.id)
                    case .subagentChat:
                        SubagentChatGlassView(runID: UUID(uuidString: tab.refID ?? "") ?? UUID())
                            .id(tab.id)
                    case .job:
                        JobOutputGlassView(jobID: tab.refID ?? "")
                            .id(tab.id)
                    case .sessionPanel:
                        SessionPanelGlassView()
                            .id(tab.id)
                    case .timeline:
                        TimelineGlassView()
                            .id(tab.id)
                    case .codeReview:
                        CodeReviewGlassView()
                            .id(tab.id)
                    case .sideChat:
                        SideChatGlassView(threadID: UUID(uuidString: tab.refID ?? ""))
                            .id(tab.id)
                    }
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassPanel(cornerRadius: GlassLayout.panelRadius, elevated: false)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.rightTabs) { tab in
                        RightTabChip(tab: tab, selected: tab.id == model.selectedRightTabID)
                    }
                }
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            addTabMenu
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
    }

    private var addTabMenu: some View {
        Menu {
            ForEach(RightTabKind.plusMenuKinds) { kind in
                Button {
                    model.openRightTab(kind)
                } label: {
                    Label(kind.title, systemImage: kind.icon)
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTheme.text)
                .frame(width: 27, height: 27)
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
        .help("Новый таб: браузер, терминал, файлы, артефакты…")
        .accessibilityLabel("Новый таб")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.on.square")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(GlassTheme.tertiary)
            Text("Нет открытых табов")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text("Нажмите +, чтобы открыть браузер, терминал, файлы, артефакты или настройки проекта.")
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 250)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }
}

private struct RightTabChip: View {
    @EnvironmentObject private var model: AppModel
    let tab: RightTab
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Button {
                model.selectRightTab(tab.id)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(selected ? GlassTheme.accent : GlassTheme.secondary)
                    Text(tab.title)
                        .font(.glass(11, selected ? .semibold : .medium))
                        .foregroundStyle(selected ? GlassTheme.text : GlassTheme.secondary)
                        .lineLimit(1)
                }
                .padding(.leading, 9)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                model.closeRightTab(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 5)
            .help("Закрыть таб")
            .accessibilityLabel("Закрыть таб \(tab.title)")
        }
        .background {
            Capsule().fill(selected ? GlassTheme.selectedRow : Color.white.opacity(hovering ? 0.07 : 0.02))
        }
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(selected ? GlassTheme.accent.opacity(0.34) : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
        .onHover { hovering = $0 }
        .help(tab.title)
    }
}

// MARK: - Project details

struct ProjectDetailsGlassView: View {
    @EnvironmentObject private var model: AppModel
    @State private var projectSkillsCount = 0

    private var project: Project? { model.activeProject }

    private var isDefaultWorkspace: Bool { model.selectedProject == nil }

    private func refreshSkillCount(for project: Project?) async {
        guard let project else {
            projectSkillsCount = 0
            return
        }
        let url = project.url
        let root = url.standardizedFileURL.resolvingSymlinksInPath().path
        let count = await Task.detached(priority: .utility) {
            SkillRegistry.scan(projectRoot: url).filter {
                $0.directory.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root)
            }.count
        }.value
        guard !Task.isCancelled else { return }
        projectSkillsCount = count
    }

    private var presentedCount: Int {
        model.activeThread?.presentedFiles?.count ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if let project {
                content(project)
            } else {
                noProject
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: "\(project?.id.uuidString ?? "")|\(model.filesRevision)") {
            await refreshSkillCount(for: project)
        }
    }

    private var header: some View {
        HStack {
            GlassIconButton(icon: "xmark", size: 26, iconSize: 9.5, help: "Закрыть настройки проекта") {
                if let id = model.selectedRightTabID {
                    model.closeRightTab(id)
                }
            }
            Spacer()
            Text(isDefaultWorkspace ? "Рабочая область" : "Настройки проекта")
                .font(.glass(12.5, .semibold))
                .foregroundStyle(GlassTheme.text)
            Spacer()
            Color.clear.frame(width: 26, height: 26)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
    }

    private var noProject: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(GlassTheme.tertiary)
            Text("Проект не выбран")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text("Откройте папку проекта, чтобы увидеть настройки, навыки и артефакты.")
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 240)
            GlassPillButton(title: "Открыть проект…", icon: "folder", kind: .accent, compact: true) {
                model.openProjectPanel()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private func content(_ project: Project) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.055))
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(GlassTheme.border, lineWidth: 0.5)
                        Image(systemName: "folder.fill")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(GlassTheme.text.opacity(0.9))
                    }
                    .frame(width: 78, height: 78)

                    Text(project.name)
                        .font(.glass(15, .semibold))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    Text(project.displayPath)
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                .padding(.top, 12)
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel(isDefaultWorkspace ? "РАБОЧАЯ ОБЛАСТЬ" : "ПРОЕКТ")

                    detailRow(
                        icon: "key.fill",
                        title: "Melon API",
                        subtitle: model.apiStatusTitle,
                        tint: GlassTheme.accent
                    ) {
                        model.openAPISettings()
                    }

                    detailRow(
                        icon: "square.grid.2x2",
                        title: "Модель по умолчанию",
                        subtitle: model.currentModel.title,
                        tint: GlassTheme.blue
                    ) {
                        model.openModelPicker(setsDefault: true)
                    }

                    detailRow(
                        icon: "book.closed.fill",
                        title: "Навыки",
                        subtitle: "\(projectSkillsCount) в проекте",
                        tint: GlassTheme.green
                    ) {
                        model.showToast("Навыки ищутся в skills/, .agents/skills, .claude/skills и .codex/skills", kind: .info)
                    }

                    detailRow(
                        icon: "puzzlepiece.extension.fill",
                        title: "Плагины",
                        subtitle: "Включено \(model.enabledPlugins().count) из \(PluginID.allCases.count)",
                        tint: GlassTheme.accent
                    ) {
                        model.openSettings(tab: .plugins)
                    }

                    detailRow(
                        icon: "shippingbox.fill",
                        title: "Артефакты",
                        subtitle: presentedCount == 0 ? "Пока пусто" : "\(presentedCount) файл(а) результатов",
                        tint: GlassTheme.blue
                    ) {
                        model.openRightTab(.artifacts)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("ДЕЙСТВИЯ")

                    actionRow(icon: "folder", title: "Открыть папку в Finder", tint: GlassTheme.text) {
                        NSWorkspace.shared.open(project.url)
                    }

                    if !isDefaultWorkspace {
                        actionRow(icon: "trash", title: "Убрать проект из списка", tint: GlassTheme.red) {
                            model.removeProject(project.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.glassMono(10, .semibold))
            .tracking(1.3)
            .foregroundStyle(GlassTheme.tertiary)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    private func detailRow(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(GlassTheme.border.opacity(0.75), lineWidth: 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private func actionRow(
        icon: String,
        title: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 27, height: 27)
                Text(title)
                    .font(.glass(12, .medium))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(0.03))
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

// MARK: - Artifacts

struct ArtifactsGlassView: View {
    @EnvironmentObject private var model: AppModel

    private var files: [String] {
        model.activeThread?.presentedFiles ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(GlassTheme.blue.opacity(0.10))
                    Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(GlassTheme.blue)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Артефакты")
                        .font(.glass(13, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text("Файлы-результаты агента (present)")
                        .font(.glass(10.5))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !files.isEmpty {
                    GlassBadge(text: "\(files.count)", color: GlassTheme.blue, mono: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if files.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(GlassTheme.tertiary)
                    Text("Пока нет артефактов")
                        .font(.glass(14, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text("Когда агент покажет файлы инструментом present, они появятся здесь и откроются в просмотрщике.")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 240)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(files, id: \.self) { path in
                            artifactRow(path)
                        }
                    }
                    .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func artifactRow(_ path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        return Button {
            _ = model.openDocument(path)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.blue)
                    .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text(path)
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.035))
                    RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(GlassTheme.border.opacity(0.75), lineWidth: 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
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
}

// MARK: - Resize handle

struct GlassResizeHandle: View {
    let onDrag: (CGFloat) -> Void

    @State private var hovering = false
    @State private var lastTranslation: CGFloat = 0

    var body: some View {
        ZStack {
            Color.clear
            if hovering {
                Capsule()
                    .fill(GlassTheme.accent.opacity(0.65))
                    .frame(width: 2.5, height: 44)
            }
        }
        .frame(width: 8)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let delta = value.translation.width - lastTranslation
                    lastTranslation = value.translation.width
                    onDrag(delta)
                }
                .onEnded { _ in
                    lastTranslation = 0
                }
        )
        .help("Потяните, чтобы изменить ширину панели")
    }
}
