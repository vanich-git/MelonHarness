import SwiftUI

extension AppModel {
    // MARK: - Plugin state

    func isPluginEnabled(_ plugin: PluginID) -> Bool {
        if plugin.isRequired { return true }
        return !config.disabledPlugins.contains(plugin.rawValue)
    }

    func setPluginEnabled(_ plugin: PluginID, enabled: Bool) {
        guard !plugin.isRequired else { return }
        if enabled {
            config.disabledPlugins.removeAll { $0 == plugin.rawValue }
        } else {
            if !config.disabledPlugins.contains(plugin.rawValue) {
                config.disabledPlugins.append(plugin.rawValue)
            }
            if activePane.requiredPlugin == plugin {
                withAnimation(reduceMotionEnabled ? nil : .easeInOut(duration: 0.2)) {
                    activePane = .chat
                }
            }
            if plugin == .terminal && runSession.isRunning {
                runSession.stop()
            }
        }
        save()
    }

    func enabledPlugins() -> [PluginID] {
        PluginID.allCases.filter { isPluginEnabled($0) }
    }

    func isToolEnabledInCore(_ name: String) -> Bool {
        guard CoreRegistry.isToolListed(name) else { return false }
        guard let plugin = HarnessTools.plugin(for: name) else { return true }
        return isPluginEnabled(plugin)
    }

    // MARK: - V2 navigation

    func openPane(_ pane: MainPane) {
        if let required = pane.requiredPlugin, !isPluginEnabled(required) {
            showToast("Плагин «\(required.title)» выключен. Включите его в «Настройки → Плагины».", kind: .info)
            if [.browser, .workspace, .terminal].contains(activePane) {
                activePane = .chat
            }
            return
        }
        switch pane {
        case .chat:
            activePane = .chat
            if let tid = selectedThreadID { markThreadRead(tid) }
        case .workspace:
            activePane = .workspace
            openRightTab(.files)
        case .browser:
            activePane = .browser
            openRightTab(.browser)
        case .changes:
            withAnimation(reduceMotionEnabled ? nil : .easeInOut(duration: 0.2)) {
                activePane = .changes
            }
            changesRevision += 1
        case .terminal:
            activePane = .terminal
            openRightTab(.terminal)
        }
    }

    // MARK: - Right inspector bar

    func openRightTab(_ kind: RightTabKind) {
        if let plugin = kind.requiredPlugin, !isPluginEnabled(plugin) {
            showToast("Плагин «\(plugin.title)» выключен. Включите его в «Настройки → Плагины».", kind: .info)
            return
        }
        presentRightTab(kind: kind, refID: nil, title: nil)
    }

    /// Opens (or selects) a right-sidebar tab, de-duplicating by kind and target.
    func presentRightTab(kind: RightTabKind, refID: String?, title: String?) {
        if let existingIndex = rightTabs.firstIndex(where: { $0.kind == kind && $0.refID == refID }) {
            if rightTabs[existingIndex].customTitle != title {
                rightTabs[existingIndex].customTitle = title
            }
            selectedRightTabID = rightTabs[existingIndex].id
        } else {
            let tab = RightTab(kind: kind, refID: refID, customTitle: title)
            rightTabs.append(tab)
            selectedRightTabID = tab.id
        }
        rightBarVisible = true
    }

    /// Opens the chat of a subagent run in the right sidebar.
    func openSubagentChat(_ runID: UUID) {
        guard let run = subagentRuns.first(where: { $0.id == runID }) else {
            showToast("Субагент уже недоступен", kind: .info)
            return
        }
        let title = Formatting.truncated(run.title, limit: 24)
        presentRightTab(kind: .subagentChat, refID: runID.uuidString, title: title)
    }

    /// Opens the thought process of an assistant message in the right sidebar.
    func openThoughtProcess(messageID: UUID) {
        presentRightTab(kind: .thoughtProcess, refID: messageID.uuidString, title: "Размышления")
    }

