import Foundation
import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

enum RunCommandSuggester {
    static func suggest(at url: URL) -> String? {
        let fm = FileManager.default
        let root = url.standardizedFileURL

        if fm.fileExists(atPath: root.appendingPathComponent("package.json").path) {
            if let data = try? Data(contentsOf: root.appendingPathComponent("package.json")),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let scripts = object["scripts"] as? [String: Any] {
                let order = ["dev", "start", "serve", "develop"]
                for script in order where scripts[script] != nil {
                    let manager = packageManager(in: root)
                    switch manager {
                    case "pnpm": return "pnpm \(script)"
                    case "yarn": return "yarn \(script)"
                    case "bun": return "bun run \(script)"
                    default: return "npm run \(script)"
                    }
                }
            }
        }
        if fm.fileExists(atPath: root.appendingPathComponent("Package.swift").path) {
            return "swift run"
        }
        if fm.fileExists(atPath: root.appendingPathComponent("Cargo.toml").path) {
            return "cargo run"
        }
        if fm.fileExists(atPath: root.appendingPathComponent("go.mod").path) {
            return "go run ."
        }
        if fm.fileExists(atPath: root.appendingPathComponent("docker-compose.yml").path)
            || fm.fileExists(atPath: root.appendingPathComponent("docker-compose.yaml").path)
            || fm.fileExists(atPath: root.appendingPathComponent("compose.yml").path)
            || fm.fileExists(atPath: root.appendingPathComponent("compose.yaml").path) {
            return "docker compose up"
        }
        if fm.fileExists(atPath: root.appendingPathComponent("manage.py").path) {
            return "python3 manage.py runserver"
        }
        if fm.fileExists(atPath: root.appendingPathComponent("index.html").path) {
            return "python3 -m http.server 8080"
        }
        if fm.fileExists(atPath: root.appendingPathComponent("main.py").path) {
            return "python3 main.py"
        }
        return nil
    }

    private static func packageManager(in root: URL) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("pnpm-lock.yaml").path) { return "pnpm" }
        if fm.fileExists(atPath: root.appendingPathComponent("yarn.lock").path) { return "yarn" }
        if fm.fileExists(atPath: root.appendingPathComponent("bun.lockb").path)
            || fm.fileExists(atPath: root.appendingPathComponent("bun.lock").path) { return "bun" }
        return "npm"
    }
}

@MainActor
final class AppModel: ObservableObject {
    // MARK: - Persisted state

    @Published var config: AppConfig
    @Published var projects: [Project] { didSet { projectsRevision &+= 1 } }
    @Published var threads: [ChatThread] { didSet { threadsRevision &+= 1 } }
    @Published var selectedProjectID: UUID?
    @Published var selectedThreadID: UUID?

    /// Monotonic revisions let the sidebar cache sorting and message search
    /// instead of repeating them in every SwiftUI body evaluation.
    private(set) var projectsRevision: Int = 0
    private(set) var threadsRevision: Int = 0
    var sidebarCache: (key: String, value: SidebarSnapshot)?
    var messageSearchCache: (revision: Int, query: String, results: [MessageSearchResult])?

    /// Streaming tokens are flushed into `threads` at most five times a second;
    /// the live answer renders through `StreamingHub` in between.
    static let streamFlushIntervalNanoseconds: UInt64 = 200_000_000

    /// Rolling observability counters included in diagnostics.
    var agentSteps: [AgentStep] = []
    var modelRequestCount: Int = 0
    var modelRetryCount: Int = 0
    var modelTimeoutCount: Int = 0

    // MARK: - Navigation

    @Published var activePane: MainPane = .chat
    @Published var historyVisible: Bool = true
    @Published var showSettings: Bool = false
    @Published var showCommandPalette: Bool = false
    @Published var showOnboarding: Bool = false
    @Published var showHotkeys: Bool = false
    @Published var startupNotice: String?
    /// False until the user finishes the welcome sheet (hidden in self-test).
    var shouldShowOnboarding: Bool { !config.onboarded }
    @Published var settingsTab: SettingsTab = .account

    /// System Reduce Motion setting for model-driven layout transitions.
    var reduceMotionEnabled: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @Published var rightBarVisible: Bool = false
    @Published var rightTabs: [RightTab] = []
    @Published var selectedRightTabID: UUID?
    @Published var sidebarWidth: CGFloat = 238
    @Published var rightBarWidth: CGFloat = 380

    // MARK: - Agent

    @Published var isAgentRunning: Bool = false
    @Published var isStreaming: Bool = false
    /// Thread that is currently generating (streaming) a reply.
    @Published var streamingThreadID: UUID?
    /// Thread that owns the running agent (thinking, answering and tools).
    @Published var runningThreadID: UUID?
    @Published var isAgentPaused: Bool = false
    @Published var agentPausedAt: Date?
    @Published var agentStatusText: String = ""
    @Published var agentToolCount: Int = 0
    @Published var streamTask: Task<Void, Never>?
    @Published var draft: String = "" {
        didSet {
            guard !isApplyingDraft, draft != oldValue else { return }
            storeDraft(draft)
        }
    }
    @Published var composerFocusTick: Int = 0
    @Published var scrollTick: Int = 0
    /// Thread whose change caused the last `scrollTick` bump.
    @Published var scrollThreadID: UUID?
    /// Message to scroll to after a search result jumps into a chat.
    @Published var scrollMessageID: UUID?
    /// Banners posted while the app was in the background (dock badge).
    @Published var dockBadgeCount: Int = 0
    /// Chat waiting for the delete confirmation from the app menu.
    @Published var pendingDeleteThreadID: UUID?
    private var isApplyingDraft = false
    /// Unsent drafts of new chats that do not exist yet, by project scope.
    private var newChatDrafts: [String: String] = [:]
    @Published var pendingQuestion: UserQuestionPrompt?
    /// Thread that is waiting for the answer to `pendingQuestion`.
    @Published var pendingQuestionThreadID: UUID?

    /// Follow-up typed while the agent is running; sent as the next turn once
    /// the current answer/tools finish. Shown above the composer.
    /// Messages waiting for the current run: an append-only list, shown above
    /// the composer for the open chat (the card expands into the full list).
    @Published var queuedPrompts: [QueuedPrompt] = []
    /// Files attached to the next message in the composer (text files are
    /// inlined into the prompt, images and other files only by metadata).
    @Published var composerAttachments: [ChatAttachment] = [] {
        didSet {
            guard !isApplyingDraft, composerAttachments != oldValue else { return }
            if let index = activeThreadIndex {
                threads[index].draftAttachments = composerAttachments.isEmpty ? nil : composerAttachments
            }
        }
    }
    var pausedStreamEvents: [StreamEvent] = []
    var pauseFlushHandler: (() -> Void)?
    /// Set when the user presses «Продолжить» on a partial error answer.
    var continuationThreadID: UUID?

    // MARK: - Subagents & background jobs

    /// Subagent runs of this app session, each with its own chat shown in
    /// the right sidebar and as a chip next to the chat title.
    @Published var subagentRuns: [SubagentRun] = []
    /// Bumped on every subagent message/tool/status change so the subagent
    /// chat view can follow the stream.
    @Published var subagentRevision: Int = 0
    /// Running follow-up tasks of subagent chats (started from their composer).
    var subagentTasks: [UUID: Task<Void, Never>] = [:]
    /// Forwarded from JobManager so top-bar chips and the job output tab
    /// follow background bash jobs.
    @Published var jobsRevision: Int = 0

    // MARK: - Integration

    @Published var connectionState: ConnectionState = .idle
    @Published var isSyncingModels: Bool = false
    @Published var showModelPicker: Bool = false
    @Published var modelPickerSetsDefault: Bool = false

    // MARK: - Account (melon.su email sign-in)

    /// Session of the signed-in melon.su account: email OTP sign-in,
    /// bonus models and their daily token limit.
    @Published var accountSession: AccountSession?
    @Published var authPhase: AuthPhase = .checking
    @Published var authError: String?
    @Published var otpChallenge: AccountOTPChallenge?
    @Published var twoFactorChallenge: TwoFactorChallenge?
    @Published var accountBusy: Bool = false
    @Published var accountNotice: String?
    @Published var bonusError: String?
    @Published var bonusRefreshing: Bool = false
    var quotaRefreshTask: Task<Void, Never>?
    @Published var checkInBusy: Bool = false

    /// Continuation for ask_user_question. The host tool waits here while the
    /// glass question sheet is open; stopAgent() resumes it with "skipped".
    var questionContinuation: CheckedContinuation<[String: Any], Never>?
    var questionTimeoutTask: Task<Void, Never>?

