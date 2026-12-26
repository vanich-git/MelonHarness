import Foundation

/// Thread-safe buffer for streamed compaction summaries.
private final class CompactionAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""

    func append(_ chunk: String) {
        lock.lock()
        buffer += chunk
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}

final class StreamAccumulator {
    let assistantMessageID: UUID
    let roundID: UUID
    let baseToolCount: Int
    var toolCalls: [Int: PendingToolCall] = [:]
    var usage: TokenUsage?
    var finishReason: String?
    /// Text of the current round after echo filtering (used by subagent runs,
    /// which keep their own transcript separate from the main chat).
    var text: String = ""
    /// Deltas waiting to be applied to the chat message: stream chunks are
    /// applied in batches, not on every token.
    var pendingText: String = ""
    var pendingReasoning: String = ""
    /// Live accumulated reasoning of the current round for StreamingHub.
    var reasoning: String = ""
    /// Tool calls changed since they were last shown while streaming.
    var toolsDirty = false

    // Some gateway routes (gpt-6-luna) repeat the previous assistant reply
    // as a prefix of the new one; it is stripped while streaming.
    private let echoChars: [Character]
    private var echoMatched: Int = 0
    private var echoActive: Bool

    init(assistantMessageID: UUID, roundID: UUID, baseToolCount: Int = 0, echoPrefix: String = "") {
        self.assistantMessageID = assistantMessageID
        self.roundID = roundID
        self.baseToolCount = baseToolCount
        self.echoChars = Array(echoPrefix)
        self.echoActive = !echoPrefix.isEmpty
    }

    /// Drops the echoed previous assistant text from the start of the stream.
    func filterEcho(_ delta: String) -> String {
        guard echoActive else { return delta }
        let incoming = Array(delta)
        let remaining = echoChars.count - echoMatched
        let take = min(incoming.count, remaining)
        for offset in 0..<take where incoming[offset] != echoChars[echoMatched + offset] {
            // No echo after all: release everything from here on.
            echoActive = false
            return delta
        }
        echoMatched += take
        if echoMatched >= echoChars.count {
            echoActive = false
        }
        if take >= incoming.count { return "" }
        return String(incoming[take...])
    }
}

extension AppModel {
    // MARK: - Interrupted runs

    static let interruptedRunNotice = "Приложение было закрыто до завершения запроса. Нажмите «Повторить», чтобы выполнить запрос заново."

    /// Repairs a chat that was cut off mid-run when the app quit or crashed:
    /// adds an error card with «Повторить» instead of leaving a silently
    /// unfinished answer. Returns true when the thread was changed.
    @discardableResult
    static func repairInterruptedRun(_ thread: inout ChatThread, finishedAt: Date? = nil) -> Bool {
        let messages = thread.messages
        guard let last = messages.last else { return false }
        let stamp = finishedAt ?? thread.updatedAt
        if last.role == .user {
            var message = ChatMessage(role: .assistant, text: "")
            message.errorNotice = AppModel.interruptedRunNotice
            message.isError = true
            message.finishedAt = stamp
            thread.messages.append(message)
            return true
        }
        guard let assistantIndex = messages.lastIndex(where: { $0.role == .assistant }) else { return false }
        let assistant = messages[assistantIndex]
        if assistant.isError { return false }
        let trailing = messages[(assistantIndex + 1)...]
        let trailingAreTools = trailing.allSatisfy { $0.role == .tool }
        let hasTrailingTools = trailing.contains(where: { $0.role == .tool })
        let pendingTools = assistant.toolCalls.contains(where: { $0.result == nil })
        let streamingAssistant = last.role == .assistant
            && assistant.toolCalls.isEmpty
            && assistant.usage == nil
            && assistant.finishedAt == nil
        guard trailingAreTools && (hasTrailingTools || pendingTools || streamingAssistant) else { return false }
        for index in thread.messages[assistantIndex].toolCalls.indices
        where thread.messages[assistantIndex].toolCalls[index].result == nil {
            thread.messages[assistantIndex].toolCalls[index].result = "Вызов не завершён: приложение было закрыто."
            thread.messages[assistantIndex].toolCalls[index].isError = true
        }
        thread.messages[assistantIndex].errorNotice = AppModel.interruptedRunNotice
        thread.messages[assistantIndex].isError = true
        thread.messages[assistantIndex].finishedAt = stamp
        return true
    }

    // MARK: - Merging old multi-message runs

