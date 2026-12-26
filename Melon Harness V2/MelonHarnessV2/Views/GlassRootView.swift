import SwiftUI
import AppKit
import Darwin

struct GlassRootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var screenshotStarted = false
    @State private var windowControls = CGPoint(x: 80, y: 21)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            AuroraGlassBackground()

            HStack(alignment: .top, spacing: GlassLayout.gutter) {
                GlassRail()
                    .frame(width: GlassLayout.railWidth)
                    .padding(.top, GlassLayout.panelTop)
                    .padding(.bottom, GlassLayout.gutter)
                    .zIndex(10)

                if model.historyVisible {
                    HistoryGlassView()
                        .frame(width: model.sidebarWidth)
                        .padding(.top, GlassLayout.panelTop)
                        .padding(.bottom, GlassLayout.gutter)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                MainGlassPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        if model.historyVisible {
                            GlassResizeHandle { delta in
                                model.sidebarWidth = min(360, max(190, model.sidebarWidth + delta))
                            }
                            .offset(x: -(GlassLayout.gutter + 4))
                        }
                    }
                    .padding(.top, GlassLayout.panelTop)
                    .padding(.bottom, GlassLayout.gutter)

                if model.rightBarVisible {
                    RightBarGlassView()
                        .frame(width: model.rightBarWidth)
                        .overlay(alignment: .leading) {
                            GlassResizeHandle { delta in
                                model.rightBarWidth = min(620, max(300, model.rightBarWidth - delta))
                            }
                            .offset(x: -(GlassLayout.gutter + 4))
                        }
                        .padding(.top, GlassLayout.panelTop)
                        .padding(.bottom, GlassLayout.gutter)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, GlassLayout.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .top) {
                GlassTopBar(windowControls: windowControls)
                    .frame(height: GlassLayout.panelTop)
            }
            .opacity(model.loginRequired ? 0 : 1)
            .allowsHitTesting(!model.loginRequired)
            .accessibilityHidden(model.loginRequired)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.historyVisible)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.rightBarVisible)

            if model.loginRequired {
                LoginGlassView()
                    .transition(.opacity)
                    .zIndex(15)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.loginRequired)
        .overlay(alignment: .top) {
            if let toast = model.toasts.toast {
                GlassToastView(toast: toast)
                    .padding(.top, 58)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: model.toasts.toast)
        .frame(
            minWidth: 0,
            idealWidth: 1220,
            maxWidth: .infinity,
            minHeight: 0,
            idealHeight: 800,
            maxHeight: .infinity
        )
        .ignoresSafeArea()
        .background(GlassWindowConfigurator(windowControls: $windowControls))
        .tint(GlassTheme.accent)
        .preferredColorScheme(.dark)
        .alert(
            "Удалить чат?",
            isPresented: Binding(
                get: { model.pendingDeleteThreadID != nil },
                set: { if !$0 { model.pendingDeleteThreadID = nil } }
            )
        ) {
            Button("Удалить", role: .destructive) {
                model.deletePendingThread()
            }
            Button("Отмена", role: .cancel) {
                model.pendingDeleteThreadID = nil
            }
        } message: {
            Text("Чат «\(model.threads.first(where: { $0.id == model.pendingDeleteThreadID })?.title ?? "")» и его сообщения будут удалены с этого Mac. Это действие нельзя отменить.")
        }
        .sheet(isPresented: $model.showCommandPalette) {
            GlassCommandPalette()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsGlassView()
                .environmentObject(model)
                .presentationBackground(.clear)
        }
        .sheet(isPresented: $model.showModelPicker) {
            ModelPickerPopover(setsDefault: model.modelPickerSetsDefault)
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .sheet(isPresented: $model.showOnboarding) {
            OnboardingGlassView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .sheet(isPresented: $model.showHotkeys) {
            HotkeyCheatSheetView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            if let notice = model.startupNotice {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    model.showToast(notice, kind: .error)
                    model.dismissStartupNotice()
                }
            }
            let options = LaunchOptions.current
            if options.openModelPicker {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    model.openModelPicker(setsDefault: false)
                }
            }
            if options.openProjectDetails {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    model.openRightTab(.browser)
                    model.openProjectDetails()
                }
            }
            if options.openThoughts {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    let assistant = model.activeThread?.visibleMessages.last(where: { $0.role == .assistant && !$0.toolCalls.isEmpty })
                        ?? model.activeThread?.visibleMessages.last(where: { $0.role == .assistant })
                    if let assistant {
                        model.openThoughtProcess(messageID: assistant.id)
                    }
                }
            }
            if let autoSend = options.autoSend {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    model.draft = autoSend
                    model.send()
                }
            }
            if options.browserSelfTest {
                Task { await model.runBrowserSelfTest() }
            }
            if !screenshotStarted {
                screenshotStarted = true
                if options.screenshotPath != nil {
                    Task { await captureScreenshotIfNeeded() }
                }
            }
        }
    }

    private func captureScreenshotIfNeeded() async {
        guard let path = LaunchOptions.current.screenshotPath else { return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            fitWindowForScreenshot()
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let saved = await MainActor.run { () -> Bool in
            fitWindowForScreenshot()
            return GlassWindowCapture.capture(to: path)
        }
        print("Melon Harness: снимок \(saved ? "сохранён" : "не сохранён") · \(path)")
        await MainActor.run { model.shutdownForTermination() }
        try? await Task.sleep(nanoseconds: 200_000_000)
        exit(saved ? 0 : 1)
    }

    private func fitWindowForScreenshot() {
        let candidates = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
        guard let window = candidates.first(where: { $0.title == "Melon Harness" })
                ?? candidates.first(where: { $0.styleMask.contains(.titled) && $0.frame.width > 600 })
                ?? candidates.first,
              let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let width = min(1240, max(1080, visible.width - 100))
        let height = min(820, max(720, visible.height - 140))
        let frame = NSRect(
            x: visible.midX - width / 2,
            y: visible.midY - height / 2,
            width: width,
            height: height
        )
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }
}

