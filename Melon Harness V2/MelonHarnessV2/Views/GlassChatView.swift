import SwiftUI
import AppKit

struct ChatGlassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var streamHub: StreamingHub
    /// Distance from the current scroll position to the bottom of the chat.
    @State private var distanceFromBottom: CGFloat = 0
    /// Latest messages rendered at once; older blocks load when scrolling up.
    @State private var visibleCount: Int = AppModel.chatPageSize
    /// Request the reader is looking at (right-side request navigator).
    @State private var activeRequestID: UUID?
    /// User requests currently on screen; the first of them is the active tick.
    @State private var visibleRequestIDs: Set<UUID> = []
    /// The chat was opened at its bottom, so older blocks may load on scroll.
    @State private var readyForOlderLoads = false
    /// Last automatic scroll while streaming, to skip extra scroll passes.
    @State private var lastAutoScroll: Date = .distantPast
    /// Last loaded older block, so one scroll does not load several at once.
    @State private var lastOlderLoad: Date = .distantPast

    var body: some View {
        VStack(spacing: 0) {
            if let thread = model.activeThread, thread.hasMessages {
                transcript(thread)
            } else {
                ChatGlassHero()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack(spacing: 8) {
                if !model.isAgentRunning,
                   let thread = model.activeThread,
                   model.isPluginEnabled(.changes),
                   let added = thread.diffAdded,
                   let removed = thread.diffRemoved,
                   added + removed > 0 {
                    ChangesGlassPill(added: added, removed: removed) {
                        model.openChanges()
                    }
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }

                if let thread = model.activeThread,
                   model.isPluginEnabled(.todo),
                   let todos = thread.todos,
                   !todos.isEmpty {
                    TodoGlassBar(
                        todos: todos,
                        isActive: model.isAgentRunning && model.runningThreadID == thread.id,
                        isPaused: model.isAgentPaused
                    )
                    .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let thread = model.activeThread,
                   model.isPluginEnabled(.deliverables),
                   let files = thread.presentedFiles,
                   !files.isEmpty {
                    PresentedFilesGlassBar(files: files)
                        .environmentObject(model)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if !model.queuedPromptsForSelected.isEmpty {
                    QueuedPromptBar(items: model.queuedPromptsForSelected)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if model.isPlanApprovalPending, model.activeThread?.hasMessages == true {
                    PlanApprovalBar()
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let goal = model.activeThread?.goal, !goal.isEmpty {
                    GoalBar(goal: goal, done: model.activeThread?.goalDone == true)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let prompt = model.pendingQuestion,
                   model.pendingQuestionThreadID == nil || model.pendingQuestionThreadID == model.selectedThreadID {
                    UserQuestionGlassView(prompt: prompt)
                        .id(prompt.id)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if model.isAgentRunning, model.isAgentPaused,
                   model.runningThreadID == model.selectedThreadID {
                    PausedAgentBar()
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                ComposerGlassView()
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.isAgentRunning)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.isAgentPaused)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.pendingQuestion?.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.queuedPrompts.count)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.isPlanApprovalPending)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.activeThread?.goal)
    }

    /// Overlays the live stream buffer on the active assistant message so
    /// tokens render immediately without publishing the whole model state.
    private func liveMessage(_ message: ChatMessage) -> ChatMessage {
        guard let live = streamHub.snapshot(for: message.id) else { return message }
        return message.applyingLiveStream(live)
    }

    private func transcript(_ thread: ChatThread) -> some View {
        let allMessages = thread.visibleMessages
        let shownMessages = AppModel.chatWindow(allMessages, visibleCount: visibleCount)
        let requests = model.chatRequests(for: thread)
        return GeometryReader { outer in
            ScrollViewReader { proxy in
                ZStack(alignment: .trailing) {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            if AppModel.chatHasOlder(allMessages, visibleCount: visibleCount) {
                                olderMessagesRow(thread: thread, allMessages: allMessages, proxy: proxy)
                            }
                            ForEach(shownMessages) { message in
                                GlassMessageRow(
                                    message: liveMessage(message),
                                    isStreaming: isStreaming(message: message, thread: thread),
                                    isPaused: model.isAgentRunning && model.isAgentPaused && model.runningThreadID == thread.id,
                                    pausedAt: model.agentPausedAt,
                                    onRetry: message.isError ? { model.retryLastTurn() } : nil,
                                    onContinue: message.isError && !(message.text.isEmpty && (message.reasoning ?? "").isEmpty) ? { model.continueLastTurn() } : nil,
                                    onCopyDiagnostics: message.isError ? { model.copyDiagnosticsToPasteboard() } : nil,
                                    onOpenLog: message.isError ? { model.openLogFile() } : nil,
                                    allowsCheckIn: message.isError && model.isQuotaError(message.errorNotice ?? message.text),
                                    onCheckIn: message.isError ? { Task { await model.checkInAccount() } } : nil,
                                    onOpenThoughts: { model.openThoughtProcess(messageID: message.id) },
                                    openLink: { model.openDocumentLink($0) },
                                    inlineMarkdown: { raw, size in model.markdownInline(raw, size: size) },
                                    linkTarget: { model.documentLinkURL($0) },
                                    parsedBlocks: { model.markdownBlocks($0) },
                                    onSpeak: { model.speakMessage(id: message.id, text: message.answerPresentation.final ?? message.text) }
                                )
                                .equatable()
                                .id(message.id)
                                .onAppear {
                                    if message.role == .user { visibleRequestIDs.insert(message.id) }
                                }
                                .onDisappear {
                                    if message.role == .user { visibleRequestIDs.remove(message.id) }
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("chat-bottom")
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                        .frame(maxWidth: 800)
                        .frame(maxWidth: .infinity)
                        .background {
                            GeometryReader { inner in
                                Color.clear.preference(
                                    key: ChatScrollMetricsKey.self,
                                    value: ChatScrollMetrics(
                                        offset: inner.frame(in: .named("chatScroll")).minY,
                                        contentHeight: inner.size.height,
                                        viewportHeight: outer.size.height
                                    )
                                )
                            }
                        }
                    }
                    .coordinateSpace(name: "chatScroll")
                    .onPreferenceChange(ChatScrollMetricsKey.self) { metrics in
                        // Round to 8 pt: tiny layout jiggles do not re-render
                        // the chat on every scroll frame.
                        let roundedBottom = (metrics.distanceFromBottom / 8).rounded() * 8
                        if roundedBottom != distanceFromBottom {
                            distanceFromBottom = roundedBottom
                        }
                        // Near the top of the loaded block: load the previous one.
                        if metrics.distanceFromTop < 140 {
                            loadOlderMessages(thread: thread, allMessages: allMessages, proxy: proxy)
                        }
                    }
                    // Open the chat directly at its newest message instead of
                    // scrolling through the whole history.
                    .onAppear {
                        jumpToBottom(proxy)
                    }
                    // Follow only this chat's changes, and only while the reader
                    // is at the bottom; scrolling up to read is never interrupted
                    // by a background chat or by incoming tokens.
                    .onChange(of: model.scrollTick) { _, _ in
                        if model.scrollThreadID == thread.id, let messageID = model.scrollMessageID {
                            model.scrollMessageID = nil
                            scrollToMessage(messageID, thread: thread, proxy: proxy)
                            return
                        }
                        guard model.scrollThreadID == thread.id, distanceFromBottom <= 120 else { return }
                        let now = Date()
                        guard now.timeIntervalSince(lastAutoScroll) >= 0.03 else { return }
                        lastAutoScroll = now
                        // Pinned to the bottom: jump without an animation; a
                        // visible gap closes smoothly instead of restarting the
                        // animation on every streamed token.
                        scrollToBottom(proxy, animated: distanceFromBottom > 48)
                    }
                    // A new message (user send or the assistant starting) always
                    // brings the reader back to the bottom.
                    .onChange(of: thread.messages.last?.id) { _, _ in
                        scrollToBottom(proxy, animated: true)
                    }
                    .onChange(of: model.selectedThreadID) { _, _ in
                        visibleCount = AppModel.chatPageSize
                        activeRequestID = nil
                        visibleRequestIDs = []
                        readyForOlderLoads = false
                        jumpToBottom(proxy)
                    }

                    if !requests.isEmpty {
                        requestRail(requests, thread: thread, proxy: proxy)
                    }
                }
            }
        }
    }

    /// Row above the rendered block: loads the previous messages when it
    /// scrolls into view, keeping the reader on the message they were at.
    private func olderMessagesRow(
        thread: ChatThread,
        allMessages: [ChatMessage],
        proxy: ScrollViewProxy
    ) -> some View {
        let hidden = max(0, allMessages.count - visibleCount)
        return HStack(spacing: 8) {
            PulsingDots(width: 24)
            Text("Загружаю предыдущие… ещё \(hidden)")
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 6)
        .onAppear {
            loadOlderMessages(thread: thread, allMessages: allMessages, proxy: proxy)
        }
    }

    /// Adds the next older block to the transcript and keeps the old first
    /// message under the reader's eyes instead of jumping to the top.
    private func loadOlderMessages(
        thread: ChatThread,
        allMessages: [ChatMessage],
        proxy: ScrollViewProxy
    ) {
        guard readyForOlderLoads, thread.id == model.selectedThreadID else { return }
        let now = Date()
        guard now.timeIntervalSince(lastOlderLoad) >= 0.2 else { return }
        guard let next = AppModel.expandedChatWindow(allMessages, visibleCount: visibleCount) else { return }
        lastOlderLoad = now
        let anchorID = AppModel.chatWindow(allMessages, visibleCount: visibleCount).first?.id
        visibleCount = next
        guard let anchorID else { return }
        // Two layout passes: the older block is in the hierarchy by the time
        // the scroll runs, so the reader stays on the old first message.
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    proxy.scrollTo(anchorID, anchor: .top)
                }
            }
        }
    }

    /// Scrolls to a message: expands the rendered block when the message is
    /// older than what is loaded, then jumps to it after the layout pass.
    private func scrollToMessage(_ messageID: UUID, thread: ChatThread, proxy: ScrollViewProxy) {
        let allMessages = thread.visibleMessages
        let needed = AppModel.chatWindow(revealing: messageID, in: allMessages, visibleCount: visibleCount)
        if needed != visibleCount {
            visibleCount = needed
        }
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    proxy.scrollTo(messageID, anchor: .top)
                }
            }
        }
    }

    /// Right-side request navigator, like DeepSeek Harness: a mark for every
    /// request, a preview on hover and a jump to the request on click.
    private func requestRail(
        _ requests: [ChatRequestMark],
        thread: ChatThread,
        proxy: ScrollViewProxy
    ) -> some View {
        ChatRequestRail(
            requests: requests,
            activeID: requests.first(where: { visibleRequestIDs.contains($0.id) })?.id
                ?? activeRequestID
                ?? requests.last?.id,
            onSelect: { id in
                activeRequestID = id
                scrollToMessage(id, thread: thread, proxy: proxy)
            }
        )
        .padding(.trailing, 6)
        .padding(.vertical, 12)
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func isStreaming(message: ChatMessage, thread: ChatThread) -> Bool {
        guard model.isAgentRunning, model.runningThreadID == thread.id,
              let last = thread.visibleMessages.last else { return false }
        return last.id == message.id && message.role == .assistant && !message.isError
    }

    /// Jumps to the newest message without animation, twice across layout
    /// passes so LazyVStack has the last message ready when a chat opens.
    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
            DispatchQueue.main.async {
                withTransaction(transaction) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
                readyForOlderLoads = true
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
        }
    }
}

