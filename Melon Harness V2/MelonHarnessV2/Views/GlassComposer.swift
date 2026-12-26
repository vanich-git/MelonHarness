import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

struct ComposerGlassView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var modelHovering = false
    @State private var accessHovering = false
    @State private var sendHovering = false
    @State private var limitsHovering = false
    @State private var pauseHovering = false
    @State private var plusHovering = false
    @State private var connectHovering = false
    @State private var textAreaWidth: CGFloat = 320
    @State private var composerFocused = false
    @State private var pasteMonitor: Any?
    @State private var dropTargeted = false
    /// Composer text kept locally while typing: the shared model draft is
    /// synced after a short pause, so a keystroke does not re-render the app.
    @State private var localDraft: String = ""
    @State private var draftSyncTask: Task<Void, Never>?
    /// Only one composer popover is open at a time.
    @State private var activePopover: ComposerPopover?

    private enum ComposerPopover: Equatable {
        case plus, access, model, limits
    }

    private static let maxTextHeight: CGFloat = 160

    private var isActiveThreadRunning: Bool {
        model.isAgentRunning && model.runningThreadID == model.selectedThreadID
    }

    private var showPlusMenu: Bool { activePopover == .plus }
    private var showAccessMenu: Bool { activePopover == .access }
    private var showModelMenu: Bool { activePopover == .model }
    private var showLimits: Bool { activePopover == .limits }

    private func popoverBinding(_ target: ComposerPopover) -> Binding<Bool> {
        Binding(
            get: { activePopover == target },
            set: { presented in
                if presented {
                    activePopover = target
                } else if activePopover == target {
                    activePopover = nil
                }
            }
        )
    }

    private func togglePopover(_ target: ComposerPopover) {
        activePopover = activePopover == target ? nil : target
    }

    private var placeholder: String {
        if isActiveThreadRunning {
            return model.isAgentPaused
                ? "Пауза — можно подготовить следующее сообщение"
                : "Агент работает… Можно подготовить следующее сообщение"
        }
        if model.isAgentRunning {
            return "Другой чат работает в фоне — сообщение встанет в очередь"
        }
        if model.activeThread?.hasMessages == true {
            return "Продолжите задачу или задайте вопрос…"
        }
        if let project = model.activeProject {
            if model.isDefaultWorkspace(project) {
                return "Что сделать в рабочей области?"
            }
            return "Что сделать в проекте «\(project.name)»?"
        }
        return "Спросите Melon или опишите задачу…"
    }

    /// Height the draft needs at the current width, so the text field grows
    /// up to the limit and then scrolls inside the composer.
    private var draftHeight: CGFloat {
        let text = localDraft.isEmpty ? " " : localDraft
        let font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraph]
        )
        let rect = attributed.boundingRect(
            with: CGSize(width: max(40, textAreaWidth), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(rect.height) + 6
    }

    var body: some View {
        VStack(spacing: 8) {
            if model.config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               model.activeThread?.hasMessages == true {
                connectBanner
            }
            composer
        }
        .onChange(of: model.composerFocusTick) { _, _ in
            DispatchQueue.main.async {
                focused = true
            }
        }
        .onChange(of: focused) { _, value in
            composerFocused = value
            if !value { syncDraftNow() }
        }
        .onChange(of: model.draft) { _, value in
            // Cleared by send, loaded for another chat or filled by a command.
            if value != localDraft { localDraft = value }
        }
        .onChange(of: localDraft) { _, value in
            // Sync the shared draft after a short pause in typing, so a
            // keystroke does not re-render the whole window.
            draftSyncTask?.cancel()
            draftSyncTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                if model.draft != value { model.draft = value }
            }
        }
        .onChange(of: isActiveThreadRunning) { _, running in
            if !running { pauseHovering = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            syncDraftNow()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            syncDraftNow()
        }
        .onAppear {
            localDraft = model.draft
            installPasteMonitor()
            // Test hook: open the composer model popover for screenshots.
            if LaunchOptions.current.openModelPickerPage != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    activePopover = .model
                }
            }
        }
        .onDisappear {
            syncDraftNow()
            removePasteMonitor()
            NSCursor.arrow.set()
        }
    }

    // MARK: - Clipboard images

    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handlePasteKey(event)
        }
    }

    private func removePasteMonitor() {
        if let pasteMonitor {
            NSEvent.removeMonitor(pasteMonitor)
            self.pasteMonitor = nil
        }
    }

    /// Hands the typed text to the shared model right away (send or leaving).
    private func syncDraftNow() {
        draftSyncTask?.cancel()
        draftSyncTask = nil
        if model.draft != localDraft { model.draft = localDraft }
    }

    /// Sends the composer text. Send leaves the shared draft empty only when
    /// the message went out, so the field is cleared right here: relying on
    /// the draft change alone can miss it when both writes land together.
    private func submitDraft() {
        let hasText = !localDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAttachments = !model.composerAttachments.isEmpty
        guard hasText || hasAttachments else { return }
        syncDraftNow()
        model.send()
        if model.draft.isEmpty && model.composerAttachments.isEmpty {
            localDraft = ""
            DispatchQueue.main.async { focused = true }
        }
    }

    /// Handles ⌘V while the composer is focused: a picture on the clipboard
    /// becomes an attachment instead of being ignored by the text field.
    private func handlePasteKey(_ event: NSEvent) -> NSEvent? {
        guard composerFocused, activePopover == nil else { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, event.keyCode == 9 else { return event }
        let handled = MainActor.assumeIsolated {
            model.pasteComposerAttachments(from: .general)
        }
        return handled ? nil : event
    }

    private var connectBanner: some View {
        Button {
            model.openAPISettings()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "key.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.accent)
                Text("Melon API не подключён — новые сообщения не отправятся")
                    .font(.glass(11.5, .medium))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("Настроить")
                    .font(.glass(11.5, .medium))
                    .foregroundStyle(GlassTheme.accent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(GlassTheme.accent.opacity(connectHovering ? 0.16 : 0.08))
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    GlassTheme.accent.opacity(connectHovering ? 0.28 : 0.18),
                    lineWidth: GlassTheme.hairlineWidth
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            connectHovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: connectHovering)
        .accessibilityLabel("Настроить подключение Melon API")
    }

    private var composer: some View {
        let contentHeight = draftHeight
        return VStack(alignment: .leading, spacing: 8) {
            if isActiveThreadRunning && !model.isAgentPaused && !model.agentStatusText.isEmpty {
                HStack(spacing: 7) {
                    PulsingDots(width: 22)
                    Text(model.agentStatusText)
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Агент: \(model.agentStatusText)")
            }
            if model.contextUsagePercent >= 80, model.activeThread?.hasMessages == true {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(GlassTheme.accent)
                    Text("Контекст заполнен на \(model.contextUsagePercent)%")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.accent)
                    Spacer(minLength: 4)
                    GlassPillButton(title: "Сжать", icon: "arrow.down.right.and.arrow.up.left", kind: .glass, compact: true) {
                        model.compactActiveThread()
                    }
                    GlassPillButton(title: "Подробнее", icon: "info.circle", kind: .glass, compact: true) {
                        activePopover = .limits
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(GlassTheme.accent.opacity(0.07))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(GlassTheme.accent.opacity(0.22), lineWidth: GlassTheme.hairlineWidth)
                )
            }
            if !model.composerAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.composerAttachments) { attachment in
                            ComposerAttachmentChip(attachment: attachment) {
                                model.removeComposerAttachment(attachment.id)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ZStack(alignment: .topLeading) {
                if localDraft.isEmpty {
                    Text(placeholder)
                        .font(.glass(13.5))
                        .foregroundStyle(GlassTheme.tertiary)
                        .padding(.top, 1)
                        .padding(.leading, 3)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                ScrollView(.vertical, showsIndicators: false) {
                    TextField("", text: $localDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.glass(13.5))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1...200)
                        .focused($focused)
                        .tint(GlassTheme.accent)
                        .focusEffectDisabled()
                        .accessibilityLabel("Сообщение")
                        .onKeyPress(phases: .down) { press in
                            guard press.key == .return else { return .ignored }
                            if press.modifiers.contains(.shift) {
                                return .ignored
                            }
                            submitDraft()
                            return .handled
                        }
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(
                    height: min(max(24, contentHeight), Self.maxTextHeight),
                    alignment: .topLeading
                )
                .scrollDisabled(contentHeight <= Self.maxTextHeight)
            }
            .frame(minHeight: 24, alignment: .topLeading)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: DraftWidthPreferenceKey.self, value: proxy.size.width)
                }
            }
            .onPreferenceChange(DraftWidthPreferenceKey.self) { width in
                if width > 1 { textAreaWidth = width }
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }

            HStack(spacing: 7) {
                plusMenu
                accessMenu
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    modelButton
                    limitsButton
                }
                if isActiveThreadRunning {
                    // Shown only while this chat's agent is working; during a
                    // run it stays put between tool rounds, so controls do not
                    // jump around.
                    pauseButton
                        .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
                sendButton
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isActiveThreadRunning)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.isAgentPaused)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .glassPanel(
            cornerRadius: GlassLayout.composerRadius,
            tint: 0.31,
            border: GlassTheme.hairline,
            baseColor: GlassTheme.composerSurface
        )
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: GlassLayout.composerRadius, style: .continuous)
                    .fill(GlassTheme.accent.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: GlassLayout.composerRadius, style: .continuous)
                            .strokeBorder(GlassTheme.accent.opacity(0.65), lineWidth: 1.5)
                    )
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            AppModel.collectDroppedURLs(providers) { urls in
                guard !urls.isEmpty else { return }
                let added = model.addDroppedComposerFiles(urls)
                if added > 0 {
                    model.showToast("Вложений добавлено: \(added)", kind: .success)
                }
            }
            return true
        }
    }

    private var plusMenu: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                togglePopover(.plus)
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(plusIconColor)
                .frame(width: 22, height: 24)
                .scaleEffect(showPlusMenu ? 1.08 : (plusHovering ? 1.06 : 1))
                .contentShape(Rectangle())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: plusHovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showPlusMenu)
        }
        .buttonStyle(ComposerPlusButtonStyle())
        .onHover { inside in
            plusHovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .popover(isPresented: popoverBinding(.plus), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            ComposerPlusMenuView(isPresented: popoverBinding(.plus))
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .help(showPlusMenu ? "Закрыть меню действий" : "Вложения и действия")
        .accessibilityLabel("Вложения и действия")
        .accessibilityHint("Фото, файл, голосовой ввод, режим чата, боковой чат, импорт DeepSeek, проект, Melon API и очистка диалога")
        .accessibilityAddTraits(showPlusMenu ? [.isButton, .isSelected] : .isButton)
    }

    /// Idle — secondary, hover — text with pointing hand, open — accent,
    /// pressed — scaled down in `ComposerPlusButtonStyle`.
    private var plusIconColor: Color {
        if showPlusMenu { return GlassTheme.accent }
        if plusHovering { return GlassTheme.text }
        return GlassTheme.secondary.opacity(0.85)
    }

    private var accessMenu: some View {
        Button {
            togglePopover(.access)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.config.accessMode.icon)
                    .font(.system(size: 9.5, weight: .medium))
                Text(model.config.accessMode.title)
                    .font(.glass(10.5, .regular))
                    .lineLimit(1)
                Image(systemName: showAccessMenu ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(accessHovering ? GlassTheme.secondary : GlassTheme.tertiary)
            }
            .foregroundStyle(
                accessHovering
                    ? GlassTheme.text.opacity(0.96)
                    : GlassTheme.secondary.opacity(0.85)
            )
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: accessHovering)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            accessHovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .popover(isPresented: popoverBinding(.access), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            AccessModePopover(isPresented: popoverBinding(.access))
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .help("Доступ агента: \(model.config.accessMode.title) — \(model.config.accessMode.detail)")
    }

    private var modelButton: some View {
        Button {
            togglePopover(.model)
        } label: {
            HStack(spacing: 5) {
                ModelBrandIcon(model: model.currentModel, size: 13.5)
                Text(model.currentModel.title)
                    .font(.glass(10.5, .regular))
                    .foregroundStyle(
                        modelHovering
                            ? GlassTheme.text.opacity(0.96)
                            : GlassTheme.secondary.opacity(0.85)
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: showModelMenu ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(modelHovering ? GlassTheme.secondary : GlassTheme.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: modelHovering)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            modelHovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .popover(isPresented: popoverBinding(.model), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            ModelPickerPopover(setsDefault: false)
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .help("Выбрать модель и reasoning effort")
    }

    private var limitsButton: some View {
        Button {
            togglePopover(.limits)
        } label: {
            Image(systemName: "cylinder.split.1x2")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(limitsHovering ? GlassTheme.text : GlassTheme.secondary)
                .frame(width: 30, height: 30)
                .background {
                    if limitsHovering {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(Color.white.opacity(0.06))
                    }
                }
                .clipShape(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            limitsHovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .popover(isPresented: popoverBinding(.limits), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            LimitsPopoverView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
        .help("Лимиты, Чек Ин и контекст")
        .accessibilityLabel("Лимиты и контекст")
    }

    private var pauseButton: some View {
        let paused = model.isAgentPaused
        return Button {
            model.toggleAgentPause()
        } label: {
            Image(systemName: paused ? "play.fill" : "pause.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(paused ? GlassTheme.accent : GlassTheme.text)
                .frame(width: 40, height: 30)
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(Color.white.opacity(pauseHovering ? 0.10 : 0.055))
                    }
                }
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        paused ? GlassTheme.accent.opacity(0.35) : GlassTheme.hairline,
                        lineWidth: GlassTheme.hairlineWidth
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            pauseHovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .help(paused ? "Продолжить" : "Пауза")
        .accessibilityLabel(paused ? "Продолжить работу агента" : "Поставить агента на паузу")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: paused)
    }

    private var sendButton: some View {
        let runningThisChat = isActiveThreadRunning
        let hasText = !localDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAttachments = !model.composerAttachments.isEmpty
        let hasContent = hasText || hasAttachments
        let showsStop = runningThisChat && !hasContent
        let enabled = hasContent || showsStop
        let helpText: String = {
            if hasContent {
                return model.isAgentRunning ? "Поставить в очередь (↩)" : "Отправить (↩)"
            }
            if showsStop { return "Остановить агента (⌘.)" }
            return "Отправить (↩)"
        }()
        return Button {
            if hasContent {
                submitDraft()
            } else if showsStop {
                model.stopAgent()
            }
        } label: {
            Image(systemName: showsStop ? "stop.fill" : "arrow.up")
                .font(.system(size: showsStop ? 10.5 : 12.5, weight: .bold))
                .foregroundStyle(enabled ? GlassTheme.accentInk : GlassTheme.tertiary.opacity(0.75))
                .frame(width: 46, height: 30)
                .background {
                    ZStack {
                        if enabled {
                            Capsule().fill(sendHovering ? GlassTheme.accentHover : GlassTheme.accent)
                        } else {
                            Capsule().fill(Color.white.opacity(0.028))
                            Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
                        }
                    }
                }
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(enabled ? Color.white.opacity(0.14) : Color.clear, lineWidth: GlassTheme.hairlineWidth)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.6)
        .onHover { inside in
            sendHovering = inside && enabled
            if inside && enabled { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .help(helpText)
        .accessibilityLabel(
            showsStop
                ? "Остановить агента"
                : (hasContent ? (model.isAgentRunning ? "Поставить сообщение в очередь" : "Отправить сообщение") : "Отправить сообщение")
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: enabled)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showsStop)
    }
}

private struct ComposerAttachmentChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let attachment: ChatAttachment
    let onRemove: () -> Void
    @State private var hovering = false

    private var icon: String {
        switch attachment.kind {
        case "image": return "photo"
        case "text": return "doc.text"
        default: return "paperclip"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
            Text(attachment.name)
                .font(.glass(10.5))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160, alignment: .leading)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? GlassTheme.text : GlassTheme.tertiary)
            .help("Убрать вложение")
            .accessibilityLabel("Убрать вложение \(attachment.name)")
        }
        .foregroundStyle(hovering ? GlassTheme.text.opacity(0.95) : GlassTheme.secondary)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(hovering ? 0.08 : 0.055)))
        .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
        .help(attachment.name)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}

private struct DraftWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 320
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Composer plus menu

private struct ComposerPlusButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct ComposerPlusMenuView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool

    var body: some View {
        VStack(spacing: 2) {
            ComposerPlusMenuRow(icon: "photo.on.rectangle", title: "Фото", subtitle: "Изображения из файлов") {
                isPresented = false
                model.pickComposerPhotos()
            }
            ComposerPlusMenuRow(icon: "doc", title: "Файл", subtitle: "Текст файла попадёт в сообщение") {
                isPresented = false
                model.pickComposerAttachments()
            }
            ComposerPlusMenuRow(icon: "mic.fill", title: "Голосовой ввод", subtitle: "Речь в черновик (ru-RU)") {
                isPresented = false
                model.toggleVoiceInput()
            }
            ComposerPlusMenuRow(
                icon: "bubble.left.and.bubble.right",
                title: model.activeThread?.chatMode == true ? "Режим агента" : "Режим чата",
                subtitle: "Без вызова инструментов"
            ) {
                isPresented = false
                model.toggleChatMode()
            }
            ComposerPlusMenuRow(icon: "rectangle.split.2x1", title: "Боковой чат", subtitle: "Ответвление в правой панели") {
                isPresented = false
                model.startSideConversation()
            }
            ComposerPlusMenuRow(icon: "square.and.arrow.down", title: "Импорт DeepSeek…", subtitle: "Диалоги из JSON-экспорта") {
                isPresented = false
                model.importDeepSeekChatsFromPanel()
            }
            divider
            ComposerPlusMenuRow(icon: "folder", title: "Открыть проект…", subtitle: nil) {
                isPresented = false
                model.openProjectPanel()
            }
            ComposerPlusMenuRow(icon: "square.and.pencil", title: "Новый чат", subtitle: nil) {
                isPresented = false
                model.newChat()
            }
            divider
            ComposerPlusMenuRow(icon: "bolt.horizontal.circle", title: "Проверить Melon API", subtitle: nil) {
                isPresented = false
                model.testConnectionFromMenu()
            }
            ComposerPlusMenuRow(icon: "key", title: "Настройки Melon API…", subtitle: nil) {
                isPresented = false
                model.openAPISettings()
            }
            if model.activeThread?.hasMessages == true {
                divider
                ComposerPlusMenuRow(icon: "trash", title: "Очистить диалог", subtitle: nil, destructive: true) {
                    isPresented = false
                    model.clearActiveThread()
                }
            }
        }
        .padding(8)
        .frame(width: 300)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(GlassTheme.surface.opacity(0.97))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 10)
    }

    private var divider: some View {
        Rectangle()
            .fill(GlassTheme.border.opacity(0.8))
            .frame(height: 1)
            .padding(.vertical, 3)
    }
}

private struct ComposerPlusMenuRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let title: String
    let subtitle: String?
    var destructive: Bool = false
    let action: () -> Void
    @State private var hovering = false

    private var tint: Color {
        if destructive { return GlassTheme.red }
        return hovering ? GlassTheme.text : GlassTheme.secondary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(hovering ? 0.075 : 0.045))
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(destructive ? GlassTheme.red : (hovering ? GlassTheme.accent : GlassTheme.secondary))
                }
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.glass(12.5, .medium))
                        .foregroundStyle(destructive ? GlassTheme.red : (hovering ? GlassTheme.text : GlassTheme.text.opacity(0.88)))
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.glass(10.5))
                            .foregroundStyle(GlassTheme.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(hovering ? 0.06 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovering)
    }
}