struct MainGlassPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            switch model.activePane {
            case .chat, .workspace, .browser, .terminal:
                ChatGlassView()
            case .changes:
                ChangesGlassView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassPanel(cornerRadius: GlassLayout.panelRadius, baseColor: GlassTheme.chatSurface, elevated: false)
    }
}

// MARK: - Top bar

struct GlassTopBar: View {
    @EnvironmentObject private var model: AppModel
    let windowControls: CGPoint
    @State private var showProjectPopover = false
    @State private var projectHovering = false

    private var breadcrumbOrigin: CGFloat {
        let chatStart = GlassLayout.railWidth + 3 * GlassLayout.gutter + model.sidebarWidth
        return max(windowControls.x + 21, model.historyVisible ? chatStart : 0)
    }

    var body: some View {
        HStack(spacing: 7) {
            GlassIconButton(
                icon: "sidebar.left", navigation: .circularGlass, size: 26, iconSize: 13,
                help: model.historyVisible ? "Скрыть проекты и чаты (⌘0)" : "Показать проекты и чаты (⌘0)"
            ) { model.toggleHistory() }
            .padding(.leading, windowControls.x - 13)
            .frame(width: breadcrumbOrigin - 7, alignment: .leading)
            .fixedSize()

            Button {
                showProjectPopover.toggle()
            } label: {
                breadcrumb
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .onHover { projectHovering = $0 }
            .popover(isPresented: $showProjectPopover, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                ProjectSwitcherGlassView(isPresented: $showProjectPopover)
                    .environmentObject(model)
                    .preferredColorScheme(.dark)
            }
            .help("Рабочая область, проект и текущий чат · нажмите, чтобы переключить")

            SubagentJobChips()

            RunningAgentChip()

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                GlassIconButton(
                    icon: "rectangle.3.group", navigation: .circularGlass, size: 26, iconSize: 13,
                    active: model.rightBarVisible && model.selectedRightTabKind == .sessionPanel,
                    help: "Панель сессии"
                ) { model.presentRightTab(kind: .sessionPanel, refID: nil, title: nil) }
                GlassIconButton(
                    icon: "info.circle", navigation: .circularGlass, size: 26, iconSize: 13,
                    active: model.rightBarVisible && model.selectedRightTabKind == .project,
                    help: model.selectedProject == nil ? "Рабочая область" : "Настройки проекта"
                ) { model.openProjectDetails() }
                GlassIconButton(
                    icon: "sidebar.right", navigation: .circularGlass, size: 26, iconSize: 13,
                    active: model.rightBarVisible,
                    help: model.rightBarVisible ? "Скрыть правую панель (⌥⌘0)" : "Показать правую панель (⌥⌘0)"
                ) { model.toggleRightBar() }
            }
            .fixedSize()
            .layoutPriority(2)
            .padding(.trailing, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var breadcrumb: some View {
        HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.05))
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5)
                Image(systemName: "folder.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.secondary)
            }
            .frame(width: 24, height: 24)

            Text(model.activeProject?.name ?? AppModel.defaultWorkspaceName)
                .font(.glass(12, .medium))
                .foregroundStyle(GlassTheme.tertiary)
                .lineLimit(1)

            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(GlassTheme.tertiary)

            Text(model.activeThread?.title ?? "Новый чат")
                .font(.glass(12.5, .semibold))
                .foregroundStyle(GlassTheme.text)
                .lineLimit(1)
                .truncationMode(.tail)

            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(GlassTheme.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            if projectHovering {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color.white.opacity(0.055))
                }
            }
        }
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(projectHovering ? GlassTheme.hairlineStrong : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
        .contentShape(Capsule())
    }
}

