import Foundation

struct ScheduleError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ScheduledPrompt: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var prompt: String
    var everyMinutes: Int
    var projectID: UUID?
    var enabled: Bool
    var createdAt: Date
    var lastRunAt: Date?
    var nextRunAt: Date

    func isDue(at date: Date) -> Bool {
        enabled && nextRunAt <= date
    }
}

private struct SchedulesFile: Codable {
    var schedules: [ScheduledPrompt]?
}

/// Interval schedules that send a prompt to a new chat (in a project or in the
/// default workspace) while the app is open. Stored in `schedules.json` next
/// to the app store, private to the current user.
final class ScheduleService {
    static let minEveryMinutes = 1
    static let maxEveryMinutes = 10_080

    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("schedules.json") }
    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Operations

    func all() throws -> [ScheduledPrompt] {
        lock.lock()
        defer { lock.unlock() }
        return try load()
    }

    func create(title rawTitle: String, prompt rawPrompt: String, everyMinutes: Int, projectID: UUID?, now: Date = Date()) throws -> ScheduledPrompt {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ScheduleError("Не указан title расписания.") }
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw ScheduleError("Не указан prompt расписания.") }
        guard everyMinutes >= Self.minEveryMinutes, everyMinutes <= Self.maxEveryMinutes else {
            throw ScheduleError("every_minutes должно быть от \(Self.minEveryMinutes) до \(Self.maxEveryMinutes) минут.")
        }
        let schedule = ScheduledPrompt(
            id: "sched-" + UUID().uuidString.prefix(6).lowercased(),
            title: Formatting.truncated(title, limit: 120),
            prompt: Formatting.truncated(prompt, limit: 8_000),
            everyMinutes: everyMinutes,
            projectID: projectID,
            enabled: true,
            createdAt: now,
            lastRunAt: nil,
            nextRunAt: now.addingTimeInterval(TimeInterval(everyMinutes * 60))
        )
        lock.lock()
        defer { lock.unlock() }
        var items = try load()
        items.append(schedule)
        try write(items)
        return schedule
    }

    func delete(id rawID: String) throws -> ScheduledPrompt {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw ScheduleError("Не указан id расписания.") }
        lock.lock()
        defer { lock.unlock() }
        var items = try load()
        guard let index = items.firstIndex(where: { $0.id == id }) ?? items.firstIndex(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw ScheduleError("Расписание «\(id)» не найдено. Список: schedule_list.")
        }
        let removed = items.remove(at: index)
        try write(items)
        return removed
    }

    func view(id rawID: String) throws -> ScheduledPrompt {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw ScheduleError("Не указан id расписания.") }
        lock.lock()
        defer { lock.unlock() }
        let items = try load()
        guard let item = items.first(where: { $0.id == id }) ?? items.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw ScheduleError("Расписание «\(id)» не найдено. Список: schedule_list.")
        }
        return item
    }

    func update(
        id rawID: String,
        title rawTitle: String?,
        prompt rawPrompt: String?,
        everyMinutes newEvery: Int?,
        enabled newEnabled: Bool?,
        projectID: UUID?? = nil
    ) throws -> ScheduledPrompt {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw ScheduleError("Не указан id расписания.") }
        if let newEvery {
            guard newEvery >= Self.minEveryMinutes, newEvery <= Self.maxEveryMinutes else {
                throw ScheduleError("every_minutes должно быть от \(Self.minEveryMinutes) до \(Self.maxEveryMinutes) минут.")
            }
        }
        lock.lock()
        defer { lock.unlock() }
        var items = try load()
        guard let index = items.firstIndex(where: { $0.id == id }) ?? items.firstIndex(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw ScheduleError("Расписание «\(id)» не найдено. Список: schedule_list.")
        }
        var item = items[index]
        if let rawTitle {
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw ScheduleError("title расписания не может быть пустым.") }
            item.title = Formatting.truncated(title, limit: 120)
        }
        if let rawPrompt {
            let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { throw ScheduleError("prompt расписания не может быть пустым.") }
            item.prompt = Formatting.truncated(prompt, limit: 8_000)
        }
        if let newEvery {
            let changed = newEvery != item.everyMinutes
            item.everyMinutes = newEvery
            if changed { item.nextRunAt = Date().addingTimeInterval(TimeInterval(newEvery * 60)) }
        }
        if let newEnabled { item.enabled = newEnabled }
        if let projectID { item.projectID = projectID }
        items[index] = item
        try write(items)
        return item
    }

    func due(now: Date = Date()) throws -> [ScheduledPrompt] {
        try all().filter { $0.isDue(at: now) }.sorted { $0.nextRunAt < $1.nextRunAt }
    }

    /// Marks a schedule as just fired and moves its next run forward.
    func markRun(id: String, at date: Date = Date()) throws -> ScheduledPrompt {
        lock.lock()
        defer { lock.unlock() }
        var items = try load()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw ScheduleError("Расписание «\(id)» не найдено.")
        }
        items[index].lastRunAt = date
        items[index].nextRunAt = date.addingTimeInterval(TimeInterval(items[index].everyMinutes * 60))
        let updated = items[index]
        try write(items)
        return updated
    }

    // MARK: - Store

    private func load() throws -> [ScheduledPrompt] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw ScheduleError("Не удалось прочитать \(fileURL.path): \(error.localizedDescription)")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let array = try? decoder.decode([ScheduledPrompt].self, from: data) {
            return array
        }
        do {
            return try decoder.decode(SchedulesFile.self, from: data).schedules ?? []
        } catch {
            throw ScheduleError("schedules.json повреждён: \(error.localizedDescription)")
        }
    }

    private func write(_ items: [ScheduledPrompt]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let root = SchedulesFile(schedules: items)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try encoder.encode(root)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            throw ScheduleError("Не удалось сохранить \(fileURL.path): \(error.localizedDescription)")
        }
    }
}
