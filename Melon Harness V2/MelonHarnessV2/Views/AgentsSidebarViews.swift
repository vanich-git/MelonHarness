import SwiftUI
import AppKit

// MARK: - Background agent run chip

/// Chip in the top bar while the main agent is running in another chat (or
/// in an archived chat), so a background run is always visible and reachable.
struct RunningAgentChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    @State private var hovering = false

    var body: some View {
        if model.isAgentRunning, let runID = model.runningThreadID, runID != model.selectedThreadID {
            let thread = model.threads.first(where: { $0.id == runID })
            let title = thread?.title ?? "Агент"
            let paused = model.isAgentPaused
            Button {
                model.selectThread(runID)
                model.openPane(.chat)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: paused ? "pause.fill" : "ellipsis.circle")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(GlassTheme.accent)
                    Text((paused ? "Пауза · " : "Агент · ") + Formatting.truncated(title, limit: 18))
                        .font(.glass(10, .medium))
                        .foregroundStyle(GlassTheme.text.opacity(hovering ? 0.96 : 0.82))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(Color.white.opacity(hovering ? 0.075 : 0.045))
                    }
                }
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(GlassTheme.accent.opacity(hovering ? 0.30 : 0.18), lineWidth: GlassTheme.hairlineWidth))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .help("Агент работает в фоне" + (thread.map { " · «\($0.title)»" } ?? "") + (thread?.archived == true ? " · архив" : "") + " · нажмите, чтобы открыть чат")
            .transition(.opacity)
        }
    }
}

// MARK: - Top bar counters (subagents & background jobs)

/// Two always-visible counters next to the chat breadcrumb, like DeepSeek
/// Harness: "Субагенты N" and "Фоновые задачи: N" (also when both are 0).
/// Clicking one opens a dropdown with the subagents or all background jobs.
struct SubagentJobChips: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    @State private var showSubagents = false
    @State private var showJobs = false
    @State private var subagentsHovering = false
    @State private var jobsHovering = false

    var body: some View {
        let runs = model.subagents(for: model.selectedThreadID)
        let jobs = model.backgroundJobs
        HStack(spacing: 10) {
            Button {
                showSubagents.toggle()
            } label: {
                TopBarCounterLabel(
                    icon: "person.2",
                    title: "Субагенты \(runs.count)",
                    hovering: subagentsHovering,
                    active: showSubagents
                )
            }
            .buttonStyle(.plain)
            .onHover { inside in
                subagentsHovering = inside
                if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: subagentsHovering)
            .popover(isPresented: $showSubagents, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                SubagentsPopoverView(runs: runs, isPresented: $showSubagents)
                    .environmentObject(model)
                    .preferredColorScheme(.dark)
                    .presentationBackground(.clear)
            }
            .help("Субагенты: \(runs.count) · нажмите, чтобы открыть список")

            Button {
                showJobs.toggle()
            } label: {
                TopBarCounterLabel(
                    icon: "square.stack.3d.up",
                    title: "Фоновые задачи: \(jobs.count)",
                    hovering: jobsHovering,
                    active: showJobs
                )
            }
            .buttonStyle(.plain)
            .onHover { inside in
                jobsHovering = inside
                if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: jobsHovering)
            .popover(isPresented: $showJobs, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                JobsPopoverView(isPresented: $showJobs)
                    .environmentObject(model)
                    .preferredColorScheme(.dark)
                    .presentationBackground(.clear)
            }
            .help("Фоновые задачи: \(jobs.count) · нажмите, чтобы открыть список")
        }
    }
}

private struct TopBarCounterLabel: View {
    let icon: String
    let title: String
    let hovering: Bool
    let active: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
            Text(title)
                .font(.glass(12, .medium))
                .lineLimit(1)
        }
        .foregroundStyle(hovering || active ? GlassTheme.text : GlassTheme.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(active ? 0.085 : (hovering ? 0.055 : 0))))
        .glassHairline(
            Capsule(),
            color: active ? GlassTheme.hairlineStrong : GlassTheme.hairline
        )
        .contentShape(Capsule())
    }
}

// MARK: - Subagents dropdown

struct SubagentsPopoverView: View {
    @EnvironmentObject private var model: AppModel
    let runs: [SubagentRun]
    @Binding var isPresented: Bool