// MARK: - Empty state

private struct ChatGlassHero: View {
    @EnvironmentObject private var model: AppModel

    private struct Prompt {
        let icon: String
        let title: String
        let prompt: String
    }

    private let prompts: [Prompt] = [
        Prompt(
            icon: "square.grid.2x2",
            title: "Изучи проект",
            prompt: "Изучи структуру проекта и коротко опиши, как он устроен. Предложи следующий шаг."
        ),
        Prompt(
            icon: "ladybug",
            title: "Найди баг",
            prompt: "Проверь проект на явные баги и проблемы. Найди самую важную и исправь её, затем проверь изменение."
        ),
        Prompt(
            icon: "checkmark.shield",
            title: "Напиши тесты",
            prompt: "Добавь тесты для ключевой логики проекта и запусти их. Если тесты уже есть — проверь, чего не хватает."
        ),
        Prompt(
            icon: "hammer",
            title: "Собери проект",
            prompt: "Собери проект, исправь ошибки сборки и покажи результат."
        )
    ]

    private var hasKey: Bool {
        !model.config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            MelonSliceView(size: 64, animated: true)

            Text("Melon Harness")
                .font(.glass(13, .medium))
                .tracking(0.6)
                .foregroundStyle(GlassTheme.text)
                .padding(.top, 14)

            Text("Что будем делать?")
                .font(.glass(29, .semibold))
                .tracking(-0.6)
                .foregroundStyle(GlassTheme.text)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.78)
                .lineLimit(1)
                .padding(.top, 14)

