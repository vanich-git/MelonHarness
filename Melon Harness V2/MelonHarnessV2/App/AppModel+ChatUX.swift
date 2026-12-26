import Foundation
import SwiftUI

/// One user request on the right-side navigator of the chat, like the request
/// outline in DeepSeek Harness.
struct ChatRequestMark: Identifiable, Equatable {
    let id: UUID
    let number: Int
    let preview: String
    let createdAt: Date
}

private final class MarkdownBlocksBox: NSObject {
    let blocks: [GlassMarkdownBlock]

    init(_ blocks: [GlassMarkdownBlock]) {
        self.blocks = blocks
    }
}

private final class MarkdownInlineBox: NSObject {
    let value: AttributedString

    init(_ value: AttributedString) {
        self.value = value
    }
}

// MARK: - Chat paging, request navigator and markdown cache

@MainActor
extension AppModel {
    /// Messages rendered at once: the newest block of this size is shown first,
    /// older blocks load as the reader scrolls up.
    static let chatPageSize = 40

    /// The slice of visible messages rendered now: the newest `visibleCount`.
    static func chatWindow(_ messages: [ChatMessage], visibleCount: Int) -> [ChatMessage] {
        guard visibleCount < messages.count else { return messages }
        return Array(messages.suffix(max(0, visibleCount)))
    }

    /// Whether older messages are still hidden behind the rendered block.
    static func chatHasOlder(_ messages: [ChatMessage], visibleCount: Int) -> Bool {
        visibleCount < messages.count
    }

    /// Next window size after loading an older block; nil when everything is
    /// already visible.
    static func expandedChatWindow(
        _ messages: [ChatMessage],
        visibleCount: Int,
        pageSize: Int? = nil
    ) -> Int? {
        let page = pageSize ?? chatPageSize
        guard visibleCount < messages.count else { return nil }
        return min(messages.count, max(0, visibleCount) + max(1, page))
    }

    /// Window size that also includes the target message (for jumping from the
    /// request navigator or search), keeping a little context around it.
    static func chatWindow(
        revealing messageID: UUID,
        in messages: [ChatMessage],
        visibleCount: Int,
        context: Int = 3
    ) -> Int {
        guard let index = messages.firstIndex(where: { $0.id == messageID }) else { return visibleCount }
        let needed = messages.count - index + max(0, context)
        return min(messages.count, max(visibleCount, needed))
    }

    /// User requests for the right-side navigator: number, preview and time.
    static func chatRequests(in messages: [ChatMessage]) -> [ChatRequestMark] {
        var result: [ChatRequestMark] = []
        for message in messages where message.role == .user {
            let text = Formatting.cleanOneLine(message.text)
            result.append(
                ChatRequestMark(
                    id: message.id,
                    number: result.count + 1,
                    preview: Formatting.truncated(text, limit: 180),
                    createdAt: message.createdAt
                )
            )
        }
        return result
    }

    /// Cached request marks for the open chat: streaming tokens do not change
    /// the user messages, so the navigator is not rebuilt on every flush.
    func chatRequests(for thread: ChatThread) -> [ChatRequestMark] {
        let lastUserID = thread.messages.last(where: { $0.role == .user })?.id.uuidString ?? ""
        let key = "\(thread.messages.count)|\(lastUserID)"
        if let cache = chatRequestsCache, cache.threadID == thread.id, cache.key == key {
            return cache.marks
        }
        let marks = Self.chatRequests(in: thread.visibleMessages)
        chatRequestsCache = (thread.id, key, marks)
        return marks
    }

    // MARK: - Markdown cache

    /// Version of the document link resolution: changes with files and the
    /// open project, so cached inline markdown never keeps stale links.
    var documentLinkVersion: Int {
        filesRevision &* 1_000_003 &+ (selectedProjectID?.uuidString.hashValue ?? 0)
    }

    private static let markdownBlocksCache: NSCache<NSString, MarkdownBlocksBox> = {
        let cache = NSCache<NSString, MarkdownBlocksBox>()
        cache.countLimit = 400
        cache.totalCostLimit = 20 * 1024 * 1024
        return cache
    }()

    private static let markdownInlineCache: NSCache<NSString, MarkdownInlineBox> = {
        let cache = NSCache<NSString, MarkdownInlineBox>()
        cache.countLimit = 600
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    /// Parsed markdown blocks of a message, cached by its text: while tokens
    /// stream into one message, the other visible messages do not parse again.
    func markdownBlocks(_ text: String) -> [GlassMarkdownBlock] {
        let key = text as NSString
        if let cached = Self.markdownBlocksCache.object(forKey: key) {
            return cached.blocks
        }
        let blocks = GlassMarkdownParser.parse(text)
        Self.markdownBlocksCache.setObject(MarkdownBlocksBox(blocks), forKey: key, cost: max(1, text.utf16.count * 2))
        return blocks
    }

    /// Inline markdown (code chips and document links) of a message, cached by
    /// its text and the current document link version.
    func markdownInline(_ raw: String, size: CGFloat) -> AttributedString {
        let key = "\(documentLinkVersion)|\(Int((size * 10).rounded()))|\(raw)" as NSString
        if let cached = Self.markdownInlineCache.object(forKey: key) {
            return cached.value
        }
        let value = GlassMarkdownParser.inline(raw, size: size) { [weak self] token in
            self?.documentLinkURL(token)
        }
        Self.markdownInlineCache.setObject(MarkdownInlineBox(value), forKey: key, cost: raw.utf16.count * 2)
        return value
    }
}