    var body: some View {
        Group {
            if runs.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "person.2")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(GlassTheme.tertiary)
                    Text("Субагентов пока нет")
                        .font(.glass(13, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text("Они появятся, когда агент вызовет subagent. Открыть чат субагента можно здесь же.")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 22)
                .frame(width: 340)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(runs) { run in
                            SubagentPopoverRow(run: run) {
                                model.openSubagentChat(run.id)
                                isPresented = false
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(width: 400)
                .frame(maxHeight: 420)
            }
        }
        .popoverPanel()
    }
}

private struct SubagentPopoverRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let run: SubagentRun
    let action: () -> Void
    @State private var hovering = false

    private var dotColor: Color {
        switch run.status {
        case .running: return GlassTheme.accent
        case .failed: return GlassTheme.red
        case .completed, .cancelled: return GlassTheme.secondary.opacity(0.55)
        }
    }

    private var title: String {
        let description = run.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !description.isEmpty { return description }
        return run.title
    }

    private var subtitle: String {
        let name = run.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return run.status == .running ? "выполняется…" : run.status.title
    }

    private var tokensText: String {
        let count = run.usage?.total ?? 0
        return compactCount(count) + " ток"
    }

    private var durationText: String {
        shortDuration((run.finishedAt ?? Date()).timeIntervalSince(run.startedAt))
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.glass(14, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.glass(12.5))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(tokensText)
                        .font(.glass(12))
                        .foregroundStyle(GlassTheme.secondary)
                        .lineLimit(1)
                    Text(durationText)
                        .font(.glass(12))
                        .foregroundStyle(GlassTheme.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(GlassTheme.tertiary)
                    .padding(.top, 5)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(hovering ? 0.06 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovering)
        .help("Открыть чат субагента «\(title)» в правом сайдбаре")
    }
}

// MARK: - Background jobs dropdown

struct JobsPopoverView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool
    @State private var expanded: Set<String> = []

    var body: some View {
        let jobs = model.backgroundJobs.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return (lhs.finishedAt ?? lhs.startedAt) > (rhs.finishedAt ?? rhs.startedAt)
        }
        let running = jobs.filter { $0.isRunning }
        let finished = jobs.filter { !$0.isRunning }
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                if jobs.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(GlassTheme.tertiary)
                        Text("Фоновых задач пока нет")
                            .font(.glass(13, .semibold))
                            .foregroundStyle(GlassTheme.text)
                        Text("Задачи появляются, когда агент запускает bash с run_in_background.")
                            .font(.glass(11))
                            .foregroundStyle(GlassTheme.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                } else {
                    if !running.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GlassTheme.accent)
                            Text("Выполняется \(running.count)")
                                .font(.glass(13, .medium))
                                .foregroundStyle(GlassTheme.text)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 2)
                        ForEach(running) { job in
                            jobRow(job)
                        }
                    }
                    if !finished.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GlassTheme.secondary)
                            Text("Закончено \(finished.count)")
                                .font(.glass(13, .medium))
                                .foregroundStyle(GlassTheme.secondary)
                            Spacer(minLength: 8)
                            Button("Очистить") {
                                model.clearFinishedJobs()
                            }
                            .buttonStyle(.plain)
                            .font(.glass(12.5, .medium))
                            .foregroundStyle(GlassTheme.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .help("Убрать завершённые задачи из списка")
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 2)
                        ForEach(finished) { job in
                            jobRow(job)
                        }
                    }
                }
            }
            .padding(10)
        }
        .frame(width: 580)
        .frame(maxHeight: 470)
        .popoverPanel()
    }

    @ViewBuilder
    private func jobRow(_ job: JobSnapshot) -> some View {
        let isExpanded = expanded.contains(job.id)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Circle()
                    .fill(job.isRunning ? GlassTheme.accent : (job.isFailed ? GlassTheme.red : GlassTheme.green))
                    .frame(width: 7, height: 7)
                Text("bash")
                    .font(.glass(13, .medium))
                    .foregroundStyle(GlassTheme.secondary)
                Text(Formatting.truncated(Formatting.cleanOneLine(job.command), limit: 72))
                    .font(.glassMono(12))
                    .foregroundStyle(GlassTheme.text.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text(jobStateText(job))
                    .font(.glass(12))
                    .foregroundStyle(job.isFailed ? GlassTheme.red : GlassTheme.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Text(shortDuration(job.duration))
                    .font(.glass(12))
                    .foregroundStyle(GlassTheme.secondary)
                    .frame(minWidth: 46, alignment: .trailing)
                    .fixedSize()
                Button {
                    if isExpanded {
                        expanded.remove(job.id)
                    } else {
                        expanded.insert(job.id)
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(GlassTheme.secondary)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(GlassTheme.border.opacity(0.8), lineWidth: 0.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
                }
                .help(isExpanded ? "Свернуть вывод" : "Показать вывод")
            }
            .contentShape(Rectangle())
            .onTapGesture {
                model.openJobOutput(job.id)
                isPresented = false
            }

            if isExpanded {
                let snapshot = model.jobSnapshot(job.id)
                let output = (snapshot?.output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                VStack(alignment: .leading, spacing: 7) {
                    Text(output.isEmpty ? (job.isRunning ? "Задача ещё выполняется — вывод появится позже." : "(нет вывода)") : Formatting.truncated(output, limit: 12_000))
                        .font(.glassMono(11))
                        .foregroundStyle(GlassTheme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.22)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5))
                    HStack(spacing: 10) {
                        Button {
                            model.openJobOutput(job.id)
                            isPresented = false
                        } label: {
                            Label("Открыть в правом сайдбаре", systemImage: "sidebar.right")
                                .font(.glass(11.5, .medium))
                                .foregroundStyle(GlassTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() } }
                        if job.isRunning {
                            Button {
                                model.killBackgroundJob(job.id)
                            } label: {
                                Label("Остановить", systemImage: "stop.fill")
                                    .font(.glass(11.5, .medium))
                                    .foregroundStyle(GlassTheme.red)
                            }
                            .buttonStyle(.plain)
                            .onHover { inside in if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() } }
                        }
                        Spacer()
                    }
                }
                .padding(.leading, 17)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(isExpanded ? 0.035 : 0)))
    }
}