    // MARK: - Workspace helpers

    @Published var showRunPopover: Bool = false
    @Published var changesRevision: Int = 0
    @Published var filesRevision: Int = 0
    /// File requested by the changes panel to open in the «Файлы» editor.
    @Published var filesOpenPath: String?
    @Published var filesOpenTick: Int = 0
    @Published var demoMode: Bool = false
    @Published var isApplyingDemo: Bool = false
    /// Short-lived UI caches that avoid rescanning files/messages on every
    /// streamed token while a popover or the chat rail stays open.
    var chatRequestsCache: (threadID: UUID, key: String, marks: [ChatRequestMark])?
    var systemPromptLengthCache: (key: String, count: Int)?

    let browser = BrowserModel()
    let streamingHub = StreamingHub()
    let runSession = RunSession()
    let pty = PTYTerminal()
    let changes = ChangesModel()
    let im: IMService
    let mcp: MCPService
    let teamTasks: TeamTaskService
    let schedules: ScheduleService
    let toasts = ToastCenter()
    let coreUpdates: CoreUpdateService
    let appUpdates: AppUpdateService
    let account: MelonAccountService

    let store: Store
    let secrets: SecretStore
    private var startupTask: Task<Void, Never>?
    private var coreUpdatesCancellable: AnyCancellable?
    private var appUpdatesCancellable: AnyCancellable?
    private var toastsCancellable: AnyCancellable?
    private var terminationObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var scheduleTimer: Timer?
    private var appUpdateTimer: Timer?

    /// App data folder (harness.json, im.json, browser screenshots).
    var dataDirectory: URL { store.directory }

    // MARK: - Default workspace

    /// Fixed id of the built-in default workspace used by chats without a project.
    static let defaultWorkspaceID = UUID(uuidString: "B7E0D0A1-0000-4000-8000-4D454C4F4E31")!
    static let defaultWorkspaceName = "Рабочая область"
    static let defaultWorkspaceFolderName = "Melon Harness"

