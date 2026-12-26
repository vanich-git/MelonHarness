import SwiftUI
import AppKit
import WebKit

// MARK: - Browser

struct BrowserGlassView: View {
    @ObservedObject var browser: BrowserModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                GlassIconButton(icon: "chevron.left", size: 32, iconSize: 11, isEnabled: browser.canGoBack, help: "Назад") {
                    browser.goBack()
                }
                GlassIconButton(icon: "chevron.right", size: 32, iconSize: 11, isEnabled: browser.canGoForward, help: "Вперёд") {
                    browser.goForward()
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(browser.isStartPage ? "Браузер" : (browser.pageTitle.isEmpty ? "Страница" : browser.pageTitle))
                        .font(.glass(13, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                    Text(browser.isStartPage ? "Введите адрес или запустите проект" : browser.currentURL)
                        .font(.glassMono(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                GlassIconButton(icon: "arrow.up.right.square", size: 32, iconSize: 11, help: "Открыть в браузере по умолчанию") {
                    browser.openCurrentInExternalBrowser()
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ZStack(alignment: .top) {
                BrowserWebViewRepresentable(browser: browser)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(GlassTheme.codeTint)

                if browser.isLoading {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(GlassTheme.blue.opacity(0.16))
                            Rectangle()
                                .fill(GlassTheme.accent)
                                .frame(width: max(8, geometry.size.width * min(1, max(0, browser.progress))))
                        }
                    }
                    .frame(height: 2.5)
                    .allowsHitTesting(false)
                }

                if let error = browser.errorMessage {
                    browserError(error)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(GlassTheme.border, lineWidth: 0.5)
            )
            .padding(.horizontal, 16)

            addressBar
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 14)
        }
    }

    private func browserError(_ message: String) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(GlassTheme.red.opacity(0.13))
                Circle().strokeBorder(GlassTheme.red.opacity(0.24), lineWidth: 0.5)
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(GlassTheme.red)
            }
            .frame(width: 54, height: 54)

            Text("Не удалось открыть страницу")
                .font(.glass(17, .semibold))
                .foregroundStyle(GlassTheme.text)

            Text(message)
                .font(.glass(12.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .frame(maxWidth: 320)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                GlassPillButton(title: "Повторить", icon: "arrow.clockwise", kind: .accent, compact: true) {
                    browser.retry()
                }
                GlassPillButton(title: "Домой", icon: "house", kind: .glass, compact: true) {
                    browser.goHome()
                }
            }
        }
        .padding(24)
        .glassPanel(cornerRadius: 24, tint: 0.48)
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var addressBar: some View {
        HStack(spacing: 7) {
            Image(systemName: addressIcon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(GlassTheme.tertiary)
            TextField("Введите адрес или localhost:3000", text: $browser.addressField)
                .textFieldStyle(.plain)
                .font(.glassMono(11))
                .foregroundStyle(GlassTheme.text)
                .tint(GlassTheme.accent)
                .onSubmit {
                    browser.submitAddress()
                }
            Button {
                if browser.isLoading {
                    browser.stopLoading()
                } else {
                    browser.reload()
                }
            } label: {
                Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(GlassTheme.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(browser.isLoading ? "Остановить загрузку" : "Перезагрузить")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(GlassTheme.glassTint.opacity(0.34))
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(GlassTheme.border, lineWidth: 0.5))
    }

    private var addressIcon: String {
        if browser.isStartPage { return "sparkles" }
        if browser.currentURL.lowercased().hasPrefix("https://") { return "lock.fill" }
        return "globe"
    }
}

private struct BrowserWebViewRepresentable: NSViewRepresentable {
    @ObservedObject var browser: BrowserModel

    func makeNSView(context: Context) -> WKWebView {
        browser.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// MARK: - Changes

struct ChangesGlassView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ChangesGlassContent(changes: model.changes)
            .environmentObject(model)
    }
}

private struct ChangesGlassContent: View {
    @ObservedObject var changes: ChangesModel
    @EnvironmentObject private var model: AppModel
    @State private var hoveredEntryID: String?

    var body: some View {
        ZStack {
            if let error = changes.errorMessage {
                errorState(error)
            } else if !changes.isRepo && changes.lastUpdated != nil && !changes.isLoading {
                GlassHint(
                    icon: "plus.forwardslash.minus",
                    title: "Не git-репозиторий",
                    message: "Изменения показываются через git diff. Инициализируйте git в рабочей папке, чтобы видеть правки агента и их diff.",
                    actionTitle: "Инициализировать git"
                ) {
                    Task {
                        let workspace = model.activeWorkspace
                        let initialized = await GitService.initialize(path: workspace.path)
                        if initialized {
                            model.showToast("git инициализирован: \(workspace.name)", kind: .success)
                            model.changesRevision += 1
                        } else {
                            model.showToast("Не удалось инициализировать git", kind: .error)
                        }
                    }
                }
            } else if changes.lastUpdated == nil {
                VStack(spacing: 10) {
                    PulsingDots()
                    Text("Смотрю изменения…")
                        .font(.glass(12.5))
                        .foregroundStyle(GlassTheme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if changes.entries.isEmpty && changes.diffText.isEmpty && !changes.isLoading {
                GlassHint(
                    icon: "checkmark.circle",
                    title: "Рабочее дерево чисто",
                    message: "Незакоммиченных изменений нет. Когда агент поправит файлы, diff появится здесь."
                )
            } else {
                changesContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.changesTaskKey) {
            guard let project = model.activeProject else { return }
            await changes.refresh(projectPath: project.path)
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(GlassTheme.red.opacity(0.13))
                Circle().strokeBorder(GlassTheme.red.opacity(0.24), lineWidth: 0.5)
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(GlassTheme.red)
            }
            .frame(width: 54, height: 54)
            Text("Не удалось получить изменения")
                .font(.glass(17, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text(message)
                .font(.glass(12.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .frame(maxWidth: 340)
                .fixedSize(horizontal: false, vertical: true)
            GlassPillButton(title: "Повторить", icon: "arrow.clockwise", kind: .accent, compact: true) {
                model.changesRevision += 1
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var summaryLine: String {
        if changes.entries.isEmpty { return "Нет изменённых файлов" }
        let files = changes.entries.count
        let word = files == 1 ? "файл" : (files >= 2 && files <= 4 ? "файла" : "файлов")
        return "\(files) \(word) · рабочее дерево"
    }

    private var changesContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(GlassTheme.accent.opacity(0.10))
                    Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                    Image(systemName: "plus.forwardslash.minus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GlassTheme.accent)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Изменения")
                        .font(.glass(14, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text(summaryLine)
                        .font(.glass(10.5))
                        .foregroundStyle(GlassTheme.tertiary)
                }
                Spacer(minLength: 6)
                if changes.isLoading {
                    PulsingDots(width: 26)
                }
                GlassIconButton(icon: "arrow.clockwise", size: 32, iconSize: 11, help: "Обновить изменения") {
                    model.changesRevision += 1
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if !changes.entries.isEmpty {
                PillFlowLayout(spacing: 6) {
                    ForEach(Array(changes.entries.prefix(12))) { entry in
                        statusChip(entry)
                    }
                    if changes.entries.count > 12 {
                        GlassBadge(text: "+\(changes.entries.count - 12)", color: GlassTheme.tertiary, mono: true)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if changes.diffText.isEmpty {
                GlassHint(
                    icon: "doc.text",
                    title: "Текстовый diff пуст",
                    message: "В рабочем дереве есть изменения, но git не показывает для них текстовый diff — например, это бинарные или переименованные файлы."
                )
            } else {
                GlassDiffView(diff: changes.diffText)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
            }
        }
    }

    private func statusChip(_ entry: GitEntry) -> some View {
        let hovered = hoveredEntryID == entry.id
        let path = entry.isUntracked ? entry.path : entry.displayPath
        return HStack(spacing: 5) {
            Text(entry.badge)
                .font(.glassMono(10, .bold))
                .foregroundStyle(badgeColor(entry))
                .frame(width: 17, height: 17)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay(Circle().fill(badgeColor(entry).opacity(0.13)))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(badgeColor(entry).opacity(0.22), lineWidth: 0.5))
            Text(path)
                .font(.glassMono(10))
                .foregroundStyle(GlassTheme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 210, alignment: .leading)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.white.opacity(hovered ? 0.09 : 0.045))
            }
        }
        .clipShape(Capsule())
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(hovered ? GlassTheme.borderStrong : GlassTheme.border.opacity(0.8), lineWidth: 0.5))
        .contentShape(Capsule())
        .onHover { inside in
            if inside {
                hoveredEntryID = entry.id
                NSCursor.pointingHand.set()
            } else if hoveredEntryID == entry.id {
                hoveredEntryID = nil
                NSCursor.arrow.set()
            }
        }
        .onTapGesture {
            model.openFileInFilesPanel(path)
        }
        .help("Открыть \(path) в панели «Файлы»")
    }

    private func badgeColor(_ entry: GitEntry) -> Color {
        switch entry.badge {
        case "U", "A": return GlassTheme.green
        case "D": return GlassTheme.red
        case "R", "C": return GlassTheme.blue
        case "M": return GlassTheme.accent
        default: return GlassTheme.secondary
        }
    }
}

private struct GlassDiffView: View {
    let diff: String

    var body: some View {
        let allLines = diff.components(separatedBy: "\n")
        let displayed = allLines.count > 1400 ? Array(allLines.prefix(1400)) : allLines
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(displayed.enumerated()), id: \.offset) { _, line in
                    GlassDiffRow(line: line)
                }
                if allLines.count > displayed.count {
                    Text("… показаны первые \(displayed.count) строк diff из \(allLines.count)")
                        .font(.glass(10))
                        .foregroundStyle(GlassTheme.tertiary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                }
            }
            .padding(.vertical, 7)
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
    }
}

private struct GlassDiffRow: View {
    let line: String

    var body: some View {
        Text(line.isEmpty ? " " : line)
            .font(.glassMono(11.2))
            .foregroundStyle(foreground)
            .lineSpacing(2.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 13)
            .padding(.vertical, 1.4)
            .background(background)
            .textSelection(.enabled)
    }

    private var foreground: Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return GlassTheme.accent.opacity(0.9) }
        if line.hasPrefix("diff --git") || line.hasPrefix("index ") || line.hasPrefix("new file") || line.hasPrefix("deleted file") || line.hasPrefix("similarity ") || line.hasPrefix("rename ") {
            return GlassTheme.tertiary
        }
        if line.hasPrefix("@@") { return GlassTheme.blue }
        if line.hasPrefix("+") { return GlassTheme.green }
        if line.hasPrefix("-") { return GlassTheme.red }
        return GlassTheme.secondary
    }

    private var background: Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .clear }
        if line.hasPrefix("@@") { return GlassTheme.blue.opacity(0.06) }
        if line.hasPrefix("+") { return GlassTheme.green.opacity(0.075) }
        if line.hasPrefix("-") { return GlassTheme.red.opacity(0.075) }
        return .clear
    }
}

// MARK: - Terminal

struct TerminalGlassView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TerminalGlassContent(session: model.runSession)
            .environmentObject(model)
    }
}

private struct TerminalGlassContent: View {
    @ObservedObject var session: RunSession
    @EnvironmentObject private var model: AppModel
    @State private var popoverAnchor = false
    @State private var ptyInput = ""
    @FocusState private var ptyFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(GlassTheme.accent.opacity(0.10))
                    Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(GlassTheme.accent)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 1) {
                    Text(session.command.isEmpty ? "Терминал" : "$ \(session.command)")
                        .font(session.command.isEmpty ? .glass(13, .medium) : .glassMono(10.8, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(statusLine)
                        .font(.glass(10.5))
                        .foregroundStyle(statusColor)
                }

                Spacer(minLength: 6)

                if session.isRunning {
                    GlassPillButton(title: "Стоп", icon: "stop.fill", kind: .glass, compact: true) {
                        session.stop()
                    }
                    .help("Остановить процесс")
                } else {
                    GlassPillButton(title: "Run", icon: "play.fill", kind: .accent, compact: true) {
                        model.runButtonPressed()
                    }
                    .help("Запустить проект")
                }

                GlassIconButton(
                    icon: "slider.horizontal.3",
                    size: 32,
                    iconSize: 11,
                    help: "Команда запуска"
                ) {
                    model.openRunSetup()
                }
                .popover(isPresented: $model.showRunPopover, arrowEdge: .bottom) {
                    RunPopoverGlassView()
                        .environmentObject(model)
                        .preferredColorScheme(.dark)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            if session.output.isEmpty {
                if session.isRunning {
                    VStack(spacing: 10) {
                        PulsingDots()
                        Text("Запускаю процесс…")
                            .font(.glass(12.5))
                            .foregroundStyle(GlassTheme.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GlassHint(
                        icon: "terminal",
                        title: "Здесь появится вывод",
                        message: "Нажмите Run, чтобы запустить команду в рабочей папке. Если в выводе появится локальный адрес, он откроется в браузере.",
                        actionTitle: "Настроить команду"
                    ) {
                        model.openRunSetup()
                    }
                }
            } else {
                outputView
            }

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            liveTerminalSection
        }
    }

    private var liveTerminalSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(GlassTheme.accent)
                Text("Живой терминал · zsh (PTY)")
                    .font(.glass(12, .medium))
                    .foregroundStyle(GlassTheme.text)
                Spacer(minLength: 6)
                GlassIconButton(icon: "plus", size: 26, iconSize: 9.5, help: "Новый терминал в рабочей папке") {
                    model.pty.newSession(in: model.workspace(for: model.activeThread).url)
                }
                if model.pty.isRunning {
                    GlassPillButton(title: "Ctrl-C", icon: "stop.fill", kind: .glass, compact: true) {
                        model.pty.interrupt()
                    }
                    GlassPillButton(title: "Стоп", icon: "stop.fill", kind: .glass, compact: true) {
                        model.pty.stop()
                    }
                } else {
                    GlassPillButton(title: "Старт", icon: "play.fill", kind: .accent, compact: true) {
                        model.pty.start(in: model.workspace(for: model.activeThread).url)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            if model.pty.sessions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.pty.sessions) { session in
                            PTYTabChip(session: session, selected: session.id == model.pty.active?.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    Text(model.pty.output.isEmpty
                        ? (model.pty.isRunning ? "Запуск оболочки…" : "Нажмите «Старт», чтобы открыть постоянную оболочку zsh в рабочей папке.")
                        : model.pty.output)
                        .font(.glassMono(11))
                        .foregroundStyle(GlassTheme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(11)
                    Color.clear
                        .frame(height: 1)
                        .id("pty-bottom")
                }
                .onChange(of: model.pty.output) { _, _ in
                    proxy.scrollTo("pty-bottom", anchor: .bottom)
                }
            }
            .background(Color.black.opacity(0.18))
            HStack(spacing: 7) {
                TextField("Команда в живой терминал…", text: $ptyInput)
                    .textFieldStyle(.plain)
                    .font(.glassMono(11.5))
                    .foregroundStyle(GlassTheme.text)
                    .focused($ptyFocused)
                    .onSubmit {
                        model.pty.send(ptyInput)
                        ptyInput = ""
                    }
                GlassPillButton(title: "Отправить", icon: "return", kind: .glass, compact: true) {
                    model.pty.send(ptyInput)
                    ptyInput = ""
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(height: 210)
    }

    private var statusLine: String {
        if session.isRunning { return "Выполняется" }
        if let code = session.exitCode {
            return code == 0 ? "Завершено · код 0" : "Завершено · код \(code)"
        }
        return "Готов к запуску"
    }

    private var statusColor: Color {
        if session.isRunning { return GlassTheme.accent }
        if let code = session.exitCode {
            return code == 0 ? GlassTheme.green : GlassTheme.red
        }
        return GlassTheme.tertiary
    }

    private var outputView: some View {
        let text = session.output
        let displayed = text.count > 50_000
            ? "… [начало вывода скрыто]\n" + String(text.suffix(50_000))
            : text
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                Text(displayed)
                    .font(.glassMono(11.2))
                    .foregroundStyle(GlassTheme.text)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(13)
                    .background {
                        ZStack {
                            RoundedRectangle(cornerRadius: 19, style: .continuous).fill(.ultraThinMaterial)
                            RoundedRectangle(cornerRadius: 19, style: .continuous).fill(GlassTheme.codeTint.opacity(0.58))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 19, style: .continuous)
                            .strokeBorder(GlassTheme.border.opacity(0.85), lineWidth: 0.5)
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 14)
                Color.clear
                    .frame(height: 1)
                    .id("terminal-bottom")
            }
            .onAppear {
                proxy.scrollTo("terminal-bottom", anchor: .bottom)
            }
            .onChange(of: session.output) { _, _ in
                proxy.scrollTo("terminal-bottom", anchor: .bottom)
            }
        }
    }
}

struct RunPopoverGlassView: View {
    @EnvironmentObject private var model: AppModel
    @State private var command: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(GlassTheme.accent.opacity(0.12))
                    Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(GlassTheme.accent)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Запуск")
                        .font(.glass(14, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Text(model.activeProject?.name ?? AppModel.defaultWorkspaceName)
                        .font(.glass(10.5))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if model.runSession.isRunning {
                    GlassBadge(text: "Выполняется", color: GlassTheme.green)
                }
            }

            if let project = model.activeProject {
                Text("Команда выполняется в рабочей папке через zsh. Локальный адрес из вывода откроется в браузере.")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Команда запуска")
                        .font(.glass(11, .medium))
                        .foregroundStyle(GlassTheme.secondary)
                    TextField("npm run dev", text: $command)
                        .textFieldStyle(.plain)
                        .font(.glassMono(11.5))
                        .foregroundStyle(GlassTheme.text)
                        .tint(GlassTheme.accent)
                        .focused($focused)
                        .onSubmit {
                            start(project)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background {
                            ZStack {
                                RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.ultraThinMaterial)
                                RoundedRectangle(cornerRadius: 13, style: .continuous).fill(GlassTheme.codeTint.opacity(0.52))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(focused ? GlassTheme.accent.opacity(0.28) : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
                        )
                }

                if let suggestion = RunCommandSuggester.suggest(at: project.url),
                   !suggestion.isEmpty,
                   suggestion != command {
                    Button {
                        command = suggestion
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Подставить: \(suggestion)")
                                .font(.glass(11, .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(GlassTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            Capsule().fill(.ultraThinMaterial)
                            Capsule().fill(GlassTheme.accent.opacity(0.08))
                        }
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(GlassTheme.accent.opacity(0.20), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    if model.runSession.isRunning {
                        GlassPillButton(title: "Остановить", icon: "stop.fill", kind: .glass, compact: true) {
                            model.runSession.stop()
                        }
                    }
                    Spacer(minLength: 0)
                    GlassPillButton(
                        title: "Запустить",
                        icon: "play.fill",
                        kind: .accent,
                        compact: true,
                        isEnabled: !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        start(project)
                    }
                }
            } else {
                Text("Не удалось открыть рабочую папку. Закройте окно и попробуйте снова.")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 372)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(GlassTheme.surface.opacity(0.96))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(GlassTheme.hairlineStrong, lineWidth: GlassTheme.hairlineWidth)
        )
        .onAppear {
            guard let project = model.activeProject else { return }
            command = project.runCommand
            if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                command = RunCommandSuggester.suggest(at: project.url) ?? ""
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                focused = true
            }
        }
    }

    private func start(_ project: Project) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.setRunCommand(trimmed, for: project.id)
        model.startRun()
    }
}


// MARK: - Terminal tabs

private struct PTYTabChip: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: PTYSession
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                model.pty.selectSession(session.id)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(session.isRunning ? GlassTheme.green : GlassTheme.tertiary)
                        .frame(width: 5, height: 5)
                    Text(session.title)
                        .font(.glass(10.5, selected ? .semibold : .regular))
                        .foregroundStyle(selected ? GlassTheme.text : GlassTheme.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(session.directory.path)

            Button {
                model.pty.closeSession(session.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(GlassTheme.tertiary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Закрыть терминал")
            .padding(.trailing, 3)
        }
        .background {
            Capsule().fill(selected ? GlassTheme.selectedRow : Color.white.opacity(hovering ? 0.07 : 0.02))
        }
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(
                selected ? GlassTheme.selectionEdge : GlassTheme.hairline,
                lineWidth: GlassTheme.hairlineWidth
            )
        )
        .onHover { hovering = $0 }
    }
}
