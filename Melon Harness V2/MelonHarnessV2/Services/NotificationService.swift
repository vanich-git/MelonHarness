import Foundation
import AppKit
import UserNotifications

/// Local macOS notifications about finished or failed agent runs. The system
/// permission is requested only when the app actually has something to post.
enum NotificationService {
    static func requestAuthorizationIfNeeded() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    static func finishBody(thread: ChatThread?) -> String {
        let raw = thread?.title ?? "Melon Harness"
        return "Готово: " + Formatting.truncated(Formatting.cleanOneLine(raw), limit: 160)
    }

    static func errorBody(thread: ChatThread?) -> String {
        let raw = thread?.title ?? "Melon Harness"
        return "Ошибка: " + Formatting.truncated(Formatting.cleanOneLine(raw), limit: 160)
    }
}