    /// Folder of the default workspace. Chats that are not attached to a project
    /// work here, so files, terminal and Run are available without opening one.
    /// It lives in the home folder rather than ~/Documents: macOS asks for
    /// Documents access (TCC) for every non-sandboxed app, and that prompt
    /// keeps coming back when an ad-hoc signed build changes.
    static var defaultWorkspaceDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(defaultWorkspaceFolderName, isDirectory: true)
    }

    /// Old location (~/Documents/Melon Harness); used only to migrate saved
    /// terminal tabs to the new folder.
    static var legacyDefaultWorkspacePath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(defaultWorkspaceFolderName, isDirectory: true)
            .path
    }

    var defaultWorkspaceURL: URL { AppModel.defaultWorkspaceDirectory }

    /// Last failure to create the default workspace folder; nil when it is usable.
    private(set) var defaultWorkspaceError: String?
    private var reportedWorkspaceError: String?

    @discardableResult
    func ensureDefaultWorkspace() -> URL {
        let directory = defaultWorkspaceURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue {
            defaultWorkspaceError = nil
            reportedWorkspaceError = nil
            return directory
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defaultWorkspaceError = nil
            reportedWorkspaceError = nil
        } catch {
            let message = "Не удалось создать рабочую область \(directory.path): \(error.localizedDescription)"
            defaultWorkspaceError = message
            if reportedWorkspaceError != message {
                reportedWorkspaceError = message
                DispatchQueue.main.async { [weak self] in
                    self?.showToast(message, kind: .error)
                }
            }
        }
        return directory
    }

    /// Real project selected in the sidebar; nil in the default workspace.
    var selectedProject: Project? {
        guard let id = selectedProjectID else { return nil }
        return projects.first(where: { $0.id == id })
    }

    /// Project-like view of the default workspace for panels, Run and tools.
    var defaultWorkspaceProject: Project {
        let url = ensureDefaultWorkspace()
        return Project(
            id: AppModel.defaultWorkspaceID,
            name: AppModel.defaultWorkspaceName,
            path: url.path,
            runCommand: config.defaultRunCommand,
            createdAt: Date(timeIntervalSince1970: 0),
            lastOpenedAt: Date()
        )
    }

    /// Short display path of the default workspace, e.g. ~/Melon Harness.
    var defaultWorkspaceDisplayPath: String {
        defaultWorkspaceProject.displayPath
    }

    func isDefaultWorkspace(_ project: Project?) -> Bool {
        guard let project else { return true }
        return project.id == AppModel.defaultWorkspaceID
    }

    /// Working folder of any chat: its project, or the default workspace.
    func workspace(for thread: ChatThread?) -> Project {
        var base: Project
        if let projectID = thread?.projectID, let project = projects.first(where: { $0.id == projectID }) {
            base = project
        } else {
            base = defaultWorkspaceProject
        }
        if let worktree = thread?.worktreePath?.trimmingCharacters(in: .whitespacesAndNewlines), !worktree.isEmpty {
            base.path = worktree
        }
        return base
    }

    // MARK: - Init

    init() {
        let options = LaunchOptions.current
        LogService.shared.installGlobalHandlers()
        LogService.shared.info("Запуск Melon Harness \(CoreManifest.appVersion) · store=\(options.storeDirectory?.path ?? "default")")
        let store = Store(directory: options.storeDirectory)
        let secrets = SecretStore(directory: store.directory)
        var persisted = store.load()
        secrets.hydrate(config: &persisted.config)
        self.store = store
        self.secrets = secrets
        self.im = IMService(directory: store.directory)
        self.mcp = MCPService(directory: store.directory)
        self.teamTasks = TeamTaskService(directory: store.directory)
        self.schedules = ScheduleService(directory: store.directory)
        self.coreUpdates = CoreUpdateService(directory: store.directory)
        self.appUpdates = AppUpdateService()
        self.account = MelonAccountService(directory: store.directory)
        var loadedConfig = persisted.config
        let migratedProviders = AppModel.migrateProviderConfiguration(&loadedConfig)
        self.config = loadedConfig
        self.projects = persisted.state.projects
        var repairedInterruptedRun = false
        self.threads = persisted.state.threads.map { thread in
            var updated = thread
            updated.messages = AppModel.mergeAssistantRuns(thread.messages)
            if AppModel.repairInterruptedRun(&updated) { repairedInterruptedRun = true }
            // At launch no agent is running: a task left in progress by an
            // earlier session is not being worked on, so show it as pending.
            updated.todos = AppModel.settleIdleTodos(updated.todos)
            return updated
        }
        self.selectedProjectID = persisted.state.selectedProjectID
        self.selectedThreadID = persisted.state.selectedThreadID
        self.subagentRuns = (persisted.state.subagentRuns ?? []).map { run in
            var updated = run
            if updated.status == .running {
                updated.status = .cancelled
                updated.errorNotice = "Приложение было закрыто до завершения."
                updated.finishedAt = updated.finishedAt ?? Date()
            }
            return updated
        }
        let restoredSessions = (persisted.state.terminalSessions ?? []).map { info -> TerminalSessionInfo in
            guard info.directory == AppModel.legacyDefaultWorkspacePath else { return info }
            var updated = info
            updated.directory = AppModel.defaultWorkspaceDirectory.path
            return updated
        }
        self.pty.restore(restoredSessions)
        self.pty.onSessionsChanged = { [weak self] in self?.save() }

        if config.userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fullName = NSFullUserName()
            config.userName = fullName.isEmpty ? "друг" : fullName
        }
        if config.models.isEmpty { config.models = ModelInfo.fallback }
        if let pid = selectedProjectID, !projects.contains(where: { $0.id == pid }) {
            selectedProjectID = nil
        }
        if let tid = selectedThreadID, let thread = threads.first(where: { $0.id == tid }) {
            selectedThreadID = thread.id
            selectedProjectID = thread.projectID
        } else {
            selectedThreadID = nil
        }
        if let pid = selectedProjectID, !projects.contains(where: { $0.id == pid }) {
            selectedProjectID = nil
            selectedThreadID = nil
        }
        // Chats start read: existing chats on upgrade and the chat opened at
        // launch are not new; answers finished after this point are unread.
        let readBaseline = Date()
        for index in threads.indices where threads[index].lastReadAt == nil {
            threads[index].lastReadAt = readBaseline
        }
        if let tid = selectedThreadID, let index = threads.firstIndex(where: { $0.id == tid }) {
            threads[index].lastReadAt = readBaseline
        }

        L10n.language = config.language
        connectionState = config.apiKey.isEmpty ? .idle : .checking

        browser.screenshotDirectory = store.directory.appendingPathComponent("browser", isDirectory: true)
        browser.proxyAddress = config.browserProxy
        if let width = persisted.state.sidebarWidth {
            sidebarWidth = CGFloat(min(360, max(190, width)))
        }
        if let width = persisted.state.rightBarWidth {
            rightBarWidth = CGFloat(min(620, max(300, width)))
        }
        if let visible = persisted.state.historyVisible {
            historyVisible = visible
        }
        draft = activeThread?.draft ?? ""
        startupNotice = store.recoveryNotice
        startScheduleTimer()
        AppLifecycle.prepareForExit = { [weak self] in
            self?.shutdownForTermination()
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shutdownForTermination()
            }
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clearDockBadge()
                if let self, self.activePane == .chat, let tid = self.selectedThreadID {
                    self.markThreadRead(tid)
                }
            }
        }

        if !config.onboarded && !options.selfTest && !options.browserSelfTest && !options.demo && !options.demoEmpty && !options.demoAgents {
            showOnboarding = true
        }
        if options.demo || options.demoEmpty {
            applyDemo(empty: options.demoEmpty, projectPath: options.projectPath)
        }
        if options.demoAgents {
            applyAgentDemo()
        }
        if options.demo || options.demoEmpty || options.demoAgents || options.selfTest || options.browserSelfTest {
            // Demo and self-test launches show the main UI without the sign-in gate.
            authPhase = .signedIn
        }
        if options.demoQuestion {
            pendingQuestion = UserQuestionPrompt(items: [
                UserQuestionItem(
                    id: "q1",
                    header: "Тип проекта",
                    question: "Какой проект хочешь создать?",
                    options: [
                        UserQuestionOption(
                            label: "Веб-приложение (React/Vite)",
                            detail: "Современный фронтенд: интерфейс, компоненты, стили, сборка."
                        ),
                        UserQuestionOption(
                            label: "Лендинг / сайт-визитка",
                            detail: "Статичная страница или сайт на HTML/CSS/JS — быстро и просто."
                        ),
                        UserQuestionOption(
                            label: "Telegram-бот / скрипт",
                            detail: "Бэкенд-логика на Python или Node.js: боты, автоматизация, утилиты."
                        ),
                        UserQuestionOption(
                            label: "API-сервер",
                            detail: "REST/GraphQL бэкенд с базой данных на Node.js или Python."
                        ),
                        UserQuestionOption(
                            label: "Игра / интерактивный проект",
                            detail: "Что-то с геймплеем: canvas, Phaser, Three.js."
                        ),
                        UserQuestionOption(
                            label: "Что-то другое / пока не знаю",
                            detail: "Опишу своими словами — подберём стек и идею."
                        )
                    ],
                    multiSelect: false
                ),
                UserQuestionItem(
                    id: "q2",
                    header: "Идея",
                    question: "Есть конкретная идея или тема?",
                    options: [],
                    multiSelect: false
                )
            ])
        }
        if options.demoThinking {
            streamingThreadID = threads.first?.id
        }
        if options.demoLongDraft {
            draft = (1...16).map { "\($0). " + String(repeating: "Длинный текст для проверки прокрутки композера. ", count: 2) }.joined(separator: "\n")
        }
        if options.demoQueue, let threadID = threads.first?.id {
            runningThreadID = threadID
            queuedPrompts = [
                QueuedPrompt(threadID: threadID, text: "Добавь ещё проверку форматирования и покажи результат."),
                QueuedPrompt(threadID: threadID, text: "И покажи краткий итог.")
            ]
        }
        if options.openIntegration {
            if let raw = options.settingsTab, let tab = SettingsTab(rawValue: raw) {
                openSettings(tab: tab)
            } else {
                openIntegration()
            }
        }
        if let rawPane = options.demoPane, let pane = MainPane(rawValue: rawPane) {
            activePane = pane
            if pane == .changes {
                changesRevision += 1
            }
            if pane == .terminal && activeProject != nil && !runSession.isRunning {
                // Leave the command idle; the terminal shows its Run/Setup pills.
            }
        }

        // Core metadata and update status are nested ObservableObjects; forward
        // their changes so every panel (plugins, compatibility, chat) refreshes.
        coreUpdatesCancellable = coreUpdates.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.objectWillChange.send()
            }
        }
        appUpdatesCancellable = appUpdates.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.objectWillChange.send()
            }
        }
        appUpdates.onAutomaticUpdate = { [weak self] version in
            self?.showToast("Доступно обновление \(version) · Настройки → Общие", kind: .info)
        }
        appUpdates.onBeforeExit = { [weak self] in
            self?.showSettings = false
            self?.showModelPicker = false
        }
        configureDSHFeatures()
        toastsCancellable = toasts.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.objectWillChange.send()
            }
        }

        JobManager.shared.onChange = { [weak self] in
            DispatchQueue.main.async {
                self?.jobsRevision &+= 1
            }
        }

        if repairedInterruptedRun { save() }
        if migratedProviders { save() }
        startupTask = Task { [weak self] in
            await self?.bootstrap(options: options)
        }
    }

    private func bootstrap(options: LaunchOptions) async {
        let demoLaunch = options.demo || options.demoEmpty || options.demoAgents || demoMode
        if options.selfTest || options.browserSelfTest || demoLaunch {
            // Demo and self-test launches show the main UI without the sign-in gate.
            authPhase = .signedIn
            if options.skipAPIProbe || demoMode { return }
            if !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await refreshModels(silent: true)
            } else {
                connectionState = .idle
            }
            return
        }
        await restoreAccountSession()
        startAppUpdateTimer()
        Task { [weak self] in
            await self?.appUpdates.check(manual: false)
        }
        Task { [weak self] in
            await self?.resumeInterruptedIfEnabled()
        }
        if !config.providers.isEmpty {
            Task { [weak self] in
                await self?.refreshProvidersMissingModels()
            }
        }
    }

    // MARK: - Derived state

    var activeThreadIndex: Int? {
        guard let id = selectedThreadID else { return nil }
        return threads.firstIndex(where: { $0.id == id })
    }

    var activeThread: ChatThread? {
        guard let index = activeThreadIndex else { return nil }
        return threads[index]
    }

    /// Working scope of the window: the selected project, or the default
    /// workspace folder when chats without a project are open.
    var activeProject: Project? {
        selectedProject ?? defaultWorkspaceProject
    }

    var activeWorkspace: Project {
        activeProject ?? defaultWorkspaceProject
    }

    var threadsForSelectedProject: [ChatThread] {
        threads
            .filter { $0.projectID == selectedProjectID && !$0.archived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Archived chats of the current scope (default workspace or the open project).
    var archivedThreadsForSelectedProject: [ChatThread] {
        threads
            .filter { $0.projectID == selectedProjectID && $0.archived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Subagent runs of a chat: running first, then newest first.
    func subagents(for threadID: UUID?) -> [SubagentRun] {
        guard let threadID else { return [] }
        return subagentRuns
            .filter { $0.parentThreadID == threadID }
            .sorted { lhs, rhs in
                let lhsRunning = lhs.status == .running
                let rhsRunning = rhs.status == .running
                if lhsRunning != rhsRunning { return lhsRunning }
                return lhs.startedAt > rhs.startedAt
            }
    }

    /// Background bash jobs for the top-bar chips; reading jobsRevision makes
    /// the caller follow JobManager changes.
    var backgroundJobs: [JobSnapshot] {
        _ = jobsRevision
        return JobManager.shared.snapshots(outputLimit: 0)
    }

    func jobSnapshot(_ jobID: String) -> JobSnapshot? {
        _ = jobsRevision
        return JobManager.shared.snapshot(jobID: jobID, outputLimit: 12_000)
    }

    func killBackgroundJob(_ jobID: String) {
        let text = JobManager.shared.kill(jobID: jobID, reason: "Остановлено пользователем")
        if text.hasPrefix("Ошибка") { showToast(text, kind: .error) }
        jobsRevision &+= 1
    }

    /// Removes finished background jobs from the top bar list; running jobs stay.
    func clearFinishedJobs() {
        JobManager.shared.clearFinished()
        jobsRevision &+= 1
    }

    /// Marks every still-running subagent run as cancelled (Stop pressed or
    /// the parent run ended before the subagent finished).
    func cancelRunningSubagents() {
        var changed = false
        for (_, task) in subagentTasks { task.cancel() }
        subagentTasks.removeAll()
        for index in subagentRuns.indices where subagentRuns[index].status == .running {
            subagentRuns[index].status = .cancelled
            subagentRuns[index].finishedAt = Date()
            subagentRuns[index].errorNotice = "Остановлено пользователем."
            changed = true
        }
        if changed { subagentRevision += 1 }
    }

    var currentModelID: String {
        currentModelSelection.modelID
    }

    /// Context window usage of the active chat in percent (0...100).
    var contextUsagePercent: Int {
        let window = effectiveContextWindow(for: currentModelSelection)
        let used = activeThread?.messages.last(where: { $0.role == .assistant && $0.usage != nil })?.usage?.promptTokens ?? 0
        guard window > 0 else { return 0 }
        return min(100, max(0, Int((Double(used) / Double(window)) * 100)))
    }

    var currentModel: ModelInfo {
        modelInfo(for: currentModelSelection)
    }

    var selectedRightTab: RightTab? {
        guard let id = selectedRightTabID else { return nil }
        return rightTabs.first(where: { $0.id == id })
    }

    var selectedRightTabKind: RightTabKind? {
        selectedRightTab?.kind
    }

    /// Name shown in the sidebar header: the signed-in account's name
    /// (melon.su), or the local user name when there is no account.
    var displayName: String {
        if let user = accountSession?.user {
            let accountName = user.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !accountName.isEmpty { return accountName }
            let username = user.username.trimmingCharacters(in: .whitespacesAndNewlines)
            if !username.isEmpty { return username }
        }
        let raw = config.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "друг" }
        return Formatting.firstName(from: raw)
    }

    /// The sidebar represents the account's Free quota, never the context of a chat.
    var headerRemainingPercent: Int? { bonusStatus?.limitRemainingPercent }
    var headerSpentPercent: Double { bonusStatus?.limitSpentPercent ?? 0 }
    var headerRemainingLabel: String { bonusStatus?.limitLabel ?? "—" }
    var headerRemainingHelp: String {
        bonusStatus?.limitHelp ?? "Нет данных о дневном лимите Free-моделей"
    }

    var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !composerAttachments.isEmpty
    }

    var totalTokensInHistory: Int {
        threads.reduce(0) { $0 + ($1.totalUsage?.total ?? 0) }
    }

    var totalRequestsInHistory: Int {
        threads.reduce(0) { partial, thread in
            partial + thread.messages.filter { $0.role == .assistant && !$0.isError && $0.usage != nil }.count
        }
    }

    var changesTaskKey: String {
        "\(selectedProjectID?.uuidString ?? "none")-\(changesRevision)-\(filesRevision)"
    }

    var filesTaskKey: String {
        "\(selectedProjectID?.uuidString ?? "none")-\(filesRevision)"
    }

    // MARK: - Persistence

    func save() {
        browser.proxyAddress = config.browserProxy
        if isMelonProviderActive && !config.apiKey.isEmpty {
            config.melonAPIKey = config.apiKey
        }
        // API keys live in the macOS Keychain; the JSON file keeps only
        // non-secret settings, and a failed Keychain write leaves the key in place.
        var persistedConfig = config
        secrets.redact(config: &persistedConfig)
        let data = PersistedData(
            config: persistedConfig,
            state: StoredState(
                projects: projects,
                threads: threads,
                selectedProjectID: selectedProjectID,
                selectedThreadID: selectedThreadID,
                sidebarWidth: Double(sidebarWidth),
                rightBarWidth: Double(rightBarWidth),
                historyVisible: historyVisible,
                subagentRuns: subagentRuns.isEmpty ? nil : subagentRuns,
                terminalSessions: pty.sessions.isEmpty ? nil : pty.sessionInfos
            )
        )
        store.save(data)
    }

    func showToast(_ text: String, kind: ToastKind = .info) {
        toasts.show(text, kind: kind)
    }

    // MARK: - Navigation actions

    func openSettings(tab: SettingsTab = .account) {
        settingsTab = tab
        showSettings = true
    }

    func closeSettings() {
        showSettings = false
    }

    func completeOnboarding() {
        config.onboarded = true
        showOnboarding = false
        save()
    }

    func openHotkeys() {
        showHotkeys = true
    }

    func openIntegration() {
        openSettings(tab: .general)
    }

    func openInBrowser(_ url: URL) {
        activePane = .browser
        openRightTab(.browser)
        browser.load(url: url)
    }

    func openInBrowserString(_ string: String) {
        activePane = .browser
        openRightTab(.browser)
        browser.load(string)
    }

    func openExternal(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Projects

    func openProjectPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Открыть"
        panel.message = "Выберите папку проекта для Melon Harness"
        panel.directoryURL = selectedProject?.url ?? defaultWorkspaceURL
        if panel.runModal() == .OK, let url = panel.url {
            addProject(at: url)
        }
    }

    func addProject(at rawURL: URL, select: Bool = true) {
        let url = rawURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            showToast("Папка не найдена", kind: .error)
            return
        }
        if let existing = projects.first(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == url.path }) {
            if select { selectProject(existing.id) }
            return
        }
        var project = Project(
            name: url.lastPathComponent.isEmpty ? "Проект" : url.lastPathComponent,
            path: url.path,
            runCommand: RunCommandSuggester.suggest(at: url) ?? "",
            createdAt: Date(),
            lastOpenedAt: Date()
        )
        if project.runCommand.isEmpty { project.runCommand = "" }
        projects.append(project)
        if select {
            selectedProjectID = project.id
            selectedThreadID = nil
            loadDraftForSelection()
            activePane = .chat
            changes.reset()
            changesRevision += 1
            filesRevision += 1
        }
        save()
        showToast("Проект «\(project.name)» открыт", kind: .success)
    }

    func selectProject(_ id: UUID?) {
        mcp.closeAll()
        LSPService.closeAll()
        if runSession.isRunning { runSession.stop() }
        selectedProjectID = id
        if id == nil {
            ensureDefaultWorkspace()
        }
        if let id, let index = projects.firstIndex(where: { $0.id == id }) {
            projects[index].lastOpenedAt = Date()
            if projects[index].runCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                projects[index].runCommand = RunCommandSuggester.suggest(at: projects[index].url) ?? ""
            }
        }
        let candidates = threads.filter { $0.projectID == id }.sorted { $0.updatedAt > $1.updatedAt }
        selectedThreadID = candidates.first?.id
        if let tid = selectedThreadID { markThreadRead(tid) }
        loadDraftForSelection()
        activePane = .chat
        changes.reset()
        changesRevision += 1
        filesRevision += 1
        save()
    }

    func removeProject(_ id: UUID) {
        mcp.closeAll()
        LSPService.closeAll()
        if runSession.isRunning { runSession.stop() }
        for index in threads.indices where threads[index].projectID == id {
            threads[index].projectID = nil
        }
        projects.removeAll { $0.id == id }
        if selectedProjectID == id {
            selectedProjectID = nil
            selectedThreadID = nil
            activePane = .chat
        }
        if let target = pendingDeleteThreadID, !threads.contains(where: { $0.id == target }) {
            pendingDeleteThreadID = nil
        }
        loadDraftForSelection()
        changes.reset()
        changesRevision += 1
        filesRevision += 1
        save()
    }

    // MARK: - Threads

    /// New chat always starts in the default workspace; a chat inside a project
    /// is created from the project's hover button.
    func newChat() {
        newDefaultWorkspaceChat()
    }

    /// New chat in the default workspace (no project): the «ЧАТЫ» section's
    /// button must not put the chat inside the currently selected project.
    func newDefaultWorkspaceChat() {
        storeCurrentComposerAttachments()
        activePane = .chat
        selectedProjectID = nil
        selectedThreadID = nil
        ensureDefaultWorkspace()
        loadDraftForSelection()
        composerFocusTick += 1
        save()
    }

    /// New chat inside the given project.
    func newChat(in project: Project) {
        storeCurrentComposerAttachments()
        activePane = .chat
        selectedProjectID = project.id
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index].lastOpenedAt = Date()
        }
        selectedThreadID = nil
        loadDraftForSelection()
        composerFocusTick += 1
        save()
    }

    func selectThread(_ id: UUID) {
        guard let thread = threads.first(where: { $0.id == id }) else { return }
        storeCurrentComposerAttachments()
        selectedThreadID = thread.id
        selectedProjectID = thread.projectID
        markThreadRead(thread.id)
        loadDraftForSelection()
        withAnimation(reduceMotionEnabled ? nil : .easeInOut(duration: 0.2)) {
            activePane = .chat
        }
        if isPluginEnabled(.changes) { changesRevision += 1 }
        save()
    }

    func deleteThread(_ id: UUID) {
        queuedPrompts.removeAll { $0.threadID == id }
        if runningThreadID == id && isAgentRunning { stopAgent() }
        threads.removeAll { $0.id == id }
        if selectedThreadID == id {
            selectedThreadID = threadsForSelectedProject.first?.id
        }
        if pendingDeleteThreadID == id { pendingDeleteThreadID = nil }
        loadDraftForSelection()
        save()
    }

    /// Moves a chat to the archive or brings it back to the active list.
    func archiveThread(_ id: UUID, archived: Bool = true) {
        guard let index = threads.firstIndex(where: { $0.id == id }) else { return }
        guard threads[index].archived != archived else { return }
        threads[index].isArchived = archived ? true : nil
        if archived, selectedThreadID == id {
            selectedThreadID = threadsForSelectedProject.first?.id
            loadDraftForSelection()
        }
        save()
        showToast(archived ? "Чат в архиве" : "Чат возвращён из архива", kind: archived ? .info : .success)
    }

    func renameThread(_ id: UUID, to rawTitle: String) {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        threads[index].title = title
        threads[index].updatedAt = Date()
        save()
    }

    /// Duplicates a chat (fork) with its messages, keeping the project.
    func forkThread(_ id: UUID) {
        guard let source = threads.first(where: { $0.id == id }) else { return }
        var copy = source
        copy.id = UUID()
        copy.title = source.title + " (копия)"
        copy.isArchived = nil
        copy.draft = nil
        copy.createdAt = Date()
        copy.updatedAt = Date()
        copy.lastReadAt = Date()
        copy.messages = source.messages.map { message in
            var duplicate = message
            duplicate.id = UUID()
            return duplicate
        }
        threads.insert(copy, at: 0)
        selectedThreadID = copy.id
        selectedProjectID = copy.projectID
        applyDraft("")
        activePane = .chat
        bumpScroll(copy.id)
        save()
        showToast("Чат скопирован", kind: .success)
    }

    /// Saves the selected chat (messages, todos, draft) as a JSON file.
    func exportThread(_ id: UUID?) {
        guard let id, let thread = threads.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        panel.title = "Экспорт чата"
        let base = Formatting.cleanOneLine(thread.title)
        let name = Formatting.truncated(base.isEmpty ? "chat" : base, limit: 40)
            .replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = name + ".json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(thread)
            try data.write(to: url, options: .atomic)
            showToast("Чат экспортирован: \(url.lastPathComponent)", kind: .success)
        } catch {
            showToast("Не удалось экспортировать чат: \(Formatting.errorText(error))", kind: .error)
        }
    }

    /// Imports a chat exported as JSON as a new chat of this Mac.
    func importThread() {
        let panel = NSOpenPanel()
        panel.title = "Импорт чата"
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            guard size <= 10_000_000 else {
                showToast("Файл чата больше 10 МБ", kind: .error)
                return
            }
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var imported = try decoder.decode(ChatThread.self, from: data)
            imported.id = UUID()
            imported.isArchived = nil
            if let projectID = imported.projectID, !projects.contains(where: { $0.id == projectID }) {
                imported.projectID = nil
            }
            imported.updatedAt = Date()
            imported.lastReadAt = Date()
            threads.insert(imported, at: 0)
            selectedProjectID = imported.projectID
            selectedThreadID = imported.id
            activePane = .chat
            loadDraftForSelection()
            changesRevision += 1
            save()
            showToast("Чат «\(imported.title)» импортирован", kind: .success)
        } catch {
            showToast("Не удалось импортировать чат: \(Formatting.errorText(error))", kind: .error)
        }
    }

    func clearActiveThread() {
        guard let index = activeThreadIndex else { return }
        let threadID = threads[index].id
        if runningThreadID == threadID && isAgentRunning { stopAgent() }
        queuedPrompts.removeAll { $0.threadID == threadID }
        threads[index].messages = []
        threads[index].title = "Новый чат"
        threads[index].todos = nil
        threads[index].presentedFiles = nil
        threads[index].diffAdded = nil
        threads[index].diffRemoved = nil
        threads[index].totalUsage = nil
        threads[index].draft = nil
        // A cleared chat is a fresh conversation: stale compression state,
        // goal and plan approval must not leak into the next messages.
        threads[index].compactedCount = nil
        threads[index].summary = nil
        threads[index].goal = nil
        threads[index].goalDone = nil
        threads[index].planApproved = nil
        threads[index].updatedAt = Date()
        composerAttachments = []
        applyDraft("")
        bumpScroll(threadID)
        save()
    }

    func requestComposerFocus() {
        composerFocusTick += 1
    }

    /// Queued messages that belong to the open chat (shown above the composer).
    var queuedPromptsForSelected: [QueuedPrompt] {
        queuedPrompts.filter { ($0.threadID ?? runningThreadID) == selectedThreadID }
    }

    private func appendQueuedPrompt(threadID: UUID?, text: String, attachments: [ChatAttachment]? = nil) {
        queuedPrompts.append(QueuedPrompt(threadID: threadID, text: text, attachments: attachments))
    }

    /// Takes one queued message back into the composer for editing.
    func editQueuedPrompt(_ id: UUID) {
        guard let item = queuedPrompts.first(where: { $0.id == id }) else { return }
        queuedPrompts.removeAll { $0.id == id }
        composerAttachments = item.attachments ?? []
        draft = item.text
        composerFocusTick += 1
        save()
    }

    /// Removes one queued message without sending it.
    func removeQueuedPrompt(_ id: UUID) {
        queuedPrompts.removeAll { $0.id == id }
        save()
    }

    /// Takes the first queued message of the open chat back into the composer.
    func editQueuedPrompt() {
        guard let first = queuedPromptsForSelected.first else { return }
        editQueuedPrompt(first.id)
    }

    /// Removes the first queued message of the open chat.
    func removeQueuedPrompt() {
        guard let first = queuedPromptsForSelected.first else { return }
        removeQueuedPrompt(first.id)
    }

    func fillDraft(_ text: String) {
        applyDraft(text)
        requestComposerFocus()
    }

    // MARK: - Drafts, scroll & lifecycle

    private var draftScopeKey: String { selectedProjectID?.uuidString ?? "default" }

    private func storeDraft(_ text: String) {
        if let index = activeThreadIndex {
            let value: String? = text.isEmpty ? nil : text
            if threads[index].draft != value { threads[index].draft = value }
        } else {
            if text.isEmpty {
                newChatDrafts.removeValue(forKey: draftScopeKey)
            } else {
                newChatDrafts[draftScopeKey] = text
            }
        }
    }

    func applyDraft(_ text: String) {
        isApplyingDraft = true
        draft = text
        isApplyingDraft = false
    }

    func loadDraftForSelection() {
        applyDraft(activeThread?.draft ?? newChatDrafts[draftScopeKey] ?? "")
        isApplyingDraft = true
        composerAttachments = activeThread?.draftAttachments ?? []
        isApplyingDraft = false
    }

    private func storeCurrentComposerAttachments() {
        guard let index = activeThreadIndex else { return }
        threads[index].draftAttachments = composerAttachments.isEmpty ? nil : composerAttachments
    }

    // MARK: - Composer attachments

    func addComposerAttachments(paths: [String]) {
        let fm = FileManager.default
        for raw in paths {
            let path = (raw as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path).standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            if composerAttachments.contains(where: { $0.path == url.path }) { continue }
            if composerAttachments.count >= 8 {
                showToast("Максимум 8 вложений к сообщению", kind: .info)
                break
            }
            let size = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
            let ext = url.pathExtension.lowercased()
            let kind: String
            if ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"].contains(ext) {
                kind = "image"
            } else if ["txt", "md", "markdown", "swift", "json", "yaml", "yml", "js", "ts", "tsx", "jsx", "py", "html", "css", "sh", "zsh", "xml", "csv", "log", "toml", "ini", "sql"].contains(ext) {
                kind = "text"
            } else {
                kind = "file"
            }
            composerAttachments.append(ChatAttachment(name: url.lastPathComponent, path: url.path, size: size, kind: kind))
        }
    }

    /// Pastes images from a pasteboard into the composer: copied image files
    /// attach as they are, raw image data (screenshots, «Copy image», Preview
    /// and browser copies) is saved as PNG in the app folder first. Returns
    /// true when at least one image was attached.
    @discardableResult
    func pasteComposerAttachments(from pasteboard: NSPasteboard = .general) -> Bool {
        let fm = FileManager.default
        let imageExtensions = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp"]
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [NSPasteboard.ReadingOptionKey.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            let images = urls.filter { url in
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return false }
                if imageExtensions.contains(url.pathExtension.lowercased()) { return true }
                if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
                    return type.conforms(to: .image)
                }
                return false
            }
            if !images.isEmpty {
                let before = composerAttachments.count
                addComposerAttachments(paths: images.map(\.path))
                if composerAttachments.count > before { return true }
            }
        }
        if composerAttachments.count >= 8 {
            showToast("Максимум 8 вложений к сообщению", kind: .info)
            return false
        }
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return saveComposerImageData(png, fileExtension: "png")
        }
        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty,
           let bitmap = NSBitmapImageRep(data: tiff),
           let png = bitmap.representation(using: .png, properties: [:]) {
            return saveComposerImageData(png, fileExtension: "png")
        }
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiff),
           let png = bitmap.representation(using: .png, properties: [:]) {
            return saveComposerImageData(png, fileExtension: "png")
        }
        return false
    }

    /// Writes pasted image data into the app folder and attaches the file.
    @discardableResult
    func saveComposerImageData(_ data: Data, fileExtension: String) -> Bool {
        guard !data.isEmpty else { return false }
        let fm = FileManager.default
        let directory = dataDirectory.appendingPathComponent("composer", isDirectory: true)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let suffix = UUID().uuidString.prefix(4).lowercased()
            let name = "clipboard-\(stamp)-\(suffix).\(fileExtension)"
            let url = directory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            let before = composerAttachments.count
            addComposerAttachments(paths: [url.path])
            return composerAttachments.count > before
        } catch {
            showToast("Не удалось сохранить картинку из буфера: \(Formatting.errorText(error))", kind: .error)
            return false
        }
    }

    func removeComposerAttachment(_ id: UUID) {
        composerAttachments.removeAll { $0.id == id }
    }

    func clearComposerAttachments() {
        composerAttachments = []
    }

    func pickComposerAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Добавить файлы"
        panel.prompt = "Добавить"
        if panel.runModal() == .OK {
            addComposerAttachments(paths: panel.urls.map(\.path))
        }
    }

    func pickComposerPhotos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        panel.title = "Добавить фото"
        panel.prompt = "Добавить"
        if panel.runModal() == .OK {
            addComposerAttachments(paths: panel.urls.map(\.path))
        }
    }

    func setLanguage(_ language: AppLanguage) {
        config.language = language
        L10n.language = language
        L10n.apply(language)
        save()
        showToast(language == .ru ? "Язык: русский. Перезапустите приложение, чтобы применить." : "Language: English. Restart the app to apply.", kind: .info)
    }

    /// Chats can mute banners individually; the global switch still applies.
    func notificationsEnabled(for thread: ChatThread?) -> Bool {
        guard config.notificationsEnabled else { return false }
        return thread?.muted != true
    }

    func toggleMuted(_ threadID: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[index].muted = threads[index].muted == true ? nil : true
        threads[index].updatedAt = Date()
        save()
        showToast(threads[index].muted == true ? "Уведомления по чату выключены" : "Уведомления по чату включены", kind: .info)
    }

    func notifyAgentFinished(threadID: UUID) {
        let thread = threads.first(where: { $0.id == threadID })
        guard notificationsEnabled(for: thread) else { return }
        let options = LaunchOptions.current
        guard !options.selfTest && !options.browserSelfTest else { return }
        if let app = NSApp, app.isActive { return }
        let failed = thread?.messages.last(where: { $0.role == .assistant })?.isError == true
        NotificationService.post(
            title: failed ? "Melon Harness — ошибка" : "Melon Harness — готово",
            body: failed ? NotificationService.errorBody(thread: thread) : NotificationService.finishBody(thread: thread)
        )
        addDockBadge()
    }

    /// Dock badge counts banners posted while the app was in the background.
    func addDockBadge() {
        dockBadgeCount += 1
        if NSApp != nil {
            NSApp.dockTile.badgeLabel = "\(dockBadgeCount)"
        }
    }

    func clearDockBadge() {
        dockBadgeCount = 0
        if NSApp != nil {
            NSApp.dockTile.badgeLabel = nil
        }
    }

    /// New answers in chats the user has not opened yet (rail chat badge).
    var unreadMessageCount: Int {
        threads.filter { !$0.archived }.reduce(0) { $0 + $1.unreadCount }
    }

    /// Rail chat badge text: unread answers, «9+» when there are many, nil
    /// when every chat is read.
    var unreadChatBadge: String? {
        let count = unreadMessageCount
        guard count > 0 else { return nil }
        return count > 9 ? "9+" : "\(count)"
    }

    /// Marks a chat as read: answers that finish later become unread again.
    func markThreadRead(_ threadID: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[index].lastReadAt = Date()
        threads[index].markedUnread = nil
    }

    /// Marks a chat read only when the user is looking at it: the chat pane
    /// is open on this chat and the app is active (self-tests count as active).
    func markThreadReadIfVisible(_ threadID: UUID) {
        guard selectedThreadID == threadID, activePane == .chat else { return }
        let options = LaunchOptions.current
        if let app = NSApp, !app.isActive, !options.selfTest, !options.browserSelfTest { return }
        markThreadRead(threadID)
    }

    func bumpScroll(_ threadID: UUID?) {
        scrollThreadID = threadID
        scrollTick += 1
    }

    /// Opens a chat and scrolls to a message found by search.
    func openMessage(threadID: UUID, messageID: UUID) {
        selectThread(threadID)
        activePane = .chat
        scrollMessageID = messageID
        scrollTick += 1
    }

    struct MessageSearchResult: Identifiable, Equatable {
        var id: UUID { messageID }
        let threadID: UUID
        let messageID: UUID
        let threadTitle: String
        let snippet: String
        let date: Date
    }

    /// Errors that mean the daily token limit or balance is exhausted: the
    /// error card offers «Чек Ин» right there.
    func isQuotaError(_ text: String) -> Bool {
        let lower = text.lowercased()
        let hints = ["402", "insufficient", "quota", "balance", "payment required", "недостаточно токенов", "лимит токенов", "daily limit", "token limit", "лимит исчерпан"]
        return hints.contains { lower.contains($0) }
    }

    /// Opens a file of the active workspace in the «Файлы» panel.
    func openFileInFilesPanel(_ path: String) {
        filesOpenPath = path
        filesOpenTick += 1
        openRightTab(.files)
    }

    func requestDeleteThread(_ id: UUID?) {
        guard let id else { return }
        pendingDeleteThreadID = id
    }

    func deletePendingThread() {
        guard let id = pendingDeleteThreadID else { return }
        pendingDeleteThreadID = nil
        deleteThread(id)
    }

    /// Stops running processes, flushes the store and clears run state before
    /// the app exits, so background jobs do not outlive it.
    func shutdownForTermination() {
        LogService.shared.info("Завершение работы")
        quotaRefreshTask?.cancel()
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        appUpdateTimer?.invalidate()
        appUpdateTimer = nil
        // A run cut off by quitting gets an explicit «Запрос прерван» card on
        // the next launch instead of a silently unfinished answer.
        if isAgentRunning, let running = runningThreadID,
           let index = threads.firstIndex(where: { $0.id == running }) {
            AppModel.repairInterruptedRun(&threads[index], finishedAt: Date())
        }
        streamTask?.cancel()
        streamTask = nil
        isAgentRunning = false
        isStreaming = false
        streamingThreadID = nil
        runningThreadID = nil
        isAgentPaused = false
        agentPausedAt = nil
        queuedPrompts.removeAll()
        pausedStreamEvents.removeAll()
        pauseFlushHandler = nil
        cancelRunningSubagents()
        skipPendingQuestion()
        runSession.terminateForExit()
        pty.terminateForExit()
        mcp.closeAll()
        LSPService.closeAll()
        JobManager.shared.terminateAll()
        storeDraft(draft)
        save()
        store.flush()
    }

    // MARK: - Schedules

    /// Checks GitHub Releases for a new app build shortly after launch and then
    /// once an hour; `check(manual: false)` itself throttles to one network call an hour.
    func startAppUpdateTimer() {
        appUpdateTimer?.invalidate()
        let timer = Timer(timeInterval: AppUpdateService.periodicCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.appUpdates.check(manual: false)
            }
        }
        timer.tolerance = 60
        appUpdateTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func installAppUpdate() {
        Task { [weak self] in
            await self?.appUpdates.install()
        }
    }

    /// Interval schedules are checked while the app is open; a due prompt
    /// starts its own new chat in the selected project or default workspace.
    func startScheduleTimer() {
        scheduleTimer?.invalidate()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.runDueSchedules()
            }
        }
        scheduleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func runDueSchedules() {
        guard !isAgentRunning else { return }
        guard hasCredentials(for: defaultModelSelection) else { return }
        guard let due = try? schedules.due(), let item = due.first else { return }
        do {
            _ = try schedules.markRun(id: item.id)
        } catch {
            return
        }
        if let projectID = item.projectID, let project = projects.first(where: { $0.id == projectID }) {
            newChat(in: project)
        } else {
            newDefaultWorkspaceChat()
        }
        draft = item.prompt
        send()
        if isAgentRunning {
            showToast("Расписание «\(item.title)» запущено", kind: .info)
        }
    }

    func makeTitle(from text: String) -> String {
        let oneLine = Formatting.cleanOneLine(text)
        if oneLine.isEmpty { return "Новый чат" }
        return Formatting.truncated(oneLine, limit: 46)
    }

    // MARK: - Models

    func openModelPicker(setsDefault: Bool) {
        modelPickerSetsDefault = setsDefault
        showModelPicker = true
    }

    func chooseModel(_ rawID: String, providerID: UUID? = nil) {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        let provider = resolvedProviderID(providerID, modelID: id)
        if modelPickerSetsDefault || activeThreadIndex == nil {
            config.selectedModel = id
            config.selectedProviderID = provider
        } else if let index = activeThreadIndex {
            threads[index].modelID = id
            threads[index].modelProviderID = provider
            threads[index].updatedAt = Date()
        }
        showModelPicker = false
        save()
    }

    func setToolsEnabled(_ enabled: Bool) {
        config.toolsEnabled = enabled
        save()
    }

    func setReasoningEffort(_ effort: ReasoningEffort) {
        config.reasoningEffort = effort
        save()
    }

    func setPlanMode(_ enabled: Bool) {
        config.planMode = enabled
        if enabled, let index = activeThreadIndex {
            threads[index].planApproved = false
            threads[index].updatedAt = Date()
        }
        save()
    }

    func setAccessMode(_ mode: AccessMode) {
        config.accessMode = mode
        save()
        showToast("Доступ: \(mode.title)", kind: .info)
    }

    func toggleAgentPause() {
        guard isAgentRunning else { return }
        isAgentPaused.toggle()
        if isAgentPaused {
            agentPausedAt = Date()
            agentStatusText = "Пауза"
        } else {
            agentPausedAt = nil
            agentStatusText = "Melon думает…"
            pauseFlushHandler?()
        }
    }

    // MARK: - Melon API integration

    /// Base URL without trailing slashes for comparisons and requests.
    static func normalizedBaseURL(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    static func isValidBaseURL(_ raw: String) -> Bool {
        let value = normalizedBaseURL(raw)
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else { return false }
        return true
    }

    /// True while the chat gateway is the built-in Melon API. Account sync
    /// touches `apiKey` and bonus models only in this mode, so a custom
    /// provider key is never overwritten or cleared by the account.
    var isMelonProviderActive: Bool {
        Self.normalizedBaseURL(config.baseURL).lowercased()
            == Self.normalizedBaseURL(config.melonBaseURL).lowercased()
    }

    func makeClient() throws -> MelonClient {
        try MelonClient(baseURL: config.baseURL, apiKey: config.apiKey)
    }

    @discardableResult
    func saveIntegration(apiKey rawKey: String, baseURL rawBase: String) async -> ConnectionState {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            let state = ConnectionState.failed("Введите API-ключ Melon API.")
            connectionState = state
            showToast("Введите API-ключ Melon API", kind: .error)
            return state
        }
        let base = Self.normalizedBaseURL(rawBase)
        guard Self.isValidBaseURL(base) else {
            let state = ConnectionState.failed("Некорректный Base URL. Пример: https://api.melon.su/v1")
            connectionState = state
            showToast("Проверьте Base URL", kind: .error)
            return state
        }
        if isMelonProviderActive && !config.apiKey.isEmpty {
            config.melonAPIKey = config.apiKey
        }
        config.apiKey = key
        config.baseURL = base
        config.melonBaseURL = base
        config.melonAPIKey = key
        save()
        let state = await refreshModels(silent: false)
        if state.isConnected {
            config.onboarded = true
            save()
        }
        return state
    }

    func disconnectIntegration() {
        if isAgentRunning { stopAgent() }
        config.apiKey = ""
        config.onboarded = false
        connectionState = .idle
        save()
        showToast("Ключ Melon API удалён с этого Mac", kind: .info)
    }

    func testConnectionFromMenu() {
        if config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            openIntegration()
            showToast("Добавьте API-ключ Melon API", kind: .info)
            return
        }
        Task { [weak self] in
            await self?.refreshModels(silent: false)
        }
    }

    @discardableResult
    func refreshModels(silent: Bool) async -> ConnectionState {
        guard !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            connectionState = .idle
            return .idle
        }
        if isSyncingModels { return connectionState }
        isSyncingModels = true
        if !silent { connectionState = .checking }
        let started = CFAbsoluteTimeGetCurrent()
        do {
            let client = try makeClient()
            let fetched = try await client.fetchModels()
            let latency = max(0, Int((CFAbsoluteTimeGetCurrent() - started) * 1000))
            let newModels: [ModelInfo]
            let usingFallback: Bool
            if fetched.isEmpty {
                newModels = config.models.isEmpty ? ModelInfo.fallback : config.models
                usingFallback = true
            } else {
                newModels = fetched
                usingFallback = false
                config.lastModelsSync = Date()
            }
            config.models = newModels
            if config.selectedProviderID == nil, !newModels.contains(where: { $0.id == config.selectedModel }) {
                config.selectedModel = chooseDefaultModel(from: newModels)
            }
            isSyncingModels = false
            let state = ConnectionState.connected(count: newModels.count, latencyMs: latency, usingFallback: usingFallback)
            connectionState = state
            save()
            if !silent {
                let suffix = usingFallback ? " (каталог недоступен, используется базовый список)" : " · \(latency) мс"
                showToast("Melon API на связи · \(newModels.count) моделей\(suffix)", kind: .success)
            }
            return state
        } catch {
            isSyncingModels = false
            let message = Formatting.errorText(error)
            connectionState = .failed(message)
            if !silent {
                showToast("Melon API: \(Formatting.truncated(message, limit: 160))", kind: .error)
            }
            return .failed(message)
        }
    }

    func chooseDefaultModel(from models: [ModelInfo]) -> String {
        let ids = Set(models.map { $0.id })
        let current = config.selectedModel
        if ids.contains(current) { return current }
        let preferred = [
            "deepseek-v4.1-flash-1214",
            "deepseek-v4.1-flash-1017-fast",
            "deepseek-4.1-flash-1017",
            "claude-sonnet-5",
            "gpt-6-luna",
            "glm-5.3"
        ]
        for id in preferred where ids.contains(id) { return id }
        if let chat = models.first(where: { $0.isChatLikely }) { return chat.id }
        return models.first?.id ?? current
    }

    // MARK: - Sending

    func send() {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAttachments = !composerAttachments.isEmpty
        guard !text.isEmpty || hasAttachments else { return }
        if text == "/side" || text.hasPrefix("/side ") {
            let rest = String(text.dropFirst("/side".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            applyDraft("")
            startSideConversation(prompt: rest)
            return
        }
        if text == "/office" {
            applyDraft("")
            _ = handleOfficeCommand("/office")
            return
        }
        if text.hasPrefix("/office ") {
            let rest = String(text.dropFirst("/office".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            text = "Office-задача: \(rest)\nИспользуй инструменты office_read/document_convert/document_recalculate/document_render для файлов Word, Excel, PowerPoint и PDF; для PDF при необходимости используй системный Python с pypdf, если он доступен."
            applyDraft(text)
        }
        if text == "/goal" || text.hasPrefix("/goal ") {
            let rest = String(text.dropFirst("/goal".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            setGoal(rest)
            applyDraft(rest)
            if rest.isEmpty { return }
            text = rest
        }
        let selection = currentModelSelection
        guard hasCredentials(for: selection) else {
            if selection.providerID != nil {
                openSettings(tab: .providers)
                showToast("Укажите API-ключ провайдера", kind: .info)
            } else {
                openIntegration()
                showToast("Подключите Melon API или выберите модель провайдера", kind: .info)
            }
            return
        }
        let scope = draftScopeKey
        let titleSource = text.isEmpty ? (composerAttachments.first?.name ?? "Вложение") : text

        if isAgentRunning {
            if selectedThreadID == runningThreadID {
                // The visible chat is already running: append the follow-up to
                // the queue; it starts after the current answer finishes.
                appendQueuedPrompt(
                    threadID: selectedThreadID,
                    text: text,
                    attachments: composerAttachments.isEmpty ? nil : composerAttachments
                )
                composerAttachments = []
                applyDraft("")
                bumpScroll(selectedThreadID)
                showToast("Сообщение добавлено в очередь", kind: .info)
                return
            }
            // Another chat works in the background: queue this message for
            // the visible chat and start it as soon as the current run ends.
            if selectedThreadID == nil || activeThreadIndex == nil {
                var thread = ChatThread(title: makeTitle(from: titleSource), projectID: selectedProjectID, modelID: nil)
                thread.updatedAt = Date()
                thread.lastReadAt = Date()
                threads.insert(thread, at: 0)
                selectedThreadID = thread.id
                newChatDrafts.removeValue(forKey: scope)
            } else if let index = activeThreadIndex, threads[index].messages.isEmpty {
                threads[index].title = makeTitle(from: titleSource)
                threads[index].projectID = selectedProjectID
                threads[index].diffAdded = nil
                threads[index].diffRemoved = nil
            }
            if let index = activeThreadIndex {
                threads[index].isArchived = nil
                threads[index].draft = nil
                threads[index].updatedAt = Date()
                threads[index].lastReadAt = Date()
            }
            appendQueuedPrompt(
                threadID: selectedThreadID,
                text: text,
                attachments: composerAttachments.isEmpty ? nil : composerAttachments
            )
            composerAttachments = []
            applyDraft("")
            bumpScroll(selectedThreadID)
            activePane = .chat
            save()
            showToast("Сообщение добавлено в очередь", kind: .info)
            return
        }

        if selectedThreadID == nil || activeThreadIndex == nil {
            var thread = ChatThread(title: makeTitle(from: titleSource), projectID: selectedProjectID, modelID: nil)
            thread.updatedAt = Date()
            thread.lastReadAt = Date()
            threads.insert(thread, at: 0)
            selectedThreadID = thread.id
            newChatDrafts.removeValue(forKey: scope)
        } else if let index = activeThreadIndex, threads[index].messages.isEmpty {
            threads[index].title = makeTitle(from: titleSource)
            threads[index].projectID = selectedProjectID
            threads[index].diffAdded = nil
            threads[index].diffRemoved = nil
        }

        guard let index = activeThreadIndex else { return }
        // Writing to an archived chat brings it back to the active list.
        threads[index].isArchived = nil
        threads[index].lastReadAt = Date()
        threads[index].messages.append(ChatMessage(role: .user, text: text, attachments: composerAttachments.isEmpty ? nil : composerAttachments))
        threads[index].draft = nil
        threads[index].updatedAt = Date()
        composerAttachments = []
        applyDraft("")
        bumpScroll(threads[index].id)
        activePane = .chat
        save()
        startAgent()
    }

    func startAgent() {
        guard let threadID = selectedThreadID else { return }
        startAgent(for: threadID)
    }

    /// Starts the agent loop for a specific thread. Work keeps running in the
    /// background when the user switches to another chat.
    func startAgent(for threadID: UUID) {
        guard !isAgentRunning else { return }
        guard threads.contains(where: { $0.id == threadID }) else { return }
        runningThreadID = threadID
        isAgentRunning = true
        isStreaming = false
        streamingThreadID = nil
        isAgentPaused = false
        agentPausedAt = nil
        agentStatusText = "Melon думает…"
        agentToolCount = 0
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runAgentLoop(threadID: threadID)
        }
        streamTask = task
    }

    func stopAgent() {
        guard isAgentRunning else { return }
        // Follow-ups queued for the stopped chat are dropped; queued prompts
        // of other chats stay and start once this run finishes stopping.
        let stopThreadID = runningThreadID
        isStreaming = false
        streamingThreadID = nil
        runningThreadID = nil
        agentStatusText = "Останавливаю…"
        isAgentPaused = false
        agentPausedAt = nil
        if let stopThreadID {
            queuedPrompts.removeAll { $0.threadID == stopThreadID }
        }
        pausedStreamEvents.removeAll()
        pauseFlushHandler = nil
        cancelRunningSubagents()
        skipPendingQuestion()
        streamTask?.cancel()
    }

    /// Removes tool results and errored assistant messages left by a failed or
    /// stopped run; returns true when the last remaining message is a user one,
    /// so «Повторить» actually has a turn to retry.
    @discardableResult
    func trimFailedTail(threadID: UUID) -> Bool {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return false }
        while let last = threads[index].messages.last, last.role == .tool {
            threads[index].messages.removeLast()
        }
        while let last = threads[index].messages.last, last.role == .assistant, last.isError {
            threads[index].messages.removeLast()
        }
        return threads[index].messages.last?.role == .user
    }

    func retryLastTurn() {
        guard !isAgentRunning, let threadID = selectedThreadID else { return }
        let canRetry = trimFailedTail(threadID: threadID)
        bumpScroll(threadID)
        save()
        guard canRetry else { return }
        startAgent(for: threadID)
    }

    /// Continues a partial assistant answer after a disconnected stream without
    /// discarding the text/reasoning that was already received.
    func continueLastTurn() {
        guard !isAgentRunning, let threadID = selectedThreadID,
              let index = threads.firstIndex(where: { $0.id == threadID }),
              let message = threads[index].messages.last,
              message.role == .assistant, message.isError,
              !(message.text.isEmpty && (message.reasoning ?? "").isEmpty) else { return }
        threads[index].messages[threads[index].messages.count - 1].isError = false
        threads[index].messages[threads[index].messages.count - 1].errorNotice = nil
        threads[index].messages[threads[index].messages.count - 1].finishedAt = nil
        threads[index].updatedAt = Date()
        continuationThreadID = threadID
        bumpScroll(threadID)
        save()
        startAgent(for: threadID)
    }

    func dismissStartupNotice() {
        startupNotice = nil
    }

    // MARK: - Run

    func runButtonPressed() {
        if runSession.isRunning {
            runSession.stop()
            return
        }
        let project = activeWorkspace
        if project.runCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let suggestion = RunCommandSuggester.suggest(at: project.url), !suggestion.isEmpty {
                setRunCommand(suggestion, for: project.id)
            } else {
                showRunPopover = true
                return
            }
        }
        startRun()
    }

    func startRun() {
        let project = activeWorkspace
        let topCommand = project.runCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topCommand.isEmpty else {
            showRunPopover = true
            return
        }
        showRunPopover = false
        activePane = .terminal
        openRightTab(.terminal)
        runSession.start(command: topCommand, project: project) { [weak self] urlString in
            guard let self else { return }
            if self.isPluginEnabled(.browser) {
                self.openInBrowserString(urlString)
                self.showToast("Локальный сервер открыт: \(urlString)", kind: .success)
            } else {
                self.showToast("Сервер запущен: \(urlString). Плагин «Браузер» выключен.", kind: .success)
            }
        }
    }

    func setRunCommand(_ command: String, for projectID: UUID) {
        let clean = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if projectID == AppModel.defaultWorkspaceID {
            config.defaultRunCommand = clean
            save()
            return
        }
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[index].runCommand = clean
        save()
    }

    func openRunSetup() {
        showRunPopover = true
    }

    // MARK: - Diff & changes

    func openChanges() {
        guard isPluginEnabled(.changes) else {
            showToast("Плагин «Изменения» выключен", kind: .info)
            return
        }
        withAnimation(reduceMotionEnabled ? nil : .easeInOut(duration: 0.2)) {
            activePane = .changes
        }
        changesRevision += 1
    }

    func updateDiffStats(threadID: UUID) async {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let workspace = workspace(for: threads[index])
        if let stat = await GitService.diffStat(path: workspace.path) {
            guard let freshIndex = threads.firstIndex(where: { $0.id == threadID }) else { return }
            if stat.added == 0 && stat.removed == 0 {
                threads[freshIndex].diffAdded = 0
                threads[freshIndex].diffRemoved = 0
            } else {
                threads[freshIndex].diffAdded = stat.added
                threads[freshIndex].diffRemoved = stat.removed
            }
            save()
        }
        changesRevision += 1
    }
}