private func jobStateText(_ job: JobSnapshot) -> String {
    if job.isRunning { return "выполняется" }
    if let code = job.exitCode { return "exit code: \(code)" }
    return "остановлена"
}

private func compactCount(_ count: Int) -> String {
    if count >= 1_000_000 {
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(count) / 1_000_000) + "M"
    }
    if count >= 1_000 {
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(count) / 1_000) + "K"
    }
    return "\(count)"
}

private func shortDuration(_ seconds: TimeInterval) -> String {
    let total = Int(max(0, seconds))
    if total < 60 { return "\(total)s" }
    if total < 3600 { return "\(total / 60)m \(total % 60)s" }
    return "\(total / 3600)h \((total % 3600) / 60)m"
}

private extension View {
    func popoverPanel(cornerRadius: CGFloat = 18) -> some View {
        self
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(GlassTheme.surface.opacity(0.97))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 10)
    }
}

// MARK: - Subagent chat (right sidebar)

struct SubagentChatGlassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    let runID: UUID

    private var run: SubagentRun? {
        model.subagentRuns.first(where: { $0.id == runID })
    }

    var body: some View {
        if let run {
            content(run)
        } else {
            missing
        }
    }

    private func content(_ run: SubagentRun) -> some View {
        VStack(spacing: 0) {
            header(run)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            transcript(run)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            SubagentComposerView(run: run)
                .environmentObject(model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func header(_ run: SubagentRun) -> some View {
        let tint = statusTint(run.status)
        let modelTitle = model.modelInfo(providerID: run.modelProviderID, id: run.modelID).title
        return HStack(spacing: 9) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(tint.opacity(0.12))
                Circle().strokeBorder(tint.opacity(0.26), lineWidth: 0.5)
                Image(systemName: run.status.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(run.title)
                    .font(.glass(13, .semibold))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("Субагент · \(modelTitle) · \(run.status.title)")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func transcript(_ run: SubagentRun) -> some View {
        let hasAssistant = run.messages.contains(where: { $0.role == .assistant })
        let signature = runSignature(run)
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if !hasAssistant, run.status == .running {
                        runningPlaceholder
                    }
                    ForEach(run.visibleMessages) { message in
                        GlassMessageRow(
                            message: message,
                            isStreaming: run.status == .running && message.id == run.lastAssistantID,
                            isPaused: false,
                            pausedAt: nil,
                            onRetry: nil,
                            onOpenThoughts: { model.openThoughtProcess(messageID: message.id) },
                            openLink: { model.openDocumentLink($0) },
                            inlineMarkdown: { raw, size in model.markdownInline(raw, size: size) },
                            linkTarget: { model.documentLinkURL($0) },
                            parsedBlocks: { model.markdownBlocks($0) }
                        )
                        .equatable()
                        .id(message.id)
                    }
                    if let notice = run.errorNotice, !notice.isEmpty {
                        noticeCard(run.status, notice)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("subagent-bottom")
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { jumpToBottom(proxy) }
            .onChange(of: signature) { _, _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                    proxy.scrollTo("subagent-bottom", anchor: .bottom)
                }
            }
        }
    }

    /// Changes inside this particular subagent run; other runs updating while
    /// this chat is open no longer scroll it away from the reader.
    private func runSignature(_ run: SubagentRun) -> String {
        let last = run.messages.last
        let tools = (last?.toolCalls ?? []).reduce(0) { partial, call in
            partial + call.name.count + call.arguments.count + (call.result?.count ?? 0)
        }
        let status = run.status.rawValue
        let messageCount = run.messages.count
        let textCount = last?.text.count ?? 0
        let reasoningCount = last?.reasoning?.count ?? 0
        let roundsCount = last?.rounds?.count ?? 0
        let noticeCount = run.errorNotice?.count ?? 0
        return "\(status)|\(messageCount)|\(textCount)|\(reasoningCount)|\(roundsCount)|\(tools)|\(noticeCount)"
    }

    private var runningPlaceholder: some View {
        HStack(spacing: 9) {
            MelonSliceView(size: 26, animated: true)
            Text("Субагент готовит ответ…")
                .font(.glass(12))
                .foregroundStyle(GlassTheme.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.025))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(GlassTheme.border, lineWidth: 0.5)
        )
    }

    private func noticeCard(_ status: SubagentStatus, _ notice: String) -> some View {
        let stopped = status == .cancelled
        return VStack(alignment: .leading, spacing: 6) {
            Text(stopped ? "Субагент остановлен" : "Ошибка субагента")
                .font(.glass(12.5, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text(notice)
                .font(.glass(12))
                .foregroundStyle(GlassTheme.secondary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill((stopped ? GlassTheme.tertiary : GlassTheme.red).opacity(0.10))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder((stopped ? GlassTheme.border : GlassTheme.red.opacity(0.26)), lineWidth: 0.5)
        )
    }

    private var missing: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.2.slash")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(GlassTheme.tertiary)
            Text("Субагент не найден")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text("Чат субагента живёт, пока открыто приложение. Запустите subagent снова, чтобы открыть новый чат.")
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 240)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo("subagent-bottom", anchor: .bottom)
            }
            DispatchQueue.main.async {
                withTransaction(transaction) {
                    proxy.scrollTo("subagent-bottom", anchor: .bottom)
                }
            }
        }
    }

    private func statusTint(_ status: SubagentStatus) -> Color {
        switch status {
        case .running: return GlassTheme.accent
        case .completed: return GlassTheme.green
        case .failed: return GlassTheme.red
        case .cancelled: return GlassTheme.tertiary
        }
    }
}

// MARK: - Subagent chat composer

/// Full composer of a subagent chat: send a follow-up task or question to the
/// same subagent; it continues with its existing conversation context.
private struct SubagentComposerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    let run: SubagentRun
    @State private var text = ""
    @State private var hoveringSend = false
    @FocusState private var focused: Bool

    private var isRunning: Bool { run.status == .running }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !isRunning && !trimmed.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(isRunning ? "Субагент работает… Можно подготовить следующее сообщение" : "Продолжите задачу или задайте вопрос…")
                        .font(.glass(13))
                        .foregroundStyle(GlassTheme.tertiary)
                        .padding(.top, 1)
                        .padding(.leading, 3)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                TextField("", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.glass(13))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1...6)
                    .focused($focused)
                    .tint(GlassTheme.accent)
                    .focusEffectDisabled()
                    .onKeyPress(phases: .down) { press in
                        guard press.key == .return else { return .ignored }
                        if press.modifiers.contains(.shift) { return .ignored }
                        send()
                        return .handled
                    }
            }
            HStack(spacing: 7) {
                Text(isRunning ? "Субагент работает…" : "Задача субагенту")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                Spacer(minLength: 4)
                if isRunning {
                    GlassPillButton(title: "Стоп", icon: "stop.fill", kind: .glass, compact: true) {
                        model.cancelSubagentRun(run.id)
                    }
                    .help("Остановить субагента")
                }
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(canSend ? Color.black : GlassTheme.tertiary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(canSend ? GlassTheme.accent : Color.white.opacity(0.06)))
                        .overlay(Circle().strokeBorder(GlassTheme.border.opacity(canSend ? 0 : 0.7), lineWidth: 0.5))
                        .scaleEffect(hoveringSend && canSend ? 1.06 : 1)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .onHover { inside in
                    hoveringSend = inside
                    if inside && canSend { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveringSend)
                .help(canSend ? "Отправить задачу субагенту" : (isRunning ? "Субагент ещё работает" : "Введите задачу"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassPanel(cornerRadius: 20, tint: 0.3, border: GlassTheme.border)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func send() {
        guard canSend else { return }
        let value = trimmed
        text = ""
        model.sendSubagentMessage(runID: run.id, text: value)
        focused = true
    }
}

// MARK: - Background job output (right sidebar)

struct JobOutputGlassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    let jobID: String

    private var job: JobSnapshot? {
        model.jobSnapshot(jobID)
    }

    var body: some View {
        if let job {
            content(job)
        } else {
            missing
        }
    }

    private func content(_ job: JobSnapshot) -> some View {
        VStack(spacing: 0) {
            header(job)
            commandStrip(job)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            output(job)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func header(_ job: JobSnapshot) -> some View {
        let tint = jobTint(job)
        return HStack(spacing: 9) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(tint.opacity(0.12))
                Circle().strokeBorder(tint.opacity(0.26), lineWidth: 0.5)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(job.title)
                    .font(.glass(12.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(job.id) · \(job.stateTitle) · запущена \(Formatting.shortRelativeDate(job.startedAt))")
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !job.output.isEmpty {
                CopyPill(value: job.output, help: "Копировать вывод задачи")
            }
            if job.isRunning {
                GlassIconButton(icon: "stop.fill", size: 27, iconSize: 9.5, help: "Остановить фоновую задачу") {
                    model.killBackgroundJob(job.id)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 7)
    }

    private func commandStrip(_ job: JobSnapshot) -> some View {
        HStack(spacing: 8) {
            Text(Formatting.truncated(Formatting.cleanOneLine(job.command), limit: 160))
                .font(.glassMono(10))
                .foregroundStyle(GlassTheme.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Text(Formatting.truncated(job.cwd, limit: 36))
                .font(.glassMono(10))
                .foregroundStyle(GlassTheme.faint)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(job.cwd)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 9)
    }

    private func output(_ job: JobSnapshot) -> some View {
        ScrollViewReader { proxy in
            Group {
                if job.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: job.isRunning ? "hourglass" : "text.alignleft")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(GlassTheme.tertiary)
                        Text(job.isRunning ? "Задача ещё ничего не вывела" : "У задачи нет вывода")
                            .font(.glass(12.5, .medium))
                            .foregroundStyle(GlassTheme.secondary)
                        Text(job.isRunning ? "Вывод появится здесь по мере выполнения." : "Команда завершилась без вывода.")
                            .font(.glass(11))
                            .foregroundStyle(GlassTheme.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(20)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(job.output)
                                .font(.glassMono(10.5))
                                .foregroundStyle(GlassTheme.secondary)
                                .lineSpacing(2.5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                            Color.clear
                                .frame(height: 1)
                                .id("job-bottom")
                        }
                    }
                    .onAppear { jumpToBottom(proxy) }
                    .onChange(of: model.jobsRevision) { _, _ in
                        if job.isRunning {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                proxy.scrollTo("job-bottom", anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
    }

    private var missing: some View {
        VStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(GlassTheme.tertiary)
            Text("Задача не найдена")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text("Фоновые задачи живут, пока открыто приложение. Запустите команду через bash с run_in_background.")
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 240)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo("job-bottom", anchor: .bottom)
            }
        }
    }

    private func jobTint(_ job: JobSnapshot) -> Color {
        if job.isRunning { return GlassTheme.accent }
        return job.isFailed ? GlassTheme.red : GlassTheme.green
    }
}
