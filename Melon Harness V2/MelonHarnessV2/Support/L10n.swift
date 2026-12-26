import Foundation

/// Application language. Russian is the source language; English is provided
/// by `en.lproj/Localizable.strings` for SwiftUI text and `L10n.t` for
/// programmatic strings. Changing it applies after the app restarts.
enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case ru
    case en

    var id: String { rawValue }
    var title: String { self == .ru ? "Русский" : "English" }
}

enum L10n {
    static var language: AppLanguage = .ru

    private static let en: [String: String] = [
        "Чат": "Chat",
        "Файлы": "Files",
        "Браузер": "Browser",
        "Изменения": "Changes",
        "Терминал": "Terminal",
        "Плагины": "Plugins",
        "Новый чат": "New chat",
        "Открыть проект…": "Open project…",
        "Проверить Melon API": "Check Melon API",
        "Проекты": "Projects",
        "Чаты": "Chats",
        "Архив": "Archive",
        "Рабочая область": "Workspace",
        "Отправить": "Send",
        "Остановить": "Stop",
        "Продолжить": "Continue",
        "Пропустить": "Skip",
        "Отмена": "Cancel",
        "Готово": "Done",
        "Уведомления": "Notifications",
        "Язык": "Language",
        "Живой терминал": "Live terminal",
        "Старт": "Start",
        "Стоп": "Stop",
        "План": "Plan",
        "Лимиты": "Limits",
        "Модель": "Model",
        "Настройки": "Settings",
        "Вложения": "Attachments",
        "Добавить файлы…": "Add files…",
        "Фото": "Photo",
        "Файл": "File",
        "Вложения и действия": "Attachments and actions",
        "Расписания": "Schedules",
        "Задачи": "Tasks",
        "Документ": "Document",
        "Документы": "Documents",
        "Режим плана": "Plan Mode",
        "Утвердить план": "Approve plan",
        "Цель": "Goal",
        "Цель выполнена": "Goal completed",
        "Выполнено": "Done",
        "Навыки": "Skills",
        "Установить навык…": "Install skill…",
        "Профили API": "API profiles",
        "Сохранить текущий": "Save current",
        "Подключить": "Connect",
        "СООБЩЕНИЯ": "MESSAGES",
        "Чек Ин": "Check In",
        "Показать в Finder": "Show in Finder",
        "Копировать путь": "Copy path",
        "Открыть документ": "Open document",
        "Файл не найден": "File not found",
        "Открываю…": "Opening…"
    ]

    static func t(_ ru: String, language: AppLanguage? = nil) -> String {
        let lang = language ?? self.language
        if lang == .en, let translated = en[ru] { return translated }
        return ru
    }

    static func apply(_ language: AppLanguage) {
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }

    static var currentBundleLanguage: String {
        Bundle.main.preferredLocalizations.first ?? "ru"
    }
}