            Text("Опишите задачу — агент изучит проект, внесёт правки и проверит результат.")
                .font(.glass(13))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3.2)
                .frame(maxWidth: 390)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            if !hasKey || model.selectedProject == nil {
                PillFlowLayout(spacing: 8) {
                    if !hasKey {
                        GlassPillButton(
                            title: "Подключить Melon API",
                            icon: "key.fill",
                            kind: .accent
                        ) {
                            model.openAPISettings()
                        }
                    }
                    if model.selectedProject == nil, model.projects.isEmpty {
                        GlassPillButton(
                            title: "Открыть папку проекта",
                            icon: "folder",
                            kind: .glass
                        ) {
                            model.openProjectPanel()
                        }
                    }
                }
                .padding(.top, 18)
            }

            PillFlowLayout(spacing: 8) {
                ForEach(prompts, id: \.title) { prompt in
                    PromptGlassPill(icon: prompt.icon, title: prompt.title) {
                        model.fillDraft(prompt.prompt)
                    }
                    .help(prompt.prompt)
                }
            }
            .padding(.top, 20)
            .frame(maxWidth: 560)

            if let workspaceError = model.defaultWorkspaceError {
                Text(workspaceError)
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                    .frame(maxWidth: 480)
            }

            Spacer(minLength: 12)
        }
        .padding(.horizontal, 26)
    }
}

private struct PromptGlassPill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(GlassTheme.accent)
                Text(title)
                    .font(.glass(12.5, .medium))
                    .foregroundStyle(GlassTheme.text.opacity(0.94))
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(GlassTheme.glassTint.opacity(hovering ? 0.08 : 0.22))
                    Capsule().fill(Color.white.opacity(hovering ? 0.11 : 0.035))
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
    }
}

// MARK: - Messages

