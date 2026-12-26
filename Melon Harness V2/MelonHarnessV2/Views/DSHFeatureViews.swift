import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Session panel

struct SessionPanelGlassView: View {
    @EnvironmentObject private var model: AppModel

    private var thread: ChatThread? { model.activeThread }
    private var workspace: Project { model.workspace(for: thread) }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader(title: "Панель сессии", icon: "rectangle.3.group.fill")
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsSection(title: "Сессия") {
                        SettingsRow(title: "Чат", subtitle: thread?.title ?? "Новый чат")
                        SettingsDivider()
                        SettingsRow(title: "Рабочая папка", subtitle: workspace.path, monoSubtitle: true)
                        SettingsDivider()
                        SettingsRow(title: "Модель", subtitle: model.currentModel.title)
                        SettingsDivider()
                        SettingsRow(title: "Сообщений", subtitle: "\(thread?.messages.count ?? 0)")
                        SettingsDivider()
                        SettingsRow(title: "Режим", subtitle: thread?.chatMode == true ? "Чат без инструментов" : model.isAgentRunning ? "Агент выполняется" : "Агент готов")
                        if let goal = thread?.goal, !goal.isEmpty {
                            SettingsDivider()
                            SettingsRow(title: "Цель", subtitle: goal)
                        }
                        if let wt = thread?.worktreePath, !wt.isEmpty {
                            SettingsDivider()
                            SettingsRow(title: "Worktree", subtitle: wt, monoSubtitle: true)
                        }
                    }

