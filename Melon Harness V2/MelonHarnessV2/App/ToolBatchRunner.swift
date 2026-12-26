import Foundation

/// Runs independent read-only tool calls concurrently (bounded concurrency)
/// while preserving the model's original call order in the results array.
enum ToolBatchRunner {
    static let maxParallel = 3

    private static let parallelSafeTools: Set<String> = [
        "read", "read_file", "grep", "search_files", "glob", "list_files",
        "read_image", "skill", "web_fetch", "fetch_url", "web_search",
        "list_session", "list_workspace", "list_agents", "list_subagent_models",
        "job_list"
    ]

    static func isParallelSafe(_ name: String) -> Bool {
        parallelSafeTools.contains(name)
    }

    static func batches<T>(_ items: [T], name: (T) -> String, limit: Int = maxParallel) -> [[T]] {
        var result: [[T]] = []
        var current: [T] = []
        for item in items {
            if isParallelSafe(name(item)) {
                current.append(item)
                if current.count >= limit {
                    result.append(current)
                    current = []
                }
            } else {
                if !current.isEmpty { result.append(current); current = [] }
                result.append([item])
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    static func run<T>(items: [T], limit: Int = maxParallel, operation: @escaping (T) async -> ToolResult) async -> [ToolResult] {
        guard !items.isEmpty else { return [] }
        let bounded = max(1, min(limit, items.count))
        var results = Array(repeating: ToolResult(content: "", isError: false, summary: ""), count: items.count)
        await withTaskGroup(of: (Int, ToolResult).self) { group in
            var next = 0
            for _ in 0..<bounded {
                let index = next
                next += 1
                let item = items[index]
                group.addTask {
                    let value = await operation(item)
                    return (index, value)
                }
            }
            while let (index, value) = await group.next() {
                results[index] = value
                if next < items.count {
                    let queued = next
                    next += 1
                    let item = items[queued]
                    group.addTask {
                        let value = await operation(item)
                        return (queued, value)
                    }
                }
            }
        }
        return results
    }
}
