import Foundation
import SwiftUI

/// Live snapshot of the assistant message currently being streamed.
/// The hub is observed only by the chat view; the sidebar, composer and right
/// bar never recalculate their bodies on a token.
struct LiveStreamSnapshot: Equatable {
    let messageID: UUID
    let roundID: UUID
    let roundText: String
    let roundReasoning: String
    let text: String
    let reasoning: String
}

final class StreamingHub: ObservableObject {
    @Published private(set) var active: LiveStreamSnapshot?

    private var messageID: UUID?
    private var roundID: UUID?
    private var baseText = ""
    private var baseReasoning = ""
    private var liveText = ""
    private var liveReasoning = ""

    func begin(messageID: UUID, roundID: UUID, baseText: String, baseReasoning: String) {
        self.messageID = messageID
        self.roundID = roundID
        self.baseText = baseText
        self.baseReasoning = baseReasoning
        liveText = ""
        liveReasoning = ""
        publish()
    }

    func append(text: String = "", reasoning: String = "") {
        guard messageID != nil else { return }
        if !text.isEmpty { liveText += text }
        if !reasoning.isEmpty { liveReasoning += reasoning }
        if !text.isEmpty || !reasoning.isEmpty { publish() }
    }

    func finish(messageID: UUID? = nil) {
        guard let current = self.messageID else { return }
        if let messageID, messageID != current { return }
        self.messageID = nil
        self.roundID = nil
        baseText = ""
        baseReasoning = ""
        liveText = ""
        liveReasoning = ""
        active = nil
    }

    func snapshot(for messageID: UUID) -> LiveStreamSnapshot? {
        guard active?.messageID == messageID else { return nil }
        return active
    }

    private func publish() {
        guard let messageID, let roundID else { return }
        let fullText = baseText + liveText
        let fullReasoning = baseReasoning + liveReasoning
        active = LiveStreamSnapshot(
            messageID: messageID,
            roundID: roundID,
            roundText: liveText,
            roundReasoning: liveReasoning,
            text: fullText,
            reasoning: fullReasoning
        )
    }
}

extension ChatMessage {
    /// Applies the live stream snapshot to a copy of the stored message so the
    /// chat renders tokens immediately while `threads` updates at a slow pace.
    func applyingLiveStream(_ live: LiveStreamSnapshot) -> ChatMessage {
        var copy = self
        copy.text = live.text
        copy.reasoning = live.reasoning
        if copy.rounds == nil {
            copy.rounds = []
        }
        if let index = copy.rounds?.firstIndex(where: { $0.id == live.roundID }) {
            copy.rounds?[index].text = live.roundText
            copy.rounds?[index].reasoning = live.roundReasoning
        } else {
            copy.rounds?.append(AssistantRound(
                id: live.roundID,
                text: live.roundText,
                reasoning: live.roundReasoning
            ))
        }
        return copy
    }
}