struct GlassMessageRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let message: ChatMessage
    let isStreaming: Bool
    var isPaused: Bool = false
    var pausedAt: Date? = nil
    var onRetry: (() -> Void)? = nil
    var onContinue: (() -> Void)? = nil
    var onCopyDiagnostics: (() -> Void)? = nil
    var onOpenLog: (() -> Void)? = nil
    var allowsCheckIn: Bool = false
    var onCheckIn: (() -> Void)? = nil
    /// Opens the message's thought process in the right sidebar.
    var onOpenThoughts: (() -> Void)? = nil
    /// Handles clicks on links inside the message.
    var openLink: ((URL) -> OpenURLAction.Result)? = nil
    /// Cached inline markdown builder of the model.
    var inlineMarkdown: ((String, CGFloat) -> AttributedString)? = nil
    /// Resolves path references inside bullets (document links).
    var linkTarget: ((String) -> URL?)? = nil
    /// Cached markdown blocks parser of the model.
    var parsedBlocks: ((String) -> [GlassMarkdownBlock])? = nil
    /// Reads the assistant reply aloud with system speech synthesis.
    var onSpeak: (() -> Void)? = nil

    /// Footer metadata (copy, time, tokens) stays hidden until the message
    /// is hovered, like DeepSeek Harness.
    @State private var hoveringUser = false
    @State private var hoveringAssistant = false

    var body: some View {
        if message.role == .user {
            userMessage
        } else if message.role == .assistant {
            assistantMessage
        }
    }

    private var userMessage: some View {
        let attachments = message.attachments ?? []
        let bubbleShape = UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: 18,
            bottomTrailingRadius: 6,
            topTrailingRadius: 18,
            style: .continuous
        )
        let copyValue = message.text.isEmpty
            ? attachments.map(\.path).joined(separator: "\n")
            : message.text
        return VStack(alignment: .trailing, spacing: 5) {
            VStack(alignment: .leading, spacing: 7) {
                if !attachments.isEmpty {
                    PillFlowLayout(spacing: 5) {
                        ForEach(attachments) { attachment in
                            UserMessageAttachmentChip(attachment: attachment)
                        }
                    }
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.glass(13.5))
                        .foregroundStyle(GlassTheme.text.opacity(0.96))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background { bubbleShape.fill(GlassTheme.userBubble) }
            .overlay(bubbleShape.strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
            .contextMenu {
                Button("Копировать сообщение") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyValue, forType: .string)
                }
            }
            // The whole strip under the bubble reveals time and copy button
            // on hover, like the full-width footer under assistant messages.
            HStack(spacing: 4) {
                Text(Formatting.time(message.createdAt))
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .help("Время сообщения (местное)")
                CopyPill(value: copyValue)
            }
            .padding(.trailing, 2)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(hoveringUser ? 1 : 0)
            .contentShape(Rectangle())
            .onHover { inside in
                hoveringUser = inside
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveringUser)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 64)
    }

    private var assistantMessage: some View {
        let hasReasoning = !(message.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTools = !message.toolCalls.isEmpty
        let showsReasoning = hasReasoning || hasTools
            || (isStreaming && message.text.isEmpty)
        let pureError = message.isError && !showsReasoning && message.text.isEmpty == false && message.errorNotice == nil
        let presentation = message.answerPresentation
        return VStack(alignment: .leading, spacing: 12) {
            if showsReasoning {
                GlassReasoningView(
                    text: message.reasoning ?? "",
                    toolCalls: message.toolCalls,
                    isStreaming: isStreaming,
                    startedAt: message.createdAt,
                    finishedAt: message.finishedAt,
                    isPaused: isPaused,
                    pausedAt: pausedAt,
                    onOpen: onOpenThoughts
                )
            }

            // Text written before a tool round is an ordinary message, like in
            // DeepSeek Harness: same style as the final answer, no extra card.
            ForEach(presentation.intermediate) { block in
                GlassMarkdownView(
                    text: block.text,
                    parsedBlocks: parsedBlocks?(block.text),
                    inlineMarkdown: inlineMarkdown,
                    linkTarget: linkTarget,
                    openLink: openLink
                )
            }

            if let final = presentation.final, !final.isEmpty, !pureError {
                GlassMarkdownView(
                    text: final,
                    parsedBlocks: parsedBlocks?(final),
                    inlineMarkdown: inlineMarkdown,
                    linkTarget: linkTarget,
                    openLink: openLink
                )
            }

            if message.isError {
                errorCard
            }

            if !isStreaming && !message.isError, let final = presentation.final, !final.isEmpty {
                messageFooter(copyValue: final)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var errorCard: some View {
        let notice = message.errorNotice ?? message.text
        let heading: String
        if notice.hasPrefix("Приложение было закрыто") {
            heading = "Запрос прерван"
        } else if notice.lowercased().contains("остановлен") || notice.lowercased().contains("остановлено") || notice == "Пауза" {
            heading = "Остановлено"
        } else if notice.contains("таймаут") || notice.contains("перестал присылать") || notice.contains("Соединение") || notice.contains("обрыв") {
            heading = "Соединение прервано"
        } else {
            heading = "Ошибка запроса"
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(heading)
                .font(.glass(13, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text(notice)
                .font(.glass(12.5))
                .foregroundStyle(GlassTheme.secondary)
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if let onContinue {
                    GlassPillButton(title: "Продолжить", icon: "play.fill", kind: .accent, compact: true) {
                        onContinue()
                    }
                }
                GlassPillButton(title: "Повторить", icon: "arrow.clockwise", kind: .glass, compact: true) {
                    onRetry?()
                }
                if allowsCheckIn {
                    GlassPillButton(title: "Чек Ин", icon: "checkmark.circle", kind: .accent, compact: true) {
                        onCheckIn?()
                    }
                }
                if let onCopyDiagnostics {
                    GlassPillButton(title: "Диагностика", icon: "doc.on.doc", kind: .glass, compact: true) {
                        onCopyDiagnostics()
                    }
                }
                if let onOpenLog {
                    GlassPillButton(title: "Журнал", icon: "doc.text", kind: .glass, compact: true) {
                        onOpenLog()
                    }
                }
                if !notice.isEmpty {
                    CopyPill(value: notice)
                }
            }
            .accessibilityElement(children: .contain)
            .padding(.top, 2)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(GlassTheme.red.opacity(0.10))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(GlassTheme.red.opacity(0.18), lineWidth: GlassTheme.hairlineWidth)
        )
    }

    private func messageFooter(copyValue: String) -> some View {
        HStack(spacing: 8) {
            CopyPill(value: copyValue)
            if let onSpeak {
                Button(action: onSpeak) {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(GlassTheme.secondary)
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Озвучить ответ")
                .accessibilityLabel("Озвучить ответ")
            }
            if let usage = message.usage, usage.total > 0 {
                Text("\(Formatting.tokens(usage.total)) токенов")
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            Text(Formatting.time(message.createdAt))
                .font(.glass(10))
                .foregroundStyle(GlassTheme.tertiary)
                .help("Время сообщения (местное)")
            Spacer(minLength: 0)
        }
        .padding(.top, -2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(hoveringAssistant ? 1 : 0)
        .contentShape(Rectangle())
        .onHover { inside in
            hoveringAssistant = inside
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveringAssistant)
    }
}

/// Attachment pill inside a sent user message bubble.
private struct UserMessageAttachmentChip: View {
    @EnvironmentObject private var model: AppModel
    let attachment: ChatAttachment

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
                .foregroundStyle(GlassTheme.secondary)
            Text(attachment.name)
                .font(.glass(10.5))
                .foregroundStyle(GlassTheme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 170, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
        .contextMenu {
            Button("Открыть в редакторе") {
                if !model.openInFilesEditor(path: attachment.path) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: attachment.path))
                }
            }
            Button("Показать в Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: attachment.path)])
            }
        }
        .help(attachment.path)
    }
}

extension GlassMessageRow: Equatable {
    static func == (lhs: GlassMessageRow, rhs: GlassMessageRow) -> Bool {
        lhs.message == rhs.message
            && lhs.isStreaming == rhs.isStreaming
            && lhs.isPaused == rhs.isPaused
            && lhs.pausedAt == rhs.pausedAt
            && lhs.allowsCheckIn == rhs.allowsCheckIn
            && (lhs.onRetry == nil) == (rhs.onRetry == nil)
            && (lhs.onCheckIn == nil) == (rhs.onCheckIn == nil)
            && (lhs.onOpenLog == nil) == (rhs.onOpenLog == nil)
            && (lhs.onOpenThoughts == nil) == (rhs.onOpenThoughts == nil)
            && (lhs.openLink == nil) == (rhs.openLink == nil)
            && (lhs.inlineMarkdown == nil) == (rhs.inlineMarkdown == nil)
            && (lhs.linkTarget == nil) == (rhs.linkTarget == nil)
            && (lhs.parsedBlocks == nil) == (rhs.parsedBlocks == nil)
            && (lhs.onSpeak == nil) == (rhs.onSpeak == nil)
    }
}

/// Compact reasoning header like the reference: a small glass glyph, an italic
/// status line with elapsed time and a chevron. Tapping opens the full thought
/// process in the right sidebar instead of expanding the chat inline.
struct GlassReasoningView: View {
    let text: String
    let toolCalls: [ToolCallRecord]
    let isStreaming: Bool
    let startedAt: Date
    let finishedAt: Date?
    let isPaused: Bool
    let pausedAt: Date?
    var onOpen: (() -> Void)? = nil

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var activity = AppActivity.shared

    private static let phrases = [
        "Размышляет",
        "Нарезает мысли",
        "Слайсит размышления",
        "Выбирает спелый ответ",
        "Считает сахар в идеях",
        "Режет логику на дольки",
        "Охлаждает догадки",
        "Поливает семечки",
        "Солит гипотезы",
        "Дозревает до ответа",
        "Перебирает корки мысли"
    ]

    private func timeString(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        Button {
            onOpen?()
        } label: {
            Group {
                if isStreaming && !isPaused && !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: !activity.isActive)) { timeline in
                        header(now: timeline.date, phase: timeline.date.timeIntervalSinceReferenceDate, active: true, paused: false)
                    }
                } else if isStreaming {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let now = isPaused ? (pausedAt ?? timeline.date) : timeline.date
                        header(now: now, phase: 0, active: isStreaming && !isPaused, paused: isPaused)
                    }
                } else {
                    header(now: finishedAt ?? startedAt, phase: 0, active: false, paused: false)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(onOpen == nil)
        .onHover { inside in hovering = inside }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .help("Открыть размышления в правой панели")
        .accessibilityLabel(isStreaming ? "Размышления, идёт" : "Размышления")
        .accessibilityHint("Открыть ход мыслей в правой панели")
    }

    private func header(now: Date, phase: TimeInterval, active: Bool, paused: Bool) -> some View {
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        let phrase: String = {
            if paused { return "Пауза" }
            guard active else { return "Размышления" }
            return Self.phrases[(seconds / 4) % Self.phrases.count]
        }()
        let showTime = active || paused || finishedAt != nil
        return HStack(spacing: 8) {
            ThinkingSliceGlyph(size: 21, active: active && !paused, phase: phase)
            Text(phrase)
                .font(.glass(13, .regular))
                .italic()
                .foregroundStyle(GlassTheme.text.opacity(paused ? 0.74 : (active ? 0.84 : (hovering ? 0.86 : 0.62))))
                .lineLimit(1)
            if showTime {
                Text("· \(timeString(seconds))")
                    .font(.glass(13, .regular))
                    .italic()
                    .monospacedDigit()
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(hovering ? GlassTheme.secondary : GlassTheme.tertiary)
                .offset(x: 1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// Monochrome slice with a travelling glint across the seeds.
struct ThinkingSliceGlyph: View {
    let size: CGFloat
    let active: Bool
    let phase: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moving = active && !reduceMotion
        Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 24, y: bounds.height / 24)
            context.translateBy(x: 12, y: 12)
            context.rotate(by: .degrees(-18 + (moving ? 8 * sin(phase * 3) : 0)))
            let center = CGPoint(x: 0, y: -5)
            func arc(_ radius: CGFloat) -> Path {
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
                return path
            }
            let ink = GlassTheme.text
            context.stroke(arc(10.6), with: .color(ink.opacity(active ? 0.95 : 0.68)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            context.fill(arc(8.3), with: .color(ink.opacity(active ? 0.36 : 0.27)))
            for i in -1...1 {
                var seed = context
                seed.translateBy(x: 0, y: -5)
                seed.rotate(by: .degrees(Double(i) * -49))
                let pulse = moving ? (1 + cos(phase * 4 - Double(i) * 1.65)) / 2 : 0.5
                let oval = CGRect(x: -0.9, y: 3.2, width: 1.8, height: 3)
                seed.fill(Path(ellipseIn: oval), with: .color(ink.opacity(0.32 + pulse * 0.68)))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct GlassToolCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let record: ToolCallRecord
    var onOpenOutput: ((String) -> Void)? = nil
    @State private var expandedOverride: Bool?

    private var isRunning: Bool { record.result == nil }
    private var expanded: Bool { expandedOverride ?? (record.isError || isRunning) }

    private var statusColor: Color {
        if record.isError { return GlassTheme.red }
        if isRunning { return GlassTheme.accent }
        return GlassTheme.green
    }

    private var statusText: String {
        if isRunning { return "Выполняется…" }
        let base = record.isError ? "Ошибка" : "Готово"
        if let duration = record.durationMs {
            return "\(base) · \(Formatting.duration(duration))"
        }
        return base
    }

    private var isRiskyCommand: Bool {
        guard record.name == "bash" || record.name == "pwsh" else { return false }
        guard let data = record.arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = object["command"] as? String else { return false }
        let pattern = "(?:^|[;&|\\s])(rm|mv|dd|truncate|chmod|chown|kill|pkill|git\\s+(?:reset|clean|checkout|rebase))(?=[\\s;&|]|$)"
        return command.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    expandedOverride = !expanded
                }
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(statusColor.opacity(0.13))
                        Circle().strokeBorder(statusColor.opacity(0.16), lineWidth: GlassTheme.hairlineWidth)
                        Image(systemName: HarnessTools.icon(for: record.name))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(statusColor)
                    }
                    .frame(width: 29, height: 29)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(HarnessTools.describe(name: record.name, argumentsJSON: record.arguments))
                            .font(.glass(12, .medium))
                            .foregroundStyle(GlassTheme.text)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(statusText)
                                .font(.glass(10.5))
                                .foregroundStyle(statusColor)
                                .lineLimit(1)
                            if isRiskyCommand {
                                Label("риск", systemImage: "exclamationmark.triangle.fill")
                                    .font(.glass(10, .semibold))
                                    .foregroundStyle(GlassTheme.accent)
                                    .help("Разрушительная команда — проверьте результат")
                            }
                        }
                    }
                    Spacer(minLength: 6)
                    if isRunning {
                        PulsingDots(width: 26)
                    } else {
                        Image(systemName: record.isError ? "exclamationmark" : "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(statusColor)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(GlassTheme.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Инструмент \(record.name), \(statusText)")

            if expanded {
                Rectangle()
                    .fill(GlassTheme.border.opacity(0.8))
                    .frame(height: 1)
                VStack(alignment: .leading, spacing: 7) {
                    if let result = record.result {
                        HStack(spacing: 8) {
                            Text("Результат")
                                .font(.glassMono(10, .semibold))
                                .tracking(0.9)
                                .foregroundStyle(GlassTheme.tertiary)
                            Spacer(minLength: 0)
                            if let outputPath = record.outputPath, !outputPath.isEmpty, let onOpenOutput {
                                GlassPillButton(title: "Открыть полный вывод", icon: "doc.text", kind: .glass, compact: true) {
                                    onOpenOutput(outputPath)
                                }
                            }
                            CopyPill(value: result)
                        }
                        ScrollView(.vertical, showsIndicators: true) {
                            Text(ShellRunner.truncateOutput(result, limit: 14_000))
                                .font(.glassMono(11.2))
                                .foregroundStyle(record.isError ? GlassTheme.red.opacity(0.92) : GlassTheme.secondary)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 190)
                        .padding(10)
                        .background {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(GlassTheme.codeTint.opacity(0.55))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(GlassTheme.border.opacity(0.75), lineWidth: 0.5)
                        )
                    } else {
                        HStack(spacing: 8) {
                            PulsingDots(width: 28)
                            Text("Выполняется…")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(10)
            }
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 17, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 17, style: .continuous).fill(GlassTheme.glassTint.opacity(0.32))
                RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.022))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(record.isError ? GlassTheme.red.opacity(0.18) : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
    }
}

// MARK: - Queued prompt bar

/// Queue of follow-up messages waiting for the current answer to finish,
/// shown above the composer like DeepSeek Harness. The card shows the next
/// message; clicking it expands a scrollable list of the whole queue with
/// edit and remove buttons for every message.
struct QueuedPromptBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    let items: [QueuedPrompt]
    @State private var expanded = false
    @State private var hoveringHeader = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                Rectangle()
                    .fill(GlassTheme.border.opacity(0.7))
                    .frame(height: 1)
                    .padding(.vertical, 6)
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 3) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            QueuedPromptRow(item: item, index: index + 1)
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(maxHeight: min(CGFloat(items.count) * 58 + 8, 190))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassPanel(cornerRadius: 20, tint: 0.30, border: GlassTheme.hairline)
        .onChange(of: items.count) { _, count in
            if count == 0 { expanded = false }
        }
    }

    private func queueCountTitle(_ count: Int) -> String {
        let mod10 = count % 10
        let mod100 = count % 100
        if mod10 == 1 && mod100 != 11 { return "\(count) сообщение" }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "\(count) сообщения" }
        return "\(count) сообщений"
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(GlassTheme.accent)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("В ОЧЕРЕДИ")
                        .font(.glassMono(10, .semibold))
                        .tracking(0.9)
                        .foregroundStyle(GlassTheme.tertiary)
                    if items.count > 1 {
                        Text(queueCountTitle(items.count))
                            .font(.glassMono(10, .semibold))
                            .tracking(0.5)
                            .foregroundStyle(GlassTheme.accent.opacity(0.9))
                    }
                }
                Text(items.first?.text ?? "")
                    .font(.glass(12))
                    .foregroundStyle(GlassTheme.text.opacity(0.92))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 6)

            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(GlassTheme.tertiary)
                .frame(width: 18, height: 18)

            GlassIconButton(
                icon: "pencil",
                size: 27,
                iconSize: 10,
                help: "Вернуть в поле ввода"
            ) {
                if let first = items.first { model.editQueuedPrompt(first.id) }
            }

            GlassIconButton(
                icon: "xmark",
                size: 27,
                iconSize: 9.5,
                help: "Убрать из очереди"
            ) {
                if let first = items.first { model.removeQueuedPrompt(first.id) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                expanded.toggle()
            }
        }
        .onHover { inside in
            hoveringHeader = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .help(items.count > 1 ? "Нажмите, чтобы показать всю очередь (\(items.count))" : "Нажмите, чтобы раскрыть очередь")
    }
}

private struct QueuedPromptRow: View {
    @EnvironmentObject private var model: AppModel
    let item: QueuedPrompt
    let index: Int
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(index)")
                .font(.glassMono(10, .semibold))
                .foregroundStyle(GlassTheme.tertiary)
                .frame(width: 16, alignment: .leading)
                .padding(.top, 2)
            Text(item.text)
                .font(.glass(12))
                .foregroundStyle(GlassTheme.text.opacity(0.94))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            GlassIconButton(
                icon: "pencil",
                size: 25,
                iconSize: 9.5,
                help: "Вернуть в поле ввода"
            ) {
                model.editQueuedPrompt(item.id)
            }
            GlassIconButton(
                icon: "xmark",
                size: 25,
                iconSize: 8.8,
                help: "Убрать из очереди"
            ) {
                model.removeQueuedPrompt(item.id)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.055 : 0.025))
        )
        .glassHairline(
            RoundedRectangle(cornerRadius: 11, style: .continuous),
            color: hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline
        )
        .onHover { inside in hovering = inside }
    }
}