    /// Resolves a message by id across chats and subagent runs together with
    /// the workspace its tools worked in, for the thought process panel.
    func thoughtProcessContext(messageID: UUID) -> (message: ChatMessage, project: Project, isStreaming: Bool)? {
        for thread in threads {
            if let message = thread.messages.first(where: { $0.id == messageID }) {
                let streaming = isAgentRunning && runningThreadID == thread.id
                    && thread.visibleMessages.last?.id == message.id
                return (message, workspace(for: thread), streaming)
            }
        }
        for run in subagentRuns {
            if let message = run.messages.first(where: { $0.id == messageID }) {
                let parent = threads.first(where: { $0.id == run.parentThreadID })
                let streaming = run.status == .running && message.id == run.lastAssistantID
                return (message, workspace(for: parent), streaming)
            }
        }
        return nil
    }

    /// Opens the live output of a background bash job in the right sidebar.
    func openJobOutput(_ jobID: String) {
        let snapshot = JobManager.shared.snapshot(jobID: jobID, outputLimit: 0)
        let title = snapshot.map { "\(jobID) · \(Formatting.truncated($0.title, limit: 22))" } ?? jobID
        presentRightTab(kind: .job, refID: jobID, title: Formatting.truncated(title, limit: 34))
    }

    func selectRightTab(_ id: UUID) {
        guard rightTabs.contains(where: { $0.id == id }) else { return }
        selectedRightTabID = id
        rightBarVisible = true
    }

    func closeRightTab(_ id: UUID) {
        guard let index = rightTabs.firstIndex(where: { $0.id == id }) else { return }
        let kind = rightTabs[index].kind
        rightTabs.remove(at: index)
        if selectedRightTabID == id {
            if rightTabs.indices.contains(index) {
                selectedRightTabID = rightTabs[index].id
            } else {
                selectedRightTabID = rightTabs.last?.id
            }
        }
        if rightTabs.isEmpty {
            rightBarVisible = false
            selectedRightTabID = nil
        }
        switch kind {
        case .browser, .terminal, .files:
            if (kind == .browser && activePane == .browser)
                || (kind == .terminal && activePane == .terminal)
                || (kind == .files && activePane == .workspace) {
                activePane = .chat
            }
        default:
            break
        }
    }

    func toggleRightBar() {
        if rightBarVisible {
            closeRightBar()
        } else if let tab = selectedRightTab ?? rightTabs.last,
                  tab.kind.requiredPlugin.map(isPluginEnabled) ?? true {
            selectRightTab(tab.id)
            if activePane == .chat {
                switch tab.kind {
                case .files: activePane = .workspace
                case .browser: activePane = .browser
                case .terminal: activePane = .terminal
                default: break
                }
            }
        } else if isPluginEnabled(.workspace) {
            openRightTab(.files)
        } else {
            openProjectDetails()
        }
    }

    func closeRightBar() {
        rightBarVisible = false
        if [.browser, .workspace, .terminal].contains(activePane) {
            activePane = .chat
        }
    }

    func openProjectDetails() {
        if selectedProjectID == nil {
            presentRightTab(kind: .project, refID: nil, title: AppModel.defaultWorkspaceName)
        } else {
            openRightTab(.project)
        }
    }

    func toggleHistory() {
        historyVisible.toggle()
    }

    func closeHistory() {
        withAnimation(reduceMotionEnabled ? nil : .easeInOut(duration: 0.2)) {
            historyVisible = false
        }
    }

    func openAPISettings() {
        openSettings(tab: .general)
    }

    // MARK: - Status helpers

    var apiStatusTitle: String {
        switch connectionState {
        case .idle: return "API не подключён"
        case .checking: return "Проверяю API…"
        case .connected(let count, _, let fallback):
            return fallback ? "API на связи · базовый каталог" : "API на связи · \(count) моделей"
        case .failed(let message): return "API: \(Formatting.truncated(message, limit: 120))"
        }
    }

    var apiStatusShort: String {
        switch connectionState {
        case .idle: return "Ключ"
        case .checking: return "…"
        case .connected: return "API"
        case .failed: return "Ошибка"
        }
    }
}