struct GlassProjectBadge: View {
    let project: Project?
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            if let project {
                RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                    .fill(GlassTheme.accent)
                Text(project.initials)
                    .font(.glass(size * 0.34, .bold))
                    .foregroundStyle(GlassTheme.accentInk)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            } else {
                RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                            .strokeBorder(GlassTheme.border, lineWidth: 0.5)
                    )
                Image(systemName: "tray")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(GlassTheme.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Project popover

private struct ProjectSwitcherGlassView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool
    @State private var hoveredID: UUID?
    @State private var hoveredNone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ПРОЕКТ")
                .font(.glassMono(10, .semibold))
                .tracking(1.3)
                .foregroundStyle(GlassTheme.tertiary)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 3)

            if model.projects.isEmpty {
                Text("Откройте папку проекта, чтобы работать с её файлами и терминалом. Без проекта чаты работают в рабочей области по умолчанию.")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }

            ForEach(model.projects.sorted(by: { $0.lastOpenedAt > $1.lastOpenedAt })) { project in
                projectRow(project)
            }

            noProjectRow

            Rectangle()
                .fill(GlassTheme.border)
                .frame(height: 1)
                .padding(.vertical, 4)

            ProjectGlassActionRow(title: "Открыть папку…", icon: "folder.badge.plus", tint: GlassTheme.text) {
                isPresented = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                    model.openProjectPanel()
                }
            }

            if let active = model.selectedProject {
                ProjectGlassActionRow(
                    title: "Убрать «\(active.name)» из списка",
                    icon: "xmark.circle",
                    tint: GlassTheme.red
                ) {
                    isPresented = false
                    model.removeProject(active.id)
                }
            }
        }
        .padding(9)
        .frame(width: 286)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(GlassTheme.surface.opacity(0.96))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(GlassTheme.hairlineStrong, lineWidth: GlassTheme.hairlineWidth)
        )
    }

    private func projectRow(_ project: Project) -> some View {
        let selected = project.id == model.selectedProjectID
        let hovered = hoveredID == project.id
        return Button {
            isPresented = false
            model.selectProject(project.id)
        } label: {
            HStack(spacing: 8) {
                GlassProjectBadge(project: project, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name)
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text(project.displayPath)
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(GlassTheme.accent)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(selected ? GlassTheme.selectedRow : Color.white.opacity(hovered ? 0.07 : 0.02))
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? GlassTheme.accent.opacity(0.28) : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredID = project.id
            } else if hoveredID == project.id {
                hoveredID = nil
            }
        }
    }

    private var noProjectRow: some View {
        let selected = model.selectedProjectID == nil
        return Button {
            isPresented = false
            model.selectProject(nil)
        } label: {
            HStack(spacing: 8) {
                GlassProjectBadge(project: nil, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Рабочая область")
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                    Text("Без проекта · \(model.defaultWorkspaceDisplayPath)")
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(GlassTheme.accent)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(selected ? GlassTheme.selectedRow : Color.white.opacity(hoveredNone ? 0.07 : 0.02))
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? GlassTheme.accent.opacity(0.28) : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hoveredNone = $0 }
    }
}

private struct ProjectGlassActionRow: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                Text(title)
                    .font(.glass(11.5, .medium))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background {
                if hovering {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Rail

struct GlassRail: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel

    private var railPanes: [MainPane] {
        [.chat, .workspace, .browser, .changes, .terminal].filter { pane in
            guard let plugin = pane.requiredPlugin else { return true }
            return model.isPluginEnabled(plugin)
        }
    }

    /// New answers in chats the user has not opened yet: no badge when every
    /// chat is read, «9+» when there are many.
    private var chatBadge: String? {
        model.unreadChatBadge
    }

    var body: some View {
        VStack(spacing: 6) {
            RailTooltipButton(
                icon: "square.and.pencil",
                size: 35,
                iconSize: 12.5,
                accent: true,
                help: "Новый чат (⌘N)"
            ) {
                model.newChat()
            }
            .padding(.bottom, 2)

            VStack(spacing: 2) {
                ForEach(railPanes) { pane in
                    RailTooltipButton(
                        icon: pane.icon,
                        grouped: true,
                        size: 33,
                        iconSize: 13,
                        active: model.activePane == pane,
                        badge: pane == .chat ? chatBadge : nil,
                        help: shortcutTitle(for: pane)
                    ) {
                        model.openPane(pane)
                    }
                }
            }
            .padding(.vertical, 2)
            .navigationGlass(Capsule())

            Spacer(minLength: 6)

            if model.appUpdates.hasAvailableUpdate {
                RailTooltipButton(
                    icon: "arrow.down.circle.fill",
                    size: 33,
                    iconSize: 12,
                    accent: true,
                    help: model.appUpdates.availableVersion.map { "Обновить Melon Harness до \($0)" } ?? "Обновить Melon Harness"
                ) {
                    model.openSettings(tab: .general)
                    model.installAppUpdate()
                }
                .transition(.scale.combined(with: .opacity))
            }

            RailTooltipButton(
                icon: "gearshape",
                size: 33,
                iconSize: 12,
                help: "Настройки (⌘,)"
            ) {
                model.openSettings()
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.appUpdates.hasAvailableUpdate)
        .padding(.vertical, 4)
        .frame(width: GlassLayout.railWidth)
        .frame(maxHeight: .infinity)
    }

    private func shortcutTitle(for pane: MainPane) -> String {
        switch pane {
        case .chat: return "Чат (⌘1)"
        case .workspace: return "Файлы проекта (⌘2)"
        case .browser: return "Браузер (⌘3)"
        case .changes: return "Изменения (⌘4)"
        case .terminal: return "Терминал (⌘5)"
        }
    }
}

/// Icon button for the left rail with an immediate glass label on hover.
private struct RailTooltipButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    var grouped: Bool = false
    var size: CGFloat = 35
    var iconSize: CGFloat = 12.5
    var active: Bool = false
    var accent: Bool = false
    var badge: String? = nil
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        GlassIconButton(
            icon: icon,
            navigation: grouped ? .grouped : .circularGlass,
            size: size,
            iconSize: iconSize,
            active: active,
            accent: accent,
            badge: badge,
            help: help,
            action: action
        )
        .onHover { hovering = $0 }
        .overlay(alignment: Alignment(horizontal: .leading, vertical: .center)) {
            if hovering {
                HStack(spacing: 0) {
                    Color.clear
                        .frame(width: size + 8, height: 1)
                    Text(help)
                        .font(.glass(10.5, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background {
                            ZStack {
                                Capsule().fill(.ultraThinMaterial)
                                Capsule().fill(GlassTheme.glassTint.opacity(0.80))
                                Capsule().fill(Color.white.opacity(0.045))
                            }
                        }
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(GlassTheme.accent.opacity(0.22), lineWidth: GlassTheme.hairlineWidth))
                        .shadow(color: .black.opacity(0.38), radius: 10, x: 0, y: 5)
                }
                .fixedSize()
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .zIndex(hovering ? 100 : 0)
    }
}

// MARK: - Sidebar (profile, projects, chats)

struct HistoryGlassView: View {
    @EnvironmentObject private var model: AppModel
    @State private var hoveredThreadID: UUID?
    @State private var hoveredProjectID: UUID?
    @State private var collapsedProjects: Set<UUID> = []
    @State private var renameTargetID: UUID?
    @State private var renameText: String = ""
    @State private var deleteTargetID: UUID?
    @State private var deleteTargetTitle: String = ""
    @State private var searchText: String = ""

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Sidebar projections are cached in the model by revisions and query,
    /// so streaming flushes do not re-sort hundreds of chats per body pass.
    private var sidebarSnapshot: AppModel.SidebarSnapshot {
        model.sidebarSnapshot(query: searchText)
    }

    private var sortedProjects: [Project] { sidebarSnapshot.projects }

    /// Active chats of the default workspace only: chats inside a project
    /// live under that project and archived chats live under «АРХИВ».
    private var sortedThreads: [ChatThread] { sidebarSnapshot.threads }

    /// Archived chats of the current scope: default workspace or the open project.
    private var archivedThreads: [ChatThread] { sidebarSnapshot.archived }

    var body: some View {
        VStack(spacing: 0) {
            profileHeader

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    searchField
                    projectsSection
                    chatsSection
                    if !messageResults.isEmpty {
                        messagesSection
                    }
                    if !archivedThreads.isEmpty {
                        archiveSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassPanel(cornerRadius: GlassLayout.panelRadius, elevated: false)
        .alert(
            "Переименовать чат",
            isPresented: Binding(
                get: { renameTargetID != nil },
                set: { if !$0 { renameTargetID = nil } }
            )
        ) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let id = renameTargetID {
                    model.renameThread(id, to: renameText)
                }
                renameTargetID = nil
            }
            Button("Отмена", role: .cancel) { renameTargetID = nil }
        }
        .alert(
            "Удалить чат?",
            isPresented: Binding(
                get: { deleteTargetID != nil },
                set: { if !$0 { deleteTargetID = nil } }
            )
        ) {
            Button("Удалить", role: .destructive) {
                if let id = deleteTargetID {
                    model.deleteThread(id)
                }
                deleteTargetID = nil
            }
            Button("Отмена", role: .cancel) { deleteTargetID = nil }
        } message: {
            Text("Чат «\(deleteTargetTitle)» и все его сообщения будут удалены с этого Mac. Это действие нельзя отменить.")
        }
    }

    // MARK: Profile

    private var profileHeader: some View {
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                MelonSliceView(size: 80, spentPercent: model.headerSpentPercent)
                Text(model.headerRemainingLabel)
                    .font(.glass(11, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(GlassTheme.secondary)
                    .padding(.bottom, 9)
                    .accessibilityLabel("Дневной лимит Free-моделей")
                    .accessibilityValue(model.headerRemainingLabel)
                Spacer(minLength: 0)
            }
            .help(model.headerRemainingHelp)

            VStack(alignment: .leading, spacing: 0) {
                Text(Formatting.greeting())
                    .font(.glass(13))
                    .foregroundStyle(GlassTheme.secondary)
                Text(model.displayName)
                    .font(.glass(25, .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(GlassTheme.heading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var messageResults: [AppModel.MessageSearchResult] {
        sidebarSnapshot.messages
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(GlassTheme.tertiary)
            TextField("Поиск чатов и проектов", text: $searchText)
                .textFieldStyle(.plain)
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.text)
                .tint(GlassTheme.accent)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(GlassTheme.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.white.opacity(0.04))
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
    }

    // MARK: Message search

    private var messagesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(
                title: "СООБЩЕНИЯ",
                count: messageResults.count,
                actionIcon: "magnifyingglass",
                actionHelp: "Поиск по тексту сообщений"
            ) {}

            VStack(spacing: 4) {
                ForEach(messageResults) { result in
                    messageResultRow(result)
                }
            }
        }
    }

    private func messageResultRow(_ result: AppModel.MessageSearchResult) -> some View {
        Button {
            model.openMessage(threadID: result.threadID, messageID: result.messageID)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(GlassTheme.accent)
                    Text(result.threadTitle)
                        .font(.glass(11, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Formatting.shortRelativeDate(result.date))
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.tertiary)
                }
                Text(result.snippet)
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.03)))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(result.snippet)
    }

    // MARK: Projects

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(
                title: "ПРОЕКТЫ",
                count: nil,
                actionIcon: "folder.badge.plus",
                actionHelp: "Открыть папку проекта…"
            ) {
                model.openProjectPanel()
            }

            if sortedProjects.isEmpty {
                Text(searchQuery.isEmpty
                     ? "Откройте папку проекта — агент получит доступ к файлам, терминалу и изменениям."
                     : "Проекты и чаты по запросу «\(searchText)» не найдены.")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 4) {
                    ForEach(sortedProjects) { project in
                        projectBlock(project)
                    }
                }
            }
        }
    }

    private func projectBlock(_ project: Project) -> some View {
        let selected = project.id == model.selectedProjectID
        let hovered = hoveredProjectID == project.id
        let expanded = selected && !collapsedProjects.contains(project.id)
        let query = searchQuery
        let projectMatches = query.isEmpty
            || project.name.lowercased().contains(query)
            || project.path.lowercased().contains(query)
        let projectThreads = model.threads
            .filter { thread in
                guard thread.projectID == project.id && !thread.archived else { return false }
                return projectMatches || thread.title.lowercased().contains(query)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                Button {
                    if selected {
                        if collapsedProjects.contains(project.id) {
                            collapsedProjects.remove(project.id)
                        } else {
                            collapsedProjects.insert(project.id)
                        }
                    } else {
                        collapsedProjects.remove(project.id)
                        model.selectProject(project.id)
                    }
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(GlassTheme.tile)
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(selected ? GlassTheme.hairlineStrong : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(selected ? GlassTheme.text.opacity(0.90) : GlassTheme.secondary)
                        }
                        .frame(width: 28, height: 28)

                        Text(project.name)
                            .font(.glass(12.5, selected ? .semibold : .medium))
                            .foregroundStyle(GlassTheme.text)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(GlassTheme.tertiary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        model.openProjectPanel()
                    } label: {
                        Label("Открыть другую папку…", systemImage: "folder.badge.plus")
                    }
                    Divider()
                    Button(role: .destructive) {
                        model.removeProject(project.id)
                    } label: {
                        Label("Убрать из списка", systemImage: "trash")
                    }
                }
                .help("\(project.name) · \(project.displayPath)")

                if hovered {
                    Button {
                        model.newChat(in: project)
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(GlassTheme.text.opacity(0.9))
                            .frame(width: 26, height: 26)
                            .background {
                                ZStack {
                                    Circle().fill(.ultraThinMaterial)
                                    Circle().fill(Color.white.opacity(0.06))
                                }
                            }
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Новый чат в проекте «\(project.name)»")
                    .padding(.trailing, 5)
                    .transition(.opacity)
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.white.opacity(hovered ? 0.07 : 0))
            }
            .onHover { inside in
                if inside {
                    hoveredProjectID = project.id
                } else if hoveredProjectID == project.id {
                    hoveredProjectID = nil
                }
            }

            if expanded {
                ForEach(projectThreads) { thread in
                    nestedActiveThreadRow(thread)
                }
            }
        }
    }

    private func nestedActiveThreadRow(_ thread: ChatThread) -> some View {
        let selected = model.selectedThreadID == thread.id
        let paused = model.isAgentRunning && model.isAgentPaused && model.runningThreadID == thread.id
        let thinking = model.streamingThreadID == thread.id && !paused
        return Button {
            model.selectThread(thread.id)
            model.openPane(.chat)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(selected ? GlassTheme.text.opacity(0.85) : GlassTheme.secondary)
                Text(thread.title)
                    .font(.glass(11.5, selected ? .semibold : .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if paused {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.accent.opacity(0.9))
                        .help("Чат на паузе")
                } else if model.isAgentRunning && model.runningThreadID == thread.id && !thinking {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.accent.opacity(0.9))
                        .help("Агент работает в этом чате")
                }
                Text(Formatting.shortRelativeDate(thread.updatedAt))
                    .font(.glass(10))
                    .foregroundStyle(selected ? GlassTheme.secondary : GlassTheme.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? GlassTheme.selectedRow : Color.clear)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        selected ? GlassTheme.selectionEdge : GlassTheme.hairline,
                        lineWidth: selected ? 1.25 : GlassTheme.hairlineWidth
                    )
            )
            .overlay {
                if thinking {
                    ThreadThinkingShimmer(cornerRadius: 11)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            threadContextMenu(thread)
        }
        .help("Чат проекта")
    }

    /// Shared chat menu: rename, fork, archive/unarchive and delete with a
    /// confirmation alert.
    @ViewBuilder
    private func threadContextMenu(_ thread: ChatThread) -> some View {
        Button {
            renameText = thread.title
            renameTargetID = thread.id
        } label: {
            Label("Переименовать…", systemImage: "pencil")
        }
        Button {
            model.forkThread(thread.id)
        } label: {
            Label("Создать копию", systemImage: "plus.square.on.square")
        }
        Button {
            model.toggleMuted(thread.id)
        } label: {
            Label(thread.muted == true ? "Включить уведомления" : "Выключить уведомления", systemImage: thread.muted == true ? "bell" : "bell.slash")
        }
        Button {
            model.toggleThreadUnread(thread.id)
        } label: {
            Label(thread.markedUnread == true ? "Отметить прочитанным" : "Отметить непрочитанным", systemImage: thread.markedUnread == true ? "envelope.open" : "envelope.badge")
        }
        Button {
            model.toggleChatMode(threadID: thread.id)
        } label: {
            Label(thread.chatMode == true ? "Обычный режим агента" : "Режим чата", systemImage: "bubble.left.and.bubble.right")
        }
        Button {
            model.selectThread(thread.id)
            model.startSideConversation()
        } label: {
            Label("Боковой чат", systemImage: "rectangle.split.2x1")
        }
        Divider()
        Button {
            model.archiveThread(thread.id, archived: !thread.archived)
        } label: {
            Label(thread.archived ? "Вернуть из архива" : "В архив", systemImage: thread.archived ? "arrow.uturn.backward" : "archivebox")
        }
        Divider()
        Button(role: .destructive) {
            deleteTargetTitle = thread.title
            deleteTargetID = thread.id
        } label: {
            Label("Удалить чат…", systemImage: "trash")
        }
    }

    // MARK: Chats

    private var chatsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(
                title: "ЧАТЫ",
                count: sortedThreads.count,
                actionIcon: "square.and.pencil",
                actionHelp: "Новый чат (⌘N)"
            ) {
                model.newDefaultWorkspaceChat()
            }

            if sortedThreads.isEmpty {
                Text(searchQuery.isEmpty
                     ? "Пока нет чатов. Начните новый — он появится здесь и сохранится на этом Mac."
                     : "Чаты по запросу «\(searchText)» не найдены.")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 4) {
                    ForEach(sortedThreads) { thread in
                        threadRow(thread)
                    }
                }
            }
        }
    }

    private func threadRow(_ thread: ChatThread) -> some View {
        let selected = model.selectedThreadID == thread.id
        let hovered = hoveredThreadID == thread.id
        let paused = model.isAgentRunning && model.isAgentPaused && model.runningThreadID == thread.id
        let thinking = model.streamingThreadID == thread.id && !paused
        let projectName = model.projects.first(where: { $0.id == thread.projectID })?.name
        return Button {
            model.selectThread(thread.id)
            model.openPane(.chat)
        } label: {
            HStack(spacing: 7) {
                Text(thread.title)
                    .font(.glass(12, selected ? .semibold : .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let projectName, thread.projectID != model.selectedProjectID {
                    Text(projectName)
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.faint)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if paused {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.accent.opacity(0.9))
                        .help("Чат на паузе")
                } else if model.isAgentRunning && model.runningThreadID == thread.id && !thinking {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.accent.opacity(0.9))
                        .help("Агент работает в этом чате")
                }
                Text(Formatting.shortRelativeDate(thread.updatedAt))
                    .font(.glass(10))
                    .foregroundStyle(selected ? GlassTheme.secondary : GlassTheme.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? GlassTheme.selectedRow : Color.white.opacity(hovered ? 0.07 : 0.02))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? GlassTheme.selectionEdge : (hovered ? GlassTheme.hairlineStrong : GlassTheme.hairline),
                        lineWidth: selected ? 1.25 : GlassTheme.hairlineWidth
                    )
            )
            .overlay {
                if thinking {
                    ThreadThinkingShimmer(cornerRadius: 12)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredThreadID = thread.id
            } else if hoveredThreadID == thread.id {
                hoveredThreadID = nil
            }
        }
        .contextMenu {
            threadContextMenu(thread)
        }
        .help(projectName.map { "\(thread.title) · \($0)" } ?? thread.title)
    }

    // MARK: Archive

    private var archiveSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("АРХИВ")
                    .font(.glassMono(10, .semibold))
                    .tracking(1.3)
                    .foregroundStyle(GlassTheme.tertiary)
                Text("\(archivedThreads.count)")
                    .font(.glassMono(10, .medium))
                    .foregroundStyle(GlassTheme.faint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.white.opacity(0.05)))
                    .clipShape(Capsule())
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)

            VStack(spacing: 4) {
                ForEach(archivedThreads) { thread in
                    archivedThreadRow(thread)
                }
            }
        }
    }

    private func archivedThreadRow(_ thread: ChatThread) -> some View {
        let selected = model.selectedThreadID == thread.id
        let hovered = hoveredThreadID == thread.id
        let projectName = model.projects.first(where: { $0.id == thread.projectID })?.name
        return Button {
            model.selectThread(thread.id)
            model.openPane(.chat)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(selected ? GlassTheme.secondary : GlassTheme.tertiary)
                Text(thread.title)
                    .font(.glass(11.5, selected ? .semibold : .medium))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let projectName, thread.projectID != model.selectedProjectID {
                    Text(projectName)
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.faint)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if model.isAgentRunning && model.runningThreadID == thread.id {
                    Image(systemName: model.isAgentPaused ? "pause.fill" : "ellipsis.circle")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.accent.opacity(0.9))
                        .help(model.isAgentPaused ? "Чат на паузе" : "Агент работает в архиве")
                }
                Text(Formatting.shortRelativeDate(thread.updatedAt))
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? GlassTheme.selectedRow : Color.white.opacity(hovered ? 0.07 : 0.02))
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        selected ? GlassTheme.selectionEdge : (hovered ? GlassTheme.hairlineStrong : GlassTheme.hairline),
                        lineWidth: selected ? 1.25 : GlassTheme.hairlineWidth
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredThreadID = thread.id
            } else if hoveredThreadID == thread.id {
                hoveredThreadID = nil
            }
        }
        .contextMenu {
            threadContextMenu(thread)
        }
        .help("Архивный чат" + (projectName.map { " · \($0)" } ?? "") + " · правый клик — вернуть или удалить")
    }

    private func sectionHeader(
        title: String,
        count: Int?,
        actionIcon: String,
        actionHelp: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.glassMono(10, .semibold))
                .tracking(1.3)
                .foregroundStyle(GlassTheme.tertiary)
            if let count, count > 0 {
                Text("\(count)")
                    .font(.glassMono(10, .medium))
                    .foregroundStyle(GlassTheme.faint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.white.opacity(0.05)))
                    .clipShape(Capsule())
            }
            Spacer(minLength: 4)
            GlassIconButton(icon: actionIcon, size: 24, iconSize: 9.5, help: actionHelp, action: action)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
    }
}

/// Amber glint sweeping left to right across a chat row while the model is
/// thinking in that chat.
private struct ThreadThinkingShimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var activity = AppActivity.shared
    var cornerRadius: CGFloat = 12

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: reduceMotion || !activity.isActive)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate
            let progress = (phase * 0.55).truncatingRemainder(dividingBy: 1)
            GeometryReader { geo in
                let width = geo.size.width
                let band = max(70, width * 0.38)
                let travel = width + band * 2
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: GlassTheme.accent.opacity(0.26), location: 0.5),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: band, height: geo.size.height)
                .offset(x: -band + travel * CGFloat(progress))
                .blur(radius: 1.5)
            }
            .allowsHitTesting(false)
        }
        .opacity(reduceMotion ? 0 : 1)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