                    SettingsSection(title: "Субагенты") {
                        let runs = model.subagents(for: thread?.id)
                        if runs.isEmpty {
                            Text("Субагентов нет")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.tertiary)
                        } else {
                            ForEach(Array(runs.enumerated()), id: \.element.id) { index, run in
                                if index > 0 { SettingsDivider() }
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(run.title)
                                            .font(.glass(12, .medium))
                                            .foregroundStyle(GlassTheme.text)
                                            .lineLimit(1)
                                        Text("\(run.status.title) · \(Formatting.shortRelativeDate(run.startedAt))")
                                            .font(.glass(10.5))
                                            .foregroundStyle(GlassTheme.tertiary)
                                    }
                                    Spacer(minLength: 4)
                                    GlassPillButton(title: "Открыть", kind: .plain, compact: true) {
                                        model.openSubagentChat(run.id)
                                    }
                                }
                            }
                        }
                    }

                    SettingsSection(title: "Фоновые задачи") {
                        let jobs = model.backgroundJobs
                        if jobs.isEmpty {
                            Text("Фоновых задач нет")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.tertiary)
                        } else {
                            ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                                if index > 0 { SettingsDivider() }
                                Button {
                                    model.presentRightTab(kind: .job, refID: job.id, title: job.id)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(job.id)
                                                .font(.glassMono(10.5, .medium))
                                                .foregroundStyle(GlassTheme.text)
                                            Text("\(job.stateTitle) · \(Formatting.truncated(Formatting.cleanOneLine(job.command), limit: 70))")
                                                .font(.glass(10.5))
                                                .foregroundStyle(GlassTheme.tertiary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(GlassTheme.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    SettingsSection(title: "Боковые чаты") {
                        let sides = model.sideConversations(for: thread?.id)
                        if sides.isEmpty {
                            Text("Боковых чатов нет · /side создаёт ветку в правой панели")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ForEach(Array(sides.enumerated()), id: \.element.id) { index, side in
                                if index > 0 { SettingsDivider() }
                                HStack(spacing: 8) {
                                    Text(side.title)
                                        .font(.glass(12, .medium))
                                        .foregroundStyle(GlassTheme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    GlassPillButton(title: "Открыть", kind: .plain, compact: true) {
                                        model.presentRightTab(kind: .sideChat, refID: side.id.uuidString, title: side.title)
                                    }
                                }
                            }
                        }
                    }

                    SettingsSection(title: "Действия") {
                        HStack(spacing: 8) {
                            if model.isAgentRunning {
                                GlassPillButton(title: "Остановить", icon: "stop.fill", kind: .plain, compact: true) {
                                    model.stopAgent()
                                }
                            }
                            GlassPillButton(title: "Timeline", icon: "chart.bar.doc.horizontal", kind: .plain, compact: true) {
                                model.presentRightTab(kind: .timeline, refID: nil, title: nil)
                            }
                            GlassPillButton(title: "Code Review", icon: "checkmark.seal", kind: .plain, compact: true) {
                                model.presentRightTab(kind: .codeReview, refID: nil, title: nil)
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Timeline

struct TimelineGlassView: View {
    @EnvironmentObject private var model: AppModel

    private struct Item: Identifiable {
        let id = UUID()
        let date: Date
        let icon: String
        let title: String
        let detail: String
    }

    private var items: [Item] {
        var result: [Item] = []
        let thread = model.activeThread
        if let todos = thread?.todos {
            for todo in todos {
                result.append(Item(
                    date: thread?.updatedAt ?? Date(),
                    icon: todo.status == .completed ? "checkmark.circle.fill" : (todo.status == .inProgress ? "circle.dotted" : "circle"),
                    title: todo.content,
                    detail: "Задача · \(todo.status.rawValue)"
                ))
            }
        }
        for run in model.subagents(for: thread?.id) {
            result.append(Item(
                date: run.finishedAt ?? run.startedAt,
                icon: "person.2.fill",
                title: run.title,
                detail: "Субагент · \(run.status.title)"
            ))
        }
        if let tasks = try? model.teamTasks.all() {
            for task in tasks {
                result.append(Item(
                    date: task.updatedAt,
                    icon: "list.bullet.clipboard.fill",
                    title: task.title,
                    detail: "Team task · \(task.status)\(task.owner.isEmpty ? "" : " · \(task.owner)")"
                ))
            }
        }
        if let schedules = try? model.schedules.all() {
            for item in schedules {
                result.append(Item(
                    date: item.nextRunAt,
                    icon: "calendar",
                    title: item.title,
                    detail: "Расписание · каждые \(item.everyMinutes) мин"
                ))
            }
        }
        for message in (thread?.visibleMessages ?? []).suffix(30) {
            result.append(Item(
                date: message.createdAt,
                icon: message.role == .user ? "person.fill" : (message.isError ? "exclamationmark.triangle.fill" : "sparkles"),
                title: Formatting.truncated(Formatting.cleanOneLine(message.text.isEmpty ? (message.toolCalls.first?.name ?? "Сообщение") : message.text), limit: 100),
                detail: message.role == .user ? "Запрос" : "Агент"
            ))
        }
        for side in model.sideConversations(for: thread?.id) {
            result.append(Item(
                date: side.updatedAt,
                icon: "bubble.left.and.bubble.right.fill",
                title: side.title,
                detail: "Боковой чат"
            ))
        }
        return result.sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader(title: "Timeline", icon: "chart.bar.doc.horizontal.fill")
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(GlassTheme.tertiary)
                    Text("Событий пока нет")
                        .font(.glass(14, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text("Здесь появляются задачи, субагенты, Team tasks, расписания, сообщения и боковые чаты.")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(items) { item in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(GlassTheme.secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.glass(12, .medium))
                                        .foregroundStyle(GlassTheme.text)
                                        .lineLimit(2)
                                    Text(item.detail + " · " + Formatting.shortRelativeDate(item.date))
                                        .font(.glass(10.5))
                                        .foregroundStyle(GlassTheme.tertiary)
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .settingsRow(cornerRadius: 12)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Code review

enum CodeReviewNotes {
    private static let key = "melonHarness.codeReviewNotes"

    static func notes(projectID: String) -> [String] {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        return all[projectID] ?? []
    }

    static func add(_ text: String, projectID: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        var list = all[projectID] ?? []
        list.append(Formatting.truncated(text, limit: 2000))
        all[projectID] = Array(list.suffix(200))
        UserDefaults.standard.set(all, forKey: key)
    }

    static func clear(projectID: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        all.removeValue(forKey: projectID)
        UserDefaults.standard.set(all, forKey: key)
    }
}

struct CodeReviewGlassView: View {
    @EnvironmentObject private var model: AppModel
    @State private var note = ""
    @State private var notes: [String] = []
    @State private var githubURL: URL?

    private var project: Project { model.activeWorkspace }
    private var projectKey: String { project.id.uuidString }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader(title: "Code Review", icon: "checkmark.seal.fill")
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsSection(title: "Изменения") {
                        HStack(spacing: 8) {
                            Text("\(model.changes.entries.count) файл(ов)")
                                .font(.glass(12, .semibold))
                                .foregroundStyle(GlassTheme.text)
                            Spacer(minLength: 4)
                            GlassPillButton(title: "Обновить", icon: "arrow.clockwise", kind: .plain, compact: true) {
                                Task { await model.changes.refresh(projectPath: project.path) }
                            }
                            if let githubURL {
                                GlassPillButton(title: "GitHub PR", icon: "arrow.up.right.square", kind: .plain, compact: true) {
                                    NSWorkspace.shared.open(githubURL)
                                }
                            }
                        }
                        if model.changes.entries.isEmpty {
                            Text("Незакоммиченных изменений нет или папка не git-репозиторий.")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.tertiary)
                        } else {
                            ForEach(Array(model.changes.entries.prefix(80).enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { SettingsDivider() }
                                HStack(spacing: 8) {
                                    Text(entry.badge)
                                        .font(.glassMono(10, .bold))
                                        .foregroundStyle(GlassTheme.accent)
                                        .frame(width: 16)
                                    Text(entry.displayPath)
                                        .font(.glassMono(10.5))
                                        .foregroundStyle(GlassTheme.text)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 4)
                                }
                            }
                        }
                    }

                    SettingsSection(title: "Diff") {
                        if model.changes.diffText.isEmpty {
                            Text("Diff пуст")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.tertiary)
                        } else {
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(model.changes.diffText)
                                    .font(.glassMono(10))
                                    .foregroundStyle(GlassTheme.text.opacity(0.9))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .frame(maxHeight: 300)
                            HStack {
                                GlassPillButton(title: "Копировать diff", icon: "doc.on.doc", kind: .plain, compact: true) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(model.changes.diffText, forType: .string)
                                    model.showToast("Diff скопирован", kind: .success)
                                }
                            }
                        }
                    }

                    SettingsSection(title: "Заметки ревью") {
                        HStack(spacing: 6) {
                            TextField("Замечание по изменениям…", text: $note)
                                .textFieldStyle(.plain)
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.text)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .settingsField(cornerRadius: 12)
                                .onSubmit { addNote() }
                            GlassPillButton(title: "Добавить", kind: .plain, compact: true, isEnabled: !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                                addNote()
                            }
                        }
                        if notes.isEmpty {
                            Text("Заметок пока нет")
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.tertiary)
                        } else {
                            ForEach(Array(notes.enumerated()), id: \.offset) { index, text in
                                if index > 0 { SettingsDivider() }
                                HStack(alignment: .top, spacing: 8) {
                                    Text("• \(text)")
                                        .font(.glass(11.5))
                                        .foregroundStyle(GlassTheme.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                }
                            }
                            GlassPillButton(title: "Очистить заметки", kind: .plain, compact: true) {
                                CodeReviewNotes.clear(projectID: projectKey)
                                notes = []
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            notes = CodeReviewNotes.notes(projectID: projectKey)
            githubURL = Self.githubPullRequestsURL(projectPath: project.path)
            Task { await model.changes.refresh(projectPath: project.path) }
        }
        .task(id: projectKey) {
            notes = CodeReviewNotes.notes(projectID: projectKey)
            githubURL = Self.githubPullRequestsURL(projectPath: project.path)
        }
    }

    private func addNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        CodeReviewNotes.add(text, projectID: projectKey)
        notes = CodeReviewNotes.notes(projectID: projectKey)
        note = ""
    }

    static func githubPullRequestsURL(projectPath: String) -> URL? {
        let config = URL(fileURLWithPath: projectPath).appendingPathComponent(".git/config")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { return nil }
        let patterns = [
            "github\\.com[:/]([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\\.git)?(?:\\s|$)"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
               match.numberOfRanges > 2 {
                let owner = (text as NSString).substring(with: match.range(at: 1))
                let repo = (text as NSString).substring(with: match.range(at: 2))
                return URL(string: "https://github.com/\(owner)/\(repo)/pulls")
            }
        }
        return nil
    }
}

// MARK: - Side chat

struct SideChatGlassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel
    let threadID: UUID?
    @State private var input = ""

    private var thread: ChatThread? {
        guard let threadID else { return nil }
        return model.threads.first(where: { $0.id == threadID })
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader(title: thread?.title ?? "Боковой чат", icon: "bubble.left.and.bubble.right.fill")
            if let thread {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            if thread.visibleMessages.isEmpty {
                                Text("Пустой боковой чат. Напишите сообщение, чтобы продолжить ветку отдельно от основного чата.")
                                    .font(.glass(11.5))
                                    .foregroundStyle(GlassTheme.tertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(thread.visibleMessages.suffix(80)) { message in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(message.role == .user ? "Вы" : "Агент")
                                        .font(.glassMono(10, .semibold))
                                        .foregroundStyle(GlassTheme.tertiary)
                                    Text(message.text.isEmpty ? (message.toolCalls.map(\.name).joined(separator: ", ")) : message.text)
                                        .font(.glass(12))
                                        .foregroundStyle(message.isError ? GlassTheme.red : GlassTheme.text)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .settingsRow(cornerRadius: 12)
                                .id(message.id)
                            }
                            Color.clear.frame(height: 1).id("side-bottom")
                        }
                        .padding(12)
                    }
                    .onChange(of: thread.messages.count) { _, _ in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo("side-bottom", anchor: .bottom) }
                    }
                }
                Rectangle().fill(GlassTheme.hairline).frame(height: 0.5)
                HStack(spacing: 6) {
                    TextField("Сообщение в боковой чат…", text: $input)
                        .textFieldStyle(.plain)
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .settingsField(cornerRadius: 12)
                        .onSubmit { send() }
                    GlassPillButton(title: "Отправить", icon: "paperplane.fill", kind: .accent, compact: true, isEnabled: !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        send()
                    }
                }
                .padding(10)
            } else {
                Text("Боковой чат не найден")
                    .font(.glass(12))
                    .foregroundStyle(GlassTheme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let threadID else { return }
        input = ""
        model.sendSideMessage(threadID: threadID, text: text)
    }
}

// MARK: - Shared panel chrome and QR

private func panelHeader(title: String, icon: String) -> some View {
    VStack(spacing: 0) {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTheme.secondary)
            Text(title)
                .font(.glass(12.5, .semibold))
                .foregroundStyle(GlassTheme.text)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        Rectangle().fill(GlassTheme.hairline).frame(height: 0.5)
    }
}

struct RemoteQRCodeView: View {
    let text: String
    var size: CGFloat = 140

    private var image: NSImage? {
        guard !text.isEmpty,
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let ns = NSImage(size: rep.size)
        ns.addRepresentation(rep)
        return ns
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: size, height: size)
                    .padding(6)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(GlassTheme.hairline, lineWidth: 0.5)
                    .frame(width: size, height: size)
            }
        }
    }
}


// MARK: - Remote connection settings

struct RemoteConnectionPanel: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var remote = RemoteConnectionService.shared
    @State private var deviceName = ""

    var body: some View {
        SettingsSection(title: "Удалённое подключение") {
            SettingsBadge(
                text: remote.isRunning ? "Включено" : "Выключено",
                color: remote.isRunning ? GlassTheme.green : GlassTheme.secondary,
                icon: remote.isRunning ? "wifi" : "wifi.slash"
            )
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text("Локальный веб-сервер Melon Harness в сети: откройте ссылку или QR на телефоне и отправляйте сообщения в открытый чат на этом Mac.")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    GlassPillButton(
                        title: remote.isRunning ? "Остановить" : "Запустить",
                        icon: remote.isRunning ? "stop.fill" : "play.fill",
                        kind: remote.isRunning ? .plain : .accent,
                        compact: true
                    ) {
                        remote.toggle()
                    }
                    if let url = remote.pairURL {
                        GlassPillButton(title: "Копировать ссылку", icon: "link", kind: .plain, compact: true) {
                            copy(url, toast: "Ссылка для подключения скопирована")
                        }
                    }
                    GlassPillButton(title: "Копировать токен", icon: "key", kind: .plain, compact: true) {
                        copy(remote.token, toast: "Токен скопирован")
                    }
                    GlassPillButton(title: "Новый токен", icon: "arrow.clockwise", kind: .plain, compact: true) {
                        remote.regenerateToken()
                        model.showToast("Токен удалённого подключения обновлён", kind: .info)
                    }
                }

                if let address = remote.address, let pairURL = remote.pairURL {
                    HStack(alignment: .top, spacing: 14) {
                        RemoteQRCodeView(text: pairURL, size: 132)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(address)
                                .font(.glassMono(10.5, .medium))
                                .foregroundStyle(GlassTheme.text)
                                .textSelection(.enabled)
                            Text("Токен: \(remote.token)")
                                .font(.glassMono(10))
                                .foregroundStyle(GlassTheme.tertiary)
                                .textSelection(.enabled)
                            if let activity = remote.lastActivity {
                                Text("Последняя активность: \(activity)")
                                    .font(.glass(10.5))
                                    .foregroundStyle(GlassTheme.tertiary)
                                    .lineLimit(1)
                            }
                            Text("API: /api/status и /api/message с заголовком X-Melon-Token. Устройства в сети подключаются по QR и получают отдельный токен.")
                                .font(.glass(10.5))
                                .foregroundStyle(GlassTheme.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let error = remote.errorText {
                    Text(error)
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !remote.devices.isEmpty {
                    SettingsDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Подключённые устройства")
                            .font(.glass(11.5, .medium))
                            .foregroundStyle(GlassTheme.secondary)
                        ForEach(remote.devices) { device in
                            HStack(spacing: 8) {
                                Image(systemName: "iphone")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(GlassTheme.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(device.name)
                                        .font(.glass(11.5, .medium))
                                        .foregroundStyle(GlassTheme.text)
                                    Text("Токен …\(String(device.token.suffix(6)))" + (device.lastSeenAt.map { " · \(Formatting.shortRelativeDate($0))" } ?? ""))
                                        .font(.glassMono(10))
                                        .foregroundStyle(GlassTheme.tertiary)
                                }
                                Spacer(minLength: 4)
                                GlassPillButton(title: "Отозвать", kind: .plain, compact: true) {
                                    remote.revokeDevice(device.id)
                                }
                            }
                        }
                    }
                }

                SettingsDivider()
                HStack(spacing: 6) {
                    SettingsTextFieldBox(placeholder: "Имя устройства", text: $deviceName)
                    GlassPillButton(title: "Добавить", kind: .plain, compact: true) {
                        let device = remote.pairDevice(name: deviceName)
                        deviceName = ""
                        model.showToast("Устройство «\(device.name)» добавлено", kind: .success)
                    }
                }
            }
        }
    }

    private func copy(_ value: String, toast: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        model.showToast(toast, kind: .success)
    }
}
