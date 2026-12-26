import Foundation

struct TaskBoardError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct TeamTask: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String = ""
    var status: String = "pending"
    var owner: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

private struct TeamTasksFile: Codable {
    var tasks: [TeamTask]?
}

/// Shared task board for team-style work across chats (`team_tasks.json` in
/// the app data folder), next to the local IM bridge. It is a plain JSON file,
/// so another chat, a subagent or the user can read and edit the same tasks.
final class TeamTaskService {
    static let statuses = ["pending", "in_progress", "completed"]

    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("team_tasks.json") }
    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Operations

    func all() throws -> [TeamTask] {
        lock.lock()
        defer { lock.unlock() }
        return try load()
    }

    func list(status rawStatus: String?, limit: Int = 50) throws -> String {
        var tasks = try all()
        if let rawStatus, !rawStatus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let status = try Self.validatedStatus(rawStatus)
            tasks = tasks.filter { $0.status == status }
        }
        guard !tasks.isEmpty else {
            return "Общие задачи (\(fileURL.path)): задач нет" + (rawStatus?.isEmpty == false ? " со статусом \(rawStatus ?? "")." : ".")
        }
        let shown = Array(tasks.prefix(max(1, min(200, limit))))
        var lines = ["Общие задачи (\(shown.count) из \(tasks.count)) · файл: \(fileURL.path)"]
        for task in shown {
            var line = "- \(task.id) · \(task.status) · исполнитель: \(task.owner.isEmpty ? "—" : task.owner) · «\(Formatting.truncated(task.title, limit: 100))»"
            if !task.detail.isEmpty {
                line += "\n  " + Formatting.truncated(task.detail, limit: 600)
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    func get(id rawID: String) throws -> TeamTask {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw TaskBoardError("Не указан task_id.") }
        let tasks = try all()
        guard let task = tasks.first(where: { $0.id == id }) ?? tasks.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw TaskBoardError("Задача «\(id)» не найдена. Список: team_task_list.")
        }
        return task
    }

    func create(title rawTitle: String, detail rawDetail: String?, owner rawOwner: String?, status rawStatus: String?) throws -> String {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw TaskBoardError("Не указан title задачи.") }
        let status = try Self.validatedStatus(rawStatus ?? "pending")
        let now = Date()
        let task = TeamTask(
            id: "task-" + UUID().uuidString.prefix(6).lowercased(),
            title: Formatting.truncated(title, limit: 200),
            detail: (rawDetail ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            status: status,
            owner: (rawOwner ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: now,
            updatedAt: now
        )
        lock.lock()
        defer { lock.unlock() }
        var tasks = try load()
        tasks.append(task)
        try write(tasks)
        return "Создана задача \(task.id) · \(task.status) · «\(task.title)» · файл: \(fileURL.path)"
    }

    func update(id rawID: String, title rawTitle: String?, detail rawDetail: String?, owner rawOwner: String?, status rawStatus: String?) throws -> String {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw TaskBoardError("Не указан id задачи.") }
        guard rawTitle != nil || rawDetail != nil || rawOwner != nil || rawStatus != nil else {
            throw TaskBoardError("Не указано, что менять: передайте title, detail, owner или status.")
        }
        lock.lock()
        defer { lock.unlock() }
        var tasks = try load()
        guard let index = tasks.firstIndex(where: { $0.id == id }) ?? tasks.firstIndex(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw TaskBoardError("Задача «\(id)» не найдена. Список: team_tasks(action: \"list\").")
        }
        var task = tasks[index]
        if let rawTitle {
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw TaskBoardError("title задачи не может быть пустым.") }
            task.title = Formatting.truncated(title, limit: 200)
        }
        if let rawDetail { task.detail = rawDetail.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let rawOwner { task.owner = rawOwner.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let rawStatus { task.status = try Self.validatedStatus(rawStatus) }
        task.updatedAt = Date()
        tasks[index] = task
        try write(tasks)
        return "Задача \(task.id) обновлена · \(task.status) · исполнитель: \(task.owner.isEmpty ? "—" : task.owner) · «\(task.title)»"
    }

    func claim(id rawID: String, owner rawOwner: String) throws -> String {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw TaskBoardError("Не указан id задачи.") }
        let owner = rawOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty else { throw TaskBoardError("Не указан owner для claim.") }
        lock.lock()
        defer { lock.unlock() }
        var tasks = try load()
        guard let index = tasks.firstIndex(where: { $0.id == id }) ?? tasks.firstIndex(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw TaskBoardError("Задача «\(id)» не найдена. Список: team_tasks(action: \"list\").")
        }
        var task = tasks[index]
        guard task.status != "completed" else {
            throw TaskBoardError("Задача \(task.id) уже выполнена (completed); верните её в pending через update, если нужно взять снова.")
        }
        task.owner = owner
        task.status = "in_progress"
        task.updatedAt = Date()
        tasks[index] = task
        try write(tasks)
        return "Задача \(task.id) взята исполнителем \(owner) · in_progress · «\(task.title)»"
    }

    func delete(id rawID: String) throws -> String {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw TaskBoardError("Не указан id задачи.") }
        lock.lock()
        defer { lock.unlock() }
        var tasks = try load()
        guard let index = tasks.firstIndex(where: { $0.id == id }) ?? tasks.firstIndex(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw TaskBoardError("Задача «\(id)» не найдена. Список: team_task_list.")
        }
        let removed = tasks.remove(at: index)
        try write(tasks)
        return "Задача \(removed.id) «\(removed.title)» удалена."
    }

    // MARK: - Store

    static func validatedStatus(_ raw: String) throws -> String {
        let status = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard statuses.contains(status) else {
            throw TaskBoardError("Неизвестный статус «\(raw)». Допустимо: \(statuses.joined(separator: ", ")).")
        }
        return status
    }

    private func load() throws -> [TeamTask] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw TaskBoardError("Не удалось прочитать \(fileURL.path): \(error.localizedDescription)")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let array = try? decoder.decode([TeamTask].self, from: data) {
            return array
        }
        do {
            return try decoder.decode(TeamTasksFile.self, from: data).tasks ?? []
        } catch {
            throw TaskBoardError("team_tasks.json повреждён: \(error.localizedDescription)")
        }
    }

    private func write(_ tasks: [TeamTask]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let root = TeamTasksFile(tasks: tasks)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try encoder.encode(root)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            throw TaskBoardError("Не удалось сохранить \(fileURL.path): \(error.localizedDescription)")
        }
    }
}