// MARK: - Paused bar

/// Shown above the composer while the agent is paused: resume or stop it.
struct PausedAgentBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(GlassTheme.accent)
            Text("Агент на паузе")
                .font(.glass(11.5, .medium))
                .foregroundStyle(GlassTheme.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            GlassPillButton(title: "Продолжить", icon: "play.fill", kind: .accent, compact: true) {
                model.toggleAgentPause()
            }
            GlassPillButton(title: "Остановить", icon: "stop.fill", kind: .glass, compact: true) {
                model.stopAgent()
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .glassPanel(cornerRadius: 22, tint: 0.28, border: GlassTheme.hairlineStrong)
    }
}

// MARK: - Changes pill

struct ChangesGlassPill: View {
    let added: Int
    let removed: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text("+\(added)")
                    .font(.glassMono(11.5, .medium))
                    .foregroundStyle(GlassTheme.green)
                Text("−\(removed)")
                    .font(.glassMono(11.5, .medium))
                    .foregroundStyle(GlassTheme.red)
                Text("строк изменено")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(GlassTheme.glassTint.opacity(hovering ? 0.10 : 0.24))
                    Capsule().fill(Color.white.opacity(hovering ? 0.08 : 0))
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Открыть изменения")
    }
}

/// Right-side navigator of the user's requests, like DeepSeek Harness: every
/// request is a tick on a vertical rail, hovering shows a preview card, and
/// clicking scrolls the chat to that request.
private struct ChatRequestRail: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let requests: [ChatRequestMark]
    let activeID: UUID?
    let onSelect: (UUID) -> Void
    @State private var hoveredID: UUID?

    private var spacing: CGFloat {
        requests.count > 60 ? 1 : (requests.count > 36 ? 2 : 3)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: spacing) {
            ForEach(requests) { request in
                let active = request.id == activeID
                let hovered = request.id == hoveredID
                Button {
                    onSelect(request.id)
                } label: {
                    Capsule()
                        .fill(
                            active
                                ? Color.white.opacity(0.95)
                                : Color.white.opacity(hovered ? 0.75 : 0.38)
                        )
                        .frame(width: tickWidth(request, active: active), height: active ? 2.8 : 2)
                        .frame(width: 26, height: 8, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside {
                        hoveredID = request.id
                    } else if hoveredID == request.id {
                        hoveredID = nil
                    }
                }
                .overlay(alignment: .trailing) {
                    if hovered {
                        requestPreview(request)
                            .offset(x: -30)
                            .transition(.opacity)
                    }
                }
                .zIndex(hovered ? 3 : (active ? 1 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovered)
                .accessibilityLabel("Запрос \(request.number) из \(requests.count): \(request.preview)")
            }
        }
        .padding(.vertical, 8)
        .onHover { inside in
            if !inside { hoveredID = nil }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: activeID)
    }

    /// Longer requests get longer ticks, like the lines of a text minimap.
    private func tickWidth(_ request: ChatRequestMark, active: Bool) -> CGFloat {
        if active { return 18 }
        let length = request.preview.count
        return CGFloat(8 + min(8, max(0, length / 18)))
    }

    private func requestPreview(_ request: ChatRequestMark) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Запрос \(request.number) из \(requests.count)")
                    .font(.glass(10.5, .semibold))
                    .foregroundStyle(GlassTheme.accent)
                Spacer(minLength: 4)
                Text(Formatting.time(request.createdAt))
                    .font(.glassMono(10))
                    .foregroundStyle(GlassTheme.tertiary)
            }
            Text(request.preview)
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
                .lineSpacing(2.5)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(width: 250, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(GlassTheme.surface.opacity(0.94))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
        .allowsHitTesting(false)
    }
}