    /// Older builds appended a new assistant message for every agent round.
    /// Merges such consecutive assistant messages (separated only by tool
    /// results) back into a single message, so the whole run lives under one
    /// «Размышления» block.
    static func mergeAssistantRuns(_ messages: [ChatMessage]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        var index = 0
        while index < messages.count {
            let message = messages[index]
            guard message.role == .assistant else {
                result.append(message)
                index += 1
                continue
            }
            var merged = message
            var toolMessages: [ChatMessage] = []
            var next = index + 1
            while next < messages.count {
                let candidate = messages[next]
                if candidate.role == .tool {
                    toolMessages.append(candidate)
                    next += 1
                    continue
                }
                if candidate.role == .assistant {
                    let isStandaloneError = candidate.isError
                        && candidate.toolCalls.isEmpty
                        && (candidate.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && candidate.errorNotice == nil
                    if isStandaloneError { break }
                    merged = mergeAssistantMessages(merged, candidate)
                    next += 1
                    continue
                }
                break
            }
            result.append(merged)
            result.append(contentsOf: toolMessages)
            index = next
        }
        return result
    }

    private static func mergeAssistantMessages(_ first: ChatMessage, _ second: ChatMessage) -> ChatMessage {
        var merged = first
        let firstReasoning = first.reasoning ?? ""
        let secondReasoning = second.reasoning ?? ""
        if !secondReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if firstReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                merged.reasoning = secondReasoning
            } else {
                merged.reasoning = firstReasoning + "\n\n" + secondReasoning
            }
        }
        let firstText = first.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondText = second.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secondText.isEmpty {
            if firstText.isEmpty {
                merged.text = second.text
            } else {
                merged.text = first.text + "\n\n" + second.text
            }
        }
        merged.rounds = roundsForLegacy(first) + roundsForLegacy(second)
        merged.toolCalls = first.toolCalls + second.toolCalls
        if let usage = second.usage {
            merged.usage = (first.usage ?? TokenUsage()) + usage
        }
        if let finished = second.finishedAt { merged.finishedAt = finished }
        if let notice = second.errorNotice { merged.errorNotice = notice }
        if second.isError { merged.isError = true }
        if second.createdAt < first.createdAt { merged.createdAt = second.createdAt }
        return merged
    }

    private static func roundsForLegacy(_ message: ChatMessage) -> [AssistantRound] {
        if let rounds = message.rounds, !rounds.isEmpty { return rounds }
        return [AssistantRound(
            text: message.text,
            reasoning: message.reasoning ?? "",
            toolCallCount: message.toolCalls.count
        )]
    }

    // MARK: - Agent loop

    func runAgentLoop(threadID: UUID) async {
        let maxRounds = max(1, min(30, config.maxToolSteps))
        let assistantID = UUID()
        var round = 0

        agentLoop: while !Task.isCancelled {
            await waitWhilePaused()
            if Task.isCancelled { break agentLoop }
            if round >= maxRounds {
                appendLimitMessage(threadID: threadID, limit: maxRounds)
                break agentLoop
            }

            guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }) else { break agentLoop }
            let liveThread = threads[threadIndex]
            // Chats without a project work in the default workspace folder, so
            // file, terminal and present tools stay available there too.
            let project = workspace(for: liveThread)
            let selection = modelSelection(forThread: liveThread)
            if round == 0, config.llmCompact {
                let window = max(1, effectiveContextWindow(for: selection))
                let tokens = estimatedTokens(for: liveThread)
                if tokens * 100 >= window * 80,
                   let lastUser = liveThread.messages.lastIndex(where: { $0.role == .user }),
                   lastUser > (liveThread.compactedCount ?? 0) {
                    _ = await compactThreadWithModel(threadID: threadID, auto: true)
                }
            }

            let client: MelonClient
            do { client = try makeClient(for: selection) } catch {
                handlePreStreamError(error, threadID: threadID)
                break agentLoop
            }
            let outcome = await runModelRound(
                threadID: threadID,
                assistantID: assistantID,
                project: project,
                client: client,
                selection: selection,
                round: round,
                maxRounds: maxRounds
            )
            markLastAssistantFinished(threadID: threadID)
            scheduleQuotaRefresh()
            switch outcome {
            case .finished:
                break agentLoop
            case .continueLoop:
                round += 1
                continue agentLoop
            case .failed:
                break agentLoop
            }
        }

        if Task.isCancelled {
            agentStatusText = "Останавливаю…"
            finishStoppedAssistant(threadID: threadID, assistantID: assistantID)
        }
        await updateDiffStats(threadID: threadID)
        finishAgentState(threadID: threadID)
    }

    private enum RoundOutcome {
        case finished
        case continueLoop
        case failed
    }

    /// Stamps the duration of the round once the model has finished thinking,
    /// answering and running its tools, so the UI can show it without relying
    /// on view lifetimes.
    private func markLastAssistantFinished(threadID: UUID) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.lastIndex(where: { $0.role == .assistant }) else {
            return
        }
        if threads[threadIndex].messages[messageIndex].isError { return }
        threads[threadIndex].messages[messageIndex].finishedAt = Date()
        markThreadReadIfVisible(threadID)
    }

    /// User pressed Stop: end the assistant message with an explicit error
    /// notice instead of leaving the failure buried inside the reasoning.
    private func finishStoppedAssistant(threadID: UUID, assistantID: UUID) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == assistantID }) else {
            return
        }
        let notice = "Запрос остановлен пользователем."
        if threads[threadIndex].messages[messageIndex].errorNotice == notice { return }
        threads[threadIndex].messages[messageIndex].errorNotice = notice
        threads[threadIndex].messages[messageIndex].isError = true
        threads[threadIndex].messages[messageIndex].finishedAt = Date()
        threads[threadIndex].updatedAt = Date()
        bumpScroll(threadID)
        save()
    }

    private func runModelRound(
        threadID: UUID,
        assistantID: UUID,
        project: Project,
        client: MelonClient,
        selection: ModelSelection,
        round: Int,
        maxRounds: Int
    ) async -> RoundOutcome {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }) else { return .failed }
        // One assistant message holds the whole agent run: reasoning, all tool
        // calls and the answer stay under a single «Размышления» block.
        if threads[threadIndex].messages.firstIndex(where: { $0.id == assistantID }) == nil {
            threads[threadIndex].messages.append(ChatMessage(id: assistantID, role: .assistant))
            bumpScroll(threadID)
        }
        let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == assistantID })
        guard let messageIndex else {
            return .failed
        }
        let liveThread = threads[threadIndex]
        // Snapshot the access mode and Plan Mode state once per round so the
        // schemas, system prompt, executor and host tools all agree even if the
        // user flips the mode in the composer while the model is streaming.
        let accessMode = config.accessMode
        let planPending = config.planMode && liveThread.planApproved != true
        var messages = apiMessages(for: liveThread, accessMode: accessMode)
        if continuationThreadID == threadID {
            continuationThreadID = nil
            messages.append([
                "role": "user",
                "content": "Продолжи ответ с того места, где он оборвался. Не повторяй уже написанное и заверши мысль."
            ])
        }
        let tools = toolSchemas(hasProject: true, thread: liveThread, accessMode: accessMode)
        let modelID = selection.modelID

        let baseToolCount = threads[threadIndex].messages[messageIndex].toolCalls.count
        let roundID = UUID()
        var openRounds = threads[threadIndex].messages[messageIndex].rounds ?? []
        openRounds.append(AssistantRound(id: roundID))
        threads[threadIndex].messages[messageIndex].rounds = openRounds
        let echoPrefix: String = {
            guard modelID.lowercased().contains("luna") else { return "" }
            for entry in messages.reversed() {
                if entry["role"] as? String == "assistant",
                   let content = entry["content"] as? String,
                   !content.isEmpty {
                    return content
                }
            }
            return ""
        }()

        let accumulator = StreamAccumulator(
            assistantMessageID: assistantID,
            roundID: roundID,
            baseToolCount: baseToolCount,
            echoPrefix: echoPrefix
        )
        // Streamed tokens update the live StreamingHub immediately; the
        // persisted `threads` copy is flushed every 200 ms (and at round end)
        // so the sidebar and right bar do not recalculate on every token.
        let baseMessage = threads[threadIndex].messages[messageIndex]
        streamingHub.begin(
            messageID: assistantID,
            roundID: roundID,
            baseText: baseMessage.text,
            baseReasoning: baseMessage.reasoning ?? ""
        )
        let flushTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: AppModel.streamFlushIntervalNanoseconds)
                guard let self, !Task.isCancelled else { break }
                self.flushStreamAccumulator(threadID: threadID, accumulator: accumulator)
            }
        }
        agentStatusText = "Melon думает…"
        var streamError: Error?
        pausedStreamEvents.removeAll()
        pauseFlushHandler = { [weak self] in
            guard let self else { return }
            while !self.pausedStreamEvents.isEmpty {
                let event = self.pausedStreamEvents.removeFirst()
                self.handleStreamEvent(event, threadID: threadID, accumulator: accumulator)
            }
        }

        isStreaming = true
        streamingThreadID = threadID
        recordModelRequest()
        do {
            try await client.streamChat(
                model: modelID,
                messages: messages,
                tools: tools,
                reasoningEffort: effectiveReasoningEffort(for: selection).rawValue,
                maxTokens: effectiveMaxOutputTokens(for: selection),
                onRetry: { [weak self] in self?.recordModelRetry() }
            ) { [weak self] event in
                guard let self else { return }
                if self.isAgentPaused {
                    self.pausedStreamEvents.append(event)
                } else {
                    self.handleStreamEvent(event, threadID: threadID, accumulator: accumulator)
                }
            }
        } catch {
            streamError = error
        }

        flushTask.cancel()
        flushStreamAccumulator(threadID: threadID, accumulator: accumulator)
        streamingHub.finish(messageID: assistantID)

        if isAgentPaused {
            await waitWhilePaused()
        }
        while !pausedStreamEvents.isEmpty {
            let event = pausedStreamEvents.removeFirst()
            handleStreamEvent(event, threadID: threadID, accumulator: accumulator)
        }
        pauseFlushHandler = nil
        isStreaming = false
        streamingThreadID = nil

        if let streamError {
            if Task.isCancelled || (streamError is CancellationError) {
                if let idx = threads.firstIndex(where: { $0.id == threadID }),
                   let mi = threads[idx].messages.firstIndex(where: { $0.id == assistantID }) {
                    failStreamingTools(threadIndex: idx, messageIndex: mi, reason: "Вызов отменён.", isError: false)
                }
                return .finished
            }
            if let idx = threads.firstIndex(where: { $0.id == threadID }),
               let mi = threads[idx].messages.firstIndex(where: { $0.id == assistantID }) {
                failStreamingTools(
                    threadIndex: idx,
                    messageIndex: mi,
                    reason: errorAssistantText(for: streamError)
                )
            }
            handleAgentError(streamError, threadID: threadID, assistantMessageID: assistantID)
            return .failed
        }

        if Task.isCancelled {
            if let idx = threads.firstIndex(where: { $0.id == threadID }),
               let mi = threads[idx].messages.firstIndex(where: { $0.id == assistantID }) {
                failStreamingTools(threadIndex: idx, messageIndex: mi, reason: "Вызов отменён.", isError: false)
            }
            return .finished
        }

        guard let freshThreadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[freshThreadIndex].messages.firstIndex(where: { $0.id == assistantID }) else {
            return .failed
        }

        if let usage = accumulator.usage {
            let previous = threads[freshThreadIndex].messages[messageIndex].usage ?? TokenUsage()
            threads[freshThreadIndex].messages[messageIndex].usage = previous + usage
            threads[freshThreadIndex].totalUsage = (threads[freshThreadIndex].totalUsage ?? TokenUsage()) + usage
        }

        let pending = accumulator.toolCalls.values
            .sorted { $0.index < $1.index }
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        var records: [ToolCallRecord] = []
        var usedIDs = Set<String>()
        for call in pending {
            var callID = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if callID.isEmpty || usedIDs.contains(callID) {
                callID = makeCallID()
                while usedIDs.contains(callID) { callID = makeCallID() }
            }
            usedIDs.insert(callID)
            let arguments = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            records.append(
                ToolCallRecord(
                    id: callID,
                    name: call.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    arguments: arguments.isEmpty ? "{}" : arguments,
                    result: nil
                )
            )
        }

        let roundCount = records.count
        if let roundIndex = threads[freshThreadIndex].messages[messageIndex].rounds?.firstIndex(where: { $0.id == roundID }) {
            threads[freshThreadIndex].messages[messageIndex].rounds?[roundIndex].toolCallCount = roundCount
        }

        if records.isEmpty {
            let message = threads[freshThreadIndex].messages[messageIndex]
            // Earlier narration is not a final answer.
            let hasText = message.answerPresentation.final != nil
            let hasReasoning = !(message.rounds?.last?.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !hasText {
                if hasReasoning {
                    // Reasoning-only reply: most often the output token limit
                    // ran out while the model was still thinking.
                    let finish = (accumulator.finishReason ?? "").lowercased()
                    let notice = finish == "length"
                        ? "Модель израсходовала лимит вывода на размышления и не успела дать ответ. Повторите запрос."
                        : "Модель завершила ход без ответа — только размышления. Повторите запрос или выберите другую модель."
                    threads[freshThreadIndex].messages[messageIndex].errorNotice = notice
                    threads[freshThreadIndex].messages[messageIndex].isError = true
                } else if !message.toolCalls.isEmpty {
                    threads[freshThreadIndex].messages[messageIndex].errorNotice = "После выполнения инструментов модель не прислала итоговый ответ. Повторите запрос."
                    threads[freshThreadIndex].messages[messageIndex].isError = true
                } else {
                    threads[freshThreadIndex].messages[messageIndex].text = "Модель вернула пустой ответ. Попробуйте выбрать другую модель или повторить запрос."
                    threads[freshThreadIndex].messages[messageIndex].isError = true
                }
            }
            threads[freshThreadIndex].updatedAt = Date()
            bumpScroll(threadID)
            save()
            return .finished
        }

        let baseCalls = Array(threads[freshThreadIndex].messages[messageIndex].toolCalls.prefix(baseToolCount))
        threads[freshThreadIndex].messages[messageIndex].toolCalls = baseCalls + records
        bumpScroll(threadID)
        save()

        let executor = ToolExecutor(
            root: project.url,
            accessMode: accessMode,
            planModePending: planPending,
            openBrowser: { [weak self] url in
                self?.openInBrowser(url)
            },
            host: { [weak self] name, args in
                guard let self else {
                    return ToolResult(content: "Приложение закрывается.", isError: true, summary: "")
                }
                return await self.handleHostTool(
                    name: name,
                    arguments: args,
                    threadID: threadID,
                    accessMode: accessMode,
                    planModePending: planPending
                )
            },
            browser: { [weak self] name, args in
                guard let self else {
                    return ToolResult(content: "Приложение закрывается.", isError: true, summary: "")
                }
                return await self.browser.runAutomationTool(name: name, arguments: args)
            },
            allowedNames: Set(tools.compactMap { item in
                (item["function"] as? [String: Any])?["name"] as? String
            }),
            dataDirectory: dataDirectory
        )

        let fileMutatingTools: Set<String> = [
            "write", "write_file", "edit", "edit_file", "apply_patch", "str_replace_editor"
        ]
        // pwsh is a shell like bash; run_code may call mutating tools itself.
        let shellTools: Set<String> = ["bash", "run_command", "pwsh", "run_code"]

        let batches = ToolBatchRunner.batches(records, name: { $0.name })
        var offset = 0
        for batch in batches {
            await waitWhilePaused()
            if Task.isCancelled {
                markRemainingToolCallsCancelled(
                    threadID: threadID,
                    assistantMessageID: assistantID,
                    from: baseToolCount + offset
                )
                break
            }
            if batch.count > 1 {
                agentStatusText = "Выполняю \(batch.count) инструмента параллельно…"
                agentToolCount += batch.count
                let started = Date()
                let results = await ToolBatchRunner.run(items: batch, limit: ToolBatchRunner.maxParallel) { record in
                    await executor.execute(name: record.name, argumentsJSON: record.arguments)
                }
                let totalDuration = Int(Date().timeIntervalSince(started) * 1000)
                let perCall = totalDuration / max(1, batch.count)
                for (index, record) in batch.enumerated() {
                    let result = results[index]
                    let cancelled = Task.isCancelled
                    let stored = cancelled
                        ? ToolResult(
                            content: (result.content.isEmpty ? "" : result.content + "\n") + "Остановлено пользователем.",
                            isError: false,
                            summary: result.summary
                        )
                        : result
                    recordAgentStep(
                        tool: record.name,
                        durationMs: perCall,
                        resultBytes: stored.content.utf8.count,
                        isError: stored.isError
                    )
                    storeToolResult(
                        threadID: threadID,
                        assistantMessageID: assistantID,
                        callID: record.id,
                        result: stored,
                        durationMs: perCall
                    )
                }
                offset += batch.count
                if Task.isCancelled {
                    markRemainingToolCallsCancelled(
                        threadID: threadID,
                        assistantMessageID: assistantID,
                        from: baseToolCount + offset
                    )
                    break
                }
                continue
            }
            let record = batch[0]
            agentStatusText = HarnessTools.describe(name: record.name, argumentsJSON: record.arguments)
            agentToolCount += 1
            let started = Date()
            let result = await executor.execute(name: record.name, argumentsJSON: record.arguments)
            let duration = Int(Date().timeIntervalSince(started) * 1000)
            let cancelled = Task.isCancelled
            let stored = cancelled
                ? ToolResult(
                    content: (result.content.isEmpty ? "" : result.content + "\n") + "Остановлено пользователем.",
                    isError: false,
                    summary: result.summary
                )
                : result
            recordAgentStep(
                tool: record.name,
                durationMs: duration,
                resultBytes: stored.content.utf8.count,
                isError: stored.isError
            )
            storeToolResult(
                threadID: threadID,
                assistantMessageID: assistantID,
                callID: record.id,
                result: stored,
                durationMs: duration
            )
            if fileMutatingTools.contains(record.name) {
                filesRevision += 1
                changesRevision += 1
            } else if shellTools.contains(record.name) {
                // Shell commands can create, move or delete files too.
                filesRevision += 1
                changesRevision += 1
            }
            offset += 1
            if Task.isCancelled {
                markRemainingToolCallsCancelled(
                    threadID: threadID,
                    assistantMessageID: assistantID,
                    from: baseToolCount + offset
                )
                break
            }
        }

        if Task.isCancelled { return .finished }
        agentStatusText = "Melon думает…"
        bumpScroll(threadID)
        save()
        return .continueLoop
    }

    // MARK: - Stream events

    private func handleStreamEvent(_ event: StreamEvent, threadID: UUID, accumulator: StreamAccumulator) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              threads[threadIndex].messages.contains(where: { $0.id == accumulator.assistantMessageID }) else {
            return
        }
        switch event {
        case .content(let delta):
            let fresh = accumulator.filterEcho(delta)
            guard !fresh.isEmpty else { return }
            accumulator.text += fresh
            accumulator.pendingText += fresh
            streamingHub.append(text: fresh)
            if agentStatusText == "Melon думает…" { agentStatusText = "Пишу ответ…" }
        case .reasoning(let delta):
            accumulator.reasoning += delta
            accumulator.pendingReasoning += delta
            streamingHub.append(reasoning: delta)
        case .toolID(let index, let id):
            var call = accumulator.toolCalls[index] ?? PendingToolCall(id: id, name: "", arguments: "", index: index)
            if call.id.isEmpty || id.count >= call.id.count {
                call.id = id
            }
            accumulator.toolCalls[index] = call
            accumulator.toolsDirty = true
        case .toolName(let index, let name):
            var call = accumulator.toolCalls[index] ?? PendingToolCall(id: "", name: "", arguments: "", index: index)
            if call.name.isEmpty {
                call.name = name
            } else if name.hasPrefix(call.name) {
                call.name = name
            } else if call.name.hasSuffix(name) {
                // Repeated chunk; keep what we have.
            } else {
                call.name += name
            }
            accumulator.toolCalls[index] = call
            if agentStatusText != "Формирую вызов инструмента…" {
                agentStatusText = "Формирую вызов инструмента…"
            }
            accumulator.toolsDirty = true
        case .toolArguments(let index, let arguments):
            var call = accumulator.toolCalls[index] ?? PendingToolCall(id: "", name: "", arguments: "", index: index)
            call.arguments += arguments
            accumulator.toolCalls[index] = call
            if agentStatusText != "Формирую вызов инструмента…" {
                agentStatusText = "Формирую вызов инструмента…"
            }
            accumulator.toolsDirty = true
        case .usage(let usage):
            accumulator.usage = usage
        case .finished(let reason):
            accumulator.finishReason = reason
        }
    }

    /// Applies buffered stream deltas to the chat message, about 30 times per
    /// second: a fast stream does not re-render the whole window on every token.
    func flushStreamAccumulator(threadID: UUID, accumulator: StreamAccumulator) {
        let text = accumulator.pendingText
        let reasoning = accumulator.pendingReasoning
        let toolsChanged = accumulator.toolsDirty
        guard !text.isEmpty || !reasoning.isEmpty || toolsChanged else { return }
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == accumulator.assistantMessageID }) else {
            accumulator.pendingText = ""
            accumulator.pendingReasoning = ""
            accumulator.toolsDirty = false
            return
        }
        accumulator.pendingText = ""
        accumulator.pendingReasoning = ""
        accumulator.toolsDirty = false
        var updated = threads[threadIndex].messages[messageIndex]
        if updated.rounds == nil {
            updated.rounds = [AssistantRound(id: accumulator.roundID)]
        }
        let roundIndex = updated.rounds?.firstIndex(where: { $0.id == accumulator.roundID })
        if !text.isEmpty {
            updated.text += text
            if let roundIndex { updated.rounds?[roundIndex].text += text }
        }
        if !reasoning.isEmpty {
            updated.reasoning = (updated.reasoning ?? "") + reasoning
            if let roundIndex { updated.rounds?[roundIndex].reasoning += reasoning }
        }
        threads[threadIndex].messages[messageIndex] = updated
        if toolsChanged {
            publishStreamingTools(threadIndex: threadIndex, messageIndex: messageIndex, accumulator: accumulator)
        }
        bumpScroll(threadID)
    }

    /// Streams tool calls into the message while the model is still producing
    /// them, so the reasoning panel shows commands being prepared live.
    private func publishStreamingTools(threadIndex: Int, messageIndex: Int, accumulator: StreamAccumulator) {
        let active = accumulator.toolCalls.values
            .sorted { $0.index < $1.index }
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let records = active.map { call in
            let arguments = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            return ToolCallRecord(
                id: call.id.isEmpty ? "pending-\(call.index)" : call.id,
                name: call.name.trimmingCharacters(in: .whitespacesAndNewlines),
                arguments: arguments.isEmpty ? "{}" : arguments,
                result: nil
            )
        }
        let base = Array(threads[threadIndex].messages[messageIndex].toolCalls.prefix(accumulator.baseToolCount))
        let combined = base + records
        var updated = threads[threadIndex].messages[messageIndex]
        let roundBefore = updated.rounds?.firstIndex(where: { $0.id == accumulator.roundID })
        if let roundBefore {
            updated.rounds?[roundBefore].toolCallCount = records.count
        }
        updated.toolCalls = combined
        guard updated != threads[threadIndex].messages[messageIndex] else { return }
        threads[threadIndex].messages[messageIndex] = updated
        bumpScroll(threads[threadIndex].id)
    }

    /// Marks tool calls that never finished when the stream breaks.
    private func failStreamingTools(
        threadIndex: Int,
        messageIndex: Int,
        reason: String,
        isError: Bool = true
    ) {
        let calls = threads[threadIndex].messages[messageIndex].toolCalls
        guard calls.contains(where: { $0.result == nil }) else { return }
        for index in calls.indices where calls[index].result == nil {
            threads[threadIndex].messages[messageIndex].toolCalls[index].result = reason
            threads[threadIndex].messages[messageIndex].toolCalls[index].isError = isError
        }
        bumpScroll(threads[threadIndex].id)
    }

    /// Rough size of the active chat request in tokens (3 characters per
    /// token, the same estimate the context trimming uses).
    var estimatedContextTokens: Int {
        guard let thread = activeThread else { return 0 }
        return estimatedTokens(for: thread)
    }

    func estimatedTokens(for thread: ChatThread) -> Int {
        var chars = cachedSystemPromptLength(project: workspace(for: thread), thread: thread, accessMode: config.accessMode)
        let messages = thread.messages
        let start = min(max(0, thread.compactedCount ?? 0), messages.count)
        for message in messages[start...] {
            chars += message.text.count
            for call in message.toolCalls {
                chars += call.arguments.count
                chars += call.result?.count ?? 0
            }
        }
        return chars / 3
    }

    /// The system prompt reads project listings and skill files; cache its
    /// length so an open context popover does not rescan disk on every token.
    private func cachedSystemPromptLength(project: Project, thread: ChatThread, accessMode: AccessMode) -> Int {
        let key = [
            thread.id.uuidString,
            project.id.uuidString,
            project.path,
            accessMode.rawValue,
            config.planMode ? "1" : "0",
            thread.planApproved == true ? "1" : "0",
            String(filesRevision),
            config.toolsEnabled ? "1" : "0",
            config.disabledPlugins.joined(separator: ","),
            String(thread.summary?.hashValue ?? 0),
            String(thread.goal?.hashValue ?? 0),
            (project.dependencies ?? []).joined(separator: "|"),
            CoreRegistry.manifest.version
        ].joined(separator: "\u{1F}")
        if let cache = systemPromptLengthCache, cache.key == key {
            return cache.count
        }
        let count = systemPrompt(project: project, thread: thread, accessMode: accessMode).count
        systemPromptLengthCache = (key, count)
        return count
    }

    /// Compacts the active chat right now: the model keeps the system prompt
    /// and the last turn only, while the chat still shows its full history.
    /// With `llmCompact` the selected model writes the summary (extractive
    /// fallback on failure); off by default.
    func compactActiveThread() {
        guard let thread = activeThread else { return }
        if config.llmCompact {
            Task { [weak self] in
                await self?.compactThreadWithModel(threadID: thread.id, auto: false)
            }
        } else {
            applyExtractiveCompaction(threadID: thread.id)
        }
    }

    /// Synchronous extractive compaction of one chat; returns compacted messages.
    @discardableResult
    func applyExtractiveCompaction(threadID: UUID, announce: Bool = true) -> Int {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return 0 }
        let messages = threads[index].messages
        guard let lastUser = messages.lastIndex(where: { $0.role == .user }) else {
            if announce { showToast("В этом чате ещё нечего сжимать", kind: .info) }
            return 0
        }
        let compacted = threads[index].compactedCount ?? 0
        guard lastUser > compacted else {
            if announce { showToast("Контекст уже сжат до последнего хода", kind: .info) }
            return 0
        }
        let summary = AppModel.extractiveSummary(messages: messages, range: compacted..<lastUser)
        applyCompactionSummary(threadID: threadID, summary: summary, targetCount: lastUser, usedModel: false, auto: false, announce: announce)
        return lastUser - compacted
    }

    /// Summarises the history with the selected model (when `llmCompact` is
    /// on) and falls back to the extractive summary when the request fails.
    @discardableResult
    func compactThreadWithModel(threadID: UUID, auto: Bool) async -> Int {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return 0 }
        let messages = threads[index].messages
        guard let lastUser = messages.lastIndex(where: { $0.role == .user }) else {
            if !auto { showToast("В этом чате ещё нечего сжимать", kind: .info) }
            return 0
        }
        let compacted = threads[index].compactedCount ?? 0
        guard lastUser > compacted else {
            if !auto { showToast("Контекст уже сжат до последнего хода", kind: .info) }
            return 0
        }
        let range = compacted..<lastUser
        let extractive = AppModel.extractiveSummary(messages: messages, range: range)
        let history = AppModel.compactionHistory(messages: messages, range: range)
        var modelSummary = ""
        do {
            let selection = modelSelection(forThread: threads[index])
            let client = try makeClient(for: selection)
            recordModelRequest()
            let accumulator = CompactionAccumulator()
            try await client.streamChat(
                model: selection.modelID,
                messages: [
                    [
                        "role": "system",
                        "content": "Ты сжимаешь историю чата для контекста. Верни только краткую фактическую сводку на русском: запросы пользователя, принятые решения, изменённые файлы и важные результаты. Без вступлений, не более 1800 символов."
                    ],
                    ["role": "user", "content": history]
                ],
                tools: [],
                maxTokens: 1200
            ) { event in
                if case .content(let chunk) = event { accumulator.append(chunk) }
            }
            modelSummary = accumulator.text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            LogService.shared.warn("LLM-сжатие недоступно: \(Formatting.errorText(error))")
            modelSummary = ""
        }
        guard let currentIndex = threads.firstIndex(where: { $0.id == threadID }) else { return 0 }
        let currentCompacted = threads[currentIndex].compactedCount ?? 0
        guard lastUser > currentCompacted else { return 0 }
        let usedModel = !modelSummary.isEmpty
        applyCompactionSummary(
            threadID: threadID,
            summary: usedModel ? modelSummary : extractive,
            targetCount: lastUser,
            usedModel: usedModel,
            auto: auto,
            announce: true
        )
        return lastUser - currentCompacted
    }

    private func applyCompactionSummary(
        threadID: UUID,
        summary rawSummary: String,
        targetCount: Int,
        usedModel: Bool,
        auto: Bool,
        announce: Bool
    ) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let previous = threads[index].compactedCount ?? 0
        let count = max(0, targetCount - previous)
        guard count > 0 else { return }
        let summary = rawSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            let existing = threads[index].summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            threads[index].summary = Formatting.truncated(existing.isEmpty ? summary : existing + "\n" + summary, limit: 3_000)
        }
        threads[index].compactedCount = targetCount
        threads[index].updatedAt = Date()
        save()
        if announce {
            let mode = usedModel ? "моделью" : "экстрактивно"
            let prefix = auto ? "Контекст сжат автоматически" : "Контекст сжат"
            showToast("\(prefix) \(mode) · сообщений: \(count)", kind: .success)
        }
    }

    /// Compact transcript used as the model prompt for LLM compaction.
    static func compactionHistory(messages: [ChatMessage], range: Range<Int>) -> String {
        guard range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= messages.count else { return "" }
        var lines: [String] = []
        for message in messages[range] {
            let role = message.role == .user ? "Пользователь" : "Ассистент"
            let text = Formatting.cleanOneLine(message.text)
            if !text.isEmpty {
                lines.append("\(role): " + Formatting.truncated(text, limit: 500))
            }
            let tools = message.toolCalls.compactMap { call -> String? in
                guard let path = AppModel.toolFilePath(arguments: call.arguments) else { return nil }
                return "\(call.name)(\(path))"
            }
            if !tools.isEmpty {
                lines.append("Инструменты: " + tools.joined(separator: ", "))
            }
        }
        return Formatting.truncated(lines.joined(separator: "\n"), limit: 12_000)
    }

    /// Extractive summary of dropped turns: user requests, answer heads and
    /// touched files, shortened to fit the system prompt.
    static func extractiveSummary(messages: [ChatMessage], range: Range<Int>) -> String {
        guard range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= messages.count else { return "" }
        var lines: [String] = []
        var files: [String] = []
        var seenFiles = Set<String>()
        for message in messages[range] {
            let text = Formatting.cleanOneLine(message.text)
            switch message.role {
            case .user:
                if !text.isEmpty { lines.append("- Запрос: " + Formatting.truncated(text, limit: 140)) }
            case .assistant:
                if message.toolCalls.isEmpty, !text.isEmpty {
                    lines.append("  Ответ: " + Formatting.truncated(text, limit: 160))
                }
                for call in message.toolCalls {
                    if let path = AppModel.toolFilePath(arguments: call.arguments), seenFiles.insert(path).inserted {
                        files.append(path)
                    }
                }
            default:
                break
            }
        }
        var summary = lines.joined(separator: "\n")
        if !files.isEmpty {
            summary += (summary.isEmpty ? "" : "\n") + "Файлы: " + files.prefix(20).joined(separator: ", ")
        }
        return Formatting.truncated(summary, limit: 2_000)
    }

    /// Same summary built from request messages (auto-compaction).
    static func extractiveSummary(apiMessages: [[String: Any]]) -> String {
        var lines: [String] = []
        var files: [String] = []
        var seenFiles = Set<String>()
        for message in apiMessages {
            let role = message["role"] as? String ?? ""
            let content = message["content"] as? String ?? ""
            let text = Formatting.cleanOneLine(content)
            if role == "user" {
                if !text.isEmpty { lines.append("- Запрос: " + Formatting.truncated(text, limit: 140)) }
            } else if role == "assistant" {
                if let calls = message["tool_calls"] as? [[String: Any]], !calls.isEmpty {
                    for call in calls {
                        if let function = call["function"] as? [String: Any],
                           let arguments = function["arguments"] as? String,
                           let path = AppModel.toolFilePath(arguments: arguments),
                           seenFiles.insert(path).inserted {
                            files.append(path)
                        }
                    }
                } else if !text.isEmpty {
                    lines.append("  Ответ: " + Formatting.truncated(text, limit: 160))
                }
            }
        }
        var summary = lines.joined(separator: "\n")
        if !files.isEmpty {
            summary += (summary.isEmpty ? "" : "\n") + "Файлы: " + files.prefix(20).joined(separator: ", ")
        }
        return Formatting.truncated(summary, limit: 2_000)
    }

    static func toolFilePath(arguments: String) -> String? {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let path = object["file_path"] as? String, !path.isEmpty { return path }
        if let path = object["path"] as? String, !path.isEmpty { return path }
        return nil
    }

    static func messageCharCount(_ message: [String: Any]) -> Int {
        var total = 0
        if let content = message["content"] as? String { total += content.count }
        if let parts = message["content"] as? [[String: Any]] {
            for part in parts {
                if let text = part["text"] as? String { total += text.count }
            }
        }
        if let calls = message["tool_calls"] as? [[String: Any]] {
            for call in calls {
                if let function = call["function"] as? [String: Any],
                   let arguments = function["arguments"] as? String {
                    total += arguments.count
                }
            }
        }
        return total
    }

    static func imageMimeType(for ext: String) -> String? {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic", "heif": return "image/heic"
        case "tiff", "tif": return "image/tiff"
        case "bmp": return "image/bmp"
        default: return nil
        }
    }

    // MARK: - Plan approval and goals

    /// True while Plan Mode waits for the user to approve the plan.
    var isPlanApprovalPending: Bool {
        guard config.planMode, let thread = activeThread else { return false }
        return thread.planApproved != true
    }

    /// Approves the plan of the active chat: write tools come back and the
    /// agent starts executing the approved plan.
    func approveActivePlan(run: Bool = true) {
        guard let index = activeThreadIndex else { return }
        threads[index].planApproved = true
        threads[index].updatedAt = Date()
        save()
        bumpScroll(threads[index].id)
        showToast("План утверждён — выполняю", kind: .success)
        guard run, !isAgentRunning else { return }
        draft = "План утверждён — выполни его."
        send()
    }

    /// Sets, completes or clears the goal of the active chat («/goal …»).
    func setGoal(_ raw: String) {
        guard let index = activeThreadIndex else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            if let goal = threads[index].goal, !goal.isEmpty {
                showToast("Цель: \(goal)", kind: .info)
            } else {
                showToast("Цель не задана. Напишите: /goal <цель>", kind: .info)
            }
            return
        }
        threads[index].goal = Formatting.truncated(text, limit: 500)
        threads[index].goalDone = false
        threads[index].updatedAt = Date()
        save()
        bumpScroll(threads[index].id)
        showToast("Цель задана", kind: .success)
    }

    func completeGoal() {
        guard let index = activeThreadIndex, threads[index].goal != nil else { return }
        threads[index].goalDone = true
        threads[index].updatedAt = Date()
        save()
        bumpScroll(threads[index].id)
        showToast("Цель выполнена", kind: .success)
    }

    func clearGoal() {
        guard let index = activeThreadIndex else { return }
        threads[index].goal = nil
        threads[index].goalDone = nil
        threads[index].updatedAt = Date()
        save()
        bumpScroll(threads[index].id)
    }

    // MARK: - API messages

    func apiMessages(for thread: ChatThread, accessMode: AccessMode? = nil) -> [[String: Any]] {
        let workspace = workspace(for: thread)
        // gpt-6-luna on the Melon gateway replays tool history instead of
        // answering, so its completed tool turns are sent as plain text.
        let selection = modelSelection(forThread: thread)
        let requestModelID = selection.modelID
        let flattenTools = requestModelID.lowercased().contains("luna")
        let requestModel = modelInfo(for: selection)
        let acceptsImages = config.sendImagesToModel && requestModel.supportsVision
        var result: [[String: Any]] = [
            ["role": "system", "content": systemPrompt(project: workspace, thread: thread, accessMode: accessMode)]
        ]
        let msgs = thread.messages
        var index = min(max(0, thread.compactedCount ?? 0), msgs.count)
        while index < msgs.count {
            let message = msgs[index]
            if message.role == .system || message.isError {
                index += 1
                continue
            }
            switch message.role {
            case .user:
                var userText = message.text
                var imageParts: [[String: Any]] = []
                if let attachments = message.attachments, !attachments.isEmpty {
                    var blocks: [String] = []
                    var textFiles = 0
                    for attachment in attachments {
                        if attachment.kind == "text", textFiles < 3,
                           let data = try? Data(contentsOf: URL(fileURLWithPath: attachment.path)),
                           data.count <= 200_000,
                           let content = String(data: data, encoding: .utf8) {
                            textFiles += 1
                            blocks.append("Вложение «\(attachment.name)» (\(attachment.path)):\n" + Formatting.truncated(content, limit: 20_000))
                        } else if attachment.kind == "image" {
                            let fileURL = URL(fileURLWithPath: attachment.path)
                            if acceptsImages, imageParts.count < 4,
                               let data = try? Data(contentsOf: fileURL), data.count <= 8_000_000,
                               let mime = AppModel.imageMimeType(for: fileURL.pathExtension) {
                                imageParts.append([
                                    "type": "image_url",
                                    "image_url": ["url": "data:\(mime);base64,\(data.base64EncodedString())"]
                                ])
                                blocks.append("Вложение-изображение «\(attachment.name)» (\(attachment.path), \(Formatting.bytes(Int64(attachment.size)))) — приложено к сообщению как изображение.")
                            } else if let ocr = try? OfficeDocuments.extractText(at: fileURL, limit: 4_000) {
                                blocks.append("Вложение-изображение «\(attachment.name)» (\(attachment.path), \(Formatting.bytes(Int64(attachment.size)))). Текст с картинки (OCR):\n" + ocr)
                            } else {
                                blocks.append("Вложение-изображение «\(attachment.name)» (\(attachment.path), \(Formatting.bytes(Int64(attachment.size)))). Модель не видит картинку напрямую: используйте read_image или office_read, если нужно содержимое.")
                            }
                        } else {
                            blocks.append("Вложение «\(attachment.name)» (\(attachment.path), \(Formatting.bytes(Int64(attachment.size)))). Содержимое не встроено: используйте инструменты, если оно нужно.")
                        }
                    }
                    if !blocks.isEmpty {
                        userText += (userText.isEmpty ? "" : "\n\n") + blocks.joined(separator: "\n\n")
                    }
                }
                if !imageParts.isEmpty {
                    var parts: [[String: Any]] = []
                    if !userText.isEmpty { parts.append(["type": "text", "text": userText]) }
                    parts.append(contentsOf: imageParts)
                    result.append(["role": "user", "content": parts])
                } else if !userText.isEmpty {
                    result.append(["role": "user", "content": userText])
                }
                index += 1
            case .assistant:
                if message.toolCalls.isEmpty {
                    if !message.text.isEmpty {
                        result.append(["role": "assistant", "content": message.text])
                    }
                    index += 1
                } else {
                    var next = index + 1
                    var toolByID: [String: ChatMessage] = [:]
                    while next < msgs.count, msgs[next].role == .tool {
                        if let id = msgs[next].toolCallID { toolByID[id] = msgs[next] }
                        next += 1
                    }
                    if flattenTools {
                        var text = message.text
                        for toolCall in message.toolCalls {
                            let arguments = toolCall.arguments.isEmpty ? "{}" : toolCall.arguments
                            let outcome = toolByID[toolCall.id]?.text ?? "Выполнение инструмента не завершено."
                            let line = "Вызов инструмента \(toolCall.name): \(arguments)\nРезультат:\n\(outcome)"
                            text += (text.isEmpty ? "" : "\n\n") + line
                        }
                        if !text.isEmpty {
                            result.append(["role": "assistant", "content": text])
                        }
                        index = next
                        continue
                    }
                    var calls: [[String: Any]] = []
                    var toolOutputs: [[String: Any]] = []
                    var usedIDs = Set<String>()
                    for toolCall in message.toolCalls {
                        var callID = toolCall.id
                        if callID.isEmpty {
                            callID = makeCallID()
                        }
                        if usedIDs.contains(callID) {
                            var suffix = 1
                            while usedIDs.contains(callID + "_\(suffix)") { suffix += 1 }
                            callID = callID + "_\(suffix)"
                        }
                        usedIDs.insert(callID)
                        calls.append([
                            "id": callID,
                            "type": "function",
                            "function": [
                                "name": toolCall.name,
                                "arguments": toolCall.arguments.isEmpty ? "{}" : toolCall.arguments
                            ]
                        ])
                        let toolText: String
                        if let stored = toolByID[callID] {
                            toolText = stored.text
                        } else if let stored = toolByID[toolCall.id] {
                            toolText = stored.text
                        } else {
                            toolText = "Выполнение инструмента не завершено."
                        }
                        toolOutputs.append([
                            "role": "tool",
                            "tool_call_id": callID,
                            "name": toolCall.name,
                            "content": toolText
                        ])
                    }
                    var assistantMessage: [String: Any] = [
                        "role": "assistant",
                        "tool_calls": calls
                    ]
                    assistantMessage["content"] = message.text.isEmpty ? NSNull() : message.text
                    result.append(assistantMessage)
                    result.append(contentsOf: toolOutputs)
                    index = next
                }
            case .tool:
                index += 1
            case .system:
                index += 1
            @unknown default:
                index += 1
            }
        }
        // Auto-compaction: when the request outgrows 80% of the window, the
        // turns fitContext is about to drop are first summarised into the
        // system prompt, so the model keeps their gist.
        let window = max(1, effectiveContextWindow(for: selection))
        let budgetChars = max(8_000, Int(Double(window) * 3.0 * 0.8))
        let totalChars = result.reduce(0) { $0 + AppModel.messageCharCount($1) }
        if totalChars > budgetChars {
            var userPositions: [Int] = []
            for position in 1..<result.count where (result[position]["role"] as? String) == "user" {
                userPositions.append(position)
                if userPositions.count == 2 { break }
            }
            if userPositions.count >= 2 {
                let summary = AppModel.extractiveSummary(apiMessages: Array(result[1..<userPositions[1]]))
                if !summary.isEmpty, let system = result[0]["content"] as? String {
                    result[0]["content"] = system + "\n\nСводка предыдущих ходов (авто-сжатие):\n" + summary
                }
            }
        }
        fitContext(&result, for: thread)
        return result
    }

    /// Keeps the request inside the model's context window: long tool results
    /// are shortened, then the oldest complete turns are dropped, keeping the
    /// system prompt and the last turn.
    private func fitContext(_ messages: inout [[String: Any]], for thread: ChatThread) {
        guard messages.count > 1 else { return }
        let window = max(1, effectiveContextWindow(for: modelSelection(forThread: thread)))
        let budget = max(8_000, Int(Double(window) * 3.0 * 0.8))
        let maxToolChars = 12_000
        func messageLength(_ message: [String: Any]) -> Int {
            var total = 0
            if let content = message["content"] as? String { total += content.count }
            if let calls = message["tool_calls"] as? [[String: Any]] {
                for call in calls {
                    if let function = call["function"] as? [String: Any],
                       let arguments = function["arguments"] as? String {
                        total += arguments.count
                    }
                }
            }
            return total
        }
        for index in messages.indices where index > 0 {
            guard (messages[index]["role"] as? String) == "tool",
                  let content = messages[index]["content"] as? String,
                  content.count > maxToolChars else { continue }
            let head = content.prefix(maxToolChars * 2 / 3)
            let tail = content.suffix(maxToolChars / 3)
            let skipped = max(0, content.count - head.count - tail.count)
            messages[index]["content"] = String(head) + "\n… [вывод сокращён: \(skipped) симв.] …\n" + String(tail)
        }
        var total = messages.reduce(0) { $0 + messageLength($1) }
        while total > budget, messages.count > 2 {
            var userIndices: [Int] = []
            for index in 1..<messages.count where (messages[index]["role"] as? String) == "user" {
                userIndices.append(index)
            }
            guard userIndices.count >= 2 else { break }
            let start = userIndices[0]
            let end = userIndices[1]
            let dropped = messages[start..<end].reduce(0) { $0 + messageLength($1) }
            messages.removeSubrange(start..<end)
            total -= dropped
        }
        var limit = maxToolChars
        while total > budget, limit > 800 {
            limit = max(800, limit / 2)
            for index in messages.indices where index > 0 {
                guard (messages[index]["role"] as? String) == "tool",
                      let content = messages[index]["content"] as? String,
                      content.count > limit else { continue }
                messages[index]["content"] = String(content.prefix(limit)) + "\n… [вывод сокращён]"
            }
            total = messages.reduce(0) { $0 + messageLength($1) }
        }
    }

    func systemPrompt(project: Project, thread: ChatThread, accessMode: AccessMode? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy, HH:mm"
        let now = formatter.string(from: Date())
        let mode = accessMode ?? config.accessMode

        var sections: [String] = []
        sections.append("""
        Ты — Melon Harness, агентный ИИ-ассистент для разработки в macOS. Приложение построено вокруг плагинов: панели и инструменты появляются только у включённых плагинов. Ты работаешь внутри приложения вместе с пользователем: видишь рабочую папку (проект или рабочую область по умолчанию), можешь читать и редактировать файлы, искать по коду, запускать команды и открывать страницы в браузере. Отвечай на языке пользователя (обычно по-русски), по делу, кратко и без лишних вступлений. Не выдумывай содержимое файлов и результаты команд: проверяй их инструментами.
        """)

        var context: [String] = []
        context.append("Сейчас: \(now).")
        let activePlugins = enabledPlugins().map(\.title).joined(separator: ", ")
        context.append("Включённые плагины: \(activePlugins). Инструменты выключенных плагинов недоступны — если нужного инструмента нет, скажи, какой плагин включить.")
        if !config.toolsEnabled {
            context.append("Все инструменты выключены пользователем в настройках Melon API. Отвечай только текстом, не вызывай инструменты.")
        }
        if thread.chatMode == true {
            context.append("Режим чата: инструменты отключены для этого чата. Отвечай только текстом, не вызывай инструменты.")
        }
        if config.planMode {
            if thread.planApproved == true {
                context.append("Plan Mode: план утверждён пользователем — выполняй его инструментами.")
            } else {
                context.append("Plan Mode включён: сначала составь короткий план и дождись подтверждения пользователя. Инструменты записи скрыты до кнопки «Утвердить план».")
            }
        }
        context.append("Режим доступа: «\(mode.title)». \(mode.detail)")
        if let summary = thread.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            context.append("Сводка предыдущих ходов (сжато, используй как память, не пересказывай целиком):\n\(summary)")
        }
        if let goal = thread.goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty, thread.goalDone != true {
            context.append("Цель пользователя в этом чате: \(goal). Двигайся к ней и скажи, когда она выполнена.")
        }
        if isDefaultWorkspace(project) {
            context.append("Рабочая область по умолчанию (чат без проекта): «\(AppModel.defaultWorkspaceName)». Это полноценная рабочая папка: файловые инструменты, терминал и present доступны в ней без привязки к проекту. Не отказывайся создавать в ней файлы и не говори, что для записи нужен проект.")
            context.append("Рабочая папка (корень рабочей области): \(project.path)")
            let top = ProjectFiles.topLevelSummary(root: project.url, limit: 60)
            context.append("Содержимое рабочей папки (без тяжёлых папок):\n\(top)")
            if let instructions = projectInstructions(for: project) {
                context.append("Инструкции рабочей области (следуй им, если они не противоречат запросу пользователя):\n\(instructions)")
            }
        } else {
            context.append("Открытый проект: «\(project.name)».")
            context.append("Рабочая папка (корень проекта): \(project.path)")
            if let dependencies = project.dependencies, !dependencies.isEmpty {
                context.append("Зависимости рабочей области (дополнительные папки проекта):\n" + dependencies.map { "- " + $0 }.joined(separator: "\n"))
            }
            let top = ProjectFiles.topLevelSummary(root: project.url, limit: 60)
            context.append("Содержимое корня (без тяжёлых папок):\n\(top)")
            if let instructions = projectInstructions(for: project) {
                context.append("Инструкции проекта (следуй им, если они не противоречат запросу пользователя):\n\(instructions)")
            }
        }
        if !config.toolsEnabled {
            context.append("Инструменты отключены пользователем в настройках Melon API. Отвечай только текстом, не вызывай инструменты.")
        }
        sections.append("Контекст:\n" + context.joined(separator: "\n\n"))

        var toolLines: [String] = []
        for plugin in enabledPlugins() {
            let definition = CoreRegistry.plugin(plugin.rawValue)
            let title = definition?.title ?? plugin.title
            let manifestTools = (definition?.tools ?? plugin.tools).filter { CoreRegistry.isToolListed($0) }
            let tools = manifestTools.filter {
                isToolAvailable(name: $0, thread: thread, hasProject: true, accessMode: mode)
            }
            if manifestTools.isEmpty {
                let caption = definition?.caption ?? plugin.caption
                toolLines.append("- \(title): инструментов нет. \(caption)")
            } else if tools.isEmpty {
                toolLines.append("- \(title): инструменты недоступны в текущем режиме доступа или до утверждения плана.")
            } else {
                let described = tools.map { HarnessTools.promptLine(for: $0) }.joined(separator: "; ")
                let hidden = manifestTools.count - tools.count
                let suffix = hidden > 0 ? " Ещё \(hidden) недоступно в текущем режиме." : ""
                toolLines.append("- \(title): \(described).\(suffix)")
            }
        }
        sections.append("""
        Инструменты (канонические имена; только доступные в текущем режиме доступа и Plan Mode, у включённых плагинов и заявленные в манифесте):
        \(toolLines.joined(separator: "\n"))
        В новых вызовах используй канонические имена; list_files, read_file, search_files, write_file, edit_file, run_command и fetch_url работают только как старые алиасы и подчиняются тому же режиму доступа. Если инструмента нет в списке — он скрыт режимом доступа или Plan Mode, плагин выключен или манифест его не заявляет — не вызывай его.
        """)

        let skills = SkillRegistry.scan(projectRoot: project.url)
        if !skills.isEmpty {
            var skillLines = ["Доступные навыки (загружай через skill(name), если задача совпадает с описанием):"]
            var skillChars = 0
            var listed = 0
            for skill in skills {
                let description = skill.description.isEmpty
                    ? "без описания"
                    : Formatting.truncated(Formatting.cleanOneLine(skill.description), limit: 140)
                let line = "- \(skill.name): \(description)"
                if listed >= 80 || skillChars + line.count > 8000 {
                    skillLines.append("… ещё \(skills.count - listed) навыков; каталог сокращён, но skill(name) ищет по полному списку.")
                    break
                }
                skillLines.append(line)
                skillChars += line.count + 1
                listed += 1
            }
            sections.append("Навыки:\n" + skillLines.joined(separator: "\n"))
        }

        sections.append("""
        Правила работы:
        1. Если задача связана с кодом, сначала исследуй проект инструментами, затем меняй файлы. Не угадывай содержимое.
        2. Для каждого изменённого файла держи правки точными и минимальными; не переписывай несвязанный код и не удаляй чужие изменения.
        3. Можно вызывать несколько инструментов подряд в одном ходе. После результата инструмента продолжай, пока задача не выполнена.
        4. После изменений, когда это уместно, запусти сборку/тесты/линтер и исправь найденные ошибки. Если проверка недоступна, честно скажи об этом.
        5. Избегай разрушительных команд (rm -rf, git reset --hard, git clean -fd, force push) без явной необходимости. Не коммить и не пушь без просьбы.
        6. Не раскрывай API-ключи, токены и секреты. Не выводи .env целиком без просьбы; не копируй секреты в ответ.
        7. Если запрос неоднозначен, выбери разумный вариант и коротко скажи, что сделал. Не задавай вопросов, на которые можешь ответить сам.
        8. В финальном ответе кратко перечисли, что изменено и что проверено. Называй файлы относительными путями в `обратных кавычках`.
        9. Если инструмент вернул ошибку, прочитай её и исправь подход; не повторяй тот же вызов без изменений.
        10. На простой вопрос можно ответить без инструментов.
        11. Не показывай пользователю сырые JSON-аргументы инструментов без необходимости; объясняй результат по-человечески.
        12. Если нужного инструмента нет среди доступных, честно скажи, какой плагин включить или какой инструмент эта сборка ещё не поддерживает.
        13. Если используешь todo_write, держи статусы актуальными: перед финальным ответом отметь выполненные задачи completed, а незавершённые — pending. Не оставляй задачу «в работе», когда ход закончен или ты упёрся в ограничение; коротко объясни, что осталось.
        """)
        return sections.joined(separator: "\n\n")
    }

    private func projectInstructions(for project: Project) -> String? {
        let candidates = ["AGENTS.md", "CLAUDE.md", ".melon/instructions.md", ".melon.md"]
        var parts: [String] = []
        for name in candidates {
            let url = project.url.appendingPathComponent(name)
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber, size.intValue <= 60_000,
                  let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            parts.append("# \(name)\n" + Formatting.truncated(trimmed, limit: 7000))
            if parts.joined(separator: "\n\n").count > 9000 { break }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Single availability predicate for both function calling and the system
    /// prompt: core manifest, plugin switch, access mode and Plan Mode agree.
    func isToolAvailable(
        name: String,
        thread: ChatThread?,
        hasProject: Bool,
        accessMode: AccessMode? = nil
    ) -> Bool {
        let mode = accessMode ?? config.accessMode
        let targetThread = thread ?? activeThread
        guard CoreRegistry.isToolListed(name) else { return false }
        guard HarnessTools.isAllowed(name: name, accessMode: mode) else { return false }
        if config.planMode, targetThread?.planApproved != true, HarnessTools.mutatingTools.contains(name) {
            return false
        }
        if !hasProject, HarnessTools.requiresProject.contains(name) { return false }
        if let plugin = HarnessTools.plugin(for: name), !isPluginEnabled(plugin) { return false }
        return true
    }

    func toolSchemas(hasProject: Bool, thread: ChatThread? = nil, accessMode: AccessMode? = nil) -> [[String: Any]] {
        guard config.toolsEnabled else { return [] }
        if (thread ?? activeThread)?.chatMode == true { return [] }
        return HarnessTools.schemas.filter { item in
            guard let function = item["function"] as? [String: Any],
                  let name = function["name"] as? String else { return false }
            return isToolAvailable(name: name, thread: thread, hasProject: hasProject, accessMode: accessMode)
        }
    }

    // MARK: - Helpers

    /// Returns todos as they are when the agent is idle: nothing is being
    /// worked on, so in-progress tasks become pending.
    static func settleIdleTodos(_ todos: [TodoItem]?) -> [TodoItem]? {
        guard let todos, !todos.isEmpty else { return todos }
        return todos.map { item in
            var updated = item
            if updated.status == .inProgress { updated.status = .pending }
            return updated
        }
    }

    /// A model may end its turn while a todo is still marked in progress.
    /// Once the agent is idle nothing is actually being worked on, so those
    /// tasks go back to pending and the todo bar stops claiming live work.
    func settleInProgressTodos(threadID: UUID) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }),
              let todos = threads[index].todos, !todos.isEmpty else { return }
        let settled = AppModel.settleIdleTodos(todos) ?? todos
        guard settled != todos else { return }
        threads[index].todos = settled
        bumpScroll(threadID)
        save()
    }

    private func makeCallID() -> String {
        "call_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(20)
    }

    private func storeToolResult(
        threadID: UUID,
        assistantMessageID: UUID,
        callID: String,
        result: ToolResult,
        durationMs: Int
    ) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == assistantMessageID }),
              let callIndex = threads[threadIndex].messages[messageIndex].toolCalls.firstIndex(where: { $0.id == callID }) else {
            return
        }
        let stored = ToolOutputStore.store(output: result.content, callID: callID, directory: dataDirectory)
        threads[threadIndex].messages[messageIndex].toolCalls[callIndex].result = stored.content
        threads[threadIndex].messages[messageIndex].toolCalls[callIndex].isError = result.isError
        threads[threadIndex].messages[messageIndex].toolCalls[callIndex].durationMs = durationMs
        threads[threadIndex].messages[messageIndex].toolCalls[callIndex].outputPath = stored.path
        let toolName = threads[threadIndex].messages[messageIndex].toolCalls[callIndex].name
        threads[threadIndex].messages.append(
            ChatMessage(
                role: .tool,
                text: stored.content,
                toolCallID: callID,
                name: toolName,
                isError: result.isError
            )
        )
        threads[threadIndex].updatedAt = Date()
        bumpScroll(threadID)
        save()
    }

    private func markRemainingToolCallsCancelled(threadID: UUID, assistantMessageID: UUID, from startIndex: Int) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == assistantMessageID }) else {
            return
        }
        let calls = threads[threadIndex].messages[messageIndex].toolCalls
        guard startIndex < calls.count else { return }
        for index in startIndex..<calls.count where calls[index].result == nil {
            let call = calls[index]
            threads[threadIndex].messages[messageIndex].toolCalls[index].result = "Отменено пользователем."
            threads[threadIndex].messages[messageIndex].toolCalls[index].isError = false
            threads[threadIndex].messages.append(
                ChatMessage(
                    role: .tool,
                    text: "Отменено пользователем.",
                    toolCallID: call.id,
                    name: call.name,
                    isError: false
                )
            )
        }
        bumpScroll(threadID)
        save()
    }

    private func cleanupEmptyAssistant(threadID: UUID, messageID: UUID) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
        let message = threads[threadIndex].messages[messageIndex]
        if message.text.isEmpty
            && (message.reasoning ?? "").isEmpty
            && message.toolCalls.isEmpty
            && message.usage == nil {
            threads[threadIndex].messages.remove(at: messageIndex)
            bumpScroll(threadID)
            save()
        }
    }

    private func appendLimitMessage(threadID: UUID, limit: Int) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let text = "Достигнут лимит шагов инструментов (\(limit)). Уточните задачу или продолжите сообщением, чтобы агент пошёл дальше."
        threads[threadIndex].messages.append(ChatMessage(role: .assistant, text: text))
        threads[threadIndex].updatedAt = Date()
        bumpScroll(threadID)
        save()
    }

    private func handlePreStreamError(_ error: Error, threadID: UUID) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[threadIndex].messages.append(
            ChatMessage(role: .assistant, text: errorAssistantText(for: error), isError: true)
        )
        threads[threadIndex].updatedAt = Date()
        bumpScroll(threadID)
        save()
    }

    private func handleAgentError(_ error: Error, threadID: UUID, assistantMessageID: UUID) {
        guard let threadIndex = threads.firstIndex(where: { $0.id == threadID }),
              let messageIndex = threads[threadIndex].messages.firstIndex(where: { $0.id == assistantMessageID }) else {
            return
        }
        let text = errorAssistantText(for: error)
        LogService.shared.error("Ошибка агента: \(text.prefix(200))")
        if let urlError = error as? URLError, urlError.code == .timedOut {
            recordModelTimeout()
        } else if text.contains("таймаут") || text.lowercased().contains("timeout") {
            recordModelTimeout()
        }
        let message = threads[threadIndex].messages[messageIndex]
        if message.text.isEmpty && (message.reasoning ?? "").isEmpty && message.toolCalls.isEmpty {
            threads[threadIndex].messages[messageIndex].text = text
            threads[threadIndex].messages[messageIndex].isError = true
        } else {
            // Keep the reasoning, commands and partial answer visible and
            // finish the same message with an explicit error card.
            let partial = !message.text.isEmpty || !(message.reasoning ?? "").isEmpty
            threads[threadIndex].messages[messageIndex].errorNotice = text + (partial ? " Частичный ответ сохранён — можно нажать «Продолжить» или «Повторить»." : "")
            threads[threadIndex].messages[messageIndex].isError = true
        }
        threads[threadIndex].messages[messageIndex].finishedAt = Date()
        threads[threadIndex].updatedAt = Date()
        bumpScroll(threadID)
        save()
    }

    func errorAssistantText(for error: Error) -> String {
        if let api = error as? MelonAPIError {
            var message = api.message
            if api.statusCode == 401 {
                message += "\nПроверьте API-ключ в разделе Melon API."
            } else if api.statusCode == 402 {
                message += "\nПополните баланс в личном кабинете Melon.su."
            } else if api.statusCode == 404 {
                message += "\nПроверьте ID модели в каталоге Melon API."
            } else if api.statusCode == 429 {
                message += "\nПодождите немного или проверьте лимиты ключа."
            }
            return message
        }
        if error is CancellationError { return "Запрос отменён." }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "Сервер не ответил вовремя или перестал присылать ответ (таймаут 90 с)."
            case .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed:
                return "Соединение с API прервано. Проверьте сеть и повторите запрос."
            default:
                break
            }
        }
        return "Нет ответа от Melon API. " + Formatting.errorText(error)
    }

    private func waitWhilePaused() async {
        while isAgentPaused && !Task.isCancelled {
            if agentStatusText != "Пауза" {
                agentStatusText = "Пауза"
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if !Task.isCancelled, agentStatusText == "Пауза" {
            agentStatusText = "Melon думает…"
        }
    }

    private func finishAgentState(threadID: UUID) {
        markThreadReadIfVisible(threadID)
        cancelRunningSubagents()
        settleInProgressTodos(threadID: threadID)
        // Drop queue items whose chat was deleted. Follow-ups of the stopped
        // chat were already removed by stopAgent(); prompts queued while the
        // stop was finishing stay and start next instead of being lost.
        queuedPrompts.removeAll { item in
            guard let itemThread = item.threadID else { return true }
            return !threads.contains(where: { $0.id == itemThread })
        }
        let next = queuedPrompts.first
        isAgentRunning = false
        isStreaming = false
        streamingThreadID = nil
        runningThreadID = nil
        isAgentPaused = false
        agentPausedAt = nil
        pausedStreamEvents.removeAll()
        pauseFlushHandler = nil
        agentStatusText = ""
        agentToolCount = 0
        continuationThreadID = nil
        streamTask = nil

        var startedNext = false
        if let next, let targetThreadID = next.threadID,
           let index = threads.firstIndex(where: { $0.id == targetThreadID }) {
            queuedPrompts.removeAll { $0.id == next.id }
            threads[index].messages.append(ChatMessage(role: .user, text: next.text, attachments: next.attachments))
            threads[index].updatedAt = Date()
            bumpScroll(targetThreadID)
            save()
            startedNext = true
            DispatchQueue.main.async { [weak self] in
                self?.startAgent(for: targetThreadID)
            }
        }
        if !startedNext {
            notifyAgentFinished(threadID: threadID)
        }
    }
}
