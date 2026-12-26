import Foundation

struct AgentStep: Identifiable {
    let id = UUID()
    let at: Date
    let tool: String
    let durationMs: Int
    let resultBytes: Int
    let isError: Bool
}

extension AppModel {
    func recordAgentStep(tool: String, durationMs: Int, resultBytes: Int, isError: Bool) {
        agentSteps.append(AgentStep(
            at: Date(),
            tool: tool,
            durationMs: durationMs,
            resultBytes: resultBytes,
            isError: isError
        ))
        if agentSteps.count > 25 {
            agentSteps.removeFirst(agentSteps.count - 25)
        }
    }

    func recordModelRequest() {
        modelRequestCount += 1
    }

    func recordModelRetry() {
        modelRetryCount += 1
    }

    func recordModelTimeout() {
        modelTimeoutCount += 1
    }

    /// Compact steps for diagnostics without leaking prompt or file contents.
    func agentStepsDiagnostics() -> [String] {
        guard !agentSteps.isEmpty else { return ["- шагов агента ещё не было"] }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return agentSteps.map { step in
            let time = formatter.string(from: step.at)
            return "- \(time) \(step.tool) · \(step.durationMs) мс · \(step.resultBytes) Б" + (step.isError ? " · ошибка" : "")
        }
    }

    func harnessFileSizeDescription() -> String {
        let path = store.fileURL.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return "нет файла" }
        return Formatting.bytes(size.int64Value)
    }
}
