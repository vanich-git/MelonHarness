import SwiftUI
import AppKit

/// Full thought process of an assistant message in the right sidebar:
/// chronological reasoning paragraphs, intermediate answers and tool calls
/// with expandable details and inline previews of images produced by tools.
struct ThoughtProcessGlassView: View {
    @EnvironmentObject private var model: AppModel
    let messageID: UUID?
    @State private var expanded: Set<String> = []
    @State private var lastAutoScroll: Date = .distantPast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var context: (message: ChatMessage, project: Project, isStreaming: Bool)? {
        guard let messageID else { return nil }
        return model.thoughtProcessContext(messageID: messageID)
    }

    var body: some View {
        if let context {
            content(message: context.message, project: context.project, isStreaming: context.isStreaming)
        } else {
            missing
        }
    }

    private func content(message: ChatMessage, project: Project, isStreaming: Bool) -> some View {
        let items = ThoughtProcessBuilder.items(for: message)
        let activeID = activeItemID(items: items, isStreaming: isStreaming, message: message)
        let signature = activitySignature(message)
        return VStack(spacing: 0) {
            header
            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if items.isEmpty {
                emptyProgress
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 1).id("thought-top")
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                ThoughtActivityRow(
                                    item: item,
                                    projectRoot: project.url,
                                    isActive: item.id == activeID,
                                    isExpanded: expanded.contains(item.id),
                                    onToggle: { toggle(item.id) }
                                )
                                if index < items.count - 1 {
                                    Rectangle()
                                        .fill(GlassTheme.border.opacity(0.55))
                                        .frame(height: 1)
                                        .padding(.leading, 26)
                                }
                            }
                            if isStreaming {
                                ThoughtLiveFooter(startedAt: message.createdAt)
                            }
                            Color.clear.frame(height: 1).id("thought-bottom")
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                    }
                    .onAppear {
                        if isStreaming { jumpToBottom(proxy) }
                    }
                    .onChange(of: signature) { _, _ in
                        if isStreaming { followLive(proxy) }
                    }
                    .onChange(of: isStreaming) { _, active in
                        if active { jumpToBottom(proxy) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack {
            GlassIconButton(icon: "xmark", size: 30, iconSize: 10.5, help: "Закрыть размышления") {
                if let id = model.selectedRightTabID {
                    model.closeRightTab(id)
                } else {
                    model.closeRightBar()
                }
            }
            Spacer()
            Text("Размышления")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Spacer()
            Color.clear.frame(width: 30, height: 30)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    private var emptyProgress: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                PulsingDots(width: 24)
                Text("Модель обдумывает запрос…")
                    .font(.glass(12.5))
                    .foregroundStyle(GlassTheme.secondary)
            }
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(GlassTheme.text.opacity(0.09 + Double(index) * 0.025))
                    .frame(width: [160, 210, 120][index], height: 7)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var missing: some View {
        VStack(spacing: 10) {
            Image(systemName: "list.bullet")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(GlassTheme.tertiary)
            Text("Размышления недоступны")
                .font(.glass(14, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text("Сообщение было удалено или чат очищен. Нажмите на «Размышления» в другом ответе.")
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

    private func toggle(_ id: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }

    private func activeItemID(items: [ThoughtActivityItem], isStreaming: Bool, message: ChatMessage) -> String? {
        guard isStreaming, message.finishedAt == nil else { return nil }
        if let runningTool = items.last(where: { $0.isRunningTool }) { return runningTool.id }
        guard let last = items.last, !last.isTool else { return nil }
        return last.id
    }

    private func activitySignature(_ message: ChatMessage) -> String {
        let tools = message.toolCalls.reduce(0) { partial, call in
            partial + call.name.count + call.arguments.count + (call.result?.count ?? 0) + (call.isError ? 7 : 0)
        }
        var rounds = 0
        var roundChars = 0
        for round in message.rounds ?? [] {
            rounds += 1
            roundChars += round.text.count + round.reasoning.count + round.toolCallCount
        }
        return "\(rounds)-\(roundChars)-\(message.reasoning?.count ?? 0)-\(message.text.count)-\(tools)-\(message.isError)-\(message.finishedAt?.timeIntervalSince1970 ?? 0)"
    }

    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo("thought-bottom", anchor: .bottom)
            }
            DispatchQueue.main.async {
                withTransaction(transaction) {
                    proxy.scrollTo("thought-bottom", anchor: .bottom)
                }
            }
        }
    }

    private func followLive(_ proxy: ScrollViewProxy) {
        let now = Date()
        guard now.timeIntervalSince(lastAutoScroll) >= 0.08 else { return }
        lastAutoScroll = now
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo("thought-bottom", anchor: .bottom)
        }
    }
}

/// One activity row in the right-sidebar thought process: status icon, short
/// action title and a chevron that reveals full reasoning, arguments or output.
private struct ThoughtActivityRow: View {
    @EnvironmentObject private var model: AppModel
    let item: ThoughtActivityItem
    let projectRoot: URL
    let isActive: Bool
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var hovering = false

    private var isError: Bool {
        switch item.kind {
        case .error: return true
        case .tool(let record): return record.isError && record.result != nil
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 10) {
                    statusView
                        .frame(width: 16, height: 19)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.glass(12.5, isActive ? .semibold : .medium))
                        .foregroundStyle(titleColor)
                        .lineLimit(isExpanded ? 6 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(hovering ? GlassTheme.secondary : GlassTheme.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .padding(.top, 4)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(hovering ? Color.white.opacity(0.04) : .clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }

            if isExpanded {
                detail
                    .padding(.leading, 30)
                    .padding(.trailing, 4)
                    .padding(.bottom, 12)
            }

            if case .tool(let record) = item.kind {
                let images = ThoughtProcessBuilder.imageURLs(for: record, projectRoot: projectRoot)
                if !images.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(images, id: \.path) { url in
                            ThoughtImagePreview(url: url)
                        }
                    }
                    .padding(.leading, 30)
                    .padding(.trailing, 4)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    @ViewBuilder private var statusView: some View {
        switch item.kind {
        case .tool(let record):
            if record.result == nil {
                PulsingDots(width: 20)
            } else if record.isError {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(GlassTheme.red)
            } else {
                checkmark
            }
        case .error:
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(GlassTheme.red)
        default:
            if isActive {
                PulsingDots(width: 20)
            } else {
                checkmark
            }
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(GlassTheme.secondary)
    }

    private var title: String {
        switch item.kind {
        case .reasoning(let text):
            let preview = ThoughtProcessBuilder.reasoningTitle(text)
            return preview.isEmpty ? "Размышление" : preview
        case .answer(let text, let intermediate):
            let preview = ThoughtProcessBuilder.reasoningTitle(text, limit: 64)
            if intermediate {
                return preview.isEmpty ? "Промежуточный ответ" : "Промежуточный ответ · \(preview)"
            }
            return "Финальный ответ"
        case .tool(let record):
            return ThoughtProcessBuilder.title(for: record, projectRoot: projectRoot)
        case .error:
            return "Ошибка"
        }
    }

    private var titleColor: Color {
        if isError { return GlassTheme.red.opacity(0.92) }
        if isActive { return GlassTheme.text }
        return GlassTheme.secondary
    }

    @ViewBuilder private var detail: some View {
        switch item.kind {
        case .reasoning(let text):
            detailBox {
                Text(text)
                    .font(.glass(12))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(3.4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .answer(let text, let intermediate):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(intermediate ? "Промежуточный ответ" : "Финальный ответ")
                        .font(.glassMono(10, .semibold))
                        .tracking(0.8)
                        .foregroundStyle(GlassTheme.tertiary)
                    Spacer(minLength: 0)
                    CopyPill(value: text, help: "Копировать ответ")
                }
                GlassMarkdownView(
                    text: text,
                    muted: intermediate,
                    parsedBlocks: model.markdownBlocks(text),
                    inlineMarkdown: { raw, size in model.markdownInline(raw, size: size) },
                    linkTarget: { model.documentLinkURL($0) },
                    openLink: { model.openDocumentLink($0) }
                )
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(GlassTheme.chatSurface.opacity(0.56))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
        case .tool(let record):
            VStack(alignment: .leading, spacing: 9) {
                if let args = formattedArguments(record.arguments) {
                    HStack(spacing: 8) {
                        Text("АРГУМЕНТЫ")
                            .font(.glassMono(10, .semibold))
                            .tracking(0.8)
                            .foregroundStyle(GlassTheme.tertiary)
                        Spacer(minLength: 0)
                        CopyPill(value: record.arguments, help: "Копировать аргументы")
                    }
                    Text(args)
                        .font(.glassMono(10.5))
                        .foregroundStyle(GlassTheme.secondary)
                        .lineSpacing(2.8)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let result = record.result {
                    HStack(spacing: 8) {
                        Text(record.isError ? "ОШИБКА" : "РЕЗУЛЬТАТ")
                            .font(.glassMono(10, .semibold))
                            .tracking(0.8)
                            .foregroundStyle(record.isError ? GlassTheme.red.opacity(0.9) : GlassTheme.tertiary)
                        Spacer(minLength: 0)
                        if let outputPath = record.outputPath, !outputPath.isEmpty {
                            GlassPillButton(title: "Открыть полный вывод", icon: "doc.text", kind: .glass, compact: true) {
                                _ = model.openDocument(outputPath)
                            }
                        }
                        if !result.isEmpty {
                            CopyPill(value: result, help: "Копировать результат")
                        }
                    }
                    Text(result.isEmpty ? "(пусто)" : ShellRunner.truncateOutput(result, limit: 9_000))
                        .font(.glassMono(10.8))
                        .foregroundStyle(record.isError ? GlassTheme.red.opacity(0.9) : GlassTheme.secondary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 8) {
                        PulsingDots(width: 24)
                        Text("Выполняется…")
                            .font(.glass(11.5))
                            .foregroundStyle(GlassTheme.secondary)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(GlassTheme.chatSurface.opacity(0.56))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
        case .error(let notice):
            detailBox {
                VStack(alignment: .leading, spacing: 5) {
                    Text(notice)
                        .font(.glass(12))
                        .foregroundStyle(GlassTheme.red.opacity(0.92))
                        .lineSpacing(3.2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func detailBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(GlassTheme.chatSurface.opacity(0.56))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
    }

    private func formattedArguments(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "{}" else { return nil }
        if let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: pretty, encoding: .utf8) {
            return Formatting.truncated(text, limit: 5_000)
        }
        return Formatting.truncated(trimmed, limit: 5_000)
    }
}

/// Inline preview of an image referenced by a tool call (read_image, present,
/// screenshots or a command that produced a picture).
private struct ThoughtImagePreview: View {
    let url: URL
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
                    )
                    .help(url.lastPathComponent)
            } else if failed {
                HStack(spacing: 7) {
                    Image(systemName: "photo")
                        .font(.system(size: 11, weight: .medium))
                    Text(url.lastPathComponent)
                        .font(.glass(11))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(GlassTheme.tertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(GlassTheme.chatSurface.opacity(0.56))
                }
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(GlassTheme.chatSurface.opacity(0.56))
                    .frame(height: 120)
                    .overlay(PulsingDots(width: 26))
                    .accessibilityHidden(true)
            }
        }
        .task(id: url.path) { await load() }
        .accessibilityLabel("Изображение \(url.lastPathComponent)")
    }

    private func load() async {
        image = nil
        failed = false
        let target = url
        let data = await Task.detached(priority: .utility) { try? Data(contentsOf: target) }.value
        guard !Task.isCancelled else { return }
        if let data, let loaded = NSImage(data: data) {
            image = loaded
        } else {
            failed = true
        }
    }
}

/// Bottom live indicator in the thought process panel, like the reference
/// «thinking for 17:05» line: the melon slice and italic elapsed status.
private struct ThoughtLiveFooter: View {
    let startedAt: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var activity = AppActivity.shared

    private func timeString(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        Group {
            if reduceMotion {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    row(now: timeline.date, phase: 0)
                }
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: !activity.isActive)) { timeline in
                    row(now: timeline.date, phase: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .padding(.leading, 30)
        .padding(.top, 12)
        .accessibilityLabel("Модель размышляет")
    }

    private func row(now: Date, phase: TimeInterval) -> some View {
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        return HStack(spacing: 8) {
            ThinkingSliceGlyph(size: 20, active: true, phase: phase)
            Text("Размышляет")
                .font(.glass(12.5, .regular))
                .italic()
                .foregroundStyle(GlassTheme.text.opacity(0.76))
            Text("· \(timeString(seconds))")
                .font(.glass(12.5, .regular))
                .italic()
                .monospacedDigit()
                .foregroundStyle(GlassTheme.tertiary)
            Spacer(minLength: 0)
        }
    }
}
