import Foundation

extension AppModel {
    struct SidebarSnapshot {
        let projects: [Project]
        let threads: [ChatThread]
        let archived: [ChatThread]
        let messages: [MessageSearchResult]
    }

    /// Sidebar projections cached by (revisions, query, selected project).
    /// During streaming `threads` updates at most ~5 times per second; token
    /// updates go through StreamingHub and never invalidate the sidebar.
    func sidebarSnapshot(query rawQuery: String) -> SidebarSnapshot {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = "\(threadsRevision)|\(projectsRevision)|\(query)|\(selectedProjectID?.uuidString ?? "-")"
        if let cached = sidebarCache, cached.key == key { return cached.value }

        let sortedProjects = projects.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
        let visibleProjects: [Project]
        if query.isEmpty {
            visibleProjects = sortedProjects
        } else {
            visibleProjects = sortedProjects.filter { project in
                project.name.lowercased().contains(query)
                    || project.path.lowercased().contains(query)
                    || threads.contains(where: {
                        $0.projectID == project.id && $0.title.lowercased().contains(query)
                    })
            }
        }

        let activeDefaultThreads = threads
            .filter { thread in
                guard thread.projectID == nil && !thread.archived else { return false }
                return query.isEmpty || thread.title.lowercased().contains(query)
            }
            .sorted { $0.updatedAt > $1.updatedAt }

        let archivedBase = archivedThreadsForSelectedProject
        let archivedFiltered = query.isEmpty
            ? archivedBase
            : archivedBase.filter { $0.title.lowercased().contains(query) }

        let messages = query.count >= 2 ? searchMessagesUncached(query, limit: 20) : []
        let snapshot = SidebarSnapshot(
            projects: visibleProjects,
            threads: activeDefaultThreads,
            archived: archivedFiltered,
            messages: messages
        )
        sidebarCache = (key, snapshot)
        return snapshot
    }

    /// Full-text message search with a revision cache; streaming flushes do
    /// not rescan every message unless `threads` actually changed.
    func searchMessages(_ rawQuery: String, limit: Int = 20) -> [MessageSearchResult] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }
        let normalized = query.lowercased()
        if let cached = messageSearchCache, cached.revision == threadsRevision, cached.query == normalized {
            return Array(cached.results.prefix(limit))
        }
        let results = searchMessagesUncached(query, limit: 20)
        messageSearchCache = (threadsRevision, normalized, results)
        return Array(results.prefix(limit))
    }

    func searchMessagesUncached(_ query: String, limit: Int) -> [MessageSearchResult] {
        var results: [MessageSearchResult] = []
        for thread in threads where !thread.archived {
            for message in thread.messages where message.role == .user || message.role == .assistant {
                guard !message.isError else { continue }
                guard let range = message.text.range(of: query, options: .caseInsensitive) else { continue }
                let text = message.text
                let start = text.index(range.lowerBound, offsetBy: -28, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: 64, limitedBy: text.endIndex) ?? text.endIndex
                var snippet = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ")
                if start > text.startIndex { snippet = "…" + snippet }
                if end < text.endIndex { snippet += "…" }
                results.append(MessageSearchResult(
                    threadID: thread.id,
                    messageID: message.id,
                    threadTitle: thread.title,
                    snippet: snippet,
                    date: message.createdAt
                ))
                if results.count >= limit { break }
            }
            if results.count >= limit { break }
        }
        return results.sorted { $0.date > $1.date }
    }
}