private struct ChatScrollMetrics: Equatable {
    var offset: CGFloat = 0
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0

    var distanceFromBottom: CGFloat { contentHeight + offset - viewportHeight }
    /// How far the top of the rendered block is above the viewport top.
    var distanceFromTop: CGFloat { max(0, -offset) }
}

private struct ChatScrollMetricsKey: PreferenceKey {
    static let defaultValue = ChatScrollMetrics()
    static func reduce(value: inout ChatScrollMetrics, nextValue: () -> ChatScrollMetrics) {
        value = nextValue()
    }
}


// MARK: - Plan approval and goal bars

/// Shows that Plan Mode waits for approval: write tools stay hidden until
/// the user presses «Утвердить план».
private struct PlanApprovalBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.clipboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(GlassTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Режим плана")
                    .font(.glass(12, .medium))
                    .foregroundStyle(GlassTheme.text)
                Text("Пока план не утверждён, инструменты записи скрыты")
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            GlassPillButton(title: "Утвердить план", icon: "checkmark", kind: .accent, compact: true) {
                model.approveActivePlan()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassPanel(cornerRadius: 20, tint: 0.30, border: GlassTheme.hairline)
    }
}

/// Goal of the chat («/goal …»): the agent keeps it in the system prompt
/// until the user marks it done or removes it.
private struct GoalBar: View {
    @EnvironmentObject private var model: AppModel
    let goal: String
    let done: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "flag.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(done ? GlassTheme.green : GlassTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(done ? "ЦЕЛЬ ВЫПОЛНЕНА" : "ЦЕЛЬ")
                    .font(.glassMono(10, .semibold))
                    .tracking(0.8)
                    .foregroundStyle(GlassTheme.tertiary)
                Text(goal)
                    .font(.glass(12))
                    .foregroundStyle(GlassTheme.text.opacity(0.92))
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            if !done {
                GlassPillButton(title: "Готово", icon: "checkmark", kind: .glass, compact: true) {
                    model.completeGoal()
                }
            }
            GlassIconButton(icon: "xmark", size: 24, iconSize: 8.5, help: "Убрать цель") {
                model.clearGoal()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassPanel(cornerRadius: 20, tint: 0.30, border: GlassTheme.hairline)
    }
}
